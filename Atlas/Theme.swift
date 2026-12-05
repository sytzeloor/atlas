import SwiftUI

extension Color {
    init(hex: UInt32, opacity: Double = 1) {
        self.init(.sRGB,
                  red: Double((hex >> 16) & 0xFF) / 255,
                  green: Double((hex >> 8) & 0xFF) / 255,
                  blue: Double(hex & 0xFF) / 255,
                  opacity: opacity)
    }
}

extension Color {
    /// A colour that follows light and dark mode.
    init(light: UInt32, dark: UInt32) {
        self.init(uiColor: UIColor { traits in
            let h = traits.userInterfaceStyle == .dark ? dark : light
            return UIColor(red: CGFloat((h >> 16) & 0xFF) / 255, green: CGFloat((h >> 8) & 0xFF) / 255,
                           blue: CGFloat(h & 0xFF) / 255, alpha: 1)
        })
    }
}

/// The Atlas palette: sea, mist, sage land, paper, ink, and one blue used only for rain.
/// Dark mode is the same atlas read at night: a deep ink page with pale type.
enum Theme {
    static let mist = Color(light: 0xE4EBF0, dark: 0x0E171E)
    static let paper = Color(light: 0xFBFCFC, dark: 0x15212A)
    static let ink = Color(light: 0x1F3442, dark: 0xE4EBEE)
    static let inkSoft = Color(light: 0x4C6577, dark: 0xA7B8C4)
    static let faint = Color(light: 0x7890A0, dark: 0x70879A)
    static let rule = Color(light: 0xE3E9ED, dark: 0x25343F)
    static let track = Color(light: 0xEDF1F4, dark: 0x22303A)
    static let rain = Color(light: 0x2F64A8, dark: 0x7FA9E3)
    static let underline = Color(light: 0xC9D4DB, dark: 0x3A4C59)
}

/// Colours used when drawing the globe's base map texture.
struct MapPalette {
    typealias RGB = (UInt8, UInt8, UInt8)
    let sea: RGB, land: RGB, coast: RGB, ink: RGB
    let graticule: CGFloat, borders: CGFloat
    /// Land by height and sea by depth, in metres, for the shaded relief.
    var landRamp: Ramp, seaRamp: Ramp
    /// How strongly slopes are lit and shadowed.
    var landShade: Float, seaShade: Float

    static let light = MapPalette(
        sea: (0xBA, 0xCF, 0xDD), land: (0xE1, 0xE7, 0xD8), coast: (0x8F, 0xA6, 0xB5),
        ink: (0x1F, 0x34, 0x42), graticule: 0.07, borders: 0.2,
        landRamp: Ramp(stops: [(0, Ramp.hex(0xD9E4CF)), (250, Ramp.hex(0xE1E7D3)), (700, Ramp.hex(0xE9E6CE)),
                               (1500, Ramp.hex(0xE2D6BC)), (2600, Ramp.hex(0xD3C3AA)), (3800, Ramp.hex(0xDCD5CB)),
                               (5200, Ramp.hex(0xF6F6F2))]),
        seaRamp: Ramp(stops: [(0, Ramp.hex(0xCADDE8)), (150, Ramp.hex(0xC1D6E3)), (1200, Ramp.hex(0xB3CADA)),
                              (3500, Ramp.hex(0xA5BED1)), (5500, Ramp.hex(0x98B3C9)), (8000, Ramp.hex(0x86A3BC))]),
        landShade: 0.6, seaShade: 0.45)
    static let dark = MapPalette(
        sea: (0x1A, 0x2D, 0x3B), land: (0x2E, 0x3B, 0x35), coast: (0x58, 0x71, 0x82),
        ink: (0xE4, 0xEB, 0xEE), graticule: 0.06, borders: 0.16,
        landRamp: Ramp(stops: [(0, Ramp.hex(0x2C3B33)), (400, Ramp.hex(0x323F37)), (1200, Ramp.hex(0x3B4139)),
                               (2400, Ramp.hex(0x46443D)), (3800, Ramp.hex(0x55554F)), (5200, Ramp.hex(0x6C7072))]),
        seaRamp: Ramp(stops: [(0, Ramp.hex(0x24404F)), (150, Ramp.hex(0x1F3746)), (1200, Ramp.hex(0x1A2E3C)),
                              (4000, Ramp.hex(0x152835)), (7000, Ramp.hex(0x10202B))]),
        landShade: 0.75, seaShade: 0.55)
}

extension Font {
    /// New York, the system serif.
    static func serif(_ size: CGFloat, _ weight: Font.Weight = .regular) -> Font {
        .system(size: size, weight: weight, design: .serif)
    }

    /// Serif text that follows the reader's text size.
    static func serifScaled(_ size: CGFloat, _ weight: Font.Weight = .regular) -> Font {
        .system(size: TypeScale.scaled(size), weight: weight, design: .serif)
    }

    /// Plain text that follows the reader's text size.
    static func ui(_ size: CGFloat, weight: Font.Weight = .regular) -> Font {
        .system(size: TypeScale.scaled(size), weight: weight)
    }
}

/// A colour scale defined by stops, usable both for SwiftUI and for raw pixel work.
struct Ramp {
    let stops: [(value: Double, rgb: (Double, Double, Double))]

    func rgb(_ v: Double) -> (Double, Double, Double) {
        guard let first = stops.first, let last = stops.last else { return (0, 0, 0) }
        if v <= first.value { return first.rgb }
        if v >= last.value { return last.rgb }
        for i in 1..<stops.count where v <= stops[i].value {
            let a = stops[i - 1], b = stops[i]
            let t = (v - a.value) / (b.value - a.value)
            return (a.rgb.0 + (b.rgb.0 - a.rgb.0) * t,
                    a.rgb.1 + (b.rgb.1 - a.rgb.1) * t,
                    a.rgb.2 + (b.rgb.2 - a.rgb.2) * t)
        }
        return last.rgb
    }

    func color(_ v: Double) -> Color {
        let c = rgb(v)
        return Color(.sRGB, red: c.0 / 255, green: c.1 / 255, blue: c.2 / 255)
    }

    static func hex(_ h: UInt32) -> (Double, Double, Double) {
        (Double((h >> 16) & 0xFF), Double((h >> 8) & 0xFF), Double(h & 0xFF))
    }

    /// Soft watercolour temperature scale, °C.
    static let temperature = Ramp(stops: [
        (-15, hex(0x6E9FD0)), (0, hex(0x9EC3DE)), (10, hex(0xB9D8B8)), (20, hex(0xF2C988)), (30, hex(0xEE9C6C)), (40, hex(0xD9694F)),
    ])

    /// Rain intensity, 0 (light) to 1 (heavy).
    static let rain = Ramp(stops: [(0, hex(0x8FB7DA)), (0.5, hex(0x2F64A8)), (1, hex(0x4B3B8C))])

    /// Wind speed, km/h: calm sage through ochre to a deep rust in a storm.
    static let wind = Ramp(stops: [(5, hex(0xC9DCC8)), (20, hex(0x9CC4B4)), (40, hex(0xE6C67E)), (65, hex(0xD98A5B)), (100, hex(0xA4474A))])

    /// The same scale lifted for the dark globe: dark blues would vanish into the night sea.
    static let rainOnDark = Ramp(stops: [(0, hex(0x4F86C6)), (0.5, hex(0x8CC2F5)), (1, hex(0xD9C8FF))])
}

func smoothstep(_ a: Double, _ b: Double, _ x: Double) -> Double {
    let t = min(max((x - a) / (b - a), 0), 1)
    return t * t * (3 - 2 * t)
}
