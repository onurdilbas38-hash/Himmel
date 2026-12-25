import Foundation

struct Place: Codable, Hashable, Identifiable, Sendable {
    var name: String
    var detail: String
    var lat: Double
    var lon: Double
    /// Folgt dem Standort des iPhones.
    var isCurrent = false

    var id: String { isCurrent ? "current" : "\(Self.short(lat)),\(Self.short(lon))" }

    static let solingen = Place(name: "Solingen", detail: "Nordrhein-Westfalen", lat: 51.1734, lon: 7.0845)

    /// Platzhalter, bis die erste Ortung da ist
    static let current = Place(name: "Mein Standort", detail: "", lat: 0, lon: 0, isCurrent: true)

    /// Zwei Nachkommastellen (rund 1 km) reichen fürs Wetter und verraten keine genaue Adresse.
    static func short(_ value: Double) -> String {
        String(format: "%.2f", locale: Locale(identifier: "en_US_POSIX"), value)
    }

    /// Der Standort ist erst nach der ersten Ortung bekannt.
    var isKnown: Bool { !(isCurrent && lat == 0 && lon == 0) }

    var latText: String { Self.short(lat) }
    var lonText: String { Self.short(lon) }
}

/// Wetterlage, unabhängig von der Datenquelle.
enum Sky: String, Codable, Sendable, CaseIterable {
    case clear, mostlyClear, partlyCloudy, cloudy, fog
    case drizzle, rain, heavyRain, showers, freezingRain, sleet, snow, thunder

    init(wmo code: Int) {
        switch code {
        case 0: self = .clear
        case 1: self = .mostlyClear
        case 2: self = .partlyCloudy
        case 45, 48: self = .fog
        case 51, 53, 55: self = .drizzle
        case 56, 57, 66, 67: self = .freezingRain
        case 61, 63: self = .rain
        case 65, 82: self = .heavyRain
        case 68, 69: self = .sleet
        case 71...77, 85, 86: self = .snow
        case 80, 81: self = .showers
        case 95...99: self = .thunder
        default: self = .cloudy
        }
    }

    init(cloud: Double) {
        switch cloud {
        case ..<12: self = .clear
        case ..<38: self = .mostlyClear
        case ..<75: self = .partlyCloudy
        default: self = .cloudy
        }
    }

    /// Wetterzustand von Bright Sky (`condition`), ergänzt um die Bewölkung.
    init(condition: String?, cloud: Double?, rain: Double?) {
        switch condition {
        case "fog": self = .fog
        case "sleet": self = .sleet
        case "snow": self = .snow
        case "thunderstorm", "hail": self = .thunder
        case "rain": self = (rain ?? 0) >= 4 ? .heavyRain : .rain
        default: self = Sky(cloud: cloud ?? 60)
        }
    }

    var isWet: Bool {
        switch self {
        case .clear, .mostlyClear, .partlyCloudy, .cloudy, .fog: return false
        default: return true
        }
    }

    var text: String {
        switch self {
        case .clear: return "Klar"
        case .mostlyClear: return "Meist klar"
        case .partlyCloudy: return "Wolkig"
        case .cloudy: return "Bedeckt"
        case .fog: return "Nebel"
        case .drizzle: return "Nieselregen"
        case .rain: return "Regen"
        case .heavyRain: return "Starker Regen"
        case .showers: return "Schauer"
        case .freezingRain: return "Gefrierender Regen"
        case .sleet: return "Schneeregen"
        case .snow: return "Schnee"
        case .thunder: return "Gewitter"
        }
    }

    func symbol(day: Bool) -> String {
        switch self {
        case .clear: return day ? "sun.max.fill" : "moon.stars.fill"
        case .mostlyClear, .partlyCloudy: return day ? "cloud.sun.fill" : "cloud.moon.fill"
        case .cloudy: return "cloud.fill"
        case .fog: return "cloud.fog.fill"
        case .drizzle: return "cloud.drizzle.fill"
        case .rain: return "cloud.rain.fill"
        case .heavyRain: return "cloud.heavyrain.fill"
        case .showers: return day ? "cloud.sun.rain.fill" : "cloud.moon.rain.fill"
        case .freezingRain, .sleet: return "cloud.sleet.fill"
        case .snow: return "cloud.snow.fill"
        case .thunder: return "cloud.bolt.rain.fill"
        }
    }
}

struct Hour: Codable, Hashable, Sendable, Identifiable {
    var time: Date
    var temp: Double
    /// Niederschlag in der Stunde, die bei `time` beginnt (mm).
    var rain: Double
    var prob: Int?
    var sky: Sky
    var cloud: Double
    var wind: Double
    var gust: Double
    var windDir: Double
    var humidity: Double
    var dew: Double

    var id: Date { time }
    var feels: Double { Physics.feelsLike(temp: temp, wind: wind, humidity: humidity) }
    var isWet: Bool { rain >= 0.1 }
}

/// Regenmenge in einer Viertelstunde ab `time`.
struct Quarter: Codable, Hashable, Sendable {
    var time: Date
    var rain: Double
}

