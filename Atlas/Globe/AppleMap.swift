import CoreGraphics
import MapKit
import UIKit

/// Apple Maps for close zoom: towns, roads, woods and water, drawn by MapKit in its muted style and laid
/// on the globe as a sharp patch, with the shaded relief brought out over it.
enum AppleMap {
    /// Below this many degrees of latitude in a patch, the globe switches from the drawn atlas map to Apple Maps.
    static let belowSpan = 5.0

    /// A map of `r`, `width` × `height` pixels in the globe's own (equirectangular) projection, for text
    /// drawn `scale` pixels to the point. Nil when MapKit can't draw it (offline, for example).
    @MainActor static func render(_ r: BaseMap.Region, width: Int, height: Int, scale: CGFloat, dark: Bool,
                                  relief: HeightField?) async -> CGImage? {
        let nw = MKMapPoint(CLLocationCoordinate2D(latitude: min(r.north, 85), longitude: r.west))
        let se = MKMapPoint(CLLocationCoordinate2D(latitude: max(r.south, -85), longitude: r.east))
        let rect = MKMapRect(x: nw.x, y: nw.y, width: se.x - nw.x, height: se.y - nw.y)
        guard rect.width > 0, rect.height > 0 else { return nil }
        // Mercator is taller than the patch away from the equator; ask for the same pixels per degree across.
        let srcH = max(Int((Double(width) * rect.height / rect.width).rounded()), 1)
        // MapKit draws at most about 4096 pixels on a side; drop the text scale to stay inside it.
        let fit = min(1, 4000 / Double(max(width, srcH)))
        let s = scale * fit

        let options = MKMapSnapshotter.Options()
        options.mapRect = rect
        options.size = CGSize(width: Double(width) * fit / s, height: Double(srcH) * fit / s)
        options.traitCollection = UITraitCollection { t in
            t.userInterfaceStyle = dark ? .dark : .light
            t.displayScale = s
        }
        let config = MKStandardMapConfiguration(elevationStyle: .flat, emphasisStyle: .muted)
        config.pointOfInterestFilter = .excludingAll
        config.showsTraffic = false
        options.preferredConfiguration = config

        guard let snapshot = try? await MKMapSnapshotter(options: options).start(),
              let source = snapshot.image.cgImage else { return nil }
        let reliefLayer = relief.flatMap { Relief.softLight($0, strength: dark ? 0.55 : 0.45) }
        return await Task.detached(priority: .userInitiated) {
            reproject(source, region: r, width: width, height: height, relief: reliefLayer)
        }.value
    }

    /// Mercator rows to equirectangular rows: each output row (a latitude) takes the snapshot row at that latitude.
    nonisolated static func reproject(_ source: CGImage, region r: BaseMap.Region, width: Int, height: Int,
                                      relief: CGImage?) -> CGImage? {
        let sw = width, sh = Int((Double(source.height) * Double(width) / Double(source.width)).rounded())
        var src = [UInt8](repeating: 0, count: sw * sh * 4)
        let space = CGColorSpaceCreateDeviceRGB(), info = CGImageAlphaInfo.premultipliedLast.rawValue
        let drawn: Bool = src.withUnsafeMutableBytes { buf in
            guard let ctx = CGContext(data: buf.baseAddress, width: sw, height: sh, bitsPerComponent: 8, bytesPerRow: sw * 4,
                                      space: space, bitmapInfo: info) else { return false }
            ctx.interpolationQuality = .high
            ctx.draw(source, in: CGRect(x: 0, y: 0, width: sw, height: sh))
            return true
        }
        guard drawn, sh > 1 else { return nil }
        let top = Relief.mercatorY(min(r.north, 85)), bottom = Relief.mercatorY(max(r.south, -85))
        var out = [UInt8](repeating: 0, count: width * height * 4)
        let rowBytes = width * 4
        src.withUnsafeBytes { s in
            out.withUnsafeMutableBytes { o in
                for y in 0..<height {
                    let lat = r.north - (Double(y) + 0.5) / Double(height) * (r.north - r.south)
                    let f = (Relief.mercatorY(lat) - top) / (bottom - top) * Double(sh) - 0.5
                    let row = min(max(Int(f.rounded()), 0), sh - 1)
                    // Bitmap memory runs from the top row down, in both buffers.
                    memcpy(o.baseAddress! + y * rowBytes, s.baseAddress! + row * rowBytes, rowBytes)
                }
            }
        }
        return out.withUnsafeMutableBytes { buf -> CGImage? in
            guard let ctx = CGContext(data: buf.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: rowBytes,
                                      space: space, bitmapInfo: info) else { return nil }
            // A little less colour, to sit with the printed-atlas globe around it.
            ctx.setBlendMode(.saturation)
            ctx.setFillColor(CGColor(gray: 0.5, alpha: 0.3))
            ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
            if let relief {
                ctx.interpolationQuality = .high
                ctx.setBlendMode(.softLight)
                ctx.draw(relief, in: CGRect(x: 0, y: 0, width: width, height: height))
            }
            return ctx.makeImage()
        }
    }
}
