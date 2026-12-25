import Foundation

/// Daten des Deutschen Wetterdienstes über brightsky.dev
enum BrightSky {
    private static let base = "https://api.brightsky.dev"

    private static func iso(_ date: Date) -> String {
        ISO8601DateFormatter().string(from: date)
    }

    private static func position(_ place: Place) -> [(String, String)] {
        [("lat", place.latText), ("lon", place.lonText)]
    }

    // MARK: Messwerte

    static func current(place: Place) async throws -> Measured {
        try parseCurrent(await HTTP.get(HTTP.url(base + "/current_weather", position(place))))
    }

    static func parseCurrent(_ data: Data) throws -> Measured {
        let json = try JSON(data: data)
        let w = json["weather"]
        guard let time = w["timestamp"].date, let temp = w["temperature"].double else { throw DataError.empty }
        let sources = json["sources"].array
        // Kommt die Temperatur von einer Ausweichstation, nennen wir diese.
        let id = w["fallback_source_ids"]["temperature"].int ?? w["source_id"].int
        let source = sources.first { $0["id"].int == id } ?? sources.first ?? JSON(nil)
        return Measured(
            time: time, temp: temp, humidity: w["relative_humidity"].double, dew: w["dew_point"].double,
            wind: w["wind_speed_10"].double ?? w["wind_speed_30"].double,
            gust: w["wind_gust_speed_10"].double ?? w["wind_gust_speed_30"].double,
            windDir: w["wind_direction_10"].double ?? w["wind_direction_30"].double,
            pressure: w["pressure_msl"].double, visibility: w["visibility"].double, cloud: w["cloud_cover"].double,
            rain10: w["precipitation_10"].double, condition: w["condition"].string,
            station: source["station_name"].string ?? "DWD-Station", distance: source["distance"].double ?? 0)
    }

    // MARK: Ortsprognose (MOSMIX)

    static func mosmix(place: Place, now: Date) async throws -> [Hour] {
        let start = Date(timeIntervalSince1970: (now.timeIntervalSince1970 / 3600).rounded(.down) * 3600)
        let query = position(place) + [("date", iso(start)), ("last_date", iso(start.addingTimeInterval(10 * 86400))),
                                       ("max_dist", "20000")]
        return try parseMosmix(await HTTP.get(HTTP.url(base + "/weather", query)))
    }

    static func parseMosmix(_ data: Data) throws -> [Hour] {
        let rows = try JSON(data: data)["weather"].array
        var hours: [Hour] = []
        for (i, row) in rows.enumerated() {
            guard let time = row["timestamp"].date, let temp = row["temperature"].double else { continue }
            // Auch hier gilt der Regen für die Stunde davor.
            let next = i + 1 < rows.count ? rows[i + 1] : JSON(nil)
            let rain = next["precipitation"].double ?? 0
            let cloud = row["cloud_cover"].double ?? 60
            let dew = row["dew_point"].double
            let humidity = row["relative_humidity"].double ?? dew.map { Physics.humidity(temp: temp, dew: $0) } ?? 75
            let wind = row["wind_speed"].double ?? 0
            hours.append(Hour(
                time: time, temp: temp, rain: rain, prob: next["precipitation_probability"].int,
                sky: Sky(condition: row["condition"].string, cloud: cloud, rain: rain), cloud: cloud, wind: wind,
                gust: row["wind_gust_speed"].double ?? wind, windDir: row["wind_direction"].double ?? 0,
                humidity: humidity, dew: dew ?? Physics.dewPoint(temp: temp, humidity: humidity)))
        }
        guard !hours.isEmpty else { throw DataError.empty }
        return hours
    }

    // MARK: Gemessene Vergangenheit

    static func observed(place: Place, from: Date, to: Date) async throws -> [PastHour] {
        let query = position(place) + [("date", iso(from)), ("last_date", iso(to))]
        let rows = try JSON(data: await HTTP.get(HTTP.url(base + "/weather", query)))["weather"].array
        return rows.compactMap { row in
            guard let time = row["timestamp"].date, let temp = row["temperature"].double else { return nil }
            return PastHour(time: time, temp: temp, rain: row["precipitation"].double)
        }
    }

    // MARK: Warnungen

    static func alerts(place: Place) async throws -> (alerts: [WeatherAlert], town: String?) {
        try parseAlerts(await HTTP.get(HTTP.url(base + "/alerts", position(place))))
    }

