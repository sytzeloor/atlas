import Foundation
import Testing
@testable import Atlas

struct ForecastCacheTests {
    @Test func keepsAnswersForTwoDays() throws {
        let cache = ForecastCache.temporary()
        let id = UUID(), saved = Date(timeIntervalSince1970: 1_800_000_000)
        cache.save(Data("hello".utf8), for: id, at: saved)
        let back = try #require(cache.load(id, now: saved.addingTimeInterval(3600)))
        #expect(back.data == Data("hello".utf8))
        #expect(abs(back.fetchedAt.timeIntervalSince(saved)) < 1)
        #expect(cache.load(id, now: saved.addingTimeInterval(3 * 86400)) == nil)
    }

    @Test func forgetsRemovedPlaces() {
        let cache = ForecastCache.temporary()
        let id = UUID()
        cache.save(Data("x".utf8), for: id)
        cache.remove(id)
        #expect(cache.load(id) == nil)
        #expect(cache.load(UUID()) == nil)
    }
}

@MainActor
struct RestoreTests {
    let defaults = UserDefaults(suiteName: "atlas.tests.\(UUID().uuidString)")!
    let cache = ForecastCache.temporary()
    let paris = Place(id: UUID(), name: "Paris", region: "France", latitude: 48.85, longitude: 2.35, timeZoneID: "Europe/Paris")
    let oslo = Place(id: UUID(), name: "Oslo", region: "Norway", latitude: 59.91, longitude: 10.75, timeZoneID: "Europe/Oslo")

    @Test func opensWhereTheUserLeftOff() {
        let first = AppModel(defaults: defaults, cache: cache)
        first.saved = [paris, oslo]
        first.selectedID = oslo.id
        first.layer = .rain
        let second = AppModel(defaults: defaults, cache: cache)
        #expect(second.selected?.id == oslo.id)
        #expect(second.layer == .rain)
    }

    @Test func showsTheLastForecastStraightAway() throws {
        cache.save(Fixtures.forecastJSON, for: paris.id, at: Date().addingTimeInterval(-600))
        let first = AppModel(defaults: defaults, cache: cache)
        first.saved = [paris]
        let second = AppModel(defaults: defaults, cache: cache)
        let f = try #require(second.forecasts[paris.id])
        #expect(f.current.temperature == 6.4)
        #expect(Date().timeIntervalSince(f.fetchedAt) > 500)   // known to be ten minutes old
    }

    @Test func remembersTheLastLocation() {
        let first = AppModel(defaults: defaults, cache: cache)
        first.current = Place(id: Place.currentLocationID, name: "Amsterdam", region: "Netherlands",
                              latitude: 52.37, longitude: 4.9, timeZoneID: "Europe/Amsterdam", isCurrentLocation: true)
        let second = AppModel(defaults: defaults, cache: cache)
        #expect(second.current?.name == "Amsterdam")
        #expect(second.places.first?.isCurrentLocation == true)
    }

    @Test func aDroppedPinIsNotWhereTheAppReopens() {
        let first = AppModel(defaults: defaults, cache: cache)
        first.saved = [paris]
        first.select(paris)
        first.inspect(latitude: 10, longitude: 10, nameIt: false)
        let second = AppModel(defaults: defaults, cache: cache)
        #expect(second.selected?.id == paris.id)
        #expect(second.pinned == nil)
    }

    @Test func removingAPlaceForgetsItsForecast() {
        cache.save(Fixtures.forecastJSON, for: paris.id)
        let model = AppModel(defaults: defaults, cache: cache)
        model.saved = [paris]
        model.remove(atOffsets: [0])
        #expect(cache.load(paris.id) == nil)
    }
}

struct UpcomingHoursTests {
    @Test func aKeptForecastStillStartsAtThePresentHour() throws {
        let (f, _) = try OpenMeteo.parseForecast(Fixtures.forecastJSON)
        // Pretend it is now just after midnight: the 23:00 hour is in the past.
        let now = Fixtures.date("2026-12-05 00:20")
        let upcoming = f.upcomingHours(now: now)
        #expect(f.time(upcoming[0].time) == "00:00")
    }

    @Test func forecastsWithoutATimelineUseTheirStrip() {
        let f = Fixtures.forecast()
        #expect(f.upcomingHours().count == f.hours.count)
    }
}
