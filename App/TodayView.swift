import SwiftUI

struct TodayView: View {
    @Environment(AppModel.self) private var model
    @State private var openDay: Day?

    var body: some View {
        NavigationStack {
            TimelineView(.everyMinute) { context in
                ScrollView {
                    VStack(spacing: 12) {
                        if let data = model.data {
                            sections(data, now: context.date)
                        } else {
                            EmptyCard().padding(.top, 40)
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.bottom, 28)
                }
                .background(alignment: .top) { background(context.date) }
                .refreshable { await model.refresh() }
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .principal) { PlaceButton() }
            }
            .sheet(item: $openDay) { day in
                if let data = model.data { DayView(data: data, day: day) }
            }
        }
        .task { await model.keepFresh() }
    }

    @ViewBuilder
    private func sections(_ data: WeatherData, now: Date) -> some View {
        if let current = data.now(now) { Hero(data: data, current: current, now: now) }
        StaleNote(data: data, now: now)
        ForEach(data.alerts) { AlertCard(alert: $0, clock: data.clock, now: now) }
        RainCard(data: data, now: now)
        HourStrip(data: data, now: now)
        TipsCard(tips: Insights.all(data, indoor: model.settings.indoor, now: now))
        SectionTitle(text: "10 Tage")
        DaysCard(data: data, now: now) { openDay = $0 }
        if let current = data.now(now) {
            SectionTitle(text: "Jetzt gemessen")
            DetailsCard(current: current)
        }
        Credits()
    }

    private func background(_ now: Date) -> some View {
        let current = model.data?.now(now)
        return ZStack(alignment: .top) {
            Palette.page
            LinearGradient(colors: [Palette.sky(current?.sky ?? .cloudy, day: current?.day ?? true), Palette.page],
                           startPoint: .top, endPoint: .bottom)
                .frame(height: 460)
        }
        .ignoresSafeArea()
    }
}

/// Oben steht der Satz, wegen dem man die App öffnet: Regnet es gleich?
struct Hero: View {
    var data: WeatherData
    var current: Current
    var now: Date

    var body: some View {
        let text = RainOutlook(data: data, now: now).sentence(now: now, clock: data.clock)
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .center) {
                Text(Format.degrees(current.temp))
                    .font(.system(size: 84, weight: .light, design: .rounded))
                    .monospacedDigit()
                    .accessibilityLabel(Text("\(Format.whole(current.temp)) Grad"))
                Spacer()
                WeatherSymbol(sky: current.sky, day: current.day).font(.system(size: 62))
            }
            VStack(alignment: .leading, spacing: 6) {
                Text(text.headline).font(.title.weight(.bold)).fixedSize(horizontal: false, vertical: true)
                Text(text.detail).font(.body)
            }
            .accessibilityElement(children: .combine)
            VStack(alignment: .leading, spacing: 2) {
                Text("\(current.sky.text), gefühlt \(Format.degrees(current.feels))").font(.subheadline.weight(.medium))
                Text(origin).font(.footnote).foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 4)
        .padding(.vertical, 8)
    }

    private var origin: String {
        guard let m = current.measured else { return "Berechnet, gerade keine Messung in der Nähe" }
        let km = max(1, Int((m.distance / 1000).rounded()))
        return "Gemessen um \(data.clock.time(m.time)) in \(m.station), \(km) km entfernt"
    }
}

/// Erscheint nur, wenn die Vorhersage veraltet ist.
struct StaleNote: View {
    var data: WeatherData
    var now: Date

    var body: some View {
        if let time = data.forecastTime, now.timeIntervalSince(time) > 45 * 60 {
            let clock = data.clock
            let day = clock.calendar.isDate(time, inSameDayAs: now) ? "" : "\(clock.shortDate(time)) um "
            Label("Stand: \(day)\(clock.spoken(time)). Gerade kommen keine neuen Daten an.", systemImage: "wifi.slash")
                .font(.footnote)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 4)
        }
    }
}

struct AlertCard: View {
    var alert: WeatherAlert
    var clock: Clock
    var now: Date
    @State private var open = false