    static func parseAlerts(_ data: Data) throws -> (alerts: [WeatherAlert], town: String?) {
        let json = try JSON(data: data)
        guard json["alerts"].exists else { throw DataError.format }
        let alerts: [WeatherAlert] = json["alerts"].array.compactMap { item in
            guard item["status"].string != "test", item["response_type"].string != "allclear",
                  let headline = item["headline_de"].string,
                  let onset = item["onset"].date ?? item["effective"].date else { return nil }
            let level: WeatherAlert.Level
            switch item["severity"].string {
            case "extreme": level = .extreme
            case "severe": level = .severe
            case "moderate": level = .moderate
            default: level = .minor
            }
            let id = item["alert_id"].string ?? item["id"].int.map(String.init) ?? headline
            return WeatherAlert(id: id, level: level, event: item["event_de"].string ?? "Warnung",
                                headline: headline, text: item["description_de"].string ?? "",
                                advice: item["instruction_de"].string, onset: onset, expires: item["expires"].date)
        }
        let town = json["location"]["name_short"].string ?? json["location"]["name"].string
        return (alerts.sorted { ($0.level.rawValue, $1.onset) > ($1.level.rawValue, $0.onset) }, town)
    }

    // MARK: Radar

    /// Regen genau am Ort: ein kleiner Ausschnitt um den Punkt, eine Stunde zurück und zwei voraus
    static func radarAtPlace(_ place: Place) async throws -> (points: [RadarPoint], issued: Date) {
        let query = position(place) + [("distance", "3000"), ("format", "plain")]
        return try parseRadarPoint(await HTTP.get(HTTP.url(base + "/radar", query)))
    }

    static func parseRadarPoint(_ data: Data) throws -> (points: [RadarPoint], issued: Date) {
        let json = try JSON(data: data)
        guard let x = json["latlon_position"]["x"].double, let y = json["latlon_position"]["y"].double,
              x >= 0, y >= 0 else { throw DataError.empty }
        let column = Int(x.rounded()), line = Int(y.rounded())
        var points: [RadarPoint] = []
        var issued = Date.distantPast
        for frame in json["radar"].array {
            guard let time = frame["timestamp"].date else { continue }
            let grid = frame["precipitation_5"].array.map { $0.array.map { $0.double ?? 0 } }
            // Mittel aus 3 mal 3 km, weil Schauer selten genau auf einem Pixel entlangziehen.
            var sum = 0.0, count = 0.0
            for r in (line - 1)...(line + 1) where grid.indices.contains(r) {
                for c in (column - 1)...(column + 1) where grid[r].indices.contains(c) {
                    sum += grid[r][c]
                    count += 1
                }
            }
            guard count > 0 else { continue }
            points.append(RadarPoint(time: time, rate: sum / count * 0.12)) // 0,01 mm je 5 min → mm/h
            if let stamp = issueTime(frame["source"].string) { issued = max(issued, stamp) }
        }
        guard !points.isEmpty else { throw DataError.empty }
        if issued == .distantPast { issued = points[points.count / 3].time }
        return (points, issued)
    }

    /// „RADARCOMP::RV::2026-12-25T13:30:00+00:00“ nennt den Zeitpunkt der Messung.
    static func issueTime(_ source: String?) -> Date? {
        guard let text = source?.components(separatedBy: "::").last else { return nil }
        return ISO8601DateFormatter().date(from: text)
    }

    static func radarMap(around place: Place, distance: Int = 250_000) async throws -> RadarMovie {
        let query = position(place) + [("distance", String(distance)), ("format", "compressed")]
        return try parseRadarMap(await HTTP.get(HTTP.url(base + "/radar", query)))
    }

    static func parseRadarMap(_ data: Data) throws -> RadarMovie {
        let json = try JSON(data: data)
        let box = json["bbox"].array.compactMap(\.int)
        guard box.count == 4 else { throw DataError.empty }
        let height = box[2] - box[0] + 1, width = box[3] - box[1] + 1
        guard height > 1, width > 1 else { throw DataError.empty }
        var issued = Date.distantPast
        var frames: [RadarMovie.Frame] = []
        for item in json["radar"].array {
            guard let time = item["timestamp"].date, let text = item["precipitation_5"].string,
                  let packed = Data(base64Encoded: text), let bytes = Zlib.inflate(packed),
                  bytes.count >= width * height * 2 else { continue }
            frames.append(RadarMovie.Frame(time: time, values: bytes))
            if let stamp = issueTime(item["source"].string) { issued = max(issued, stamp) }
        }
        guard !frames.isEmpty else { throw DataError.empty }
        return RadarMovie(top: box[0], left: box[1], width: width, height: height, frames: frames, issued: issued)
    }
}

enum Zlib {
    /// Bright Sky liefert zlib mit Kopf und Prüfsumme, Apple erwartet den reinen Deflate-Teil.
    static func inflate(_ data: Data) -> Data? {
        #if canImport(Darwin)
        guard data.count > 6 else { return nil }
        let body = data.dropFirst(2).dropLast(4)
        return try? (Data(body) as NSData).decompressed(using: .zlib) as Data
        #else
        return data
        #endif
    }
}
