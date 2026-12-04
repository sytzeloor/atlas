import Foundation

/// How temperatures, wind and rain are shown. Forecasts are always stored in °C, km/h and mm.
struct Units: Equatable, Codable, Sendable {
    enum Temperature: String, CaseIterable, Codable, Sendable, Identifiable {
        case celsius, fahrenheit
        var id: String { rawValue }
        var title: String { self == .celsius ? "Celsius" : "Fahrenheit" }
    }

    enum Wind: String, CaseIterable, Codable, Sendable, Identifiable {
        case kmh, mph, ms, knots, beaufort
        var id: String { rawValue }
        var title: String {
            switch self {
            case .kmh: return "km/h"
            case .mph: return "mph"
            case .ms: return "m/s"
            case .knots: return "Knots"
            case .beaufort: return "Beaufort"
            }
        }
    }

    enum Rain: String, CaseIterable, Codable, Sendable, Identifiable {
        case millimetres, inches
        var id: String { rawValue }
        var title: String { self == .millimetres ? "Millimetres" : "Inches" }
    }

    var temperature: Temperature
    var wind: Wind
    var rain: Rain

    static let metric = Units(temperature: .celsius, wind: .kmh, rain: .millimetres)
    static let imperial = Units(temperature: .fahrenheit, wind: .mph, rain: .inches)

    /// What people in a region expect: Fahrenheit and mph in the US, miles per hour in the UK too.
    static func forLocale(_ locale: Locale) -> Units {
        let region = locale.region?.identifier
        switch locale.measurementSystem {
        case .us: return .imperial
        case .uk: return Units(temperature: .celsius, wind: .mph, rain: .millimetres)
        default:
            if region == "US" || region == "LR" || region == "MM" { return .imperial }
            return .metric
        }
    }

    // MARK: Conversions

    /// Degrees in the chosen scale, rounded, e.g. 12 for 12°C or 54 for 12°C in Fahrenheit.
    func degrees(_ celsius: Double) -> Int {
        Int((temperature == .celsius ? celsius : celsius * 9 / 5 + 32).rounded())
    }

    /// "12°"
    func temp(_ celsius: Double) -> String { "\(degrees(celsius))°" }

    /// "18 km/h", "11 mph", "Force 3"
    func windSpeed(_ kmh: Double) -> String {
        switch wind {
        case .kmh: return "\(Int(kmh.rounded())) km/h"
        case .mph: return "\(Int((kmh / 1.609344).rounded())) mph"
        case .ms: return "\(Int((kmh / 3.6).rounded())) m/s"
        case .knots: return "\(Int((kmh / 1.852).rounded())) kn"
        case .beaufort: return "Force \(Self.beaufort(kmh))"
        }
    }

    /// "2.4 mm", "0.09 in"
    func rainAmount(_ mm: Double) -> String {
        switch rain {
        case .millimetres: return mm < 10 ? String(format: "%.1f mm", mm) : "\(Int(mm.rounded())) mm"
        case .inches: return String(format: "%.2f in", mm / 25.4)
        }
    }

    /// Visibility: miles where wind is in mph (the US and UK), kilometres elsewhere.
    func distance(_ metres: Double) -> String {
        if wind == .mph {
            let mi = metres / 1609.344
            return mi >= 10 ? "\(Int(mi)) mi" : String(format: "%.1f mi", mi)
        }
        return metres >= 10_000 ? "\(Int(metres / 1000)) km" : String(format: "%.1f km", metres / 1000)
    }

    /// The Beaufort force for a wind speed in km/h.
    static func beaufort(_ kmh: Double) -> Int {
        // Upper bounds of forces 0–11, in km/h; anything above is force 12.
        let limits: [Double] = [1, 6, 12, 20, 29, 39, 50, 62, 75, 89, 103, 118]
        return limits.firstIndex { kmh < $0 } ?? 12
    }
}
