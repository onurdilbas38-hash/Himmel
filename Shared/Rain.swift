import Foundation

/// Eine zusammenhängende Regenphase
struct RainPhase: Codable, Hashable, Sendable {
    var start: Date
    /// nil: Das Ende liegt außerhalb dessen, was wir sehen.
    var end: Date?
    /// So lange regnet es mindestens, falls das Ende offen ist.
    var atLeast: Date?
    var peak: Double
    /// Vom Radar gesehen und nicht nur vom Modell gerechnet
    var fromRadar: Bool
}

struct RainOutlook: Sendable {
    var phases: [RainPhase]
    var horizon: Date
    var frozen: Bool
    var hasRadar: Bool

    /// Niesel unterhalb dieser Werte spürt man kaum.
    static let radarWet = 0.24
    static let modelWet = 0.4

    init(data: WeatherData, now: Date) {
        let step: TimeInterval = 300
        let fresh = data.radarTime.map { now.timeIntervalSince($0) < 30 * 60 } ?? false
        let radar = fresh ? data.radar.filter { $0.time > now.addingTimeInterval(-step) } : []
        hasRadar = !radar.isEmpty
        let radarEnd = radar.last.map { $0.time.addingTimeInterval(step) } ?? now
        horizon = now.addingTimeInterval(12 * 3600)

        // Einzelne schwache Radarpunkte sind meist Störungen.
        var slots: [(start: Date, end: Date, rate: Double, radar: Bool)] = []
        for (i, point) in radar.enumerated() {
            var rate = point.rate
            let before = i > 0 ? radar[i - 1].rate : rate
            let after = i + 1 < radar.count ? radar[i + 1].rate : rate
            if rate >= Self.radarWet, rate < 1, before < Self.radarWet, after < Self.radarWet { rate = 0 }
            slots.append((point.time, point.time.addingTimeInterval(step), rate, true))
        }
        var covered = radarEnd
        for q in data.quarters where q.time.addingTimeInterval(900) > radarEnd && q.time < horizon {
            slots.append((max(q.time, radarEnd), q.time.addingTimeInterval(900), q.rain * 4, false))
            covered = q.time.addingTimeInterval(900)
        }
        for h in data.hours where h.time.addingTimeInterval(3600) > covered && h.time < horizon {
            slots.append((max(h.time, covered), h.time.addingTimeInterval(3600), h.rain, false))
        }

        var found: [RainPhase] = []
        for slot in slots where slot.rate >= (slot.radar ? Self.radarWet : Self.modelWet) {
            // Lücken bis 10 Minuten im Radar und 30 Minuten im Modell gehören zusammen.
            if var last = found.last, let end = last.end,
               slot.start.timeIntervalSince(end) <= (slot.radar ? 600 : 1800) {
                last.end = slot.end
                last.peak = max(last.peak, slot.rate)
                found[found.count - 1] = last
            } else {
                found.append(RainPhase(start: slot.start, end: slot.end, atLeast: nil, peak: slot.rate, fromRadar: slot.radar))
            }
        }
        // Regnet es am Rand des Radars noch und das Modell weiß nichts davon, bleibt das Ende offen.
        for i in found.indices {
            guard let end = found[i].end else { continue }
            if end >= (slots.last?.end ?? horizon) || (hasRadar && found[i].fromRadar && end == radarEnd) {
                found[i].end = nil
                found[i].atLeast = end
            }
        }
        horizon = min(horizon, slots.last?.end ?? now)
        phases = found.filter { ($0.end ?? $0.atLeast ?? now.addingTimeInterval(1)) > now }

        let near = data.hours.filter { $0.time > now.addingTimeInterval(-3600) && $0.time < now.addingTimeInterval(4 * 3600) }
        frozen = !near.isEmpty && Blend.mean(near.map(\.temp)) <= 0.7
    }

    func current(_ now: Date) -> RainPhase? { phases.first { $0.start <= now.addingTimeInterval(60) } }
    func next(_ now: Date) -> RainPhase? { phases.first { $0.start > now.addingTimeInterval(60) } }

    var noun: String { frozen ? "Schnee" : "Regen" }

    static func strength(_ rate: Double) -> String {
        switch rate {
        case ..<0.5: return "sehr leicht"
        case ..<2.5: return "leicht"
        case ..<8: return "mäßig"
        default: return "stark"
        }
    }

    /// Eine Überschrift und eine Ergänzung in Alltagssprache
    func sentence(now: Date, clock: Clock) -> (headline: String, detail: String) {
        if let phase = current(now) {
            let strength = "Gerade \(Self.strength(phase.peak))"
            guard let end = phase.end else {
                if phase.fromRadar, let least = phase.atLeast, least.timeIntervalSince(now) <= 125 * 60 {
                    return ("\(noun), mindestens noch \(Format.minutes(Self.five(least.timeIntervalSince(now))))",
                            "\(strength). Das Ende liegt außerhalb der Radarvorschau.")
                }
                return ("\(noun), vorerst ohne Pause", "\(strength). In den nächsten Stunden ist kein Ende in Sicht.")
            }
            let after = next(now).map { "Danach trocken bis etwa \(clock.spoken(clock.quarter($0.start)))." }
                ?? "Danach bleibt es vorerst trocken."
            if end.timeIntervalSince(now) <= 110 * 60, hasRadar {
                return ("\(noun) endet in \(Format.minutes(Self.five(end.timeIntervalSince(now))))", after)
            }
            return ("\(noun) bis etwa \(clock.spoken(clock.quarter(end)))", after)
        }
        if let phase = next(now) {
            let length = phase.end.map { $0.timeIntervalSince(phase.start) }
            let duration = length.map { "Dauer etwa \(Format.minutes(Self.five($0)))" } ?? "Dauer offen"
            let strength = Self.strength(phase.peak)
            if phase.fromRadar {
                return ("In \(Format.minutes(Self.five(phase.start.timeIntervalSince(now)))) \(noun)",
                        "\(duration), \(strength).")
            }
            let start = clock.spoken(clock.quarter(phase.start))
            return ("Trocken bis etwa \(start)", "Dann \(noun), \(strength). \(duration).")
        }
        let sight = horizon.timeIntervalSince(now)
        if sight < 45 * 60 { return ("Gerade keine Regenvorhersage", "Es fehlen aktuelle Daten.") }
        if sight < 11 * 3600 { return ("Trocken bis mindestens \(clock.spoken(clock.quarter(horizon)))", "Weiter reichen die Daten gerade nicht.") }
        return ("Die nächsten 12 Stunden trocken", "Es ist kein \(noun) in Sicht.")
    }

    /// Auf 5 Minuten gerundet, mindestens 5
    static func five(_ seconds: TimeInterval) -> Int { max(5, Int((seconds / 300).rounded()) * 5) }
}
