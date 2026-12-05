import CoreGraphics
import Foundation
import Testing
@testable import Atlas

/// Open-Meteo counts every point of a request against a free daily allowance. These cover what keeps
/// Atlas from asking for the same points again: grids kept on disk, close-zoom fields reused nearby,
/// and backing off when the service says the allowance is spent.
@Suite struct GridCacheTests {
    let cache = GridCache(directory: FileManager.default.temporaryDirectory.appendingPathComponent("atlas-grids-\(UUID().uuidString)"))
    let t0 = Date(timeIntervalSince1970: 2_000_000_000)

    @Test func keepsAnAnswerForItsLifetime() {
        cache.save(Data("[1,2,3]".utf8), as: "temperature", at: t0)
        #expect(cache.load("temperature", maxAge: 3600, now: t0.addingTimeInterval(1800))?.data == Data("[1,2,3]".utf8))
        #expect(cache.load("temperature", maxAge: 3600, now: t0.addingTimeInterval(3700)) == nil)
        #expect(cache.load("wind", maxAge: 3600, now: t0) == nil)
    }

    @Test func fetchesOnlyWhenNothingFreshIsKept() async throws {
        var fetches = 0
        func get() async throws -> Data { fetches += 1; return Data("[\(fetches)]".utf8) }
        func parse(_ d: Data) throws -> [Int] { try JSONDecoder().decode([Int].self, from: d) }
        #expect(try await cache.value("g", maxAge: 600, now: t0, fetch: get, parse: parse) == [1])
        #expect(try await cache.value("g", maxAge: 600, now: t0.addingTimeInterval(300), fetch: get, parse: parse) == [1])
        #expect(fetches == 1)
        #expect(try await cache.value("g", maxAge: 600, now: t0.addingTimeInterval(900), fetch: get, parse: parse) == [2])
        #expect(fetches == 2)
    }

    @Test func neverKeepsAnAnswerThatDoesNotParse() async {
        func get() async throws -> Data { Data(#"{"reason":"Daily API request limit exceeded","error":true}"#.utf8) }
        func parse(_ d: Data) throws -> [Int] { try JSONDecoder().decode([Int].self, from: d) }
        await #expect(throws: (any Error).self) { try await cache.value("bad", maxAge: 600, now: t0, fetch: get, parse: parse) }
        #expect(cache.load("bad", maxAge: 600, now: t0) == nil)
    }

    @Test func tellsARefusalFromOtherFailures() throws {
        func response(_ status: Int) -> URLResponse {
            HTTPURLResponse(url: URL(string: "https://api.open-meteo.com")!, statusCode: status, httpVersion: nil, headerFields: nil)!
        }
        #expect(throws: OpenMeteo.Failure.rateLimited) { try OpenMeteo.check(response(429)) }
        #expect(throws: OpenMeteo.Failure.badResponse) { try OpenMeteo.check(response(500)) }
        try OpenMeteo.check(response(200))
        #expect(OpenMeteo.Failure.rateLimited.errorDescription != OpenMeteo.Failure.badResponse.errorDescription)
    }
}

@Suite struct FieldReuseTests {
    let region = BaseMap.Region(south: 50, north: 54, west: 2, east: 8)

    private func field(_ r: BaseMap.Region) -> LocalField {
        let row = Array(repeating: 5.0, count: 3)
        return LocalField(region: r, rows: 3, cols: 3, temperature: [row, row, row], u: [row, row, row], v: [row, row, row])
    }

    @Test func widensAroundTheSameCentreWithinTheMap() {
        let w = region.widened(by: 1.5)
        #expect(w == BaseMap.Region(south: 49, north: 55, west: 0.5, east: 9.5))
        #expect(w.covers(region))
        #expect(!region.covers(w))
        let edge = BaseMap.Region(south: 85, north: 89, west: 175, east: 179).widened(by: 2)
        #expect(edge.north == 89.9 && edge.east == 180)
    }

    @Test func aKeptFieldServesNearbyViewsAtAboutItsScale() async {
        let cache = LocalField.Cache()
        let t0 = Date(timeIntervalSince1970: 1_000_000)
        await cache.store(field(region.widened(by: LocalField.margin)), now: t0)
        // Panned a little way: still inside the wider field.
        let panned = BaseMap.Region(south: 50.5, north: 54.5, west: 2.6, east: 8.6)
        #expect(await cache.field(for: panned, now: t0.addingTimeInterval(60)) != nil)
        // Panned far: outside it.
        #expect(await cache.field(for: BaseMap.Region(south: 52, north: 56, west: 5, east: 11), now: t0) == nil)
        // Zoomed well in: the 11 × 11 grid would be too coarse, so fetch afresh.
        #expect(await cache.field(for: BaseMap.Region(south: 51.5, north: 52.5, west: 4.5, east: 5.5), now: t0) == nil)
        // Stale.
        #expect(await cache.field(for: panned, now: t0.addingTimeInterval(700)) == nil)
    }

    @Test func patchesDrawTheAskedRegionFromAWiderField() throws {
        let wide = field(region.widened(by: 1.5))
        let image = try #require(Overlays.temperaturePatch(wide, region: region, size: 32))
        #expect(image.width == 32 && image.height == 32)
        #expect(Overlays.windPatch(wide, region: region, dark: true, size: 64) != nil)
    }
}

@Suite struct PolarReliefTests {
    @Test func easesTheRepeatedRowsTowardTheirAverage() {
        // A grid whose every row runs 0…w-1, as the repeated top row of the bundled relief does near the pole.
        let w = 64, h = 32
        let metres = (0..<(w * h)).map { Float($0 % w) }
        let eased = Relief.easedAtPoles(metres, width: w, height: h)
        let mean = Float(w - 1) / 2
        // The top row (about 87° N) is flat at the row's average; the middle rows are untouched.
        #expect(eased[0..<w].allSatisfy { abs($0 - mean) < 1e-3 })
        #expect(Array(eased[(h / 2 * w)..<(h / 2 * w + w)]) == Array(metres[(h / 2 * w)..<(h / 2 * w + w)]))
    }

    @Test func shadingStaysGentleNearThePole() {
        // The world grid's own size: near the pole a column is only tens of metres wide, so a 40 m wiggle
        // along a row used to read as a cliff.
        let w = 2048, h = 1024
        let metres = (0..<(w * h)).map { i -> Float in i / w < 8 ? Float((i % 4) / 2 * 40) - 3000 : -3000 }
        let shade = Relief.hillshade(HeightField(region: .world, width: w, height: h, metres: metres), sea: true)
        #expect(shade[0..<(8 * w)].map(abs).max()! < 0.35)
    }
}
