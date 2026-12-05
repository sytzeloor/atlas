import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Keeps the last sharp close-up map on disk, so opening the app where it was left shows it at once
/// instead of the coarse world map stretched up close while a new one is drawn (which takes seconds,
/// relief tiles and all).
struct PatchStore: Sendable {
    let directory: URL

    static let standard = PatchStore(directory: FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("patches", isDirectory: true))

    struct Entry {
        let image: CGImage
        let region: BaseMap.Region
        let street: Bool
    }

    private struct Info: Codable {
        let south, north, west, east: Double
        let street: Bool
    }

    /// Kept per tag: light and dark mode each have their own map.
    private func urls(_ tag: String) -> (image: URL, info: URL) {
        let safe = tag.filter { $0.isLetter || $0.isNumber || $0 == "-" }
        return (directory.appendingPathComponent("\(safe).jpg"), directory.appendingPathComponent("\(safe).json"))
    }

    func save(_ image: CGImage, region: BaseMap.Region, street: Bool, tag: String) {
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let u = urls(tag)
        let data = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil) else { return }
        CGImageDestinationAddImage(dest, image, [kCGImageDestinationLossyCompressionQuality: 0.85] as CFDictionary)
        guard CGImageDestinationFinalize(dest),
              let info = try? JSONEncoder().encode(Info(south: region.south, north: region.north, west: region.west,
                                                        east: region.east, street: street)) else { return }
        // The picture first, so a half-written pair never names a picture that isn't there yet.
        try? (data as Data).write(to: u.image, options: .atomic)
        try? info.write(to: u.info, options: .atomic)
    }

    func load(tag: String) -> Entry? {
        let u = urls(tag)
        guard let infoData = try? Data(contentsOf: u.info),
              let info = try? JSONDecoder().decode(Info.self, from: infoData),
              let source = CGImageSourceCreateWithURL(u.image as CFURL, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, [kCGImageSourceShouldCacheImmediately: true] as CFDictionary)
        else { return nil }
        return Entry(image: image, region: .init(south: info.south, north: info.north, west: info.west, east: info.east),
                     street: info.street)
    }
}
