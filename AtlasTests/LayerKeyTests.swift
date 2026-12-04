import Testing
@testable import Atlas

struct LayerKeyTests {
    @Test func cloudsNeedNoKey() {
        #expect(LayerKey.make(.clouds, units: .metric, dark: false) == nil)
    }

    @Test(arguments: [GlobeLayer.rain, .temperature, .wind])
    func marksRunLeftToRightWithinTheBar(layer: GlobeLayer) throws {
        let key = try #require(LayerKey.make(layer, units: .metric, dark: false))
        let positions = key.marks.map(\.position)
        #expect(positions.first == 0)
        #expect(positions.last == 1)
        #expect(positions == positions.sorted())
        #expect(key.colors.count >= 2)
    }

    @Test func temperatureFollowsTheReadersUnits() throws {
        #expect(try #require(LayerKey.make(.temperature, units: .metric, dark: false)).marks.map(\.text) == ["-10°", "10°", "30°"])
        #expect(try #require(LayerKey.make(.temperature, units: .imperial, dark: false)).marks.map(\.text) == ["14°", "50°", "86°"])
    }

    @Test func windFollowsTheReadersUnits() throws {
        let metric = try #require(LayerKey.make(.wind, units: .metric, dark: false)).marks.map(\.text)
        let imperial = try #require(LayerKey.make(.wind, units: .imperial, dark: false)).marks.map(\.text)
        #expect(metric == [Units.metric.windSpeed(10), Units.metric.windSpeed(50), Units.metric.windSpeed(90)])
        #expect(imperial != metric)
    }

    @Test func rainShowsSnowBesideTheBar() throws {
        let key = try #require(LayerKey.make(.rain, units: .metric, dark: true))
        #expect(key.swatch?.text == "Snow")
        #expect(key.marks.map(\.text) == ["Light", "Heavy"])
    }

    @Test func barColoursComeFromTheLayerRamp() throws {
        let key = try #require(LayerKey.make(.temperature, units: .metric, dark: false))
        let first = key.colors[0], expected = Ramp.temperature.rgb(-10)
        #expect(first.0 == expected.0 && first.1 == expected.1 && first.2 == expected.2)
    }
}