    var body: some View {
        Card {
            DisclosureGroup(isExpanded: $open) {
                VStack(alignment: .leading, spacing: 8) {
                    Text(alert.text)
                    if let advice = alert.advice { Text(advice) }
                    Text("Quelle: Deutscher Wetterdienst").font(.footnote).foregroundStyle(.secondary)
                }
                .font(.subheadline)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.top, 8)
            } label: {
                HStack(alignment: .top, spacing: 12) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.title3)
                        .foregroundStyle(Palette.alert(alert.level))
                    VStack(alignment: .leading, spacing: 2) {
                        Text(alert.headline).font(.subheadline.weight(.semibold)).multilineTextAlignment(.leading)
                        Text(period).font(.footnote).foregroundStyle(.secondary)
                    }
                }
                .foregroundStyle(Color.primary)
            }
        }
    }

    private var period: String {
        func text(_ date: Date) -> String { "\(clock.dayName(date, now: now)) \(clock.time(date))" }
        let end = alert.expires.map { " bis \(text($0))" } ?? ""
        return alert.onset <= now ? "Gilt jetzt\(end)" : "\(text(alert.onset))\(end)"
    }
}

struct RainCard: View {
    @Environment(AppModel.self) private var model
    var data: WeatherData
    var now: Date

    var body: some View {
        let outlook = RainOutlook(data: data, now: now)
        let rates = data.rainRates(now)
        let wet = rates.contains { $0 >= RainOutlook.radarWet }
        if wet {
            Card {
                VStack(alignment: .leading, spacing: 10) {
                    Text("Regenradar für deinen Ort").font(.subheadline.weight(.semibold))
                    RainBars(rates: rates)
                        .frame(height: 64)
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel(Text(outlook.sentence(now: now, clock: data.clock).headline))
                    HStack {
                        Text("Jetzt")
                        Spacer()
                        Text(label(rates.count, 0.5))
                        Spacer()
                        Text(label(rates.count, 1))
                    }
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                    HStack {
                        Button(model.liveRunning ? "Countdown beenden" : "Countdown starten",
                               systemImage: model.liveRunning ? "stop.fill" : "timer") {
                            model.liveRunning ? model.stopLive() : model.startLive()
                        }
                        Spacer()
                        Button("Zur Karte", systemImage: "map") { model.tab = .radar }
                    }
                    .buttonStyle(.bordered)
                    .font(.subheadline)
                    if let problem = model.problem {
                        Text(problem).font(.footnote).foregroundStyle(Palette.bad)
                    }
                }
            }
        }
    }

    private func label(_ count: Int, _ share: Double) -> String {
        data.clock.time(now.addingTimeInterval(Double(count) * 300 * share))
    }
}

struct HourStrip: View {
    var data: WeatherData
    var now: Date

    var body: some View {
        let hours = data.upcoming(now, count: 30)
        Card {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(alignment: .top, spacing: 20) {
                    ForEach(Array(hours.enumerated()), id: \.element.id) { index, hour in
                        cell(hour, first: index == 0)
                    }
                }
            }
        }
    }

    private func cell(_ hour: Hour, first: Bool) -> some View {
        VStack(spacing: 8) {
            Text(first ? "Jetzt" : "\(data.clock.hour(hour.time))")
                .font(.caption.weight(first ? .semibold : .regular))
                .foregroundStyle(first ? .primary : .secondary)
            WeatherSymbol(sky: hour.sky, day: data.isDay(hour.time.addingTimeInterval(1800)))
                .font(.title3)
                .frame(height: 26)
            Text(Format.degrees(hour.temp)).font(.headline)
            Text(chance(hour)).font(.caption.weight(.medium)).foregroundStyle(Palette.rain)
        }
        .monospacedDigit()
        .accessibilityElement(children: .combine)
    }

    private func chance(_ hour: Hour) -> String {
        if let prob = hour.prob, prob >= 15 { return "\(prob) %" }
        return hour.isWet ? Format.rain(hour.rain) : " "
    }
}

