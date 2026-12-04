import Foundation
import Testing
@testable import Atlas

/// A full-day forecast answer, as Open-Meteo sends it without `forecast_hours`.
private let fullJSON: Data = {
    let hours = (0..<48).map { String(format: "\"2026-12-%02dT%02d:00\"", 4 + $0 / 24, $0 % 24) }
    let temps = (0..<48).map { "\(Double($0 % 24) / 2)" }
    return """
    {
      "utc_offset_seconds": 3600, "timezone": "Europe/Amsterdam",
      "current": { "time": "2026-12-04T13:45", "temperature_2m": 6.4, "apparent_temperature": 3.9, "relative_humidity_2m": 90,
        "weather_code": 3, "is_day": 1, "wind_speed_10m": 9.2, "wind_direction_10m": 135, "pressure_msl": 1012.3 },
      "hourly": { "time": [\(hours.joined(separator: ","))], "temperature_2m": [\(temps.joined(separator: ","))],
        "weather_code": [\(Array(repeating: "3", count: 48).joined(separator: ","))],
        "precipitation_probability": [\(Array(repeating: "10", count: 48).joined(separator: ","))],
        "is_day": [\(Array(repeating: "1", count: 48).joined(separator: ","))] },
      "daily": { "time": ["2026-12-04", "2026-12-05"], "weather_code": [3, 61],
        "temperature_2m_max": [9.0, 8.2], "temperature_2m_min": [5.8, 6.0], "precipitation_probability_max": [10, 70],
        "sunrise": ["2026-12-04T08:35", "2026-12-05T08:36"], "sunset": ["2026-12-04T16:28", "2026-12-05T16:28"],
        "uv_index_max": [0.6, 0.5], "precipitation_sum": [0.0, 4.6], "wind_speed_10m_max": [18.0, 41.0],
        "wind_direction_10m_dominant": [200, 260] }
    }
    """.data(using: .utf8)!
}()

struct DayDetailTests {
    @Test func theStripStartsAtTheCurrentHour() throws {
        let (f, _) = try OpenMeteo.parseForecast(fullJSON)
        #expect(f.timeline.count == 48)
        #expect(f.hours.count == 25)
        #expect(f.time(f.hours[0].time) == "13:00")
    }

    @Test func daysCarryRainWindAndTheirHours() throws {
        let (f, _) = try OpenMeteo.parseForecast(fullJSON)
        let tomorrow = f.days[1]
        #expect(tomorrow.precipitationSum == 4.6)
        #expect(tomorrow.windMax == 41)
        #expect(tomorrow.windDirection == 260)
        let hours = f.hours(on: tomorrow)
        #expect(hours.count == 24)
        #expect(f.time(hours[0].time) == "00:00")
        #expect(f.time(hours[23].time) == "23:00")
    }

    @Test func olderAnswersWithoutTheNewFieldsStillParse() throws {
        let (f, _) = try OpenMeteo.parseForecast(Fixtures.forecastJSON)
        #expect(f.days[0].precipitationSum == nil)
        #expect(f.days[0].windMax == nil)
    }

    @Test(arguments: [(0.0, "N"), (44, "NE"), (90, "E"), (200, "S"), (260, "W"), (338, "N"), (-90, "W"), (720, "N")])
    func compassPoints(degrees: Double, point: String) {
        #expect(Compass.point(degrees) == point)
    }
}

struct AirQualityTests {
    private let json = """
    { "current": { "time": "2026-04-20T12:00", "european_aqi": 44.6, "us_aqi": 71, "pm2_5": 20.8, "pm10": 23.1,
      "ozone": 61.0, "nitrogen_dioxide": 35.0, "alder_pollen": 0.0, "birch_pollen": 212.4, "grass_pollen": 12.0,
      "mugwort_pollen": null, "olive_pollen": 0.4, "ragweed_pollen": null } }
    """.data(using: .utf8)!

    @Test func parsesPollutantsAndOnlyPollenInTheAir() throws {
        let a = try AirQualityService.parse(json)
        #expect(a.europeanAQI == 45)
        #expect(a.usAQI == 71)
        #expect(a.pm25 == 20.8)
        #expect(a.pollen.map(\.kind) == ["Birch", "Grass"])   // strongest first; traces and nulls left out
        #expect(a.pollen[0].level == "Very high")
        #expect(a.pollen[1].level == "Moderate")
    }

    @Test func picksTheIndexForTheReader() throws {
        let a = try AirQualityService.parse(json)
        #expect(a.index(us: false)?.level == "Moderate")
        #expect(a.index(us: false)?.value == 45)
        #expect(a.index(us: true)?.level == "Moderate")
        #expect(a.index(us: true)?.value == 71)
    }

    @Test func fallsBackWhenAnIndexIsMissing() throws {
        let a = try AirQualityService.parse(Data(#"{"current":{"us_aqi":160}}"#.utf8))
        #expect(a.index(us: false)?.level == "Unhealthy")
        #expect(a.pollen.isEmpty)
        let none = try AirQualityService.parse(Data(#"{"current":{}}"#.utf8))
        #expect(none.index(us: true) == nil)
    }

    @Test func rejectsAnswersWithoutCurrentData() {
        #expect(throws: (any Error).self) { try AirQualityService.parse(Data("{}".utf8)) }
    }

    @Test(arguments: [(10, "Good"), (25, "Fair"), (45, "Moderate"), (70, "Poor"), (90, "Very poor"), (130, "Extremely poor")])
    func europeanLevels(value: Int, level: String) {
        #expect(AirQuality.europeanLevel(value) == level)
    }

    @Test(arguments: [(50, "Good"), (51, "Moderate"), (120, "Unhealthy for sensitive groups"), (180, "Unhealthy"), (250, "Very unhealthy"), (400, "Hazardous")])
    func usLevels(value: Int, level: String) {
        #expect(AirQuality.usLevel(value) == level)
    }
}
