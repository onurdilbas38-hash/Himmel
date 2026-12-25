import SwiftUI

/// Pollen, Luft, UV, Sonne und Mond
struct NatureView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        NavigationStack {
            TimelineView(.everyMinute) { context in
                ScrollView {
                    VStack(spacing: 12) {
                        if let data = model.data {
                            sections(data, now: context.date)
                        } else {
                            EmptyCard()
                        }
                    }
                    .padding(16)
                }
                .background(Palette.page)
                .refreshable { await model.refresh() }
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .principal) { PlaceButton() } }
        }
    }

    @ViewBuilder
    private func sections(_ data: WeatherData, now: Date) -> some View {
        PollenCard(data: data, now: now)
        AirCard(data: data, now: now)
        UVCard(data: data, now: now)
        SunCard(data: data, now: now)
        MoonCard(data: data, now: now)
        Text("Luft, Pollen und UV: CAMS-Modell (Copernicus) über Open-Meteo. Die Einstufung der Pollen nach Stärke stammt von dieser App und ersetzt keinen ärztlichen Rat.")
            .font(.caption)
            .foregroundStyle(.secondary)
            .padding(.horizontal, 4)
    }
}

struct PollenCard: View {
    var data: WeatherData
    var now: Date

    var body: some View {
        let days = (0..<3).map { data.clock.day(now, plus: $0) }
        let known = PollenKind.allCases.contains { value($0, days[0]) != nil }
        Card {
            VStack(alignment: .leading, spacing: 12) {
                Text("Pollenflug").font(.headline)
                if known {
                    HStack {
                        Text("").frame(width: 84)
                        ForEach(days, id: \.self) { day in
                            Text(data.clock.dayName(day, now: now)).font(.caption).foregroundStyle(.secondary)
                                .lineLimit(1).minimumScaleFactor(0.7).frame(maxWidth: .infinity)
                        }
                    }
                    ForEach(PollenKind.allCases, id: \.self) { kind in
                        HStack {
                            Text(kind.name).font(.subheadline.weight(.medium)).frame(width: 84, alignment: .leading)
                            ForEach(days, id: \.self) { day in
                                let level = value(kind, day).map { kind.level($0) }
                                Text(level.map { PollenKind.levelNames[$0] } ?? "offen")
                                    .font(.subheadline.weight((level ?? 0) >= 2 ? .semibold : .regular))
                                    .foregroundStyle(color(level))
                                    .frame(maxWidth: .infinity)
                            }
                        }
                        .accessibilityElement(children: .combine)
                    }
                } else {
                    Text(data.air.isEmpty ? "Gerade keine Pollendaten." : "Für diesen Ort oder diese Jahreszeit gibt es keine Pollendaten.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    private func value(_ kind: PollenKind, _ day: Date) -> Double? {
        data.air.filter { data.clock.calendar.isDate($0.time, inSameDayAs: day) }.compactMap { $0.pollen[kind.rawValue] }.max()
    }

    private func color(_ level: Int?) -> Color {
        switch level {
        case 3: return Palette.bad
        case 2: return Palette.fair
        case 1: return Palette.good
        default: return .secondary
        }
    }
}

struct AirCard: View {
    var data: WeatherData
    var now: Date

    var body: some View {
        let hour = data.air.last { $0.time <= now }
        Card {
            VStack(alignment: .leading, spacing: 12) {
                Text("Luftqualität").font(.headline)
                if let hour, let aqi = hour.aqi {
                    let level = AirLevel(aqi: aqi)
                    HStack {
                        Text(level.text).font(.title2.weight(.semibold))
                        Spacer()
                        LevelDots(level: level.rawValue + 1, count: 6, color: color(level))
                    }
                    HStack(alignment: .top) {
                        Fact(title: "Feinstaub", value: number(hour.pm25), note: "µg/m³")
                        Fact(title: "Ozon", value: number(hour.ozone), note: "µg/m³")
                        Fact(title: "Stickstoff", value: number(hour.no2), note: "µg/m³")
                    }
                } else {
                    Text("Gerade keine Werte.").font(.subheadline).foregroundStyle(.secondary)
                }
            }
        }
    }

    private func number(_ value: Double?) -> String { value.map { "\(Format.whole($0))" } ?? "offen" }

    private func color(_ level: AirLevel) -> Color {
        switch level {
        case .good, .fair: return Palette.good
        case .moderate: return Palette.fair
        case .poor, .veryPoor: return Palette.bad
        case .extreme: return Palette.worst
        }
    }
}

struct UVCard: View {
    var data: WeatherData
    var now: Date

    var body: some View {
        if let uv = Insights.uvPeak(data, on: now) {
            Card {
                VStack(alignment: .leading, spacing: 8) {
                    Text("UV-Index heute").font(.headline)
                    HStack {
                        Text("\(Format.whole(uv.max))").font(.title2.weight(.semibold)).monospacedDigit()
                        Spacer()
                        LevelDots(level: min(11, max(0, Format.whole(uv.max))), count: 11, color: color(uv.max))
                    }
                    Text(advice(uv)).font(.subheadline)
                }
            }
        }
    }

    private func advice(_ uv: (max: Double, from: Date?, to: Date?)) -> String {
        guard uv.max >= 3, let from = uv.from, let to = uv.to else { return "Heute ist kein Sonnenschutz nötig." }
        return "Sonnenschutz von \(data.clock.hour(from)) bis \(data.clock.spoken(to))."
    }

    private func color(_ value: Double) -> Color {
        switch value {
        case ..<3: return Palette.good
        case ..<6: return Palette.fair
        case ..<8: return Palette.bolt
        case ..<11: return Palette.bad
        default: return Palette.worst
        }
    }
}

struct SunCard: View {
    var data: WeatherData
    var now: Date

    var body: some View {
        let clock = data.clock
        if let sun = Astro.sun(on: now, lat: data.place.lat, lon: data.place.lon, clock: clock) {
            Card {
                VStack(alignment: .leading, spacing: 12) {
                    Text("Sonne").font(.headline)
                    GeometryReader { geo in
                        let share = min(1, max(0, now.timeIntervalSince(sun.rise) / sun.set.timeIntervalSince(sun.rise)))
                        ZStack(alignment: .leading) {
                            Capsule().fill(Palette.track).frame(height: 6)
                            Capsule().fill(Palette.sun).frame(width: geo.size.width * share, height: 6)
                            Circle().fill(Palette.sun).frame(width: 18, height: 18)
                                .offset(x: (geo.size.width - 18) * share)
                        }
                        .frame(maxHeight: .infinity)
                    }
                    .frame(height: 20)
                    .accessibilityHidden(true)
                    HStack(alignment: .top) {
                        Fact(title: "Aufgang", value: clock.time(sun.rise), note: nil)
                        Fact(title: "Untergang", value: clock.time(sun.set), note: nil)
                        Fact(title: "Tageslänge", value: length(sun), note: change(sun))
                    }
                }
            }
        }
    }

    private func length(_ sun: Astro.Sun) -> String {
        let minutes = Int(sun.set.timeIntervalSince(sun.rise) / 60)
        return "\(minutes / 60) h \(minutes % 60) min"
    }

    private func change(_ sun: Astro.Sun) -> String? {
        let clock = data.clock
        guard let before = Astro.sun(on: clock.day(now, plus: -1), lat: data.place.lat, lon: data.place.lon, clock: clock) else { return nil }
        let diff = sun.set.timeIntervalSince(sun.rise) - before.set.timeIntervalSince(before.rise)
        let minutes = Int((abs(diff) / 60).rounded())
        return minutes == 0 ? "wie gestern" : "\(minutes) min \(diff > 0 ? "länger" : "kürzer")"
    }
}

struct MoonCard: View {
    var data: WeatherData
    var now: Date

    var body: some View {
        let clock = data.clock
        let moon = Astro.moon(on: now, lat: data.place.lat, lon: data.place.lon, clock: clock)
        Card {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text("Mond").font(.headline)
                    Spacer()
                    Image(systemName: moon.symbol).font(.title).foregroundStyle(Palette.moon).accessibilityHidden(true)
                }
                Text("\(moon.name), zu \(Format.whole(moon.lit * 100)) % beleuchtet").font(.subheadline)
                HStack(alignment: .top) {
                    Fact(title: "Aufgang", value: moon.rise.map { clock.time($0) } ?? "heute keiner", note: nil)
                    Fact(title: "Untergang", value: moon.set.map { clock.time($0) } ?? "heute keiner", note: nil)
                    Fact(title: "Vollmond", value: clock.shortDate(Astro.nextFullMoon(after: now)), note: nil)
                }
            }
        }
    }
}
