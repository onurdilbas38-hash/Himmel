import Foundation

/// Sonnen- und Mondzeiten, auf dem iPhone gerechnet (Formeln nach „Astronomy Answers“, wie in SunCalc).
enum Astro {
    private static let rad = Double.pi / 180
    private static let tilt = rad * 23.4397

    private static func days(_ date: Date) -> Double { date.timeIntervalSince1970 / 86400 - 0.5 + 2440588 - 2451545 }
    private static func date(julian j: Double) -> Date { Date(timeIntervalSince1970: (j + 0.5 - 2440588) * 86400) }

    private static func rightAscension(_ l: Double, _ b: Double) -> Double {
        atan2(sin(l) * cos(tilt) - tan(b) * sin(tilt), cos(l))
    }

    private static func declination(_ l: Double, _ b: Double) -> Double {
        asin(sin(b) * cos(tilt) + cos(b) * sin(tilt) * sin(l))
    }

    private static func anomaly(_ d: Double) -> Double { rad * (357.5291 + 0.98560028 * d) }

    private static func ecliptic(_ m: Double) -> Double {
        let c = rad * (1.9148 * sin(m) + 0.02 * sin(2 * m) + 0.0003 * sin(3 * m))
        return m + c + rad * 102.9372 + .pi
    }

    struct Sun: Sendable {
        var rise: Date
        var set: Date
        var noon: Date
    }

    /// nil bei Polartag oder Polarnacht
    static func sun(on day: Date, lat: Double, lon: Double, clock: Clock) -> Sun? {
        let lw = rad * -lon, phi = rad * lat
        let d = days(clock.at(12, on: day))
        let n = (d - 0.0009 - lw / (2 * .pi)).rounded()
        let ds = 0.0009 + lw / (2 * .pi) + n
        let m = anomaly(ds), l = ecliptic(m), dec = declination(l, 0)
        func transit(_ value: Double) -> Double { 2451545 + value + 0.0053 * sin(m) - 0.0069 * sin(2 * l) }
        let noon = transit(ds)
        let x = (sin(-0.833 * rad) - sin(phi) * sin(dec)) / (cos(phi) * cos(dec))
        guard abs(x) <= 1 else { return nil }
        let set = transit(0.0009 + (acos(x) + lw) / (2 * .pi) + n)
        return Sun(rise: date(julian: noon - (set - noon)), set: date(julian: set), noon: date(julian: noon))
    }

    static func isDay(_ date: Date, lat: Double, lon: Double, clock: Clock) -> Bool {
        guard let sun = sun(on: date, lat: lat, lon: lon, clock: clock) else {
            let hour = clock.hour(date)
            return hour >= 7 && hour < 19
        }
        return date >= sun.rise && date < sun.set
    }

    // MARK: Mond

    private static func moonCoords(_ d: Double) -> (ra: Double, dec: Double, dist: Double) {
        let l = rad * (218.316 + 13.176396 * d)
        let m = rad * (134.963 + 13.064993 * d)
        let f = rad * (93.272 + 13.229350 * d)
        let lng = l + rad * 6.289 * sin(m), lat = rad * 5.128 * sin(f)
        return (rightAscension(lng, lat), declination(lng, lat), 385001 - 20905 * cos(m))
    }

    private static func moonAltitude(_ date: Date, lat: Double, lon: Double) -> Double {
        let lw = rad * -lon, phi = rad * lat, d = days(date)
        let c = moonCoords(d)
        let h = rad * (280.16 + 360.9856235 * d) - lw - c.ra
        let altitude = asin(sin(phi) * sin(c.dec) + cos(phi) * cos(c.dec) * cos(h))
        let a = max(0, altitude)
        return altitude + 0.0002967 / tan(a + 0.00312536 / (a + 0.08901179))
    }

    struct Moon: Sendable {
        /// 0 Neumond, 0,25 erstes Viertel, 0,5 Vollmond, 0,75 letztes Viertel
        var phase: Double
        var lit: Double
        var rise: Date?
        var set: Date?

        var name: String {
            switch phase {
            case ..<0.02, 0.98...: return "Neumond"
            case ..<0.23: return "Zunehmende Sichel"
            case ..<0.27: return "Erstes Viertel"
            case ..<0.48: return "Zunehmender Mond"
            case ..<0.52: return "Vollmond"
            case ..<0.73: return "Abnehmender Mond"
            case ..<0.77: return "Letztes Viertel"
            default: return "Abnehmende Sichel"
            }
        }

        var symbol: String {
            switch phase {
            case ..<0.02, 0.98...: return "moonphase.new.moon"
            case ..<0.23: return "moonphase.waxing.crescent"
            case ..<0.27: return "moonphase.first.quarter"
            case ..<0.48: return "moonphase.waxing.gibbous"
            case ..<0.52: return "moonphase.full.moon"
            case ..<0.73: return "moonphase.waning.gibbous"
            case ..<0.77: return "moonphase.last.quarter"
            default: return "moonphase.waning.crescent"
            }
        }
    }

    static func phase(_ date: Date) -> (phase: Double, lit: Double) {
        let d = days(date)
        let l = ecliptic(anomaly(d))
        let sRa = rightAscension(l, 0), sDec = declination(l, 0)
        let m = moonCoords(d)
        let sDist = 149598000.0
        let phi = acos(sin(sDec) * sin(m.dec) + cos(sDec) * cos(m.dec) * cos(sRa - m.ra))
        let inc = atan2(sDist * sin(phi), m.dist - sDist * cos(phi))
        let angle = atan2(cos(sDec) * sin(sRa - m.ra), sin(sDec) * cos(m.dec) - cos(sDec) * sin(m.dec) * cos(sRa - m.ra))
        return (0.5 + 0.5 * inc * (angle < 0 ? -1 : 1) / .pi, (1 + cos(inc)) / 2)
    }

    static func moon(on day: Date, lat: Double, lon: Double, clock: Clock) -> Moon {
        let start = clock.startOfDay(day), end = clock.day(day, plus: 1)
        let p = phase(clock.at(12, on: day))
        var moon = Moon(phase: p.phase, lit: p.lit, rise: nil, set: nil)
        let limit = 0.133 * rad
        var time = start
        var before = moonAltitude(time, lat: lat, lon: lon) - limit
        while time < end {
            let next = time.addingTimeInterval(300)
            let now = moonAltitude(next, lat: lat, lon: lon) - limit
            if before < 0, now >= 0, moon.rise == nil { moon.rise = time.addingTimeInterval(300 * before / (before - now)) }
            if before >= 0, now < 0, moon.set == nil { moon.set = time.addingTimeInterval(300 * before / (before - now)) }
            before = now
            time = next
        }
        return moon
    }

    static func nextFullMoon(after date: Date) -> Date {
        var time = date
        var last = phase(time).phase
        for _ in 0..<(31 * 24) {
            let next = time.addingTimeInterval(3600)
            let value = phase(next).phase
            if last < 0.5, value >= 0.5, value - last < 0.1 { return next }
            last = value
            time = next
        }
        return time
    }
}
