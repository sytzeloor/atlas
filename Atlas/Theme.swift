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

/// The Atlas palette: sea, mist, sage land, paper, ink, and one blue used only for rain.
enum Theme {
    static let mist = Color(hex: 0xE4EBF0)
    static let paper = Color(hex: 0xFBFCFC)
    static let ink = Color(hex: 0x1F3442)
    static let inkSoft = Color(hex: 0x4C6577)
    static let faint = Color(hex: 0x7890A0)
    static let rule = Color(hex: 0xE3E9ED)
    static let track = Color(hex: 0xEDF1F4)
    static let rain = Color(hex: 0x2F64A8)

    // Raw values used when drawing textures.
    static let seaRGB: (UInt8, UInt8, UInt8) = (0xBA, 0xCF, 0xDD)
    static let landRGB: (UInt8, UInt8, UInt8) = (0xE1, 0xE7, 0xD8)
    static let coastRGB: (UInt8, UInt8, UInt8) = (0x8F, 0xA6, 0xB5)
    static let inkRGB: (UInt8, UInt8, UInt8) = (0x1F, 0x34, 0x42)
}

extension Font {
    /// New York, the system serif.
    static func serif(_ size: CGFloat, _ weight: Font.Weight = .regular) -> Font {
        .system(size: size, weight: weight, design: .serif)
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

    private static func hex(_ h: UInt32) -> (Double, Double, Double) {
        (Double((h >> 16) & 0xFF), Double((h >> 8) & 0xFF), Double(h & 0xFF))
    }

    /// Soft watercolour temperature scale, °C.
    static let temperature = Ramp(stops: [
        (-15, hex(0x6E9FD0)), (0, hex(0x9EC3DE)), (10, hex(0xB9D8B8)), (20, hex(0xF2C988)), (30, hex(0xEE9C6C)), (40, hex(0xD9694F)),
    ])

    /// Rain intensity, 0 (light) to 1 (heavy).
    static let rain = Ramp(stops: [(0, hex(0x8FB7DA)), (0.5, hex(0x2F64A8)), (1, hex(0x4B3B8C))])
}

func smoothstep(_ a: Double, _ b: Double, _ x: Double) -> Double {
    let t = min(max((x - a) / (b - a), 0), 1)
    return t * t * (3 - 2 * t)
}
