import ActivityKit
import Foundation
import UserNotifications

/// Plant alle Meldungen direkt auf dem iPhone. Grundlage ist immer die letzte Aktualisierung.
enum Notices {
    private static let planned = ["frost-0", "frost-1", "rain"]

    @MainActor
    static func update(_ data: WeatherData, settings: AppSettings, background: Bool, now: Date) async {
        let center = UNUserNotificationCenter.current()
        center.removePendingNotificationRequests(withIdentifiers: planned)
        if settings.frostNotice {
            for offset in 0...1 { await planFrost(data, hour: settings.frostHour, offset: offset, now: now, center: center) }
        }
        if settings.rainNotice { await planRain(data, now: now, center: center) }
        await handleAlerts(data, enabled: settings.alertNotice, background: background, center: center)
    }

    private static func planFrost(_ data: WeatherData, hour: Int, offset: Int, now: Date, center: UNUserNotificationCenter) async {
        let clock = data.clock
        let evening = clock.day(now, plus: offset)
        let when = clock.at(hour, on: evening)
        guard when > now, let frost = Insights.frost(data, evening: evening), frost.risk != .none else { return }
        let content = UNMutableNotificationContent()
        content.title = frost.risk == .likely ? "Morgen früh Eis kratzen" : "Morgen früh vielleicht Eis kratzen"
        content.body = "In \(data.place.name) kühlt es auf \(Format.degrees(frost.low)) ab. Plane ein paar Minuten mehr ein."
        content.sound = .default
        await add("frost-\(offset)", content, at: when, now: now, center: center)
    }

    private static func planRain(_ data: WeatherData, now: Date, center: UNUserNotificationCenter) async {
        let outlook = RainOutlook(data: data, now: now)
        guard outlook.current(now) == nil, let phase = outlook.next(now), phase.fromRadar else { return }
        // Dieselbe Regenphase nur einmal melden.
        let key = "lastRain"
        let last = UserDefaults.standard.double(forKey: key)
        let lead: TimeInterval = 15 * 60
        let when = max(now.addingTimeInterval(5), phase.start.addingTimeInterval(-lead))
        if abs(phase.start.timeIntervalSince1970 - last) < 45 * 60, phase.start.addingTimeInterval(-lead) <= now { return }
        let clock = data.clock
        let content = UNMutableNotificationContent()
        content.title = "Gleich \(outlook.noun) in \(data.place.name)"
        let end = phase.end.map { " bis etwa \(clock.spoken(clock.quarter($0)))" } ?? ""
        content.body = "Ab etwa \(clock.time(phase.start))\(end), \(RainOutlook.strength(phase.peak))."
        content.sound = .default
        await add("rain", content, at: when, now: now, center: center)
        UserDefaults.standard.set(phase.start.timeIntervalSince1970, forKey: key)
    }

    /// Neue Warnungen melden wir nur aus dem Hintergrund. In der offenen App stehen sie ohnehin oben.
    private static func handleAlerts(_ data: WeatherData, enabled: Bool, background: Bool, center: UNUserNotificationCenter) async {
        let key = "seenAlerts"
        let seen = UserDefaults.standard.stringArray(forKey: key) ?? []
        let new = data.alerts.filter { !seen.contains($0.id) }
        guard !new.isEmpty else { return }
        if enabled, background {
            for alert in new.prefix(3) {
                let content = UNMutableNotificationContent()
                content.title = alert.headline
                content.body = alert.text
                content.sound = .default
                try? await center.add(UNNotificationRequest(identifier: "alert-\(alert.id)", content: content, trigger: nil))
            }
        }
        UserDefaults.standard.set(Array((seen + new.map(\.id)).suffix(100)), forKey: key)
    }

    private static func add(_ id: String, _ content: UNMutableNotificationContent, at date: Date, now: Date,
                            center: UNUserNotificationCenter) async {
        let trigger = UNTimeIntervalNotificationTrigger(timeInterval: max(1, date.timeIntervalSince(now)), repeats: false)
        try? await center.add(UNNotificationRequest(identifier: id, content: content, trigger: trigger))
    }
}

/// Regen-Countdown auf dem Sperrbildschirm und in der Dynamic Island
@MainActor
enum RainLive {
    static var isRunning: Bool {
        Activity<RainAttributes>.activities.contains { $0.activityState == .active || $0.activityState == .stale }
    }

    private static func content(_ data: WeatherData) -> ActivityContent<RainAttributes.ContentState> {
        let now = Date()
        return ActivityContent(state: RainAttributes.ContentState(data: data, now: now),
                               staleDate: now.addingTimeInterval(20 * 60))
    }

    static func start(_ data: WeatherData) -> Bool {
        guard ActivityAuthorizationInfo().areActivitiesEnabled else { return false }
        if isRunning { return true }
        do {
            _ = try Activity.request(attributes: RainAttributes(place: data.place.name), content: content(data), pushType: nil)
            return true
        } catch { return false }
    }

    static func update(_ data: WeatherData) async {
        let now = Date()
        let outlook = RainOutlook(data: data, now: now)
        // Ist der Regen vorbei und keiner in Sicht, beendet sich die Anzeige selbst.
        let over = outlook.current(now) == nil && !(outlook.next(now)?.fromRadar ?? false)
        for activity in Activity<RainAttributes>.activities {
            if over && outlook.hasRadar {
                await activity.end(content(data), dismissalPolicy: .after(now.addingTimeInterval(10 * 60)))
            } else {
                await activity.update(content(data))
            }
        }
    }

    static func stop() async {
        for activity in Activity<RainAttributes>.activities { await activity.end(nil, dismissalPolicy: .immediate) }
    }
}
