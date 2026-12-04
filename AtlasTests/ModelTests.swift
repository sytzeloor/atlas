import Foundation
import Testing
@testable import Atlas

@Suite struct WeatherConditionTests {
    @Test(arguments: [(0, WeatherCondition.Sky.clear), (2, .partly), (3, .cloudy), (45, .fog), (53, .drizzle),
                      (61, .rain), (65, .heavyRain), (66, .sleet), (73, .snow), (95, .thunder), (12345, .cloudy)])
    func skyForCode(code: Int, sky: WeatherCondition.Sky) {
        #expect(WeatherCondition(code: code, isDay: true).sky == sky)
    }

    @Test func nightUsesMoonSymbols() {
        #expect(WeatherCondition(code: 0, isDay: true).symbol == "sun.max")
        #expect(WeatherCondition(code: 0, isDay: false).symbol == "moon")
        #expect(WeatherCondition(code: 2, isDay: false).symbol == "cloud.moon")
    }

    @Test func frozen() {
        #expect(WeatherCondition(code: 73, isDay: true).isFrozen)
        #expect(WeatherCondition(code: 67, isDay: true).isFrozen)
        #expect(!WeatherCondition(code: 63, isDay: true).isFrozen)
    }

    @Test func everyKnownCodeHasAName() {
        for code in [0, 1, 2, 3, 45, 48, 51, 53, 55, 56, 57, 61, 63, 65, 66, 67, 71, 73, 75, 77, 80, 81, 82, 85, 86, 95, 96, 99] {
            #expect(!WeatherCondition(code: code, isDay: true).name.isEmpty)
        }
    }
}

@Suite struct ForecastSummaryTests {
    @Test func dryEverywhere() {
        let f = Fixtures.forecast()
        #expect(f.summary == "No rain expected in the next three hours. A dry day tomorrow.")
    }

    @Test func rainingNowThenStopping() {
        var slots = Array(repeating: 0.0, count: 12)
        slots[0] = 0.4; slots[1] = 0.3
        let f = Fixtures.forecast(nowcast: slots)
        #expect(f.summary.hasPrefix("Rain until about 12:30, then dry."))
    }

    @Test func rainingAllTheWay() {
        let f = Fixtures.forecast(nowcast: Array(repeating: 0.5, count: 12))
        #expect(f.summary.hasPrefix("Rain for at least the next three hours."))
    }

    @Test func rainStartingSoon() {
        var slots = Array(repeating: 0.0, count: 12)
        slots[4] = 0.2
        #expect(Fixtures.forecast(nowcast: slots).summary.hasPrefix("Rain starting around 13:00."))
    }

    @Test func snowWordingWhenFrozen() {
        let snowy = Forecast.Current(temperature: -1, apparentTemperature: -4, humidity: 90,
                                     condition: WeatherCondition(code: 73, isDay: true),
                                     windSpeed: 5, windDirection: 0, pressure: 1000, visibility: nil, uvIndex: nil)
        let f = Fixtures.forecast(current: snowy, nowcast: Array(repeating: 0.5, count: 12))
        #expect(f.summary.hasPrefix("Snow for at least"))
    }

    @Test func rainLikelyLater() {
        var hourly = Array(repeating: (code: 3, probability: 0), count: 24)
        hourly[5] = (61, 70)
        #expect(Fixtures.forecast(hourly: hourly).summary.hasPrefix("Dry for now. Rain likely from around 17:00."))
    }

    @Test(arguments: [((9.0, 10), (13.0, 10), "Warmer tomorrow, up to 13°."),
                      ((9.0, 10), (5.0, 10), "Colder tomorrow, up to 5°."),
                      ((9.0, 10), (9.0, 80), "A wet day tomorrow."),
                      ((9.0, 10), (9.0, 10), "A dry day tomorrow."),
                      ((9.0, 10), (9.0, 40), "Much the same tomorrow.")])
    func tomorrow(today: (Double, Int), tomorrow: (Double, Int), expected: String) {
        let f = Fixtures.forecast(days: [(today.0, today.1), (tomorrow.0, tomorrow.1)])
        #expect(f.summary.hasSuffix(expected))
    }

    @Test func dayNames() {
        let f = Fixtures.forecast(days: [(9, 0), (9, 0), (9, 0)])
        #expect(f.dayName(f.days[0], index: 0) == "Today")
        #expect(f.dayName(f.days[1], index: 1) == "Tomorrow")
        #expect(f.dayName(f.days[2], index: 2) == "Sunday")
    }

    @Test func timeIsInThePlacesZone() {
        let f = Fixtures.forecast()
        let noonUTC = Fixtures.date("2026-12-04 12:00", TimeZone(identifier: "UTC")!)
        #expect(f.time(noonUTC) == "13:00")
    }
}

@Suite struct PlaceTests {
    @Test func roundTripsThroughJSON() throws {
        let p = Place(id: UUID(), name: "Tromsø", region: "Troms, Norway", latitude: 69.65, longitude: 18.96, timeZoneID: "Europe/Oslo")
        let back = try JSONDecoder().decode(Place.self, from: JSONEncoder().encode(p))
        #expect(back == p)
        #expect(back.timeZone?.identifier == "Europe/Oslo")
    }
}
