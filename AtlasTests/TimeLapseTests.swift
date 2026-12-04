import CoreGraphics
import Foundation
import Testing
@testable import Atlas

struct TimeLapseTests {
    private let now = Fixtures.date("2026-12-05 00:13", TimeZone(identifier: "UTC")!)

    private func image() -> CGImage { Raster(width: 2, height: 1).makeImage()! }
    private func frames(_ minutes: [Double]) -> [TimeLapse.Frame] {
        minutes.map { .init(time: now.addingTimeInterval($0 * 60), image: image()) }
    }

    private let utc = TimeZone(identifier: "UTC")!

    @Test func cloudFramesCoverThreeHoursOnTheTenMinuteScans() {
        let t = TimeLapse.frameTimes(for: .clouds, now: now, latest: now)
        #expect(t.count == 10)
        #expect(t == t.sorted())
        #expect(t.last == Fixtures.date("2026-12-04 23:50", utc))
        #expect(t.last!.timeIntervalSince(t.first!) == 3 * 3600)
        #expect(t.allSatisfy { Int($0.timeIntervalSince1970) % 600 == 0 })
    }

    @Test func cloudFramesStopAtTheNewestMeteosatScan() {
        let latest = Fixtures.date("2026-12-04 22:45", utc)
        #expect(TimeLapse.frameTimes(for: .clouds, now: now, latest: latest).last == Fixtures.date("2026-12-04 22:40", utc))
        // Unknown: assume Meteosat's usual delay.
        #expect(TimeLapse.frameTimes(for: .clouds, now: now).last == Fixtures.date("2026-12-04 22:30", utc))
    }

    @Test func rainAsksFromTenHoursToFourHoursAgoOnTheHalfHour() {
        let t = TimeLapse.frameTimes(for: .rain, now: now)
        #expect(t.count == 13)
        #expect(t.last == Fixtures.date("2026-12-04 20:00", TimeZone(identifier: "UTC")!))
        #expect(t.first == Fixtures.date("2026-12-04 14:00", TimeZone(identifier: "UTC")!))
        #expect(t.allSatisfy { Int($0.timeIntervalSince1970) % 1800 == 0 })
    }

    @Test func modelLayersHaveNoLoop() {
        #expect(!TimeLapse.supports(.temperature))
        #expect(!TimeLapse.supports(.wind))
        #expect(TimeLapse.supports(.clouds) && TimeLapse.supports(.rain))
    }

    @Test func assemblesInTimeOrderKeepingTheNewest() throws {
        // Out of order, as they arrive from parallel requests; rain keeps the newest eight.
        let loop = try #require(TimeLapse.assemble(.rain, frames([-30, -300, -60, -270, -90, -240, -120, -210, -150, -180])))
        #expect(loop.frames.count == 8)
        #expect(loop.frames.map(\.time) == loop.frames.map(\.time).sorted())
        #expect(loop.frames.first?.time == now.addingTimeInterval(-240 * 60))
        #expect(loop.index == 0)
    }

    @Test func tooFewFramesMakeNoLoop() {
        #expect(TimeLapse.assemble(.clouds, frames([-20, -40])) == nil)
        #expect(TimeLapse.assemble(.clouds, frames([-20, -40, -60])) != nil)
    }

    @Test func advanceWrapsAndSeekSnapsToAFrame() throws {
        var loop = try #require(TimeLapse.assemble(.clouds, frames([-60, -40, -20, 0, 20])))
        #expect(loop.progress == 0)
        for _ in 0..<4 { loop.advance() }
        #expect(loop.isLast && loop.progress == 1)
        loop.advance()
        #expect(loop.index == 0)
        loop.seek(0.6); #expect(loop.index == 2)
        loop.seek(-1); #expect(loop.index == 0)
        loop.seek(5); #expect(loop.index == 4)
    }

    @Test func labelsShowTheLocalTimeAndYesterday() throws {
        let utc = TimeZone(identifier: "UTC")!
        var loop = try #require(TimeLapse.assemble(.clouds, frames([-23, -3, 7])))
        #expect(loop.label(timeZone: utc, now: now) == "Yesterday 23:50")
        loop.seek(1)
        #expect(loop.label(timeZone: utc, now: now) == "00:20")
        #expect(loop.label(timeZone: TimeZone(identifier: "Europe/Amsterdam")!, now: now) == "01:20")
    }

    @Test func pastFramesAskForTheirTime() {
        let url = Overlays.wms("https://example.org/wms", layers: "x", size: (4, 2), time: now)
        #expect(url.absoluteString.contains("TIME=2026-12-05T00:13:00Z"))
        #expect(!Overlays.wms("https://example.org/wms", layers: "x", size: (4, 2)).absoluteString.contains("TIME"))
    }

    @Test func anEmptyRasterHasNoData() {
        var r = Raster(width: 3, height: 2)
        #expect(!r.hasData)
        r.set(2, 1, 10, 10, 10, alpha: 0.5)
        #expect(r.hasData)
    }
}

struct MeteosatTimeTests {
    private let utc = TimeZone(identifier: "UTC")!

    @Test func readsTheNewestTimeFromCapabilities() {
        let xml = #"<Layer><Name>ir108</Name><Dimension name="time" default="2026-12-04T22:45:00Z" units="ISO8601" nearestValue="1">2020-09-01T00:00:00.000Z/2026-12-04T22:45:00.000Z/PT15M</Dimension></Layer>"#
        #expect(Overlays.latestTime(inCapabilities: xml) == Fixtures.date("2026-12-04 22:45", utc))
        let ms = xml.replacingOccurrences(of: #"default="2026-12-04T22:45:00Z""#, with: #"default="2026-12-04T22:45:00.000Z""#)
        #expect(Overlays.latestTime(inCapabilities: ms) == Fixtures.date("2026-12-04 22:45", utc))
        #expect(Overlays.latestTime(inCapabilities: "<Layer/>") == nil)
    }

    @Test func aGivenTimeIsKept() async {
        let t = Fixtures.date("2026-12-04 21:10", utc)
        #expect(await Overlays.meteosatTime(for: t) == t)
    }

    @Test func theClockForgetsAfterFiveMinutes() async {
        let clock = Overlays.MeteosatClock()
        let t = Fixtures.date("2026-12-04 22:45", utc), at = Fixtures.date("2026-12-04 23:00", utc)
        #expect(await clock.cached(now: at) == nil)
        await clock.store(t, now: at)
        #expect(await clock.cached(now: at.addingTimeInterval(240)) == t)
        #expect(await clock.cached(now: at.addingTimeInterval(301)) == nil)
    }
}
