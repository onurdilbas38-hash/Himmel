import Foundation

/// Modellvorhersagen, Luftwerte und Ortssuche von open-meteo.com
enum OpenMeteo {
    /// Open-Meteo benennt Modelle gelegentlich um. Die Namen werden der Reihe nach probiert.
    static func modelNames(_ source: Source) -> [String] {
        switch source {
        case .icon: return ["dwd_icon_seamless", "icon_seamless"]
        case .ecmwf: return ["ecmwf_ifs", "ecmwf_ifs025"]
        case .gfs: return ["ncep_gfs_seamless", "gfs_seamless"]
        case .arpege: return ["meteofrance_seamless"]
        default: return []
        }
    }

    struct Model: Sendable {
        var timeZone: String
        var hours: [Hour]
        var quarters: [Quarter]
    }

    private static let hourly = ["temperature_2m", "relative_humidity_2m", "dew_point_2m", "precipitation",
                                 "precipitation_probability", "weather_code", "cloud_cover", "wind_speed_10m",
                                 "wind_gusts_10m", "wind_direction_10m"]

    static func forecast(_ source: Source, place: Place) async throws -> Model {
        var last: Error = DataError.empty
        for name in modelNames(source) {
            var query = [("latitude", place.latText), ("longitude", place.lonText),
                         ("hourly", hourly.joined(separator: ",")), ("models", name),
                         ("timezone", "auto"), ("timeformat", "unixtime"),
                         ("past_days", "1"), ("forecast_days", "11")]
            if source == .icon { query.append(("minutely_15", "precipitation")) }
            do {
                let data = try await HTTP.get(HTTP.url("https://api.open-meteo.com/v1/forecast", query))
                let model = try parse(data, model: name)
                guard !model.hours.isEmpty else { throw DataError.empty }
                return model
            } catch DataError.http(400) {
                last = DataError.http(400)
            }
        }
        throw last
    }

    /// Spalte mit oder ohne angehängten Modellnamen
    private static func column(_ block: JSON, _ name: String, _ model: String) -> [JSON] {
        let plain = block[name].array
        return plain.isEmpty ? block["\(name)_\(model)"].array : plain
    }

    static func parse(_ data: Data, model: String) throws -> Model {
        let json = try JSON(data: data)
        let block = json["hourly"]
        let times = block["time"].array.compactMap(\.double)
        guard !times.isEmpty else { throw DataError.format }
        var columns: [String: [JSON]] = [:]
        for name in hourly { columns[name] = column(block, name, model) }
        func value(_ name: String, _ i: Int) -> Double? {
            guard let list = columns[name], i < list.count else { return nil }
            return list[i].double
        }
        var hours: [Hour] = []
        for (i, stamp) in times.enumerated() {
            guard let temp = value("temperature_2m", i) else { continue }
            let humidity = value("relative_humidity_2m", i) ?? 75
            let cloud = value("cloud_cover", i) ?? 50
            // Regen gilt bei Open-Meteo für die Stunde davor. Wir ordnen ihn der Stunde ab `time` zu.
            let rain = value("precipitation", i + 1) ?? 0
            hours.append(Hour(
                time: Date(timeIntervalSince1970: stamp), temp: temp, rain: rain,
                prob: value("precipitation_probability", i + 1).map { Int($0) },
                sky: value("weather_code", i).map { Sky(wmo: Int($0)) } ?? Sky(cloud: cloud),
                cloud: cloud, wind: value("wind_speed_10m", i) ?? 0,
                gust: value("wind_gusts_10m", i) ?? value("wind_speed_10m", i) ?? 0,
                windDir: value("wind_direction_10m", i) ?? 0, humidity: humidity,
                dew: value("dew_point_2m", i) ?? Physics.dewPoint(temp: temp, humidity: humidity)))
        }
        let fine = json["minutely_15"]
        let fineTimes = fine["time"].array.compactMap(\.double)
        let fineRain = column(fine, "precipitation", model)
        var quarters: [Quarter] = []
        for (i, stamp) in fineTimes.enumerated() where i < fineRain.count {
            if let rain = fineRain[i].double {
                quarters.append(Quarter(time: Date(timeIntervalSince1970: stamp - 900), rain: rain))
            }
        }
        return Model(timeZone: json["timezone"].string ?? "Europe/Berlin", hours: hours, quarters: quarters)
    }

