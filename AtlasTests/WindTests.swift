import Foundation
import Testing
@testable import Atlas

struct WindTests {
    private typealias W = OpenMeteo.WindGrid

    private func uniform(u: Double, v: Double) -> W {
        W(u: W.lats.map { _ in W.lons.map { _ in u } }, v: W.lats.map { _ in W.lons.map { _ in v } })
    }

    @Test func windFromTheWestBlowsEast() {
        let w = W.components(speed: 20, from: 270)
        #expect(abs(w.u - 20) < 1e-9)
        #expect(abs(w.v) < 1e-9)
        let north = W.components(speed: 10, from: 0)   // a north wind blows south
        #expect(abs(north.v + 10) < 1e-9)
    }

    @Test func parsesTheGrid() throws {
        let n = W.lats.count * W.lons.count
        let items = (0..<n).map { _ in #"{"current":{"wind_speed_10m":36,"wind_direction_10m":180}}"# }
        let grid = try OpenMeteo.parseWindGrid(Data("[\(items.joined(separator: ","))]".utf8))
        let s = grid.sample(lat: 52, lon: 5)
        #expect(abs(s.u) < 1e-6)
        #expect(abs(s.v - 36) < 1e-6)   // a south wind blows north
        #expect(throws: (any Error).self) { try OpenMeteo.parseWindGrid(Data("[]".utf8)) }
    }

    @Test func samplesBetweenPointsAndAcrossTheDateLine() {
        var g = uniform(u: 0, v: 0)
        let row = W.lats.firstIndex(of: 50)!, last = W.lons.count - 1
        g.u[row][last] = 10   // at 170°E
        g.u[row][0] = 30      // at 180°W
        #expect(abs(g.sample(lat: 50, lon: 175).u - 20) < 1e-9)
        #expect(abs(g.sample(lat: 50, lon: -185).u - 20) < 1e-9)
    }

    @Test func streaksFollowTheFlowAndGrowWithSpeed() {
        let slow = Overlays.streamline(uniform(u: 10, v: 0), from: (0, 0))
        let fast = Overlays.streamline(uniform(u: 40, v: 0), from: (0, 0))
        #expect(slow.last!.lon > 0)                          // eastward
        #expect(abs(slow.last!.lat) < 1e-9)
        #expect(fast.last!.lon > slow.last!.lon * 3.5)        // four times the speed, about four times as long
        #expect(Overlays.streamline(uniform(u: 1, v: 1), from: (0, 0)).count == 1)   // calm air: no streak
    }

    @Test func streaksWrapAtTheDateLineAndStopNearThePoles() {
        let east = Overlays.streamline(uniform(u: 60, v: 0), from: (0, 178))
        #expect(east.contains { $0.lon < 0 })
        let north = Overlays.streamline(uniform(u: 0, v: 80), from: (74, 0))
        #expect(north.allSatisfy { abs($0.lat) < 78 + 80 * 0.011 })
    }

    @Test func seedsAreTheSameEveryTime() {
        let a = Overlays.streakSeeds(), b = Overlays.streakSeeds()
        #expect(a.count == b.count && a.count > 1000)
        #expect(a.first!.lat == b.first!.lat && a.last!.lon == b.last!.lon)
    }

    @Test func drawsATexture() throws {
        let image = try #require(Overlays.windImage(uniform(u: 30, v: 10), dark: false, width: 512))
        #expect(image.width == 512 && image.height == 256)
    }
}