/// Radarwert am Ort, 5-Minuten-Schritt ab `time`, umgerechnet in mm pro Stunde.
struct RadarPoint: Codable, Hashable, Sendable {
    var time: Date
    var rate: Double
}

struct Measured: Codable, Hashable, Sendable {
    var time: Date
    var temp: Double
    var humidity: Double?
    var dew: Double?
    var wind: Double?
    var gust: Double?
    var windDir: Double?
    var pressure: Double?
    var visibility: Double?
    var cloud: Double?
    var rain10: Double?
    var condition: String?
    var station: String
    /// Entfernung in Metern
    var distance: Double
}

enum Confidence: String, Codable, Sendable {
    case high, medium, low

    var text: String {
        switch self {
        case .high: return "sicher"
        case .medium: return "recht sicher"
        case .low: return "unsicher"
        }
    }
}

struct Day: Codable, Hashable, Sendable, Identifiable {
    var date: Date
    var low: Double
    var high: Double
    var rain: Double
    var prob: Int?
    var sky: Sky
    var gust: Double
    var confidence: Confidence?
    /// Spanne der Höchstwerte über alle Modelle
    var highSpread: [Double]
    var modelsWithRain: Int
    var modelCount: Int

    var id: Date { date }
}

struct WeatherAlert: Codable, Hashable, Sendable, Identifiable {
    enum Level: Int, Codable, Sendable { case minor = 1, moderate, severe, extreme }
    var id: String
    var level: Level
    var event: String
    var headline: String
    var text: String
    var advice: String?
    var onset: Date
    var expires: Date?

    func isOver(_ now: Date) -> Bool { expires.map { $0 < now } ?? false }
}

enum PollenKind: String, Codable, Sendable, CaseIterable {
    case alder, birch, grass, mugwort, ragweed

    var name: String {
        switch self {
        case .alder: return "Erle"
        case .birch: return "Birke"
        case .grass: return "Gräser"
        case .mugwort: return "Beifuß"
        case .ragweed: return "Ambrosia"
        }
    }

    var key: String { rawValue + "_pollen" }

    /// Grenzen für gering, mäßig und stark in Pollen pro m³ (Tageshöchstwert).
    var steps: [Double] {
        switch self {
        case .alder, .birch: return [1, 11, 51]
        case .grass: return [1, 6, 31]
        case .mugwort, .ragweed: return [1, 4, 11]
        }
    }

    /// 0 keine, 1 gering, 2 mäßig, 3 stark
    func level(_ value: Double) -> Int { steps.filter { value >= $0 }.count }

    static let levelNames = ["keine", "gering", "mäßig", "stark"]
}

struct AirHour: Codable, Hashable, Sendable {
    var time: Date
    var aqi: Double?
    var pm25: Double?
    var ozone: Double?
    var no2: Double?
    var uv: Double?
    var pollen: [String: Double]
}

enum AirLevel: Int, Sendable {
    case good, fair, moderate, poor, veryPoor, extreme

    /// Europäischer Luftqualitätsindex
    init(aqi: Double) {
        switch aqi {
        case ..<20: self = .good
        case ..<40: self = .fair
        case ..<60: self = .moderate
        case ..<80: self = .poor
        case ..<100: self = .veryPoor
        default: self = .extreme
        }
    }

    var text: String {
        switch self {
        case .good: return "Gut"
        case .fair: return "Ordentlich"
        case .moderate: return "Mäßig"
        case .poor: return "Schlecht"
        case .veryPoor: return "Sehr schlecht"
        case .extreme: return "Extrem schlecht"
        }
    }
}

/// Alle Quellen, die die App abfragt.
enum Source: String, Codable, CaseIterable, Sendable, Identifiable {
    case icon, mosmix, ecmwf, gfs, arpege, station, radar, alerts, air

    var id: String { rawValue }

    var name: String {
        switch self {
        case .icon: return "DWD ICON"
        case .mosmix: return "DWD Ortsprognose"
        case .ecmwf: return "ECMWF (Europa)"
        case .gfs: return "GFS (USA)"
        case .arpege: return "Météo-France"
        case .station: return "Messstation"
        case .radar: return "Regenradar"
        case .alerts: return "Amtliche Warnungen"
        case .air: return "Luft, Pollen, UV"
        }
    }

    static let models: [Source] = [.icon, .mosmix, .ecmwf, .gfs, .arpege]
}

struct SourceStatus: Codable, Hashable, Sendable {
    var ok: Bool
    var time: Date
    var message: String?
}

/// Alles, was die App über einen Ort weiß. Wird auch gespeichert, damit sie ohne Netz etwas zeigt.
struct WeatherData: Codable, Sendable {
    var place: Place
    var timeZone: String
    var hours: [Hour] = []
    var days: [Day] = []
    var quarters: [Quarter] = []
    var forecastTime: Date?
    var measured: Measured?
    var radar: [RadarPoint] = []
    var radarTime: Date?
    var alerts: [WeatherAlert] = []
    var alertsTime: Date?
    var air: [AirHour] = []
    var airTime: Date?
    var status: [String: SourceStatus] = [:]

    var clock: Clock { Clock(timeZone: TimeZone(identifier: timeZone) ?? .current) }
}

