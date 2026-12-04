import CoreGraphics
import Foundation
import Testing
import simd
@testable import Atlas

@Suite struct RampTests {
    @Test func clampsAndInterpolates() {
        let r = Ramp(stops: [(0, (0, 0, 0)), (10, (100, 200, 50))])
        #expect(r.rgb(-5) == (0, 0, 0))
        #expect(r.rgb(20) == (100, 200, 50))
        let mid = r.rgb(5)
        #expect(mid.0 == 50 && mid.1 == 100 && mid.2 == 25)
    }

    @Test func temperatureGetsWarmer() {
        // Red channel rises from cold to hot.
        #expect(Ramp.temperature.rgb(-15).0 < Ramp.temperature.rgb(30).0)
    }

    @Test func smoothstepShape() {
        #expect(smoothstep(0, 1, -1) == 0)
        #expect(smoothstep(0, 1, 2) == 1)
        #expect(smoothstep(0, 1, 0.5) == 0.5)
    }
}

@Suite struct RegionAndRasterTests {
    @Test func clampsAtTheMapEdges() {
        let r = BaseMap.Region(south: -95, north: 40, west: 170, east: 200).clamped
        #expect(r == BaseMap.Region(south: -90, north: 40, west: 170, east: 180))
    }

    @Test func worldPixelCentres() {
        let r = Raster(width: 360, height: 180)
        #expect(r.latitude(0) == 89.5)
        #expect(r.longitude(0) == -179.5)
        #expect(r.longitude(359) == 179.5)
    }

    @Test func regionalPixelCentres() {
        let r = Raster(width: 10, height: 10, region: .init(south: 50, north: 55, west: 0, east: 10))
        #expect(r.latitude(0) == 54.75)
        #expect(r.longitude(9) == 9.5)
    }

    @Test func storesPremultipliedAndReadsBack() {
        var r = Raster(width: 2, height: 1)
        r.set(1, 0, 200, 100, 50, alpha: 0.5)
        let p = r.pixel(1, 0)
        #expect(abs(p.r - 200) < 2 && abs(p.g - 100) < 2 && abs(p.b - 50) < 2)
        #expect(abs(p.a - 0.5) < 0.01)
        #expect(r.pixel(0, 0).a == 0)
        #expect(r.makeImage()?.width == 2)
    }
}

@Suite struct GlobeMathTests {
    @Test func positionsOnTheUnitSphere() {
        let p = GlobeController.position(0, 0)
        #expect(simd_distance(p, SIMD3(0, 0, 1)) < 1e-6)        // prime meridian faces +Z
        #expect(simd_distance(GlobeController.position(90, 0), SIMD3(0, 1, 0)) < 1e-6)
        #expect(simd_distance(GlobeController.position(0, 90), SIMD3(1, 0, 0)) < 1e-6)
        #expect(abs(simd_length(GlobeController.position(52.37, 4.9)) - 1) < 1e-6)
    }
}

@Suite struct BaseMapTests {
    @Test func drawsTheWorldWithALandMask() throws {
        let result = try #require(BaseMap.render(width: 1024))
        #expect(result.texture.width == 1024 && result.texture.height == 512)
        let w = BaseMap.Result.maskWidth, h = BaseMap.Result.maskHeight
        #expect(result.landMask.count == w * h)
        func land(_ lat: Double, _ lon: Double) -> Bool {
            let x = Int((lon + 180) / 360 * Double(w)), y = Int((90 - lat) / 180 * Double(h))
            return result.landMask[y * w + x] > 127
        }
        #expect(land(23, 10))        // Sahara
        #expect(land(-25, 134))      // Australia
        #expect(land(52.1, 5.3))     // Utrecht
        #expect(!land(0, -30))       // mid-Atlantic
        #expect(!land(-40, 90))      // Indian Ocean
    }

    @Test func drawsAPatch() throws {
        let image = try #require(BaseMap.renderPatch(.init(south: 50, north: 54, west: 3, east: 8), size: 256, palette: .dark))
        #expect(image.width == 256 && image.height == 256)
    }
}
