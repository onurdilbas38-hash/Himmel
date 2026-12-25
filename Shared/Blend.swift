import Foundation

/// Macht aus mehreren Modellen eine Vorhersage und misst, wie einig sie sich sind.
enum Blend {
    /// Bis 48 Stunden führen die beiden feinen DWD-Prognosen, danach zählt das Mittel aller Modelle.
    static func hours(_ models: [Source: [Hour]], measured: Measured?, now: Date) -> [Hour] {
        let maps = models.mapValues { list in
            Dictionary(list.map { ($0.time, $0) }, uniquingKeysWith: { first, _ in first })
        }
        let times = Set(models.values.flatMap { $0.map(\.time) }).sorted()
        let nearEnd = now.addingTimeInterval(48 * 3600)
        // Reihenfolge, in der ein Modell Wind, Wolken und Symbol liefert
        let order: [Source] = [.icon, .mosmix, .ecmwf, .arpege, .gfs]

        var result: [Hour] = times.compactMap { time -> Hour? in
            let present = order.compactMap { source in maps[source]?[time].map { (source, $0) } }
            guard var lead = present.first?.1 else { return nil }
            let fine = present.filter { $0.0 == .icon || $0.0 == .mosmix }.map(\.1)
            let near = time < nearEnd && !fine.isEmpty
            let pool = near ? fine : present.map(\.1)

            lead.temp = mean(pool.map(\.temp))
            lead.dew = min(lead.temp, mean(pool.map(\.dew)))
            lead.humidity = Physics.humidity(temp: lead.temp, dew: lead.dew)
            lead.rain = mean(pool.map(\.rain))

            // Modelle ohne eigene Regenwahrscheinlichkeit zählen als Ja oder Nein mit.
            let stated = present.compactMap { $0.1.prob }.map(Double.init)
            let votes = present.map { $0.1.rain >= 0.1 ? 100.0 : 0.0 }
            if !stated.isEmpty {
                lead.prob = Int((present.count > 2 ? 0.7 * mean(stated) + 0.3 * mean(votes) : mean(stated)).rounded())
            } else if votes.count > 1 {
                lead.prob = Int(mean(votes).rounded())
            }
            lead.sky = sky(lead)
            return lead
        }

        // Die ersten Stunden an die Messung heranführen: Was jetzt zu warm ist, ist es gleich auch noch.
        if let measured, measured.distance < 15_000, now.timeIntervalSince(measured.time) < 5400,
           let expected = temperature(result, at: measured.time) {
            let offset = min(4, max(-4, measured.temp - expected))
            for i in result.indices {
                let ahead = result[i].time.timeIntervalSince(measured.time) / 3600
                guard ahead > -1, ahead < 6 else { continue }
                result[i].temp += offset * (1 - max(0, ahead) / 6)
                result[i].dew = min(result[i].dew, result[i].temp)
            }
        }
        return result
    }

    /// Symbol und Regenmenge dürfen sich nicht widersprechen.
    static func sky(_ hour: Hour) -> Sky {
        let wet = hour.rain >= 0.1
        if hour.sky.isWet && !wet { return hour.sky == .thunder && (hour.prob ?? 0) >= 40 ? .thunder : Sky(cloud: hour.cloud) }
        if !hour.sky.isWet && wet {
            if hour.temp <= 0.5 { return .snow }
            return hour.rain >= 4 ? .heavyRain : hour.rain < 0.3 ? .drizzle : .rain
        }
        return hour.sky
    }

    static func mean(_ values: [Double]) -> Double {
        values.isEmpty ? 0 : values.reduce(0, +) / Double(values.count)
    }

    static func temperature(_ hours: [Hour], at date: Date) -> Double? {
        guard let next = hours.firstIndex(where: { $0.time >= date }) else { return nil }
        if next == 0 { return hours[0].time.timeIntervalSince(date) < 3600 ? hours[0].temp : nil }
        let a = hours[next - 1], b = hours[next]
        let span = b.time.timeIntervalSince(a.time)
        guard span > 0, span <= 3 * 3600 else { return nil }
        let part = date.timeIntervalSince(a.time) / span
        return a.temp + (b.temp - a.temp) * part
    }

    // MARK: Tage

    static func days(_ hours: [Hour], models: [Source: [Hour]], clock: Clock, now: Date) -> [Day] {
        let groups = Dictionary(grouping: hours) { clock.startOfDay($0.time) }
        let modelDays = models.mapValues { Dictionary(grouping: $0) { clock.startOfDay($0.time) } }
        let today = clock.startOfDay(now)
        return groups.keys.sorted().compactMap { date -> Day? in
            guard let list = groups[date], list.count >= 18 || date == today, !list.isEmpty else { return nil }
            let isToday = date == today
            // Für heute zählt beim Modellvergleich nur, was noch kommt.
            func relevant(_ all: [Hour]) -> [Hour] {
                isToday ? all.filter { $0.time > now.addingTimeInterval(-3600) } : all
            }
            let expected = relevant(list).count
            var highs: [Double] = [], sums: [Double] = []
            for source in Source.models {
                guard let all = modelDays[source]?[date] else { continue }
                let part = relevant(all)
                guard !part.isEmpty, part.count >= expected - 2 else { continue }
                highs.append(part.map(\.temp).max() ?? 0)
                sums.append(part.map(\.rain).reduce(0, +))
            }
            let rest = relevant(list)
            return Day(date: date, low: list.map(\.temp).min() ?? 0, high: list.map(\.temp).max() ?? 0,
                       rain: list.map(\.rain).reduce(0, +), prob: (rest.isEmpty ? list : rest).compactMap(\.prob).max(),
                       sky: daySky(list, clock: clock), gust: list.map(\.gust).max() ?? 0,
                       confidence: confidence(highs: highs, rain: sums),
                       highSpread: highs.isEmpty ? [] : [highs.min() ?? 0, highs.max() ?? 0],
                       modelsWithRain: sums.filter { $0 >= 1 }.count, modelCount: sums.count)
        }
    }

    static func confidence(highs: [Double], rain: [Double]) -> Confidence? {
        guard highs.count >= 2, let low = highs.min(), let high = highs.max() else { return nil }
        let spread = high - low
        let share = Double(rain.filter { $0 >= 1 }.count) / Double(rain.count)
        let split = min(share, 1 - share) // 0 = alle einig, 0,5 = halb und halb
        if spread <= 2.5 && split < 0.15 { return .high }
        if spread <= 5 && split < 0.35 { return .medium }
        return .low
    }

    static func daySky(_ hours: [Hour], clock: Clock) -> Sky {
        let daytime = hours.filter { (7...20).contains(clock.hour($0.time)) }
        let list = daytime.isEmpty ? hours : daytime
        let wet = list.filter { $0.sky.isWet }
        if wet.contains(where: { $0.sky == .thunder }) { return .thunder }
        if wet.count >= 2, wet.map(\.rain).reduce(0, +) >= 0.5 {
            let counts = Dictionary(grouping: wet, by: \.sky).mapValues(\.count)
            let common = counts.max { ($0.value, $0.key.rawValue) < ($1.value, $1.key.rawValue) }?.key ?? .rain
            // Einzelne nasse Stunden an einem sonst trockenen Tag sind Schauer.
            if common == .rain, wet.count <= list.count / 3 { return .showers }
            return common
        }
        if list.filter({ $0.sky == .fog }).count * 2 > list.count { return .fog }
        return Sky(cloud: mean(list.map(\.cloud)))
    }
}
