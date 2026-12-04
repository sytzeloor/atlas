import Foundation
@testable import Atlas

/// Small hand-made Open-Meteo answers and forecasts, so tests never touch the network.
enum Fixtures {
    static let amsterdam = TimeZone(identifier: "Europe/Amsterdam")!

    static let forecastJSON = """
    {
      "utc_offset_seconds": 3600,
      "timezone": "Europe/Amsterdam",
      "current": {
        "temperature_2m": 6.4, "apparent_temperature": 3.9, "relative_humidity_2m": 90,
        "weather_code": 3, "is_day": 0, "wind_speed_10m": 9.2, "wind_direction_10m": 135,
        "pressure_msl": 1012.3, "visibility": 24000, "uv_index": 0
      },
      "minutely_15": {
        "time": ["2026-12-04T23:00", "2026-12-04T23:15", "2026-12-04T23:30"],
        "precipitation": [0.0, null, 0.3]
      },
      "hourly": {
        "time": ["2026-12-04T23:00", "2026-12-05T00:00", "2026-12-05T01:00"],
        "temperature_2m": [6.4, 6.1, null],
        "weather_code": [3, 61, 3],
        "precipitation_probability": [5, 55, null],
        "is_day": [0, 0, 0]
      },
      "daily": {
        "time": ["2026-12-04", "2026-12-05"],
        "weather_code": [3, 61],
        "temperature_2m_max": [9.0, 8.2],
        "temperature_2m_min": [5.8, 6.0],
        "precipitation_probability_max": [10, 70],
        "sunrise": ["2026-12-04T08:35", "2026-12-05T08:36"],
        "sunset": ["2026-12-04T16:28", "2026-12-05T16:28"],
        "uv_index_max": [0.6, 0.5]
      }
    }
    """.data(using: .utf8)!

    static func date(_ s: String, _ tz: TimeZone = amsterdam) -> Date {
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.timeZone = tz
        f.dateFormat = "yyyy-MM-dd HH:mm"
        return f.date(from: s)!
    }

    static let current = Forecast.Current(temperature: 6, apparentTemperature: 4, humidity: 90,
                                          condition: WeatherCondition(code: 3, isDay: true),
                                          windSpeed: 10, windDirection: 180, pressure: 1010, visibility: 20000, uvIndex: 1)

    /// A forecast built from the parts a test cares about.
    static func forecast(current: Forecast.Current = current,
                         nowcast: [Double] = Array(repeating: 0, count: 12),
                         hourly: [(code: Int, probability: Int)] = Array(repeating: (3, 0), count: 24),
                         days: [(high: Double, probability: Int)] = [(9, 10), (9, 10)]) -> Forecast {
        let start = date("2026-12-04 12:00")
        return Forecast(
            fetchedAt: start, timeZone: amsterdam, current: current,
            nowcast: nowcast.enumerated().map { .init(time: start.addingTimeInterval(Double($0.offset) * 900), precipitation: $0.element) },
            hours: hourly.enumerated().map {
                .init(time: start.addingTimeInterval(Double($0.offset) * 3600), temperature: 6,
                      condition: WeatherCondition(code: $0.element.code, isDay: true), precipitationProbability: $0.element.probability)
            },
            days: days.enumerated().map {
                .init(date: start.addingTimeInterval(Double($0.offset) * 86400), high: $0.element.high, low: 2,
                      condition: WeatherCondition(code: 3, isDay: true), precipitationProbability: $0.element.probability,
                      sunrise: nil, sunset: nil, uvMax: nil)
            })
    }
}

extension ForecastCache {
    /// A cache in a fresh temporary folder, so tests never see the app's own.
    static func temporary() -> ForecastCache {
        ForecastCache(directory: FileManager.default.temporaryDirectory.appendingPathComponent("atlas-tests-\(UUID().uuidString)"))
    }
}
