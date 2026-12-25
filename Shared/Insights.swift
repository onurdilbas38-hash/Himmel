import Foundation

struct Insight: Identifiable, Hashable, Sendable {
    enum Kind: String, Sendable { case window, frost, clothes, yesterday, airing, uv }
    var kind: Kind
    var title: String
    var text: String
    var symbol: String
    var id: String { kind.rawValue }
}

struct Indoor: Codable, Hashable, Sendable {
    var temp = 21.0
    var humidity = 50.0
}

enum FrostRisk: Int, Sendable { case none, possible, likely }

/// Alltagstipps, alle aus derselben Vorhersage gerechnet
enum Insights {
    static func all(_ data: WeatherData, indoor: Indoor, now: Date) -> [Insight] {
        [clothes(data, now: now), window(data, now: now), frostTip(data, now: now),
         yesterday(data, now: now), uv(data, now: now), airing(data, indoor: indoor, now: now)].compactMap { $0 }
    }

    private static func hours(_ data: WeatherData, _ from: Date, _ to: Date) -> [Hour] {
        data.hours.filter { $0.time.addingTimeInterval(3600) > from && $0.time < to }
    }

    // MARK: Kleidung

    static func clothes(_ data: WeatherData, now: Date) -> Insight? {
        let clock = data.clock
        // Nach 20 Uhr geht es um morgen früh bis abends.
        let tomorrow = clock.hour(now) >= 20
        let day = tomorrow ? clock.day(now, plus: 1) : now
        let list = hours(data, tomorrow ? clock.at(7, on: day) : now, clock.at(21, on: day))
        guard let low = list.map(\.feels).min(), let high = list.map(\.feels).max() else { return nil }
        let typical = Blend.mean(list.map(\.feels))
        var parts: [String] = []
        switch typical {
        case ..<0: parts.append("Winterjacke, Mütze und Handschuhe")
        case ..<7: parts.append("Warme Jacke")
        case ..<14: parts.append("Jacke")
        case ..<19: parts.append("Dünne Jacke oder Pullover")
        case ..<25: parts.append("T-Shirt reicht")
        default: parts.append("Leichte, luftige Kleidung")
        }
        let wet = list.filter { $0.isWet && ($0.prob ?? 100) >= 30 }
        if !wet.isEmpty {
            let snow = wet.contains { $0.sky == .snow }
            let gust = wet.map(\.gust).max() ?? 0
            parts.append(snow ? "feste Schuhe" : gust >= 45 ? "Regenjacke statt Schirm, es wird windig" : "Schirm mitnehmen")
        }
        var text = parts.joined(separator: ", ") + "."
        if high - low >= 9 { text += " Am besten in Schichten, gefühlt \(Format.degrees(low)) bis \(Format.degrees(high))." }
        return Insight(kind: .clothes, title: tomorrow ? "Anziehen morgen" : "Anziehen", text: text,
                       symbol: wet.isEmpty ? "tshirt.fill" : "umbrella.fill")
    }

    // MARK: Trockenes Zeitfenster

    static func bestWindow(_ data: WeatherData, now: Date) -> (start: Date, end: Date, allDay: Bool)? {
        let clock = data.clock
        for offset in 0...1 {
            let day = clock.day(now, plus: offset)
            let from = offset == 0 ? max(now, clock.at(8, on: day)) : clock.at(8, on: day)
            let to = clock.at(21, on: day)
            guard to.timeIntervalSince(from) >= 2 * 3600 else { continue }
            let list = hours(data, from, to)
            var runs: [[Hour]] = [[]]
            for hour in list {
                if !hour.isWet && (hour.prob ?? 0) < 40 { runs[runs.count - 1].append(hour) } else { runs.append([]) }
            }
            // Das längste Fenster gewinnt, bei Gleichstand das wärmere.
            let best = runs.max { a, b in
                (Double(a.count), Blend.mean(a.map(\.temp))) < (Double(b.count), Blend.mean(b.map(\.temp)))
            }
            guard let best, let first = best.first, let last = best.last else { continue }
            let start = max(from, first.time), end = min(to, last.time.addingTimeInterval(3600))
            guard end.timeIntervalSince(start) >= 90 * 60 else { continue }
            return (start, end, best.count == list.count)
        }
        return nil
    }

