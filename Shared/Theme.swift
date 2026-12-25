import SwiftUI
import UIKit

extension UIColor {
    convenience init(rgb: UInt32) {
        self.init(red: CGFloat((rgb >> 16) & 0xFF) / 255, green: CGFloat((rgb >> 8) & 0xFF) / 255,
                  blue: CGFloat(rgb & 0xFF) / 255, alpha: 1)
    }
}

/// Farben aus dem Bergischen: Schiefer, Schlagladen-Grün und Regenblau
enum Palette {
    static func pair(_ light: UInt32, _ dark: UInt32) -> Color {
        Color(uiColor: UIColor { $0.userInterfaceStyle == .dark ? UIColor(rgb: dark) : UIColor(rgb: light) })
    }

    static let page = pair(0xE9EEF1, 0x11171C)
    static let card = pair(0xFFFFFF, 0x1B242B)
    static let track = pair(0xDDE4E9, 0x2C3840)
    static let green = pair(0x1B6B47, 0x74CF9E)
    static let rain = pair(0x1F6FC4, 0x6DB4F5)
    static let cloud = pair(0x8A9BA8, 0xB4C1CB)
    static let sun = pair(0xE59A0C, 0xFFC24A)
    static let moon = pair(0x5E6FA8, 0xB9C4F0)
    static let snow = pair(0x4E9BC4, 0xBFE6FA)
    static let bolt = pair(0xD97B00, 0xFFB52E)
    static let good = pair(0x23804F, 0x74CF9E)
    static let fair = pair(0xA57A00, 0xF0C85A)
    static let bad = pair(0xC0392B, 0xFF8A78)
    static let worst = pair(0x8E2A8B, 0xE08BDD)

    static func alert(_ level: WeatherAlert.Level) -> Color {
        switch level {
        case .minor: return fair
        case .moderate: return bolt
        case .severe: return bad
        case .extreme: return worst
        }
    }

    static func confidence(_ value: Confidence) -> Color {
        switch value {
        case .high: return good
        case .medium: return fair
        case .low: return bad
        }
    }

    static func temperature(_ t: Double) -> Color {
        switch t {
        case ..<(-5): return pair(0x5B5FC7, 0x9A9DF2)
        case ..<3: return pair(0x3A84D0, 0x79B8F5)
        case ..<10: return pair(0x2E9C9A, 0x6FD3CF)
        case ..<17: return pair(0x4B9B52, 0x8AD18F)
        case ..<24: return pair(0xD59A17, 0xF5C95C)
        case ..<30: return pair(0xDD6B20, 0xFF9F5A)
        default: return pair(0xC53030, 0xFF7B7B)
        }
    }

    /// Himmel hinter der Überschrift
    static func sky(_ sky: Sky, day: Bool) -> Color {
        guard day else { return pair(0xB4BEDA, 0x1D2747) }
        switch sky {
        case .clear, .mostlyClear: return pair(0xA9D6F5, 0x1C4667)
        case .partlyCloudy: return pair(0xBBD9EC, 0x25465C)
        case .cloudy, .fog: return pair(0xC5D0D8, 0x2C3942)
        case .snow, .sleet, .freezingRain: return pair(0xCFE3EE, 0x33485A)
        case .thunder: return pair(0xB9B8D3, 0x352F52)
        default: return pair(0xAFC7DB, 0x223B52)
        }
    }
}

/// Wettersymbol in Farben, die auf hellem und dunklem Grund lesbar sind
struct WeatherSymbol: View {
    var sky: Sky
    var day: Bool

    var body: some View {
        let colors = self.colors
        Image(systemName: sky.symbol(day: day))
            .symbolRenderingMode(.palette)
            .foregroundStyle(colors.0, colors.1, colors.2)
            .accessibilityLabel(Text(sky.text))
    }

    private var colors: (Color, Color, Color) {
        let light = day ? Palette.sun : Palette.moon
        switch sky {
        case .clear: return (light, light, light)
        case .mostlyClear, .partlyCloudy: return (Palette.cloud, light, light)
        case .cloudy, .fog: return (Palette.cloud, Palette.cloud, Palette.cloud)
        case .showers: return (Palette.cloud, light, Palette.rain)
        case .snow, .sleet, .freezingRain: return (Palette.cloud, Palette.snow, Palette.snow)
        case .thunder: return (Palette.cloud, Palette.bolt, Palette.rain)
        default: return (Palette.cloud, Palette.rain, Palette.rain)
        }
    }
}

/// Regen der nächsten zwei Stunden als Balken
struct RainBars: View {
    var rates: [Double]

    var body: some View {
        GeometryReader { geo in
            HStack(alignment: .bottom, spacing: 2) {
                ForEach(Array(rates.enumerated()), id: \.offset) { _, rate in
                    RoundedRectangle(cornerRadius: 2, style: .continuous)
                        .fill(rate >= RainOutlook.radarWet ? Palette.rain : Palette.track)
                        .frame(height: max(3, geo.size.height * Self.share(rate)))
                        .frame(maxWidth: .infinity)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
        }
    }

    /// Wurzelskala, damit leichter Regen neben starkem sichtbar bleibt
    static func share(_ rate: Double) -> CGFloat { CGFloat(min(1, (max(0, rate) / 12).squareRoot())) }
}

extension WeatherData {
    /// Radarwerte ab jetzt, höchstens zwei Stunden
    func rainRates(_ now: Date) -> [Double] {
        radar.filter { $0.time > now.addingTimeInterval(-300) }.prefix(24).map(\.rate)
    }
}
