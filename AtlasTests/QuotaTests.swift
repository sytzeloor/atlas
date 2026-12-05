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

    @Test func anOlderAnswerStandsInWhenFetchingFails() async throws {
        cache.save(Data("[7]".utf8), as: "old", at: t0)
        func refuse() async throws -> Data { throw OpenMeteo.Failure.rateLimited }
        func parse(_ d: Data) throws -> [Int] { try JSONDecoder().decode([Int].self, from: d) }
        let later = t0.addingTimeInterval(5 * 3600)
        let kept = try await cache.dated("old", maxAge: 3600, staleUpTo: 86400, now: later, fetch: refuse, parse: parse)
        #expect(kept.value == [7] && kept.fetchedAt == t0)
        // Without leave to use old answers, or past the limit, the failure comes through.
        await #expect(throws: OpenMeteo.Failure.rateLimited) {
            try await cache.dated("old", maxAge: 3600, now: later, fetch: refuse, parse: parse)
        }
        await #expect(throws: OpenMeteo.Failure.rateLimited) {
            try await cache.dated("old", maxAge: 3600, staleUpTo: 86400, now: t0.addingTimeInterval(90_000), fetch: refuse, parse: parse)
        }
    }

    @Test func aFreshFetchIsDatedNow() async throws {
        func get() async throws -> Data { Data("[1]".utf8) }
        func parse(_ d: Data) throws -> [Int] { try JSONDecoder().decode([Int].self, from: d) }
        let got = try await cache.dated("new", maxAge: 600, staleUpTo: 86400, now: t0, fetch: get, parse: parse)
        #expect(got.fetchedAt == t0)
    }

    @Test @MainActor func onlyGridsOlderThanARefreshAreCalledOld() {
        #expect(!AppModel.isOld(t0.addingTimeInterval(-50 * 60), now: t0))
        #expect(AppModel.isOld(t0.addingTimeInterval(-3 * 3600), now: t0))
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

/// Wedges between the satellites' views are bridged from the cloud on either side.
struct CoverageGapTests {
    @Test func bridgesAGapBetweenTwoValues() {
        var row: [Double?] = [0.2, nil, nil, nil, 0.6]
        Overlays.bridgeGaps(&row, width: 5, height: 1, wraps: false)
        let filled = row.map { $0! }
        #expect(filled.first == 0.2 && filled.last == 0.6)
        #expect(zip(filled, filled.dropFirst()).allSatisfy { $0 < $1 })   // eases steadily across
        #expect(abs(filled[2] - 0.4) < 1e-9)
    }

    @Test func leavesOpenEndsAndLongGapsEmpty() {
        var row: [Double?] = [nil, 0.5, nil, nil, nil, nil, 0.5, nil]
        Overlays.bridgeGaps(&row, width: 8, height: 1, wraps: false, maxGap: 3)
        #expect(row[0] == nil && row[7] == nil)                       // touches the edge
        #expect(row[2] == nil && row[5] == nil)                       // four wide, more than three
    }

    @Test func wrapsAroundTheWorld() {
        var row: [Double?] = [nil, 0.3, 0.3, 0.3, 0.9, nil]
        Overlays.bridgeGaps(&row, width: 6, height: 1, wraps: true)
        #expect(row[5] != nil && row[0] != nil)
        #expect(row[5]! > 0.3 && row[5]! < 0.9 && row[0]! < row[5]!)  // from 0.9 back round to 0.3
    }

    @Test func rowsWithNoDataStayEmpty() {
        var grid: [Double?] = [nil, nil, nil, 0.1, nil, 0.1]
        Overlays.bridgeGaps(&grid, width: 3, height: 2, wraps: true)
        #expect(grid[0...2].allSatisfy { $0 == nil })
        #expect(grid[4] == 0.1)
    }
}

/// The last close-up map is kept on disk to show at once on the next launch.
struct PatchStoreTests {
    private func store() -> PatchStore {
        PatchStore(directory: FileManager.default.temporaryDirectory.appendingPathComponent("atlas-patches-\(UUID().uuidString)"))
    }

    private func picture() -> CGImage {
        var r = Raster(width: 40, height: 20)
        for y in 0..<20 { for x in 0..<40 { r.set(x, y, x < 20 ? 200 : 30, 120, 60, alpha: 1) } }
        return r.makeImage()!
    }

    @Test func keepsThePictureRegionAndKind() throws {
        let s = store()
        let region = BaseMap.Region(south: 51.9, north: 52.8, west: 4.1, east: 5.7)
        s.save(picture(), region: region, street: true, tag: "light-v3")
        let kept = try #require(s.load(tag: "light-v3"))
        #expect(kept.region == region && kept.street)
        #expect(kept.image.width == 40 && kept.image.height == 20)
    }

    @Test func eachAppearanceKeepsItsOwn() {
        let s = store()
        s.save(picture(), region: .init(south: 0, north: 1, west: 0, east: 1), street: false, tag: "light-v3")
        #expect(s.load(tag: "dark-v3") == nil)
        #expect(s.load(tag: "light-v2") == nil)
    }
}

/// World overlays are kept on disk while current, so a relaunch shows the weather at once.
struct LayerStoreTests {
    private func store() -> LayerStore {
        LayerStore(directory: FileManager.default.temporaryDirectory.appendingPathComponent("atlas-layers-\(UUID().uuidString)"))
    }

    private func overlay() -> CGImage {
        var r = Raster(width: 32, height: 16)
        for y in 0..<16 { for x in 0..<32 where x > 10 { r.set(x, y, 250, 250, 252, alpha: 0.6) } }
        return r.makeImage()!
    }

    @Test func keepsItWhileFreshWithItsTimeAndTransparency() throws {
        let s = store(), made = Date(timeIntervalSince1970: 2_000_000_000)
        s.save(overlay(), as: "clouds-false", madeAt: made)
        let kept = try #require(s.load("clouds-false", maxAge: 600, now: made.addingTimeInterval(300)))
        #expect(abs(kept.madeAt.timeIntervalSince(made)) < 1)
        let png = try #require(UIImageShim.png(kept.image))
        let r = try #require(Raster(data: png, width: 32, height: 16))
        #expect(r.pixel(2, 8).a == 0)                       // clear where there was no cloud
        #expect(abs(r.pixel(20, 8).a - 0.6) < 0.02)         // and see-through cloud kept as it was
    }

    @Test func dropsItOnceStaleOrForAnotherKey() {
        let s = store(), made = Date(timeIntervalSince1970: 2_000_000_000)
        s.save(overlay(), as: "rain-true", madeAt: made)
        #expect(s.load("rain-true", maxAge: 600, now: made.addingTimeInterval(700)) == nil)
        #expect(s.load("rain-false", maxAge: 600, now: made) == nil)
    }
}
