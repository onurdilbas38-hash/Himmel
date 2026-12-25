import ActivityKit
import AppIntents
import Foundation

struct RainAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        var headline: String
        var detail: String
        /// Beginn oder Ende des Regens
        var target: Date?
        var raining: Bool
        var rates: [Double]
        var updated: Date
    }

    var place: String
}

extension RainAttributes.ContentState {
    init(data: WeatherData, now: Date) {
        let outlook = RainOutlook(data: data, now: now)
        let text = outlook.sentence(now: now, clock: data.clock)
        let phase = outlook.current(now)
        self.init(headline: text.headline, detail: text.detail, target: phase?.end ?? (phase == nil ? outlook.next(now)?.start : nil),
                  raining: phase != nil, rates: data.rainRates(now), updated: now)
    }
}

/// Knopf in der Live-Aktivität. iOS führt ihn in der App aus.
struct RefreshRainIntent: LiveActivityIntent {
    static var title: LocalizedStringResource { "Regen aktualisieren" }

    init() {}

    func perform() async throws -> some IntentResult {
        await RefreshHook.run()
        return .result()
    }
}

/// Die App trägt hier ein, was beim Aktualisieren passiert. Im Widget bleibt es leer.
@MainActor
enum RefreshHook {
    static var action: (() async -> Void)?
    static func run() async { await action?() }
}