struct TipsCard: View {
    var tips: [Insight]

    var body: some View {
        if !tips.isEmpty {
            Card {
                VStack(alignment: .leading, spacing: 14) {
                    ForEach(tips) { tip in
                        HStack(alignment: .top, spacing: 14) {
                            Image(systemName: tip.symbol)
                                .font(.title3)
                                .foregroundStyle(Palette.green)
                                .frame(width: 30)
                                .accessibilityHidden(true)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(tip.title).font(.subheadline.weight(.semibold))
                                Text(tip.text).font(.subheadline)
                            }
                        }
                        .accessibilityElement(children: .combine)
                    }
                }
            }
        }
    }
}

struct DaysCard: View {
    var data: WeatherData
    var now: Date
    var open: (Day) -> Void

    var body: some View {
        let days = data.upcomingDays(now)
        let low = days.map(\.low).min() ?? 0, high = days.map(\.high).max() ?? 1
        Card {
            VStack(spacing: 0) {
                ForEach(days) { day in
                    Button { open(day) } label: { row(day, low: low, high: high) }
                        .buttonStyle(.plain)
                    if day.id != days.last?.id { Divider() }
                }
                Text("Der Punkt zeigt, wie einig sich die Wettermodelle sind: grün sicher, gelb recht sicher, rot unsicher.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.top, 10)
            }
        }
    }

    private func row(_ day: Day, low: Double, high: Double) -> some View {
        let name = data.clock.dayName(day.date, now: now)
        return HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 1) {
                Text(name == "Heute" || name == "Morgen" ? name : String(name.prefix(2)))
                    .font(.subheadline.weight(.semibold))
                Text(data.clock.shortDate(day.date)).font(.caption).foregroundStyle(.secondary)
            }
            .frame(width: 58, alignment: .leading)
            VStack(spacing: 1) {
                WeatherSymbol(sky: day.sky, day: true).font(.title3).frame(height: 24)
                if let prob = day.prob, prob >= 15 {
                    Text("\(prob) %").font(.caption2.weight(.medium)).foregroundStyle(Palette.rain)
                }
            }
            .frame(width: 42)
            Text(Format.degrees(day.low)).foregroundStyle(.secondary).frame(width: 36, alignment: .trailing)
            RangeBar(low: day.low, high: day.high, minimum: low, maximum: high)
            Text(Format.degrees(day.high)).fontWeight(.semibold).frame(width: 36, alignment: .leading)
            Circle()
                .fill(day.confidence.map { Palette.confidence($0) } ?? Palette.track)
                .frame(width: 9, height: 9)
        }
        .monospacedDigit()
        .padding(.vertical, 9)
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(spoken(day, name)))
    }

    private func spoken(_ day: Day, _ name: String) -> String {
        var text = "\(name), \(day.sky.text), \(Format.whole(day.low)) bis \(Format.whole(day.high)) Grad"
        if let prob = day.prob { text += ", Regenwahrscheinlichkeit \(prob) Prozent" }
        if let confidence = day.confidence { text += ", Vorhersage \(confidence.text)" }
        return text
    }
}

struct RangeBar: View {
    var low: Double, high: Double, minimum: Double, maximum: Double

    var body: some View {
        GeometryReader { geo in
            let span = max(1, maximum - minimum)
            let start = geo.size.width * (low - minimum) / span
            let width = max(8, geo.size.width * (high - low) / span)
            ZStack(alignment: .leading) {
                Capsule().fill(Palette.track)
                Capsule()
                    .fill(LinearGradient(colors: [Palette.temperature(low), Palette.temperature(high)],
                                         startPoint: .leading, endPoint: .trailing))
                    .frame(width: width)
                    .offset(x: min(start, geo.size.width - width))
            }
        }
        .frame(height: 6)
    }
}

struct DetailsCard: View {
    var current: Current

