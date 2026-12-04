import Foundation

/// Air quality and pollen right now, from the Open-Meteo air quality API (CAMS, CC BY 4.0).
/// Pollen is only modelled for Europe, and only in season; elsewhere it is empty.
struct AirQuality: Equatable, Sendable {
    let europeanAQI: Int?
    let usAQI: Int?
    let pm25: Double?
    let pm10: Double?
    let ozone: Double?
    let nitrogenDioxide: Double?
    /// Pollen in the air now, grains per m³, only kinds that are present.
    let pollen: [Pollen]

    struct Pollen: Equatable, Sendable, Identifiable {
        let kind: String
        let grains: Double
        var id: String { kind }
        var level: String {
            switch grains {
            case ..<10: return "Low"
            case ..<50: return "Moderate"
            case ..<200: return "High"
            default: return "Very high"
            }
        }
    }

    /// The index to show: US AQI for Fahrenheit users, European elsewhere.
    func index(us: Bool) -> (value: Int, level: String, fraction: Double)? {
        if us, let v = usAQI { return (v, Self.usLevel(v), min(Double(v) / 300, 1)) }
        if let v = europeanAQI { return (v, Self.europeanLevel(v), min(Double(v) / 120, 1)) }
        if let v = usAQI { return (v, Self.usLevel(v), min(Double(v) / 300, 1)) }
        return nil
    }

    static func europeanLevel(_ v: Int) -> String {
        switch v {
        case ..<20: return "Good"
        case ..<40: return "Fair"
        case ..<60: return "Moderate"
        case ..<80: return "Poor"
        case ..<100: return "Very poor"
        default: return "Extremely poor"
        }
    }

    static func usLevel(_ v: Int) -> String {
        switch v {
        case ...50: return "Good"
        case ...100: return "Moderate"
        case ...150: return "Unhealthy for sensitive groups"
        case ...200: return "Unhealthy"
        case ...300: return "Very unhealthy"
        default: return "Hazardous"
        }
    }
}

enum AirQualityService {
    private static let pollenKinds: [(field: String, name: String)] = [
        ("alder_pollen", "Alder"), ("birch_pollen", "Birch"), ("grass_pollen", "Grass"),
        ("mugwort_pollen", "Mugwort"), ("olive_pollen", "Olive"), ("ragweed_pollen", "Ragweed"),
    ]

    static func fetch(latitude: Double, longitude: Double) async throws -> AirQuality {
        var c = URLComponents(string: "https://air-quality-api.open-meteo.com/v1/air-quality")!
        c.queryItems = [
            .init(name: "latitude", value: String(format: "%.4f", latitude)),
            .init(name: "longitude", value: String(format: "%.4f", longitude)),
            .init(name: "current", value: (["european_aqi", "us_aqi", "pm2_5", "pm10", "ozone", "nitrogen_dioxide"] + pollenKinds.map(\.field)).joined(separator: ",")),
            .init(name: "timezone", value: "auto"),
        ]
        var request = URLRequest(url: c.url!); request.timeoutInterval = 20
        let (data, response) = try await URLSession.shared.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw OpenMeteo.Failure.badResponse }
        return try parse(data)
    }

    static func parse(_ data: Data) throws -> AirQuality {
        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let cur = json["current"] as? [String: Any] else { throw OpenMeteo.Failure.badResponse }
        func number(_ k: String) -> Double? { (cur[k] as? NSNumber)?.doubleValue }
        let pollen = pollenKinds.compactMap { kind -> AirQuality.Pollen? in
            guard let g = number(kind.field), g >= 1 else { return nil }
            return .init(kind: kind.name, grains: g)
        }.sorted { $0.grains > $1.grains }
        return AirQuality(europeanAQI: number("european_aqi").map { Int($0.rounded()) },
                          usAQI: number("us_aqi").map { Int($0.rounded()) },
                          pm25: number("pm2_5"), pm10: number("pm10"), ozone: number("ozone"),
                          nitrogenDioxide: number("nitrogen_dioxide"), pollen: pollen)
    }
}
