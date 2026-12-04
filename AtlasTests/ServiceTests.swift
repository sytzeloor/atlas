import Foundation
import Testing
@testable import Atlas

@Suite struct OpenMeteoParsingTests {
    @Test func parsesAForecast() throws {
        let (f, tz) = try OpenMeteo.parseForecast(Fixtures.forecastJSON)
        #expect(tz == "Europe/Amsterdam")
        #expect(f.timeZone.identifier == "Europe/Amsterdam")
        #expect(f.current.temperature == 6.4)
        #expect(f.current.condition.code == 3)
        #expect(!f.current.condition.isDay)
        #expect(f.nowcast.count == 3)
        #expect(f.nowcast[1].precipitation == 0)            // null becomes dry
        #expect(f.nowcast[2].precipitation == 0.3)
        #expect(f.hours.count == 2)                          // the hour without a temperature is skipped
        #expect(f.hours[1].precipitationProbability == 55)
        #expect(f.days.count == 2)
        #expect(f.days[1].high == 8.2)
        #expect(f.time(f.days[0].sunrise!) == "08:35")
        #expect(f.time(f.hours[0].time) == "23:00")
    }

    @Test func rejectsGarbage() {
        #expect(throws: (any Error).self) { try OpenMeteo.parseForecast(Data("{}".utf8)) }
    }

    @Test func parsesSearchResults() throws {
        let json = """
        {"results": [
          {"name": "Utrecht", "latitude": 52.09, "longitude": 5.12, "country": "Netherlands", "admin1": "Utrecht", "timezone": "Europe/Amsterdam"},
          {"name": "Paris", "latitude": 48.85, "longitude": 2.35, "country": "France", "admin1": "Île-de-France", "timezone": "Europe/Paris"}
        ]}
        """
        let places = try OpenMeteo.parseSearch(Data(json.utf8))
        #expect(places.map(\.name) == ["Utrecht", "Paris"])
        #expect(places[0].region == "Netherlands")            // a province with the same name is left out
        #expect(places[1].region == "Île-de-France, France")
        #expect(places[1].timeZoneID == "Europe/Paris")
    }

    @Test func emptySearch() throws {
        #expect(try OpenMeteo.parseSearch(Data("{}".utf8)).isEmpty)
    }

    @Test func parsesTheTemperatureGrid() throws {
        let n = OpenMeteo.Grid.lats.count * OpenMeteo.Grid.lons.count
        let items = (0..<n).map { #"{"current":{"temperature_2m":\#($0 / OpenMeteo.Grid.lons.count)}}"# }
        let grid = try OpenMeteo.parseGrid(Data("[\(items.joined(separator: ","))]".utf8))
        #expect(grid.values.count == OpenMeteo.Grid.lats.count)
        #expect(grid.values[3][7] == 3)
        #expect(throws: (any Error).self) { try OpenMeteo.parseGrid(Data("[]".utf8)) }
    }
}

@Suite struct GridTests {
    let grid: OpenMeteo.Grid = {
        // Temperature equals latitude; easy to check interpolation against.
        OpenMeteo.Grid(values: OpenMeteo.Grid.lats.map { lat in OpenMeteo.Grid.lons.map { _ in lat } })
    }()

    @Test func samplesOnTheGrid() {
        #expect(grid.sample(lat: 30, lon: 45) == 30)
    }

    @Test func interpolatesBetweenRows() {
        #expect(abs(grid.sample(lat: 37.5, lon: 10) - 37.5) < 1e-9)
    }

    @Test func clampsBeyondTheGridAndWrapsLongitude() {
        #expect(grid.sample(lat: 89, lon: 0) == 75)
        #expect(grid.sample(lat: -89, lon: 0) == -75)
        #expect(grid.sample(lat: 10, lon: 179) == grid.sample(lat: 10, lon: -181))
    }

    @Test func longitudeWrapBlendsBothEdges() {
        var g = OpenMeteo.Grid(values: OpenMeteo.Grid.lats.map { _ in OpenMeteo.Grid.lons.map { _ in 0 } })
        let last = OpenMeteo.Grid.lons.count - 1
        for i in g.values.indices { g.values[i][last] = 10 }   // the 165°E column
        #expect(abs(g.sample(lat: 0, lon: 172.5) - 5) < 1e-9)   // halfway to 180° = -180° (value 0)
    }
}
