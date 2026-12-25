import Foundation

/// Holt alle Quellen gleichzeitig. Fällt eine aus, bleiben deren letzte Werte stehen, solange sie noch brauchbar sind.
enum WeatherService {
    enum Scope: Sendable { case full, widget }

    private enum Part: Sendable {
        case model(Source, OpenMeteo.Model)
        case mosmix([Hour])
        case measured(Measured)
        case radar([RadarPoint], Date)
        case alerts([WeatherAlert], String?)
        case air([AirHour])
        case failed(Source, String)
    }

    static func load(_ place: Place, previous: WeatherData?, scope: Scope = .full, now: Date = Date()) async -> WeatherData {
        let old = previous.flatMap { near($0.place, place) ? $0 : nil }
        let models: [Source] = scope == .full ? [.icon, .ecmwf, .gfs, .arpege] : [.icon]
        var parts: [Part] = []
        await withTaskGroup(of: Part.self) { group in
            for source in models {
                group.addTask { await attempt(source) { .model(source, try await OpenMeteo.forecast(source, place: place)) } }
            }
            group.addTask { await attempt(.mosmix) { .mosmix(try await BrightSky.mosmix(place: place, now: now)) } }
            group.addTask { await attempt(.station) { .measured(try await BrightSky.current(place: place)) } }
            group.addTask {
                await attempt(.radar) {
                    let radar = try await BrightSky.radarAtPlace(place)
                    return .radar(radar.points, radar.issued)
                }
            }
            // Die Warnungen nennen auch den Ortsnamen, den das Widget am Standort braucht.
            if scope == .full || place.isCurrent {
                group.addTask {
                    await attempt(.alerts) {
                        let result = try await BrightSky.alerts(place: place)
                        return .alerts(result.alerts, result.town)
                    }
                }
            }
            if scope == .full {
                group.addTask { await attempt(.air) { .air(try await OpenMeteo.air(place: place)) } }
            }
            for await part in group { parts.append(part) }
        }
        return merge(parts, place: place, old: old, now: now)
    }

    private static func attempt(_ source: Source, _ work: @Sendable () async throws -> Part) async -> Part {
        do { return try await work() } catch {
            let text = (error as? DataError)?.errorDescription ?? "Nicht erreichbar"
            return .failed(source, text)
        }
    }

    static func near(_ a: Place, _ b: Place) -> Bool { abs(a.lat - b.lat) < 0.03 && abs(a.lon - b.lon) < 0.05 }

    private static func merge(_ parts: [Part], place: Place, old: WeatherData?, now: Date) -> WeatherData {
        var data = old ?? WeatherData(place: place, timeZone: "Europe/Berlin")
        data.place = place
        if place.isCurrent, let known = old?.place.name { data.place.name = known }
        var models: [Source: [Hour]] = [:]

        func good(_ source: Source) { data.status[source.rawValue] = SourceStatus(ok: true, time: now, message: nil) }

        for part in parts {
            switch part {
            case .model(let source, let model):
                models[source] = model.hours
                if source == .icon {
                    data.quarters = model.quarters
                    data.timeZone = model.timeZone
                }
                good(source)
            case .mosmix(let hours):
                models[.mosmix] = hours
                good(.mosmix)
            case .measured(let measured):
                data.measured = measured
                good(.station)
            case .radar(let points, let issued):
                data.radar = points
                data.radarTime = issued
                good(.radar)
            case .alerts(let alerts, let town):
                data.alerts = alerts
                data.alertsTime = now
                if place.isCurrent, let town { data.place.name = town }
                good(.alerts)
            case .air(let air):
                data.air = air
                data.airTime = now
                good(.air)
            case .failed(let source, let message):
                let since = data.status[source.rawValue].flatMap { $0.ok ? $0.time : nil }
                data.status[source.rawValue] = SourceStatus(ok: false, time: since ?? now, message: message)
            }
        }

        // Zu alte Werte lieber weglassen als falsch anzeigen.
        if let m = data.measured, now.timeIntervalSince(m.time) > 2 * 3600 { data.measured = nil }
        if let t = data.radarTime, now.timeIntervalSince(t) > 30 * 60 { data.radar = [] }
        data.alerts.removeAll { $0.isOver(now) }

        // Fehlt gerade jede DWD-Prognose, ist die gespeicherte Mischung für einige Stunden besser als ein Notbehelf.
        let hasGerman = models[.icon] != nil || models[.mosmix] != nil
        let oldFresh = data.forecastTime.map { now.timeIntervalSince($0) < 3 * 3600 } ?? false
        if !models.isEmpty, hasGerman || !oldFresh || data.hours.isEmpty {
            let past = models[.icon] == nil ? data.hours.filter { $0.time < now.addingTimeInterval(-3600) } : []
            var hours = Blend.hours(models, measured: data.measured, now: now)
            if let first = hours.first?.time { hours = past.filter { $0.time < first } + hours }
            data.hours = hours
            data.days = Blend.days(hours, models: models, clock: data.clock, now: now)
            data.forecastTime = now
        }
        return data
    }
}

