import CoreGraphics
import Foundation
import ImageIO
import Testing
@testable import Atlas

@Suite struct LocalFieldTests {
    let region = BaseMap.Region(south: 50, north: 54, west: 2, east: 8)

    /// A field whose temperature is the longitude and whose wind blows east at the latitude in km/h.
    private func field(rows: Int = 3, cols: Int = 4) -> LocalField {
        let pts = LocalField.points(region, rows: rows, cols: cols)
        let t = (0..<rows).map { i in (0..<cols).map { j in pts[i * cols + j].lon } }
        let u = (0..<rows).map { i in (0..<cols).map { j in pts[i * cols + j].lat } }
        let v = (0..<rows).map { _ in (0..<cols).map { _ in 0.0 } }
        return LocalField(region: region, rows: rows, cols: cols, temperature: t, u: u, v: v)
    }

    @Test func pointsRunFromTheSouthWestCornerToTheNorthEast() {
        let pts = LocalField.points(region, rows: 3, cols: 4)
        #expect(pts.count == 12)
        #expect(pts.first! == (50, 2))
        #expect(pts[3] == (50, 8))
        #expect(pts[4].lat == 52)
        #expect(pts.last! == (54, 8))
    }

    @Test func samplesBetweenPointsAndClampsOutside() {
        let f = field()
        #expect(abs(f.temperature(lat: 51, lon: 3) - 3) < 1e-9)
        #expect(abs(f.temperature(lat: 53.3, lon: 6.5) - 6.5) < 1e-9)
        #expect(f.temperature(lat: 60, lon: 20) == 8)   // past the north-east corner
        #expect(f.temperature(lat: 40, lon: -5) == 2)
        #expect(abs(f.wind(lat: 51, lon: 5).u - 51) < 1e-9)
    }

    @Test func parsesTemperatureAndWind() throws {
        let item = #"{"current":{"temperature_2m":7.5,"wind_speed_10m":20,"wind_direction_10m":270}}"#
        let data = Data("[\(Array(repeating: item, count: 6).joined(separator: ","))]".utf8)
        let f = try LocalField.parse(data, region: region, rows: 2, cols: 3)
        #expect(f.temperature(lat: 52, lon: 5) == 7.5)
        let w = f.wind(lat: 52, lon: 5)
        #expect(abs(w.u - 20) < 1e-9 && abs(w.v) < 1e-9)   // from the west, blowing east
        #expect(throws: (any Error).self) { try LocalField.parse(data, region: region, rows: 3, cols: 3) }
    }

    @Test func asksForEveryPointInOneRequest() throws {
        let url = LocalField.url(region, rows: 2, cols: 2)
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)!.queryItems!
        let lat = items.first { $0.name == "latitude" }!.value!
        #expect(lat == "50.000,50.000,54.000,54.000")
        #expect(items.first { $0.name == "current" }!.value!.contains("wind_direction_10m"))
    }

    @Test func cacheServesTheSameRegionForTenMinutes() async {
        let cache = LocalField.Cache()
        let t0 = Date(timeIntervalSince1970: 1_000_000)
        await cache.store(field(), now: t0)
        #expect(await cache.field(for: region, now: t0.addingTimeInterval(300)) != nil)
        #expect(await cache.field(for: region, now: t0.addingTimeInterval(700)) == nil)
        #expect(await cache.field(for: .init(south: 0, north: 1, west: 0, east: 1), now: t0) == nil)
    }

    @Test func temperaturePatchWarmsEastwardAndShowsLandStronger() throws {
        let f = field()
        let image = try #require(Overlays.temperaturePatch(f, size: 64))
        let r = try #require(Raster(data: try png(image), width: 64, height: 64, region: region))
        // Temperature here is the longitude: warmer (redder) toward the east.
        #expect(r.pixel(60, 32).r > r.pixel(3, 32).r)
        // 51.5° N 2.5° E is North Sea; 51.5° N 7.5° E is Germany.
        func at(_ lat: Double, _ lon: Double) -> Double {
            r.pixel(Int((lon - 2) / 6 * 64), Int((54 - lat) / 4 * 64)).a
        }
        #expect(at(53.5, 3) < 0.4)
        #expect(at(51.5, 7.5) > 0.5)
    }

    @Test func windPatchDrawsWhereItBlows() throws {
        // Calm in the south, a gale in the north.
        var f = field()
        f.u = f.u.map { row in row.map { $0 > 52 ? 70 : 0 } }
        let image = try #require(Overlays.windPatch(f, dark: false, size: 128))
        let r = try #require(Raster(data: try png(image), width: 128, height: 128, region: region))
        let north = (0..<128).map { r.pixel($0, 4).a }.max()!
        let south = (0..<128).map { r.pixel($0, 124).a }.max()!
        #expect(north > 0.3)
        #expect(south < 0.05)
    }

    @Test func regionalSeedsCoverTheRegionAtTheirSpacing() {
        let seeds = Overlays.streakSeeds(in: region, spacing: 0.5)
        #expect(seeds.count > 40)
        #expect(seeds.allSatisfy { $0.lat > 49.7 && $0.lat < 54.3 && $0.lon > 1.5 && $0.lon < 8.5 })
    }

    @Test func streaksScaleWithTheirStep() {
        let east: (Double, Double) -> (u: Double, v: Double) = { _, _ in (40, 0) }
        let world = Overlays.streamline(east, from: (52, 5), degreesPerKmh: 0.011)
        let close = Overlays.streamline(east, from: (52, 5), degreesPerKmh: 0.0011)
        let worldLength = world.last!.lon - 5, closeLength = close.last!.lon - 5
        #expect(abs(worldLength / closeLength - 10) < 0.01)
    }

    private func png(_ image: CGImage) throws -> Data {
        try #require(UIImageShim.png(image))
    }
}

