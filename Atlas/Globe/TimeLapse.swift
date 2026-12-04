import CoreGraphics
import Foundation

/// The last few hours of clouds or rain, played as a loop on the globe.
///
/// Clouds come from geostationary satellites every ten minutes, so the loop covers the last three hours.
/// IMERG rain trails real time by several hours and the newest frame is not announced, so rain asks for
/// a wider window and keeps only the frames that came back with data.
struct TimeLapse {
    struct Frame { let time: Date; let image: CGImage }

    let layer: GlobeLayer
    let frames: [Frame]
    var index: Int

    /// Frames to ask for, oldest first.
    /// `latest` is the newest Meteosat scan, when known; clouds stop there so Europe never drops out.
    static func frameTimes(for layer: GlobeLayer, now: Date, latest: Date? = nil) -> [Date] {
        switch layer {
        case .clouds:
            // The newest full scan is about 20 minutes old; then every 20 minutes for three hours.
            let newest = min(now.addingTimeInterval(-20 * 60), latest ?? now.addingTimeInterval(-100 * 60))
            let end = floor(newest, to: 10 * 60)
            return (0..<10).reversed().map { end.addingTimeInterval(-Double($0) * 20 * 60) }
        case .rain:
            // Half-hourly from ten hours ago to four hours ago; the empty newest ones are dropped later.
            let end = floor(now.addingTimeInterval(-4 * 3600), to: 30 * 60)
            return (0..<13).reversed().map { end.addingTimeInterval(-Double($0) * 30 * 60) }
        case .temperature, .wind:
            return []
        }
    }

    /// The most frames a loop keeps.
    static func keep(for layer: GlobeLayer) -> Int { layer == .rain ? 8 : 10 }

    /// Whether a layer can be played back.
    static func supports(_ layer: GlobeLayer) -> Bool { !frameTimes(for: layer, now: .now).isEmpty }

    static func floor(_ date: Date, to step: TimeInterval) -> Date {
        Date(timeIntervalSince1970: (date.timeIntervalSince1970 / step).rounded(.down) * step)
    }

    /// Builds a loop from whatever frames arrived: in time order, the newest few, nil if too few to show motion.
    static func assemble(_ layer: GlobeLayer, _ arrived: [Frame]) -> TimeLapse? {
        let frames = Array(arrived.sorted { $0.time < $1.time }.suffix(keep(for: layer)))
        guard frames.count >= 3 else { return nil }
        return TimeLapse(layer: layer, frames: frames, index: 0)
    }

    var frame: Frame { frames[index] }
    var isLast: Bool { index == frames.count - 1 }
    /// How far along the loop is, 0 at the first frame and 1 at the last.
    var progress: Double { frames.count > 1 ? Double(index) / Double(frames.count - 1) : 1 }

    mutating func advance() { index = (index + 1) % frames.count }
    mutating func seek(_ fraction: Double) {
        index = min(frames.count - 1, max(0, Int((fraction * Double(frames.count - 1)).rounded())))
    }

    /// "21:40", or "Yesterday 23:30" when the frame falls on another day.
    func label(timeZone: TimeZone = .current, now: Date = .now) -> String {
        var cal = Calendar(identifier: .gregorian); cal.timeZone = timeZone
        let f = DateFormatter(); f.locale = Locale(identifier: "en_GB"); f.timeZone = timeZone; f.dateFormat = "HH:mm"
        let t = f.string(from: frame.time)
        return cal.isDate(frame.time, inSameDayAs: now) ? t : "Yesterday \(t)"
    }

    /// Fetch frames a few at a time; frames that fail or come back empty are skipped.
    static func load(_ layer: GlobeLayer, dark: Bool, now: Date = .now,
                     progress: @escaping @MainActor (Double) -> Void) async -> TimeLapse? {
        let size = (1024, 512)
        let latest = layer == .clouds ? await Overlays.meteosatLatest() : nil
        let times = frameTimes(for: layer, now: now, latest: latest)
        var arrived: [Frame] = []
        var done = 0
        await withTaskGroup(of: Frame?.self) { group in
            var next = 0
            func add() {
                guard next < times.count else { return }
                let t = times[next]; next += 1
                group.addTask {
                    let image: CGImage?
                    switch layer {
                    case .clouds: image = try? await Overlays.clouds(dark: dark, size: size, time: t)
                    case .rain: image = try? await Overlays.rain(dark: dark, size: size, time: t)
                    default: image = nil
                    }
                    return image.map { Frame(time: t, image: $0) }
                }
            }
            for _ in 0..<4 { add() }
            for await frame in group {
                if let frame { arrived.append(frame) }
                done += 1
                let p = Double(done) / Double(times.count)
                await progress(p)
                if Task.isCancelled { group.cancelAll(); break }
                add()
            }
        }
        return Task.isCancelled ? nil : assemble(layer, arrived)
    }
}
