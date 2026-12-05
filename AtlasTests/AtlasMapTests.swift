import CoreGraphics
import Foundation
import Testing
@testable import Atlas

@Suite struct ReliefTests {
    @Test func decodesSeaAndLand() {
        #expect(Relief.decode(127) == 0)
        #expect(Relief.decode(128) == 0)
        #expect(abs(Relief.decode(0) + 11000) < 1)
        #expect(abs(Relief.decode(255) - 8800) < 1)
        #expect(Relief.decode(60) < Relief.decode(100))
    }

    @Test func bundledWorldHasMountainsAndDeeps() throws {
        let world = try #require(Relief.world)
        #expect(world.sample(lat: 31, lon: 86) > 3500)      // Tibet
        #expect(world.sample(lat: 11.3, lon: 142.2) < -6000) // the Mariana Trench
        #expect(abs(world.sample(lat: 52.1, lon: 6.2)) < 120) // Zutphen
    }

    @Test func picksTileZoomForTheView() {
        let wide = Relief.tileZoom(for: .init(south: 40, north: 60, west: -10, east: 20), pixels: 1024)
        let close = Relief.tileZoom(for: .init(south: 51.8, north: 52.4, west: 5.8, east: 6.6), pixels: 1024)
        #expect(close > wide)
        #expect(Relief.tileRange(.init(south: 51.8, north: 52.4, west: 5.8, east: 6.6), zoom: close).count <= 30)
    }

    @Test func shadesSlopesFacingTheLight() {
        // A ridge running north–south: its west face is lit, its east face in shadow.
        var m = [Float](repeating: 0, count: 9 * 9)
        for y in 0..<9 { for x in 0..<9 { m[y * 9 + x] = Float(1000 - abs(x - 4) * 200) } }
        let f = HeightField(region: .init(south: 0, north: 1, west: 0, east: 1), width: 9, height: 9, metres: m)
        let s = Relief.hillshade(f, sea: false)
        #expect(s[4 * 9 + 2] > 0)
        #expect(s[4 * 9 + 6] < 0)
    }
}

@Suite struct CitiesTests {
    @Test func findsTownsAroundZutphen() throws {
        let cities = try #require(Cities.load())
        #expect(cities.all.count > 50_000)
        let near = cities.near(latitude: 52.14, longitude: 6.2, radius: 0.4, limit: 40).map { cities.all[Int($0)].name }
        #expect(near.contains("Zutphen"))
        #expect(near.contains("Deventer"))
        // Most important first.
        let pops = cities.near(latitude: 52.14, longitude: 6.2, radius: 0.4, limit: 40).map { cities.all[Int($0)].population }
        #expect(pops.first! >= pops.last!)
    }

    @Test func wideViewsNameTheBiggestFirst() throws {
        let cities = try #require(Cities.load())
        let world = cities.near(latitude: 30, longitude: 0, radius: 80, limit: 5)
        #expect(world.count == 5)
        #expect(world.allSatisfy { cities.all[Int($0)].population > 1_000_000 })
    }
}

@MainActor @Suite struct FlightTests {
    @Test func longWaysRiseOverTheGlobe() {
        let far = GlobeController.flightPeak(from: GlobeController.placeDistance, to: GlobeController.placeDistance, angle: 2.6)
        #expect(far == GlobeController.homeDistance)
        // Next door, fly straight.
        #expect(GlobeController.flightPeak(from: GlobeController.placeDistance, to: GlobeController.placeDistance, angle: 0.02) == nil)
        // Already high up: no need to rise.
        #expect(GlobeController.flightPeak(from: GlobeController.homeDistance, to: GlobeController.placeDistance, angle: 1) == nil)
    }

    @Test func zoomsInToAboutFortyKilometresEachWay() {
        let km = Double(GlobeController.closestDistance - 1) * 2 * tan(15 * .pi / 180) * 6371
        #expect(km > 60 && km < 100)
    }
}

@Suite struct NearbyWeatherTests {
    @Test func parsesOneOrManyPlaces() throws {
        let one = #"{"current":{"temperature_2m":5.2,"weather_code":3,"is_day":1}}"#
        let many = #"[{"current":{"temperature_2m":5.2,"weather_code":61,"is_day":0}},{"current":{"temperature_2m":-1,"weather_code":0,"is_day":1}}]"#
        #expect(try OpenMeteo.parseNow(Data(one.utf8)).count == 1)
        let both = try OpenMeteo.parseNow(Data(many.utf8))
        #expect(both.count == 2)
        #expect(both[0].condition.sky == .rain)
        #expect(both[1].temperature == -1)
    }
}

@Suite struct AppleMapTests {
    @Test func reprojectsMercatorRowsByLatitude() throws {
        // A source whose top half is black and bottom half white, in mercator. Mercator's middle row is
        // about 58° here, north of the region's middle latitude, so evenly by latitude the black is under half.
        let w = 8, h = 64
        var px = [UInt8](repeating: 255, count: w * h * 4)
        for y in 0..<(h / 2) { for x in 0..<w { let i = (y * w + x) * 4; px[i] = 0; px[i + 1] = 0; px[i + 2] = 0 } }
        let src = try #require(px.withUnsafeMutableBytes {
            CGContext(data: $0.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)?.makeImage()
        })
        let r = BaseMap.Region(south: 40, north: 70, west: 0, east: 10)
        let out = try #require(AppleMap.reproject(src, region: r, width: w, height: h, relief: nil))
        #expect(out.width == w && out.height == h)
        var data = [UInt8](repeating: 0, count: w * h * 4)
        data.withUnsafeMutableBytes { buf in
            let ctx = CGContext(data: buf.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
            ctx?.draw(out, in: CGRect(x: 0, y: 0, width: w, height: h))
        }
        let black = (0..<h).filter { data[$0 * w * 4] < 128 }.count
        #expect(black < h / 2 && black > h / 4)
    }
}
