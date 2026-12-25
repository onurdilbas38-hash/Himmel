import Foundation

/// Radarfilm: ein Ausschnitt aus dem 1-km-Raster des DWD
struct RadarMovie: Sendable {
    struct Frame: Sendable {
        var time: Date
        /// 16-Bit-Werte, 0,01 mm je 5 Minuten, zeilenweise von Nordwest
        var values: Data
    }

    var top: Int
    var left: Int
    var width: Int
    var height: Int
    var frames: [Frame]
    var issued: Date

    /// Stelle, an der der Film starten soll: das Bild, das jetzt gilt
    func index(at date: Date) -> Int { frames.lastIndex { $0.time <= date } ?? 0 }
}

/// Polarstereografische Projektion des DWD-Komposits DE1200 (WGS84)
enum RadarGrid {
    private static let a = 6378137.0
    private static let e = (1 - pow(6356752.3142451802 / 6378137.0, 2)).squareRoot()
    private static let x0 = 543196.83521776402
    private static let y0 = 3622588.8619310018
    private static let rad = Double.pi / 180

    private static func t(_ lat: Double) -> Double {
        let s = e * sin(lat)
        return tan(.pi / 4 - lat / 2) / pow((1 - s) / (1 + s), e / 2)
    }

    private static let scale: Double = {
        let ts = 60 * rad
        let m = cos(ts) / (1 - e * e * sin(ts) * sin(ts)).squareRoot()
        return a * m / t(ts)
    }()

    /// Spalte und Zeile im Gesamtraster. Ganze Zahlen liegen in der Pixelmitte.
    static func pixel(lat: Double, lon: Double) -> (x: Double, y: Double) {
        let rho = scale * t(lat * rad), l = (lon - 10) * rad
        let x = rho * sin(l) + x0
        let y = -rho * cos(l) + y0
        return (x / 1000, -y / 1000)
    }
}

/// Radarbild in der Projektion der Karte (Web-Mercator)
struct RadarImage: Sendable {
    /// Grenzen als Anteil der Weltkarte, 0 bis 1
    var minX: Double, minY: Double, maxX: Double, maxY: Double
    var width: Int, height: Int
    /// Für jeden Bildpunkt die Stelle im Raster, -1 außerhalb
    var lookup: [Int32]

    static func mercator(lat: Double, lon: Double) -> (x: Double, y: Double) {
        let s = sin(lat * .pi / 180)
        return (lon / 360 + 0.5, 0.5 - log((1 + s) / (1 - s)) / (4 * .pi))
    }

    static func latLon(x: Double, y: Double) -> (lat: Double, lon: Double) {
        (atan(sinh(.pi * (1 - 2 * y))) * 180 / .pi, (x - 0.5) * 360)
    }

    init(movie: RadarMovie, center: Place, distance: Double = 250_000, size: Int = 640) {
        let dLat = distance / 111_200 * 0.97
        let dLon = distance / (111_320 * cos(center.lat * .pi / 180)) * 0.97
        let nw = Self.mercator(lat: center.lat + dLat, lon: center.lon - dLon)
        let se = Self.mercator(lat: center.lat - dLat, lon: center.lon + dLon)
        minX = nw.x
        minY = nw.y
        maxX = se.x
        maxY = se.y
        width = size
        height = max(1, Int(Double(size) * (maxY - minY) / (maxX - minX)))
        lookup = [Int32](repeating: -1, count: width * height)
        for row in 0..<height {
            for col in 0..<width {
                let x = minX + (Double(col) + 0.5) / Double(width) * (maxX - minX)
                let y = minY + (Double(row) + 0.5) / Double(height) * (maxY - minY)
                let point = Self.latLon(x: x, y: y)
                let p = RadarGrid.pixel(lat: point.lat, lon: point.lon)
                let c = Int(p.x.rounded()) - movie.left, r = Int(p.y.rounded()) - movie.top
                if c >= 0, r >= 0, c < movie.width, r < movie.height {
                    lookup[row * width + col] = Int32(r * movie.width + c)
                }
            }
        }
    }

    /// RGBA mit vorab eingerechneter Deckkraft
    func pixels(_ frame: RadarMovie.Frame) -> [UInt8] {
        var out = [UInt8](repeating: 0, count: width * height * 4)
        frame.values.withUnsafeBytes { (raw: UnsafeRawBufferPointer) in
            for (i, index) in lookup.enumerated() where index >= 0 {
                let at = Int(index) * 2
                guard at + 1 < raw.count else { continue }
                let value = Int(raw[at]) | Int(raw[at + 1]) << 8
                guard value > 0, let color = Self.color(rate: Double(value) * 0.12) else { continue }
                let alpha = Double(color.a) / 255
                out[i * 4] = UInt8(Double(color.r) * alpha)
                out[i * 4 + 1] = UInt8(Double(color.g) * alpha)
                out[i * 4 + 2] = UInt8(Double(color.b) * alpha)
                out[i * 4 + 3] = color.a
            }
        }
        return out
    }

    typealias RGBA = (r: UInt8, g: UInt8, b: UInt8, a: UInt8)

    /// Stufen in mm pro Stunde, auch für die Legende
    static let steps: [(rate: Double, color: RGBA, name: String)] = [
        (0.12, (150, 205, 240, 110), "sehr leicht"),
        (0.5, (84, 164, 226, 175), "leicht"),
        (2.5, (32, 98, 190, 205), "mäßig"),
        (8, (244, 178, 40, 220), "stark"),
        (20, (222, 72, 40, 230), "sehr stark"),
        (50, (150, 30, 130, 235), "extrem"),
    ]

    static func color(rate: Double) -> RGBA? { steps.last { rate >= $0.rate }?.color }
}
