import Foundation
import Testing
@testable import Atlas

@MainActor @Suite struct AppModelTests {
    let defaults: UserDefaults
    init() {
        defaults = UserDefaults(suiteName: "atlas.tests.\(UUID().uuidString)")!
    }

    func place(_ name: String, _ lat: Double, _ lon: Double) -> Place {
        Place(id: UUID(), name: name, region: nil, latitude: lat, longitude: lon, timeZoneID: nil)
    }

    @Test func addsAndSelects() {
        let model = AppModel(defaults: defaults)
        let oslo = place("Oslo", 59.91, 10.75)
        model.add(oslo)
        #expect(model.saved.map(\.name) == ["Oslo"])
        #expect(model.selected?.id == oslo.id)
    }

    @Test func doesNotAddTheSamePlaceTwice() {
        let model = AppModel(defaults: defaults)
        model.add(place("Oslo", 59.91, 10.75))
        model.add(place("Oslo again", 59.912, 10.751))
        #expect(model.saved.count == 1)
    }

    @Test func remembersPlacesAcrossLaunches() {
        let first = AppModel(defaults: defaults)
        first.add(place("Lima", -12.05, -77.04))
        first.add(place("Hobart", -42.88, 147.33))
        let second = AppModel(defaults: defaults)
        #expect(second.saved.map(\.name) == ["Lima", "Hobart"])
    }

    @Test func removingTheSelectedPlaceSelectsAnother() {
        let model = AppModel(defaults: defaults)
        let a = place("A", 10, 10), b = place("B", 20, 20)
        model.add(a); model.add(b)
        #expect(model.selected?.id == b.id)
        model.remove(atOffsets: [1])
        #expect(model.saved.map(\.name) == ["A"])
        #expect(model.selected?.id == a.id)
    }

    @Test func reorders() {
        let model = AppModel(defaults: defaults)
        ["A", "B", "C"].enumerated().forEach { model.add(place($0.element, Double($0.offset), 0)) }
        model.move(fromOffsets: [2], toOffset: 0)
        #expect(model.saved.map(\.name) == ["C", "A", "B"])
    }

    @Test func currentLocationComesFirst() {
        let model = AppModel(defaults: defaults)
        model.add(place("Oslo", 59.91, 10.75))
        model.current = Place(id: Place.currentLocationID, name: "Here", region: nil, latitude: 1, longitude: 1,
                              timeZoneID: nil, isCurrentLocation: true)
        #expect(model.places.first?.name == "Here")
        #expect(model.places.count == 2)
    }
}