    static func window(_ data: WeatherData, now: Date) -> Insight? {
        let clock = data.clock
        guard let best = bestWindow(data, now: now) else {
            guard !data.hours.isEmpty else { return nil }
            return Insight(kind: .window, title: "Trockenes Zeitfenster",
                           text: "Bis morgen Abend gibt es keine längere trockene Phase.", symbol: "figure.walk")
        }
        let today = clock.calendar.isDate(best.start, inSameDayAs: now)
        let day = today ? "Heute" : "Morgen"
        let text: String
        if best.allDay {
            text = today ? "Heute bleibt es bis 21 Uhr trocken." : "Morgen bleibt es tagsüber trocken."
        } else if best.start <= now {
            text = "Jetzt bis \(clock.spoken(best.end)), danach kann es nass werden."
        } else {
            text = "\(day) von \(clock.hour(best.start)) bis \(clock.spoken(best.end))."
        }
        return Insight(kind: .window, title: "Trockenes Zeitfenster", text: text, symbol: "figure.walk")
    }

    // MARK: Eiskratzen

    /// Bewertet die Nacht, die am Abend von `evening` beginnt.
    static func frost(_ data: WeatherData, evening: Date) -> (risk: FrostRisk, low: Double)? {
        let clock = data.clock
        let from = clock.at(22, on: evening)
        let to = clock.at(8, on: clock.day(evening, plus: 1))
        let night = hours(data, from, to).filter { $0.time >= from }
        guard night.count >= 8, let low = night.map(\.temp).min() else { return nil }
        let early = Array(night.suffix(5))
        let cloud = Blend.mean(early.map(\.cloud)), wind = Blend.mean(early.map(\.wind))
        let gap = Blend.mean(early.map { $0.temp - $0.dew })
        // Scheiben kühlen in klaren, ruhigen Nächten einige Grad unter die Lufttemperatur ab.
        let cooling = (1 - cloud / 100) * max(0, 1 - wind / 25) * 4
        let glass = low - cooling
        let moist = gap < 5 || night.contains { $0.isWet }
        if glass <= -1, low <= 2, moist { return (.likely, low) }
        if glass <= 0.5, low <= 3.5 { return (.possible, low) }
        return (.none, low)
    }

    static func frostTip(_ data: WeatherData, now: Date) -> Insight? {
        let clock = data.clock
        // Vor 9 Uhr früh geht es noch um die laufende Nacht.
        let evening = clock.hour(now) < 9 ? clock.day(now, plus: -1) : now
        guard let result = frost(data, evening: evening), result.risk != .none else { return nil }
        let when = clock.hour(now) < 9 ? "Heute früh" : "Morgen früh"
        let text = result.risk == .likely
            ? "\(when) sind die Scheiben wahrscheinlich gefroren, Tiefstwert \(Format.degrees(result.low))."
            : "\(when) können die Scheiben gefroren sein, Tiefstwert \(Format.degrees(result.low))."
        return Insight(kind: .frost, title: "Eiskratzen", text: text, symbol: "windshield.front.and.wiper")
    }

    // MARK: Vergleich mit gestern

    static func yesterday(_ data: WeatherData, now: Date) -> Insight? {
        let clock = data.clock
        guard let today = data.days.first(where: { clock.calendar.isDate($0.date, inSameDayAs: now) }),
              let before = data.days.first(where: { $0.date == clock.day(now, plus: -1) }) else { return nil }
        let diff = Format.whole(today.high) - Format.whole(before.high)
        let text: String
        if diff == 0 {
            text = "Etwa so warm wie gestern, höchstens \(Format.degrees(today.high))."
        } else {
            text = "\(abs(diff)) Grad \(diff > 0 ? "wärmer" : "kälter") als gestern, höchstens \(Format.degrees(today.high))."
        }
        return Insight(kind: .yesterday, title: "Verglichen mit gestern", text: text,
                       symbol: diff >= 0 ? "thermometer.high" : "thermometer.low")
    }

