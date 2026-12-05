import Foundation
import Testing
@testable import Atlas

private func suite() -> UserDefaults {
    let name = "atlas-widget-tests-\(UUID().uuidString)"
    let d = UserDefaults(suiteName: name)!
    d.removePersistentDomain(forName: name)
    return d
}

private let paris = Place(id: UUID(), name: "Paris", region: "France", latitude: 48.86, longitude: 2.35, timeZoneID: "Europe/Paris")

struct SharedStoreTests {
    @Test func emptyUntilTheAppHasSaved() {
        #expect(SharedStore.load(from: suite()) == nil)
    }

    @Test func roundTrip() throws {
        let d = suite(), at = Fixtures.date("2026-12-05 08:00")
        SharedStore.save(.init(place: paris, units: .imperial, forecast: Fixtures.forecastJSON, fetchedAt: at), to: d)
        let s = try #require(SharedStore.load(from: d))
        #expect(s.place == paris)
        #expect(s.units == .imperial)
        #expect(s.forecast == Fixtures.forecastJSON)
        #expect(s.fetchedAt == at)
    }

    @Test func anotherPlaceWithoutAForecastClearsTheOldOne() throws {
        let d = suite()
        SharedStore.save(.init(place: paris, units: .metric, forecast: Fixtures.forecastJSON, fetchedAt: .now), to: d)
        var rome = paris; rome.id = UUID(); rome.name = "Rome"
        SharedStore.save(.init(place: rome, units: .metric, forecast: nil, fetchedAt: nil), to: d)
        let s = try #require(SharedStore.load(from: d))
        #expect(s.place.name == "Rome")
        #expect(s.forecast == nil && s.fetchedAt == nil)
    }

    @Test func aRecentAnswerIsUsedWithoutFetching() {
        let at = Fixtures.date("2026-12-05 08:00")
        let s = SharedStore.Snapshot(place: paris, units: .metric, forecast: Fixtures.forecastJSON, fetchedAt: at)
        #expect(SharedStore.isFresh(s, now: at.addingTimeInterval(10 * 60)))
        #expect(!SharedStore.isFresh(s, now: at.addingTimeInterval(20 * 60)))
        #expect(!SharedStore.isFresh(.init(place: paris, units: .metric, forecast: nil, fetchedAt: at), now: at))
    }

    @Test func aWidgetsAnswerIsKeptOnlyForThePlaceStillOnRecord() throws {
        let d = suite(), at = Fixtures.date("2026-12-05 08:00")
        SharedStore.save(.init(place: paris, units: .metric, forecast: nil, fetchedAt: nil), to: d)
        SharedStore.storeForecast(Fixtures.forecastJSON, fetchedAt: at, for: paris, to: d)
        #expect(try #require(SharedStore.load(from: d)).fetchedAt == at)
        // The app moved on to Rome while the widget was fetching Paris: Rome keeps its own (empty) record.
        var rome = paris; rome.id = UUID(); rome.name = "Rome"
        SharedStore.save(.init(place: rome, units: .metric, forecast: nil, fetchedAt: nil), to: d)
        SharedStore.storeForecast(Fixtures.forecastJSON, fetchedAt: at, for: paris, to: d)
        let s = try #require(SharedStore.load(from: d))
        #expect(s.place.name == "Rome" && s.forecast == nil)
    }
}

struct WidgetContentTests {
    @Test func laysOutTheForecast() {
        let f = Fixtures.forecast(hourly: Array(repeating: (3, 0), count: 24), days: [(9.4, 10), (8, 70)])
        let c = WidgetContent.make(f, place: paris, units: .metric, now: Fixtures.date("2026-12-04 12:20"))
        #expect(c.place == "Paris")
        #expect(c.temperature == "6°")
        #expect(c.condition == "Cloudy")
        #expect(c.highLow == "H 9°  L 2°")
        #expect(c.hours.map(\.label) == ["Now", "14:00", "16:00", "18:00", "20:00"])
        #expect(c.staleNote == nil)
        #expect(!c.summary.isEmpty)
    }

    @Test func oldForecastsSayWhenTheyAreFrom() {
        let f = Fixtures.forecast()   // fetched 12:00
        let c = WidgetContent.make(f, place: paris, units: .imperial, now: Fixtures.date("2026-12-04 13:30"))
        #expect(c.staleNote == "Updated 12:00")
        #expect(c.temperature == "43°")
    }
}

@MainActor
struct WidgetSharingTests {
    @Test func theAppSharesThePlaceOnScreenButNotAPin() throws {
        let shared = suite()
        let model = AppModel(defaults: suite(), cache: .temporary(), shared: shared)
        model.add(paris)
        model.select(model.saved[0])
        #expect(SharedStore.load(from: shared)?.place.name == "Paris")
        model.inspect(latitude: 10, longitude: 10, nameIt: false)
        if let pin = model.pinned { model.select(pin) }
        #expect(SharedStore.load(from: shared)?.place.name == "Paris")
        model.units = .imperial
        #expect(SharedStore.load(from: shared)?.units == .imperial)
    }

    @Test func testsKeepTheWidgetOutOfIt() {
        let model = AppModel(defaults: suite(), cache: .temporary())
        model.add(paris)
        model.select(model.saved[0])   // no shared store: nothing to write, nothing to crash
        #expect(model.selected?.name == "Paris")
    }
}
