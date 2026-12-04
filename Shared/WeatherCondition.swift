import Foundation

/// WMO weather code, as returned by Open-Meteo, with a name and a line-drawn SF Symbol.
struct WeatherCondition: Hashable {
    let code: Int
    let isDay: Bool

    enum Sky { case clear, partly, cloudy, fog, drizzle, rain, heavyRain, snow, sleet, thunder }

    var sky: Sky {
        switch code {
        case 0, 1: return .clear
        case 2: return .partly
        case 3: return .cloudy
        case 45, 48: return .fog
        case 51, 53, 55: return .drizzle
        case 56, 57, 66, 67: return .sleet
        case 61, 63, 80, 81: return .rain
        case 65, 82: return .heavyRain
        case 71, 73, 75, 77, 85, 86: return .snow
        case 95, 96, 99: return .thunder
        default: return .cloudy
        }
    }

    var name: String {
        switch code {
        case 0: return "Clear"
        case 1: return "Mostly clear"
        case 2: return "Partly cloudy"
        case 3: return "Cloudy"
        case 45, 48: return "Fog"
        case 51, 53, 55: return "Drizzle"
        case 56, 57: return "Freezing drizzle"
        case 61, 80: return "Light rain"
        case 63, 81: return "Rain"
        case 65, 82: return "Heavy rain"
        case 66, 67: return "Freezing rain"
        case 71, 85: return "Light snow"
        case 73, 75, 86: return "Snow"
        case 77: return "Snow grains"
        case 95: return "Thunderstorm"
        case 96, 99: return "Thunderstorm with hail"
        default: return "Cloudy"
        }
    }

    var symbol: String {
        switch sky {
        case .clear: return isDay ? "sun.max" : "moon"
        case .partly: return isDay ? "cloud.sun" : "cloud.moon"
        case .cloudy: return "cloud"
        case .fog: return "cloud.fog"
        case .drizzle: return "cloud.drizzle"
        case .rain: return "cloud.rain"
        case .heavyRain: return "cloud.heavyrain"
        case .snow: return "cloud.snow"
        case .sleet: return "cloud.sleet"
        case .thunder: return "cloud.bolt.rain"
        }
    }

    var isFrozen: Bool { sky == .snow || sky == .sleet }
}
