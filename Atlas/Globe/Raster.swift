import CoreGraphics
import Foundation
import UIKit

/// A plain RGBA8 pixel buffer (premultiplied alpha) for building equirectangular textures.
struct Raster {
    let width: Int
    let height: Int
    /// The area the buffer covers; the whole world unless it is a close-zoom patch.
    let region: BaseMap.Region
    var pixels: [UInt8]

    init(width: Int, height: Int, region: BaseMap.Region = .world) {
        self.width = width; self.height = height; self.region = region
        pixels = [UInt8](repeating: 0, count: width * height * 4)
    }

    /// Decode an image and resample it to the given size.
    init?(data: Data, width: Int, height: Int, region: BaseMap.Region = .world) {
        guard let image = UIImage(data: data)?.cgImage else { return nil }
        self.init(width: width, height: height, region: region)
        let ok: Bool = pixels.withUnsafeMutableBytes { buf in
            guard let ctx = CGContext(data: buf.baseAddress, width: width, height: height, bitsPerComponent: 8,
                                      bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            ctx.interpolationQuality = .medium
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        if !ok { return nil }
    }

    @inline(__always) func pixel(_ x: Int, _ y: Int) -> (r: Double, g: Double, b: Double, a: Double) {
        let i = (y * width + x) * 4
        let a = Double(pixels[i + 3])
        guard a > 0 else { return (0, 0, 0, 0) }
        let k = 255 / a   // un-premultiply
        return (Double(pixels[i]) * k, Double(pixels[i + 1]) * k, Double(pixels[i + 2]) * k, a / 255)
    }

    /// Write a colour (0–255 components) at an alpha of 0–1.
    @inline(__always) mutating func set(_ x: Int, _ y: Int, _ r: Double, _ g: Double, _ b: Double, alpha: Double) {
        let i = (y * width + x) * 4
        let a = min(max(alpha, 0), 1)
        pixels[i] = UInt8(min(r * a, 255)); pixels[i + 1] = UInt8(min(g * a, 255))
        pixels[i + 2] = UInt8(min(b * a, 255)); pixels[i + 3] = UInt8(a * 255)
    }

    /// Whether any pixel is drawn at all.
    var hasData: Bool { stride(from: 3, to: pixels.count, by: 4).contains { pixels[$0] > 0 } }

    func makeImage() -> CGImage? {
        let data = Data(pixels) as CFData
        guard let provider = CGDataProvider(data: data) else { return nil }
        return CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4,
                       space: CGColorSpaceCreateDeviceRGB(),
                       bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                       provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    }

    @inline(__always) func latitude(_ y: Int) -> Double {
        region.north - (Double(y) + 0.5) / Double(height) * (region.north - region.south)
    }
    @inline(__always) func longitude(_ x: Int) -> Double {
        region.west + (Double(x) + 0.5) / Double(width) * (region.east - region.west)
    }
}
