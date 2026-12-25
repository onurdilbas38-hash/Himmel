import AppIntents
import SwiftUI
import WidgetKit

/// Ort in den Widget-Einstellungen. Die Kennung enthält alle Daten, damit kein Nachschlagen nötig ist.
struct PlaceEntity: AppEntity {
    static var typeDisplayRepresentation: TypeDisplayRepresentation { "Ort" }
    static var defaultQuery = PlaceEntityQuery()

    var id: String
    var place: Place

    init(_ place: Place) {
        self.place = place
        id = (try? JSONEncoder().encode(place))?.base64EncodedString() ?? place.id
    }

    init?(id: String) {
        guard let data = Data(base64Encoded: id), let place = try? JSONDecoder().decode(Place.self, from: data) else { return nil }
        self.id = id
        self.place = place
    }

    var displayRepresentation: DisplayRepresentation {
        place.isCurrent
            ? DisplayRepresentation(title: "Aktueller Standort", subtitle: "Folgt deinem iPhone")
            : DisplayRepresentation(title: "\(place.name)", subtitle: "\(place.detail)")
    }
}

struct PlaceEntityQuery: EntityStringQuery {
    func entities(for identifiers: [String]) async throws -> [PlaceEntity] {
        identifiers.compactMap { PlaceEntity(id: $0) }
    }

    func entities(matching string: String) async throws -> [PlaceEntity] {
        guard string.count >= 2 else { return [] }
        let own = ["aktueller standort", "mein standort"].contains { $0.contains(string.lowercased()) }
        let found = ((try? await OpenMeteo.search(string)) ?? []).map { PlaceEntity($0) }
        return (own ? [PlaceEntity(.current)] : []) + found
    }

    func suggestedEntities() async throws -> [PlaceEntity] { [PlaceEntity(.current), PlaceEntity(.solingen)] }
}

struct WeatherIntent: WidgetConfigurationIntent {
    static var title: LocalizedStringResource { "Wetter" }
    static var description: IntentDescription { "Wetter und Regen für einen Ort." }

    @Parameter(title: "Ort")
    var place: PlaceEntity?
}

struct WeatherEntry: TimelineEntry {
    var date: Date
    var place: String
    var data: WeatherData?
    var note = "Gerade keine Daten"
}

/// Eine Instanz für alle Widgets, damit sich Abfragen nicht überholen.
@MainActor
enum WidgetLocation {
    private static let service = LocationService()
    static func current() async throws -> LocationService.Fix { try await service.forWidget() }
}

struct WeatherProvider: AppIntentTimelineProvider {
    func placeholder(in context: Context) -> WeatherEntry {
        WeatherEntry(date: Date(), place: "Solingen", data: nil)
    }

    func snapshot(for configuration: WeatherIntent, in context: Context) async -> WeatherEntry {
        await load(configuration)
    }

    func timeline(for configuration: WeatherIntent, in context: Context) async -> Timeline<WeatherEntry> {
        let first = await load(configuration)
        // Alle 5 Minuten ein Eintrag, damit „In 20 Minuten Regen“ mitzählt.
        let entries = (0..<18).map { WeatherEntry(date: first.date.addingTimeInterval(Double($0) * 300), place: first.place, data: first.data, note: first.note) }
        return Timeline(entries: entries, policy: .after(first.date.addingTimeInterval(first.data == nil ? 600 : 1500)))
    }

    private func load(_ configuration: WeatherIntent) async -> WeatherEntry {
        var place = configuration.place?.place ?? .solingen
        let key = "widget-\(place.id)"
        let previous = Store.load(WeatherData.self, key)
        if place.isCurrent {
            do {
                let fix = try await WidgetLocation.current()
                place.lat = fix.lat
                place.lon = fix.lon
            } catch LocationError.denied {
                // Ohne Erlaubnis keinen alten Ort zeigen, der als aktueller gelesen wird.
                return WeatherEntry(date: Date(), place: place.name, data: nil, note: "Erlaube den Standort in den iPhone-Einstellungen unter Himmel.")
            } catch {
                guard let known = previous?.place else {
                    return WeatherEntry(date: Date(), place: place.name, data: nil, note: "Standort gerade nicht verfügbar")
                }
                place = known
            }
        }
        let data = await WeatherService.load(place, previous: previous, scope: .widget)
        if !data.hours.isEmpty { Store.save(data, key) }
        return WeatherEntry(date: Date(), place: data.place.name, data: data.hours.isEmpty ? nil : data)
    }
}

