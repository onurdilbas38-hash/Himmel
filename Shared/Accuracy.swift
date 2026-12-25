import Foundation

struct PastHour: Codable, Hashable, Sendable {
    var time: Date
    var temp: Double
    var rain: Double?
}

/// Wie gut ein Modell in den letzten Wochen lag
struct Score: Codable, Hashable, Sendable, Identifiable {
    var source: Source
    /// Tage zwischen Vorhersage und Wetter
    var lead: Int
    var days: Int
    /// Tage, an denen der Höchstwert höchstens 2 Grad danebenlag
    var tempHits: Int
    var tempError: Double
    /// Positiv: Das Modell war im Schnitt zu warm.
    var bias: Double
    var rainDays: Int
    var rainHits: Int

    var id: String { "\(source.rawValue)-\(lead)" }
    var percent: Int {
        let total = days + rainDays
        return total == 0 ? 0 : Int((Double(tempHits + rainHits) / Double(total) * 100).rounded())
    }
}

struct AccuracyReport: Codable, Sendable {
    var place: Place
    var made: Date
    var scores: [Score]

    func best(lead: Int) -> Score? {
        scores.filter { $0.lead == lead && $0.days >= 10 }.max { ($0.percent, -$0.tempError) < ($1.percent, -$1.tempError) }
    }
}

enum Accuracy {
    static let leads = [1, 3]

    static func score(_ forecast: [PastHour], observed: [PastHour], source: Source, lead: Int,
                      clock: Clock, now: Date) -> Score? {
        let today = clock.startOfDay(now)
        let real = Dictionary(grouping: observed) { clock.startOfDay($0.time) }
        let said = Dictionary(grouping: forecast) { clock.startOfDay($0.time) }
        var errors: [Double] = []
        var rainDays = 0, rainHits = 0
        for (day, hours) in real where day < today {
            guard let guess = said[day], hours.count >= 20, guess.count >= 20,
                  let realHigh = hours.map(\.temp).max(), let guessHigh = guess.map(\.temp).max() else { continue }
            errors.append(guessHigh - realHigh)
            let realRain = hours.compactMap(\.rain), guessRain = guess.compactMap(\.rain)
            guard realRain.count >= 20, guessRain.count >= 20 else { continue }
            rainDays += 1
            if (realRain.reduce(0, +) >= 0.5) == (guessRain.reduce(0, +) >= 0.5) { rainHits += 1 }
        }
        guard !errors.isEmpty else { return nil }
        return Score(source: source, lead: lead, days: errors.count,
                     tempHits: errors.filter { abs($0) <= 2 }.count,
                     tempError: Blend.mean(errors.map { abs($0) }), bias: Blend.mean(errors),
                     rainDays: rainDays, rainHits: rainHits)
    }

    static func report(place: Place, timeZone: String, now: Date) async throws -> AccuracyReport {
        let clock = Clock(timeZone: TimeZone(identifier: timeZone) ?? .current)
        let start = clock.day(now, plus: -30)
        let observed = try await BrightSky.observed(place: place, from: start, to: clock.startOfDay(now))
        guard !observed.isEmpty else { throw DataError.empty }
        let sources: [Source] = [.icon, .ecmwf, .gfs, .arpege]
        var scores: [Score] = []
        await withTaskGroup(of: [Score].self) { group in
            for source in sources {
                group.addTask {
                    guard let past = try? await OpenMeteo.past(source, place: place, leads: leads) else { return [] }
                    return leads.compactMap { lead in
                        score(past[lead] ?? [], observed: observed, source: source, lead: lead, clock: clock, now: now)
                    }
                }
            }
            for await part in group { scores += part }
        }
        guard !scores.isEmpty else { throw DataError.empty }
        return AccuracyReport(place: place, made: now, scores: scores)
    }
}
