import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Keeps the finished world overlays (clouds, rain, temperature, wind) on disk while they are current,
/// so opening the app again shows the weather at once instead of fetching and drawing it all again.
struct LayerStore: Sendable {
    let directory: URL

    static let standard = LayerStore(directory: FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("layers", isDirectory: true))

    private func url(_ key: String) -> URL {
        directory.appendingPathComponent("\(key.filter { $0.isLetter || $0.isNumber || $0 == "-" }).png")
    }

    /// Kept with the time it was made, which is what decides when it is stale.
    func save(_ image: CGImage, as key: String, madeAt date: Date) {
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let data = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil) else { return }
        CGImageDestinationAddImage(dest, image, nil)
        guard CGImageDestinationFinalize(dest) else { return }
        let u = url(key)
        guard (try? (data as Data).write(to: u, options: .atomic)) != nil else { return }
        try? FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: u.path)
    }

    /// The kept overlay and when it was made, if younger than `maxAge`.
    func load(_ key: String, maxAge: TimeInterval, now: Date = .now) -> (image: CGImage, madeAt: Date)? {
        let u = url(key)
        guard let at = (try? FileManager.default.attributesOfItem(atPath: u.path))?[.modificationDate] as? Date,
              now.timeIntervalSince(at) < maxAge, now.timeIntervalSince(at) >= -60,
              let source = CGImageSourceCreateWithURL(u as CFURL, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, [kCGImageSourceShouldCacheImmediately: true] as CFDictionary)
        else { return nil }
        return (image, at)
    }
}