struct WeatherWidget: Widget {
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: "Weather", intent: WeatherIntent.self, provider: WeatherProvider()) { entry in
            WeatherWidgetView(entry: entry)
                .containerBackground(Palette.card, for: .widget)
                .widgetURL(URL(string: "himmel://today"))
        }
        .configurationDisplayName("Wetter")
        .description("Temperatur, Regen und die nächsten Stunden.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge, .accessoryRectangular, .accessoryCircular, .accessoryInline])
    }
}

struct WeatherWidgetView: View {
    var entry: WeatherEntry
    @Environment(\.widgetFamily) private var family

    var body: some View {
        if let data = entry.data, let current = data.now(entry.date) {
            let text = RainOutlook(data: data, now: entry.date).sentence(now: entry.date, clock: data.clock)
            switch family {
            case .accessoryInline:
                Text("\(Format.degrees(current.temp)) \(text.headline)")
            case .accessoryCircular:
                ZStack {
                    AccessoryWidgetBackground()
                    VStack(spacing: 0) {
                        Image(systemName: current.sky.symbol(day: current.day)).font(.caption)
                        Text(Format.degrees(current.temp)).font(.title3.weight(.semibold))
                    }
                }
            case .accessoryRectangular:
                VStack(alignment: .leading, spacing: 1) {
                    Label("\(Format.degrees(current.temp)) \(current.sky.text)", systemImage: current.sky.symbol(day: current.day))
                        .font(.headline)
                        .lineLimit(1)
                    Text(text.headline).font(.caption).lineLimit(2)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            case .systemSmall:
                VStack(alignment: .leading, spacing: 4) {
                    head(current, size: 38)
                    Spacer(minLength: 0)
                    Text(text.headline).font(.footnote.weight(.semibold)).lineLimit(3).minimumScaleFactor(0.85)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            default:
                VStack(alignment: .leading, spacing: 8) {
                    HStack(alignment: .top, spacing: 12) {
                        head(current, size: 38).fixedSize()
                        VStack(alignment: .leading, spacing: 2) {
                            Text(text.headline).font(.subheadline.weight(.semibold)).lineLimit(2)
                            Text(text.detail).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    Spacer(minLength: 0)
                    hours(data)
                    if family == .systemLarge {
                        Divider()
                        days(data)
                    }
                }
            }
        } else {
            VStack(alignment: .leading, spacing: 4) {
                Text(entry.place).font(.headline)
                Text(entry.note).font(.caption)
            }
        }
    }

    private func head(_ current: Current, size: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 3) {
                if entry.data?.place.isCurrent == true { Image(systemName: "location.fill").font(.system(size: 9)) }
                Text(entry.place).font(.caption.weight(.medium)).lineLimit(1)
            }
            .foregroundStyle(.secondary)
            HStack(spacing: 8) {
                Text(Format.degrees(current.temp)).font(.system(size: size, weight: .light, design: .rounded))
                WeatherSymbol(sky: current.sky, day: current.day).font(.title2)
            }
        }
    }

    private func hours(_ data: WeatherData) -> some View {
        HStack {
            ForEach(data.upcoming(entry.date, count: 7).dropFirst()) { hour in
                VStack(spacing: 3) {
                    Text("\(data.clock.hour(hour.time))").font(.caption2).foregroundStyle(.secondary)
                    WeatherSymbol(sky: hour.sky, day: data.isDay(hour.time.addingTimeInterval(1800))).font(.footnote).frame(height: 18)
                    Text(Format.degrees(hour.temp)).font(.caption.weight(.semibold))
                }
                .frame(maxWidth: .infinity)
            }
        }
        .monospacedDigit()
    }

    private func days(_ data: WeatherData) -> some View {
        VStack(spacing: 7) {
            ForEach(data.upcomingDays(entry.date).prefix(5)) { day in
                HStack {
                    Text(data.clock.dayName(day.date, now: entry.date)).frame(width: 90, alignment: .leading)
                    WeatherSymbol(sky: day.sky, day: true).frame(width: 28)
                    Text(day.prob.map { $0 >= 15 ? "\($0) %" : "" } ?? "").foregroundStyle(Palette.rain).frame(width: 44)
                    Spacer()
                    Text(Format.degrees(day.low)).foregroundStyle(.secondary)
                    Text(Format.degrees(day.high)).fontWeight(.semibold).frame(width: 34, alignment: .trailing)
                }
                .font(.caption)
            }
        }
        .monospacedDigit()
    }
}
