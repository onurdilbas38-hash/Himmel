import SwiftUI
import UIKit
import UserNotifications
import WidgetKit

enum Appearance: String, Codable, CaseIterable, Identifiable {
    case system, light, dark
    var id: String { rawValue }

    var name: String {
        switch self {
        case .system: return "Automatisch"
        case .light: return "Hell"
        case .dark: return "Dunkel"
        }
    }

    var style: UIUserInterfaceStyle {
        switch self {
        case .system: return .unspecified
        case .light: return .light
        case .dark: return .dark
        }
    }
}

struct AppSettings: Codable, Equatable {
    var appearance: Appearance = .system
    var indoor = Indoor()
    var frostNotice = false
    /// Uhrzeit der Eiskratz-Meldung
    var frostHour = 20
    var rainNotice = false
    var alertNotice = false

    var wantsNotices: Bool { frostNotice || rainNotice || alertNotice }
}

@MainActor
@Observable
final class AppModel {
    var tab: AppTab = .today
    var showPlaces = false
    private(set) var places: [Place]
    private(set) var selectedID: String
    private(set) var data: WeatherData?
    private(set) var loading = false
    /// Gesetzt, wenn gar nichts geladen werden konnte oder der Standort fehlt
    private(set) var problem: String?
    private(set) var liveRunning = false

    var settings: AppSettings {
        didSet {
            guard settings != oldValue else { return }
            Store.save(settings, "settings")
            applyAppearance()
            Task { await updateNotices(background: false) }
        }
    }

    @ObservationIgnored private let location = LocationService()
    @ObservationIgnored private var loadedAt: Date?
    @ObservationIgnored private var job: (id: UUID, task: Task<Void, Never>)?
    @ObservationIgnored private let presenter = NoticePresenter()

    init() {
        let places = Store.load([Place].self, "places") ?? [.solingen]
        let selected = UserDefaults.standard.string(forKey: "selected") ?? Place.solingen.id
        self.places = places
        settings = Store.load(AppSettings.self, "settings") ?? AppSettings()
        selectedID = places.contains { $0.id == selected } ? selected : places.first?.id ?? Place.solingen.id
        UNUserNotificationCenter.current().delegate = presenter
        data = Store.load(WeatherData.self, "weather-\(selectedID)")
        liveRunning = RainLive.isRunning
        RefreshHook.action = { [weak self] in await self?.refresh() }
    }

    var place: Place { places.first { $0.id == selectedID } ?? .solingen }

    // MARK: Laden

    func becameActive() {
        applyAppearance()
        liveRunning = RainLive.isRunning
        Task { await refreshIfOld() }
    }

    /// Läuft, solange die App offen ist.
    func keepFresh() async {
        while !Task.isCancelled {
            try? await Task.sleep(for: .seconds(60))
            if !Task.isCancelled { await refreshIfOld() }
        }
    }

    func refreshIfOld() async {
        if let loadedAt, Date().timeIntervalSince(loadedAt) < 5 * 60 { return }
        await refresh()
    }

    /// Läuft schon eine Aktualisierung, warten wir auf diese.
    func refresh(background: Bool = false) async {
        if let job {
            await job.task.value
            return
        }
        let id = UUID()
        let task = Task { await self.load(background: background) }
        job = (id, task)
        await task.value
        if job?.id == id { job = nil }
    }

    private func load(background: Bool) async {
        loading = true
        defer { loading = false }
        var target = place
        if target.isCurrent, !background {
            do {
                let fix = try await location.current()
                target.lat = fix.lat
                target.lon = fix.lon
            } catch {
                // Ohne neuen Standort hilft der letzte bekannte.
                if data == nil {
                    problem = error.localizedDescription
                    return
                }
                if let known = data?.place { target = known }
            }
        } else if target.isCurrent, let known = data?.place {
            target = known
        }
        let wanted = selectedID
        let fresh = await WeatherService.load(target, previous: data)
        guard !Task.isCancelled, wanted == selectedID else { return }
        let gotAny = fresh.status.values.contains { $0.ok && Date().timeIntervalSince($0.time) < 60 }
        problem = fresh.hours.isEmpty ? "Es kommen gerade keine Wetterdaten an. Prüfe deine Internetverbindung." : nil
        if !fresh.hours.isEmpty {
            data = fresh
            Store.save(fresh, "weather-\(wanted)")
        }
        // Ohne Netz bald wieder versuchen, sonst alle fünf Minuten.
        loadedAt = gotAny ? Date() : Date().addingTimeInterval(-4 * 60)
        await updateLive()
        await updateNotices(background: background)
        if gotAny { WidgetCenter.shared.reloadAllTimelines() }
    }

    func backgroundRefresh() async { await refresh(background: true) }

    // MARK: Orte

    func select(_ place: Place) {
        guard place.id != selectedID else { return }
        job?.task.cancel()
        job = nil
        selectedID = place.id
        UserDefaults.standard.set(place.id, forKey: "selected")
        data = Store.load(WeatherData.self, "weather-\(place.id)")
        problem = nil
        loadedAt = nil
        Task {
            await RainLive.stop()
            liveRunning = false
            await refresh()
        }
    }

    func add(_ place: Place) {
        if !places.contains(where: { $0.id == place.id }) {
            if place.isCurrent { places.insert(place, at: 0) } else { places.append(place) }
            Store.save(places, "places")
        }
        select(place)
    }

    func removePlaces(at offsets: IndexSet) {
        let gone = offsets.map { places[$0].id }
        places.remove(atOffsets: offsets)
        if places.isEmpty { places = [.solingen] }
        Store.save(places, "places")
        if gone.contains(selectedID), let first = places.first {
            selectedID = ""
            select(first)
        }
    }

    func movePlaces(from: IndexSet, to: Int) {
        places.move(fromOffsets: from, toOffset: to)
        Store.save(places, "places")
    }

    // MARK: Live-Aktivität und Meldungen

    func startLive() {
        guard let data else { return }
        liveRunning = RainLive.start(data)
        if !liveRunning { problem = "Live-Aktivitäten sind für Himmel ausgeschaltet. Du kannst sie in den iPhone-Einstellungen erlauben." }
    }

    func stopLive() {
        liveRunning = false
        Task { await RainLive.stop() }
    }

    private func updateLive() async {
        guard let data, RainLive.isRunning else {
            liveRunning = false
            return
        }
        await RainLive.update(data)
        liveRunning = RainLive.isRunning
    }

    private func updateNotices(background: Bool) async {
        guard let data else { return }
        await Notices.update(data, settings: settings, background: background, now: Date())
    }

    /// Fragt beim ersten Einschalten nach der Erlaubnis. false: abgelehnt
    func allowNotices() async -> Bool {
        (try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])) ?? false
    }

    func clearProblem() { problem = nil }

    func applyAppearance() {
        for scene in UIApplication.shared.connectedScenes {
            (scene as? UIWindowScene)?.windows.forEach { $0.overrideUserInterfaceStyle = settings.appearance.style }
        }
    }

    func open(_ url: URL) {
        switch url.host() {
        case "radar": tab = .radar
        default: tab = .today
        }
    }
}

/// Zeigt Meldungen auch dann, wenn die App offen ist.
final class NoticePresenter: NSObject, UNUserNotificationCenterDelegate {
    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .sound, .list])
    }
}