/// PNG data for an image, to read it back through Raster.
enum UIImageShim {
    static func png(_ image: CGImage) -> Data? {
        let data = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(data, "public.png" as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(dest, image, nil)
        return CGImageDestinationFinalize(dest) ? data as Data : nil
    }
}

@MainActor @Suite struct CloseZoomTests {
    @Test func zoomsInToAViewAFewHundredKilometresWide() {
        // Height above the ground, in Earth radii (6371 km).
        #expect(Double(GlobeController.closestDistance - 1) * 6371 < 300)
    }

    @Test func nearPlaneNeverCutsTheGround() {
        for d in stride(from: GlobeController.closestDistance, through: GlobeController.farthestDistance, by: 0.01) {
            let near = GlobeController.nearPlane(for: d)
            #expect(near > 0)
            #expect(near < d - 1.0085)   // the highest shell, straight below
        }
    }

    @Test func pinchScalesTheHeightAboveTheGround() {
        #expect(abs(GlobeController.pinchDistance(start: 3, scale: 2) - 2) < 1e-6)
        #expect(abs(GlobeController.pinchDistance(start: 1.2, scale: 2) - 1.1) < 1e-6)
        #expect(GlobeController.pinchDistance(start: 1.1, scale: 100) == GlobeController.closestDistance)
        #expect(GlobeController.pinchDistance(start: 4, scale: 0.1) == GlobeController.farthestDistance)
    }

    @Test func detailRegionsShrinkWithTheView() {
        let close = GlobeController.detailRegion(latitude: 52, longitude: 5, halfSpan: 0.4)
        #expect(abs((close.north - close.south) - 0.8) < 1e-9)
        #expect(close.east - close.west > close.north - close.south)   // wider in longitude away from the equator
        let tiny = GlobeController.detailRegion(latitude: 0, longitude: 0, halfSpan: 0.01)
        #expect(abs(tiny.north - tiny.south - 0.5) < 1e-9)
    }

    @Test func landMaskFollowsTheCoast() {
        let r = BaseMap.Region(south: 51, north: 54, west: 3, east: 8)
        let mask = BaseMap.landMask(r, width: 100, height: 60)
        func at(_ lat: Double, _ lon: Double) -> UInt8 {
            mask[Int((54 - lat) / 3 * 60) * 100 + Int((lon - 3) / 5 * 100)]
        }
        #expect(at(53.5, 3.5) == 0)      // North Sea
        #expect(at(52.1, 5.1) > 127)     // Utrecht
        #expect(at(51.4, 7.5) > 127)     // Germany
    }
}

@Suite struct DetailMapTests {
    /// Pack rings the way scripts/pack-coastlines.py does.
    private func pack(_ layers: [[[(Float, Float)]]]) -> Data {
        var d = Data("ATL1".utf8)
        func u32(_ v: Int) { withUnsafeBytes(of: UInt32(v).littleEndian) { d.append(contentsOf: $0) } }
        u32(layers.count)
        for rings in layers {
            u32(rings.count)
            for ring in rings {
                u32(ring.count)
                for p in ring {
                    withUnsafeBytes(of: p.0.bitPattern.littleEndian) { d.append(contentsOf: $0) }
                    withUnsafeBytes(of: p.1.bitPattern.littleEndian) { d.append(contentsOf: $0) }
                }
            }
        }
        return d
    }

    @Test func readsThePackedFormat() throws {
        let square: [(Float, Float)] = [(0, 0), (1, 0), (1, 1), (0, 1)]
        let line: [(Float, Float)] = [(10, 50), (11, 51.5)]
        let map = try #require(DetailMap.parse(pack([[square], [line], []])))
        #expect(map.land.rings.count == 1 && map.land.rings[0].count == 4)
        #expect(map.borders.rings[0][1] == CGPoint(x: 11, y: 51.5))
        #expect(map.lakes.rings.isEmpty)
        #expect(map.land.boxes[0] == CGRect(x: 0, y: 0, width: 1, height: 1))
    }

    @Test func rejectsDamagedData() {
        #expect(DetailMap.parse(Data("NOPE".utf8)) == nil)
        let good = pack([[[(0, 0), (1, 1)]], [], []])
        #expect(DetailMap.parse(good.prefix(good.count - 3)) == nil)
    }

    @Test func picksOnlyTheRingsInARegion() throws {
        let map = try #require(DetailMap.parse(pack([[[(0, 0), (1, 0), (1, 1)], [(50, 50), (51, 50), (51, 51)]], [], []])))
        let near = map.land.rings(in: .init(south: 49, north: 52, west: 49, east: 52))
        #expect(near.count == 1 && near[0][0] == CGPoint(x: 50, y: 50))
    }

    @Test func bundledDataIsTheDetailedSet() throws {
        let map = try #require(DetailMap.shared)
        #expect(map.land.rings.reduce(0) { $0 + $1.count } > 300_000)
        #expect(!map.borders.rings.isEmpty && !map.lakes.rings.isEmpty)
    }

    @Test func closeUpShowsLakesAsWater() {
        // The IJsselmeer, missing from the 1:50m set, is water up close; Lelystad's polder is land.
        let r = BaseMap.Region(south: 52.3, north: 53.0, west: 5.0, east: 6.0)
        let mask = BaseMap.landMask(r, width: 200, height: 140)
        func at(_ lat: Double, _ lon: Double) -> UInt8 {
            mask[Int((53.0 - lat) / 0.7 * 140) * 200 + Int((lon - 5.0) / 1.0 * 200)]
        }
        #expect(at(52.75, 5.35) == 0)    // IJsselmeer
        #expect(at(52.45, 5.65) > 127)   // Flevoland
    }
}