    // MARK: UV

    static func uvPeak(_ data: WeatherData, on day: Date) -> (max: Double, from: Date?, to: Date?)? {
        let list = data.air.filter { data.clock.calendar.isDate($0.time, inSameDayAs: day) && $0.uv != nil }
        guard let peak = list.compactMap(\.uv).max() else { return nil }
        let strong = list.filter { ($0.uv ?? 0) >= 3 }
        return (peak, strong.first?.time, strong.last?.time.addingTimeInterval(3600))
    }

    static func uv(_ data: WeatherData, now: Date) -> Insight? {
        guard let uv = uvPeak(data, on: now), uv.max >= 3, let from = uv.from, let to = uv.to, to > now else { return nil }
        let clock = data.clock
        let extra = uv.max >= 8 ? " Mittags lieber in den Schatten." : ""
        return Insight(kind: .uv, title: "Sonnenschutz",
                       text: "UV-Index bis \(Format.whole(uv.max)). Eincremen von \(clock.hour(from)) bis \(clock.spoken(to)).\(extra)",
                       symbol: "sun.max.trianglebadge.exclamationmark.fill")
    }

    // MARK: Lüften

    static func airing(_ data: WeatherData, indoor: Indoor, now: Date) -> Insight? {
        let clock = data.clock
        let list = hours(data, now, now.addingTimeInterval(24 * 3600))
        guard list.count >= 12, let high = list.map(\.temp).max() else { return nil }
        let title = "Lüften", symbol = "window.casement"
        // Im Sommer zählt die Hitze.
        if high >= 26 {
            let cool = list.filter { $0.temp <= indoor.temp }
            guard let first = cool.first else {
                return Insight(kind: .airing, title: title, text: "Fenster besser zu lassen, draußen bleibt es wärmer als drinnen.", symbol: symbol)
            }
            var last = first
            for hour in cool.dropFirst() where hour.time.timeIntervalSince(last.time) <= 3600 { last = hour }
            let end = clock.spoken(last.time.addingTimeInterval(3600))
            let text = first.time <= now ? "Jetzt bis \(end) lüften, danach Fenster zu gegen die Hitze."
                : "Von \(clock.hour(first.time)) bis \(end) lüften, sonst Fenster zu gegen die Hitze."
            return Insight(kind: .airing, title: title, text: text, symbol: symbol)
        }
        // Sonst die Feuchte: Trockene Außenluft nimmt Feuchtigkeit mit.
        let inside = Physics.absoluteHumidity(temp: indoor.temp, humidity: indoor.humidity)
        let day = list.filter { (7...22).contains(clock.hour($0.time)) }
        func gain(_ hour: Hour) -> Double { inside - Physics.absoluteHumidity(temp: hour.temp, humidity: hour.humidity) }
        guard let best = day.max(by: { gain($0) < gain($1) }), let current = list.first else { return nil }
        if gain(best) < 1 {
            return Insight(kind: .airing, title: title,
                           text: "Bringt heute kaum etwas gegen Feuchtigkeit, die Außenluft ist selbst feucht.", symbol: symbol)
        }
        let cold = current.temp < 5 ? "5 Minuten Stoßlüften genügen." : "10 Minuten Stoßlüften genügen."
        if gain(current) >= gain(best) - 0.7, (7...22).contains(clock.hour(now)) {
            return Insight(kind: .airing, title: title, text: "Jetzt gut gegen Feuchtigkeit. \(cold)", symbol: symbol)
        }
        let when = clock.calendar.isDate(best.time, inSameDayAs: now) ? "heute" : "morgen"
        return Insight(kind: .airing, title: title,
                       text: "Am besten \(when) gegen \(clock.spoken(best.time)), dann ist die Außenluft am trockensten.", symbol: symbol)
    }
}
