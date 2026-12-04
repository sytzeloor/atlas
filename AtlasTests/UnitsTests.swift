import Foundation
import Testing
@testable import Atlas

struct UnitsTests {
    @Test func temperatures() {
        #expect(Units.metric.temp(12.4) == "12°")
        #expect(Units.metric.temp(-0.4) == "0°")
        #expect(Units.imperial.temp(0) == "32°")
        #expect(Units.imperial.temp(100) == "212°")
        #expect(Units.imperial.temp(-40) == "-40°")
        #expect(Units.imperial.degrees(21) == 70)
    }

    @Test func windSpeeds() {
        var u = Units.metric
        #expect(u.windSpeed(18.2) == "18 km/h")
        u.wind = .mph; #expect(u.windSpeed(16.09344) == "10 mph")
        u.wind = .ms; #expect(u.windSpeed(36) == "10 m/s")
        u.wind = .knots; #expect(u.windSpeed(18.52) == "10 kn")
        u.wind = .beaufort; #expect(u.windSpeed(25) == "Force 4")
    }

    @Test(arguments: [(0.0, 0), (3, 1), (10, 2), (15, 3), (25, 4), (35, 5), (45, 6), (55, 7), (70, 8), (80, 9), (95, 10), (110, 11), (140, 12)])
    func beaufortScale(kmh: Double, force: Int) {
        #expect(Units.beaufort(kmh) == force)
    }

    @Test func rainAndDistance() {
        #expect(Units.metric.rainAmount(2.44) == "2.4 mm")
        #expect(Units.metric.rainAmount(12.6) == "13 mm")
        #expect(Units.imperial.rainAmount(25.4) == "1.00 in")
        #expect(Units.metric.distance(24_000) == "24 km")
        #expect(Units.metric.distance(2_500) == "2.5 km")
        #expect(Units.imperial.distance(16_093.44) == "10 mi")
    }

    @Test func followsTheRegion() {
        #expect(Units.forLocale(Locale(identifier: "en_US")) == .imperial)
        #expect(Units.forLocale(Locale(identifier: "nl_NL")) == .metric)
        let uk = Units.forLocale(Locale(identifier: "en_GB"))
        #expect(uk.temperature == .celsius && uk.wind == .mph)
    }

    @Test func roundTripsThroughJSON() throws {
        let u = Units(temperature: .fahrenheit, wind: .beaufort, rain: .millimetres)
        let back = try JSONDecoder().decode(Units.self, from: JSONEncoder().encode(u))
        #expect(back == u)
    }

    @Test func summaryUsesTheChosenScale() {
        // Tomorrow is warmer by 5°C, up to 20°C = 68°F.
        let f = Fixtures.forecast(days: [(15, 40), (20, 40)])
        #expect(f.summary(in: .metric).hasSuffix("Warmer tomorrow, up to 20°."))
        #expect(f.summary(in: .imperial).hasSuffix("Warmer tomorrow, up to 68°."))
    }
}

@MainActor
struct UnitsSettingTests {
    private func freshDefaults() -> UserDefaults {
        let name = "atlas.tests.\(UUID().uuidString)"
        return UserDefaults(suiteName: name)!
    }

    @Test func defaultsToTheRegionAndRemembersAChoice() {
        let d = freshDefaults()
        let model = AppModel(defaults: d, locale: Locale(identifier: "en_US"), cache: .temporary())
        #expect(model.units == .imperial)
        model.units.temperature = .celsius
        let again = AppModel(defaults: d, locale: Locale(identifier: "en_US"), cache: .temporary())
        #expect(again.units.temperature == .celsius)
        #expect(again.units.wind == .mph)
    }

    @Test func remembersTheNightSetting() {
        let d = freshDefaults()
        let model = AppModel(defaults: d, cache: .temporary())
        #expect(model.showNight)
        model.showNight = false
        #expect(AppModel(defaults: d, cache: .temporary()).showNight == false)
    }
}