    var body: some View {
        Card {
            LazyVGrid(columns: [GridItem(.flexible(), alignment: .top), GridItem(.flexible(), alignment: .top)], spacing: 16) {
                Fact(title: "Wind", value: "\(Format.whole(current.wind)) km/h",
                     note: current.windDir.map { "aus \(Format.direction($0))" })
                Fact(title: "Böen", value: current.gust.map { "\(Format.whole($0)) km/h" } ?? "keine Angabe", note: nil)
                Fact(title: "Luftfeuchte", value: "\(Format.whole(current.humidity)) %",
                     note: current.dew.map { "Taupunkt \(Format.degrees($0))" })
                Fact(title: "Luftdruck", value: current.pressure.map { "\(Format.whole($0)) hPa" } ?? "keine Angabe", note: nil)
                if let visibility = current.visibility {
                    Fact(title: "Sicht", value: visibility >= 1000 ? "\(Format.whole(visibility / 1000)) km" : "\(Format.whole(visibility)) m", note: nil)
                }
            }
        }
    }
}

struct Credits: View {
    var body: some View {
        VStack(spacing: 4) {
            Link("Quelle: Deutscher Wetterdienst, über Bright Sky", destination: URL(string: "https://brightsky.dev")!)
            Link("Modelle: Open-Meteo.com (CC BY 4.0)", destination: URL(string: "https://open-meteo.com")!)
        }
        .font(.caption)
        .foregroundStyle(.secondary)
        .frame(maxWidth: .infinity)
        .padding(.top, 12)
    }
}

struct DayView: View {
    var data: WeatherData
    var day: Day
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let clock = data.clock
        let hours = data.hours.filter { clock.calendar.isDate($0.time, inSameDayAs: day.date) }
        NavigationStack {
            List {
                Section {
                    HStack {
                        WeatherSymbol(sky: day.sky, day: true).font(.largeTitle)
                        VStack(alignment: .leading) {
                            Text("\(Format.degrees(day.low)) bis \(Format.degrees(day.high))").font(.title2.weight(.semibold))
                            Text(day.sky.text).foregroundStyle(.secondary)
                        }
                    }
                    LabeledContent("Niederschlag", value: Format.rain(day.rain))
                    LabeledContent("Stärkste Böe", value: "\(Format.whole(day.gust)) km/h")
                    if let sun = Astro.sun(on: day.date, lat: data.place.lat, lon: data.place.lon, clock: clock) {
                        LabeledContent("Sonne", value: "\(clock.time(sun.rise)) bis \(clock.time(sun.set))")
                    }
                }
                if let confidence = day.confidence {
                    Section("Wie sicher ist das?") {
                        LabeledContent("Einschätzung") {
                            HStack(spacing: 6) {
                                Circle().fill(Palette.confidence(confidence)).frame(width: 9, height: 9)
                                Text(confidence.text)
                            }
                        }
                        if day.highSpread.count == 2 {
                            LabeledContent("Höchstwert je nach Modell",
                                           value: "\(Format.degrees(day.highSpread[0])) bis \(Format.degrees(day.highSpread[1]))")
                        }
                        LabeledContent("Modelle mit Regen", value: "\(day.modelsWithRain) von \(day.modelCount)")
                    }
                }
                Section("Stunde für Stunde") {
                    ForEach(hours) { hour in
                        HStack(spacing: 12) {
                            Text("\(clock.hour(hour.time)) Uhr").frame(width: 58, alignment: .leading)
                            WeatherSymbol(sky: hour.sky, day: data.isDay(hour.time.addingTimeInterval(1800))).frame(width: 30)
                            Text(Format.degrees(hour.temp)).fontWeight(.semibold).frame(width: 40, alignment: .leading)
                            Text(hour.isWet ? Format.rain(hour.rain) : "").foregroundStyle(Palette.rain)
                            Spacer()
                            Text("\(Format.whole(hour.wind)) km/h").foregroundStyle(.secondary)
                        }
                        .font(.subheadline)
                        .monospacedDigit()
                        .accessibilityElement(children: .combine)
                    }
                }
            }
            .navigationTitle("\(clock.weekday(day.date)), \(clock.shortDate(day.date))")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Fertig") { dismiss() } }
            }
        }
    }
}