extension WeatherData {
    func hour(at now: Date) -> Hour? { hours.last { $0.time <= now } ?? hours.first }

    func upcoming(_ now: Date, count: Int) -> [Hour] {
        Array(hours.filter { $0.time > now.addingTimeInterval(-3600) }.prefix(count))
    }

    func upcomingDays(_ now: Date) -> [Day] {
        let today = clock.startOfDay(now)
        return Array(days.filter { $0.date >= today }.prefix(10))
    }

    func isDay(_ date: Date) -> Bool { Astro.isDay(date, lat: place.lat, lon: place.lon, clock: clock) }

    /// Wetter jetzt: Messung und Radar vor Modell
    func now(_ now: Date) -> Current? {
        let hour = hour(at: now)
        let fresh = measured.flatMap { now.timeIntervalSince($0.time) < 90 * 60 ? $0 : nil }
        guard hour != nil || fresh != nil else { return nil }
        let temp = fresh?.temp ?? Blend.temperature(hours, at: now) ?? hour?.temp ?? 0
        let wind = fresh?.wind ?? hour?.wind ?? 0
        let humidity = fresh?.humidity ?? hour?.humidity ?? 70
        let cloud = fresh?.cloud ?? hour?.cloud ?? 60
        let outlook = RainOutlook(data: self, now: now)

        var sky = fresh == nil ? hour?.sky ?? Sky(cloud: cloud) : Sky(cloud: cloud)
        switch fresh?.condition {
        case "fog", "snow", "sleet", "thunderstorm", "hail":
            sky = Sky(condition: fresh?.condition, cloud: cloud, rain: nil)
        case "rain" where !outlook.hasRadar:
            sky = .rain
        default: break
        }
        if outlook.hasRadar {
            if let phase = outlook.current(now), !sky.isWet {
                if outlook.frozen { sky = .snow } else {
                    sky = phase.peak >= 8 ? .heavyRain : phase.peak < 0.5 ? .drizzle : .rain
                }
            } else if outlook.current(now) == nil, [.rain, .drizzle, .heavyRain, .showers].contains(sky) {
                sky = Sky(cloud: cloud)
            }
        }
        return Current(temp: temp, feels: Physics.feelsLike(temp: temp, wind: wind, humidity: humidity), sky: sky,
                       day: isDay(now), wind: wind, gust: fresh?.gust ?? hour?.gust, windDir: fresh?.windDir ?? hour?.windDir,
                       humidity: humidity, dew: fresh?.dew ?? hour?.dew, pressure: fresh?.pressure,
                       visibility: fresh?.visibility, measured: fresh)
    }
}

struct Current: Sendable {
    var temp: Double
    var feels: Double
    var sky: Sky
    var day: Bool
    var wind: Double
    var gust: Double?
    var windDir: Double?
    var humidity: Double
    var dew: Double?
    var pressure: Double?
    var visibility: Double?
    var measured: Measured?
}
