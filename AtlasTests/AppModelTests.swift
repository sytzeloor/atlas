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
        let model = AppModel(defaults: defaults, cache: .temporary())
        let oslo = place("Oslo", 59.91, 10.75)
        model.add(oslo)
        #expect(model.saved.map(\.name) == ["Oslo"])
        #expect(model.selected?.id == oslo.id)
    }

    @Test func doesNotAddTheSamePlaceTwice() {
        let model = AppModel(defaults: defaults, cache: .temporary())
        model.add(place("Oslo", 59.91, 10.75))
        model.add(place("Oslo again", 59.912, 10.751))
        #expect(model.saved.count == 1)
    }

    @Test func remembersPlacesAcrossLaunches() {
        let first = AppModel(defaults: defaults, cache: .temporary())
        first.add(place("Lima", -12.05, -77.04))
        first.add(place("Hobart", -42.88, 147.33))
        let second = AppModel(defaults: defaults, cache: .temporary())
        #expect(second.saved.map(\.name) == ["Lima", "Hobart"])
    }

    @Test func removingTheSelectedPlaceSelectsAnother() {
        let model = AppModel(defaults: defaults, cache: .temporary())
        let a = place("A", 10, 10), b = place("B", 20, 20)
        model.add(a); model.add(b)
        #expect(model.selected?.id == b.id)
        model.remove(atOffsets: [1])
        #expect(model.saved.map(\.name) == ["A"])
        #expect(model.selected?.id == a.id)
    }

    @Test func reorders() {
        let model = AppModel(defaults: defaults, cache: .temporary())
        ["A", "B", "C"].enumerated().forEach { model.add(place($0.element, Double($0.offset), 0)) }
        model.move(fromOffsets: [2], toOffset: 0)
        #expect(model.saved.map(\.name) == ["C", "A", "B"])
    }

    @Test func currentLocationComesFirst() {
        let model = AppModel(defaults: defaults, cache: .temporary())
        model.add(place("Oslo", 59.91, 10.75))
        model.current = Place(id: Place.currentLocationID, name: "Here", region: nil, latitude: 1, longitude: 1,
                              timeZoneID: nil, isCurrentLocation: true)
        #expect(model.places.first?.name == "Here")
        #expect(model.places.count == 2)
    }
}

@MainActor @Suite struct PinTests {
    let defaults = UserDefaults(suiteName: "atlas.tests.\(UUID().uuidString)")!

    @Test func coordinateNames() {
        #expect(Place.coordinateName(latitude: 52.3676, longitude: 4.9041) == "52.37° N, 4.90° E")
        #expect(Place.coordinateName(latitude: -33.8688, longitude: -70.5) == "33.87° S, 70.50° W")
    }

    @Test func inspectingDropsAPinAndSelectsIt() {
        let model = AppModel(defaults: defaults, cache: .temporary())
        model.inspect(latitude: 10, longitude: 20, nameIt: false)
        #expect(model.pinned?.isPin == true)
        #expect(model.selected?.id == Place.pinID)
        #expect(model.places.last?.id == Place.pinID)
        #expect(model.saved.isEmpty)
        // Another tap moves the same pin.
        model.inspect(latitude: -5, longitude: 30, nameIt: false)
        #expect(model.places.filter(\.isPin).count == 1)
        #expect(model.pinned?.latitude == -5)
    }

    @Test func keepingThePinSavesItAsANewPlace() {
        let model = AppModel(defaults: defaults, cache: .temporary())
        model.inspect(latitude: 10, longitude: 20, nameIt: false)
        model.keepPin()
        #expect(model.pinned == nil)
        #expect(model.saved.count == 1)
        #expect(model.saved[0].isPin == false)
        #expect(model.saved[0].latitude == 10)
        #expect(model.selected?.id == model.saved[0].id)
    }

    @Test func droppingThePinSelectsAnotherPlace() {
        let model = AppModel(defaults: defaults, cache: .temporary())
        let oslo = Place(id: UUID(), name: "Oslo", region: nil, latitude: 59.9, longitude: 10.7, timeZoneID: nil)
        model.add(oslo)
        model.inspect(latitude: 10, longitude: 20, nameIt: false)
        model.dropPin()
        #expect(model.pinned == nil)
        #expect(model.selected?.id == oslo.id)
    }

    @Test func pinsAreNotPersisted() {
        let model = AppModel(defaults: defaults, cache: .temporary())
        model.inspect(latitude: 10, longitude: 20, nameIt: false)
        #expect(AppModel(defaults: defaults, cache: .temporary()).places.isEmpty)
    }
}

@MainActor @Suite struct PlaceSteppingTests {
    let defaults = UserDefaults(suiteName: "atlas.tests.\(UUID().uuidString)")!

    @Test func stepsThroughPlacesRoundTheList() {
        let model = AppModel(defaults: defaults, cache: .temporary())
        let names = ["Oslo", "Lima", "Pune"]
        for (i, n) in names.enumerated() {
            model.add(Place(id: UUID(), name: n, region: nil, latitude: Double(i * 10), longitude: Double(i * 20), timeZoneID: nil))
        }
        #expect(model.selected?.name == "Pune")
        model.selectAdjacent(1)
        #expect(model.selected?.name == "Oslo")
        model.selectAdjacent(1)
        #expect(model.selected?.name == "Lima")
        model.selectAdjacent(-1)
        model.selectAdjacent(-1)
        #expect(model.selected?.name == "Pune")
    }

    @Test func steppingWithNoPlacesDoesNothing() {
        let model = AppModel(defaults: defaults, cache: .temporary())
        model.selectAdjacent(1)
        #expect(model.selected == nil)
    }

    @Test func trimmingMemoryKeepsThePlaces() {
        let model = AppModel(defaults: defaults, cache: .temporary())
        model.add(Place(id: UUID(), name: "Oslo", region: nil, latitude: 59.9, longitude: 10.7, timeZoneID: nil))
        model.trimMemory()
        #expect(model.saved.map(\.name) == ["Oslo"])
        #expect(model.selected?.name == "Oslo")
    }
}