/// Zeitangaben in der Zeitzone des Ortes.
struct Clock: Sendable {
    var calendar: Calendar

    init(timeZone: TimeZone) {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = timeZone
        cal.locale = Locale(identifier: "de_DE")
        cal.firstWeekday = 2
        calendar = cal
    }

    static let berlin = Clock(timeZone: TimeZone(identifier: "Europe/Berlin") ?? .current)

    func hour(_ date: Date) -> Int { calendar.component(.hour, from: date) }

    func startOfDay(_ date: Date) -> Date { calendar.startOfDay(for: date) }

    func day(_ date: Date, plus days: Int) -> Date {
        calendar.date(byAdding: .day, value: days, to: startOfDay(date)) ?? date
    }

    func at(_ hour: Int, _ minute: Int = 0, on date: Date) -> Date {
        calendar.date(bySettingHour: hour, minute: minute, second: 0, of: date) ?? date
    }

    func time(_ date: Date) -> String {
        let parts = calendar.dateComponents([.hour, .minute], from: date)
        let minute = parts.minute ?? 0
        return "\(parts.hour ?? 0):\(minute < 10 ? "0" : "")\(minute)"
    }

    /// „17 Uhr“ oder „17:15 Uhr“
    func spoken(_ date: Date) -> String {
        calendar.component(.minute, from: date) == 0 ? "\(hour(date)) Uhr" : "\(time(date)) Uhr"
    }

    /// Auf die nächste Viertelstunde gerundet
    func quarter(_ date: Date) -> Date {
        Date(timeIntervalSince1970: (date.timeIntervalSince1970 / 900).rounded() * 900)
    }

    func dayName(_ date: Date, now: Date) -> String {
        if calendar.isDate(date, inSameDayAs: now) { return "Heute" }
        if calendar.isDate(date, inSameDayAs: day(now, plus: 1)) { return "Morgen" }
        return weekday(date)
    }

    func weekday(_ date: Date) -> String {
        let names = ["Sonntag", "Montag", "Dienstag", "Mittwoch", "Donnerstag", "Freitag", "Samstag"]
        return names[(calendar.component(.weekday, from: date) - 1) % 7]
    }

    func shortDate(_ date: Date) -> String {
        "\(calendar.component(.day, from: date)).\(calendar.component(.month, from: date))."
    }
}

enum Physics {
    /// Gefühlte Temperatur: Windchill bei Kälte, Hitzeindex bei Wärme.
    static func feelsLike(temp t: Double, wind v: Double, humidity rh: Double) -> Double {
        if t <= 10, v > 4.8 {
            let p = pow(v, 0.16)
            return min(t, 13.12 + 0.6215 * t - 11.37 * p + 0.3965 * t * p)
        }
        if t >= 27, rh >= 40 {
            let hi = -8.784695 + 1.61139411 * t + 2.338549 * rh - 0.14611605 * t * rh
                - 0.012308094 * t * t - 0.016424828 * rh * rh + 0.002211732 * t * t * rh
                + 0.00072546 * t * rh * rh - 0.000003582 * t * t * rh * rh
            return max(t, hi)
        }
        return t
    }

    /// Wassergehalt der Luft in g/m³ (Magnus-Formel)
    static func absoluteHumidity(temp t: Double, humidity rh: Double) -> Double {
        let es = 6.112 * exp(17.62 * t / (243.12 + t))
        return 216.7 * (rh / 100 * es) / (273.15 + t)
    }

    static func dewPoint(temp t: Double, humidity rh: Double) -> Double {
        let g = log(max(1, rh) / 100) + 17.62 * t / (243.12 + t)
        return 243.12 * g / (17.62 - g)
    }

    static func humidity(temp t: Double, dew: Double) -> Double {
        let e = exp(17.62 * dew / (243.12 + dew)) / exp(17.62 * t / (243.12 + t))
        return min(100, max(0, e * 100))
    }
}

enum Format {
    static func degrees(_ value: Double) -> String { "\(whole(value))°" }

    static func whole(_ value: Double) -> Int { value.isFinite ? Int(value.rounded()) : 0 }

    static func decimal(_ value: Double, digits: Int = 1) -> String {
        String(format: "%.\(digits)f", locale: Locale(identifier: "en_US_POSIX"), value)
            .replacingOccurrences(of: ".", with: ",")
    }

    static func rain(_ mm: Double) -> String { mm < 10 ? "\(decimal(mm)) mm" : "\(whole(mm)) mm" }

    static func minutes(_ value: Int) -> String {
        if value < 60 { return value == 1 ? "1 Minute" : "\(value) Minuten" }
        let h = value / 60, m = value % 60
        let hours = h == 1 ? "1 Stunde" : "\(h) Stunden"
        return m == 0 ? hours : "\(hours) \(m) Minuten"
    }

    static func direction(_ degrees: Double) -> String {
        let names = ["Nord", "Nordost", "Ost", "Südost", "Süd", "Südwest", "West", "Nordwest"]
        let index = Int((degrees / 45).rounded()) % 8
        return names[(index + 8) % 8]
    }
}