    // MARK: Luft

    static func air(place: Place) async throws -> [AirHour] {
        let names = ["european_aqi", "pm2_5", "ozone", "nitrogen_dioxide", "uv_index"] + PollenKind.allCases.map(\.key)
        let data = try await HTTP.get(HTTP.url("https://air-quality-api.open-meteo.com/v1/air-quality", [
            ("latitude", place.latText), ("longitude", place.lonText), ("hourly", names.joined(separator: ",")),
            ("timezone", "auto"), ("timeformat", "unixtime"), ("forecast_days", "5"),
        ]))
        return try parseAir(data)
    }

    static func parseAir(_ data: Data) throws -> [AirHour] {
        let block = try JSON(data: data)["hourly"]
        let times = block["time"].array.compactMap(\.double)
        guard !times.isEmpty else { throw DataError.format }
        func column(_ name: String) -> [Double?] { block[name].array.map(\.double) }
        let aqi = column("european_aqi"), pm = column("pm2_5"), ozone = column("ozone")
        let no2 = column("nitrogen_dioxide"), uv = column("uv_index")
        let pollen = PollenKind.allCases.map { ($0.rawValue, column($0.key)) }
        func at(_ list: [Double?], _ i: Int) -> Double? { i < list.count ? list[i] : nil }
        return times.enumerated().map { i, stamp in
            var values: [String: Double] = [:]
            for (name, list) in pollen { if let v = at(list, i) { values[name] = v } }
            return AirHour(time: Date(timeIntervalSince1970: stamp), aqi: at(aqi, i), pm25: at(pm, i),
                           ozone: at(ozone, i), no2: at(no2, i), uv: at(uv, i), pollen: values)
        }
    }

    // MARK: Ortssuche

    static func search(_ text: String) async throws -> [Place] {
        let data = try await HTTP.get(HTTP.url("https://geocoding-api.open-meteo.com/v1/search", [
            ("name", text), ("count", "10"), ("language", "de"), ("format", "json"),
        ]))
        return try JSON(data: data)["results"].array.compactMap { item in
            guard let name = item["name"].string, let lat = item["latitude"].double,
                  let lon = item["longitude"].double else { return nil }
            var parts: [String] = []
            for key in ["admin3", "admin1", "country"] {
                if let part = item[key].string, part != name, !parts.contains(part) { parts.append(part) }
            }
            return Place(name: name, detail: parts.joined(separator: ", "), lat: lat, lon: lon)
        }
    }

    // MARK: Frühere Vorhersagen

    /// Was das Modell `lead` Tage vorher für die letzten 30 Tage angesagt hat
    static func past(_ source: Source, place: Place, leads: [Int]) async throws -> [Int: [PastHour]] {
        var last: Error = DataError.empty
        let fields = leads.flatMap { ["temperature_2m_previous_day\($0)", "precipitation_previous_day\($0)"] }
        for name in modelNames(source) {
            do {
                let data = try await HTTP.get(HTTP.url("https://previous-runs-api.open-meteo.com/v1/forecast", [
                    ("latitude", place.latText), ("longitude", place.lonText),
                    ("hourly", fields.joined(separator: ",")), ("models", name),
                    ("timezone", "auto"), ("timeformat", "unixtime"), ("past_days", "30"), ("forecast_days", "1"),
                ]))
                return try parsePast(data, model: name, leads: leads)
            } catch DataError.http(400) {
                last = DataError.http(400)
            }
        }
        throw last
    }

    static func parsePast(_ data: Data, model: String, leads: [Int]) throws -> [Int: [PastHour]] {
        let block = try JSON(data: data)["hourly"]
        let times = block["time"].array.compactMap(\.double)
        guard !times.isEmpty else { throw DataError.format }
        var result: [Int: [PastHour]] = [:]
        for lead in leads {
            let temps = column(block, "temperature_2m_previous_day\(lead)", model)
            let rains = column(block, "precipitation_previous_day\(lead)", model)
            result[lead] = times.enumerated().compactMap { i, stamp in
                guard i < temps.count, let temp = temps[i].double else { return nil }
                return PastHour(time: Date(timeIntervalSince1970: stamp), temp: temp,
                                rain: i < rains.count ? rains[i].double ?? 0 : 0)
            }
        }
        return result
    }
}
