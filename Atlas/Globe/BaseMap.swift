import CoreGraphics
import Foundation

/// Draws the printed-atlas base map (sea, graticule, sage land, coastlines, borders)
/// as an equirectangular texture from bundled Natural Earth data (public domain).
enum BaseMap {
    struct Result {
        let texture: CGImage
        /// 1440×720 land mask, 255 = land. Used to tint the temperature layer.
        let landMask: [UInt8]
        static let maskWidth = 1440, maskHeight = 720
    }

    static func render(width: Int = 4096, palette: MapPalette = .light) -> Result? {
        let height = width / 2
        let land = loadRings("land")
        let borders = loadRings("borders")

        func path(_ rings: [[CGPoint]], w: Int, h: Int, close: Bool) -> CGPath {
            let p = CGMutablePath()
            for ring in rings where ring.count > 1 {
                let pts = ring.map { CGPoint(x: ($0.x + 180) / 360 * CGFloat(w), y: (90 - $0.y) / 180 * CGFloat(h)) }
                p.addLines(between: pts)
                if close { p.closeSubpath() }
            }
            return p
        }

        // Texture. Drawn in top-left coordinates (y down), so north ends up at the top of the image.
        guard let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.translateBy(x: 0, y: CGFloat(height)); ctx.scaleBy(x: 1, y: -1)
        ctx.setShouldAntialias(true)
        let s = CGFloat(width) / 4096

        ctx.setFillColor(rgb(palette.sea)); ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))

        ctx.setStrokeColor(rgb(palette.ink, palette.graticule)); ctx.setLineWidth(1.6 * s)
        for lon in stride(from: -180.0, through: 180.0, by: 15) {
            let x = CGFloat((lon + 180) / 360) * CGFloat(width)
            ctx.move(to: CGPoint(x: x, y: 0)); ctx.addLine(to: CGPoint(x: x, y: CGFloat(height)))
        }
        for lat in stride(from: -75.0, through: 75.0, by: 15) {
            let y = CGFloat((90 - lat) / 180) * CGFloat(height)
            ctx.move(to: CGPoint(x: 0, y: y)); ctx.addLine(to: CGPoint(x: CGFloat(width), y: y))
        }
        ctx.strokePath()

        let landPath = path(land, w: width, h: height, close: true)
        ctx.addPath(landPath); ctx.setFillColor(rgb(palette.land)); ctx.fillPath(using: .evenOdd)

        ctx.addPath(path(borders, w: width, h: height, close: false))
        ctx.setStrokeColor(rgb(palette.ink, palette.borders)); ctx.setLineWidth(1.3 * s); ctx.strokePath()

        ctx.addPath(landPath)
        ctx.setStrokeColor(rgb(palette.coast)); ctx.setLineWidth(2.0 * s); ctx.setLineJoin(.round); ctx.strokePath()

        guard let texture = ctx.makeImage() else { return nil }

        // Land mask.
        let mw = Result.maskWidth, mh = Result.maskHeight
        var mask = [UInt8](repeating: 0, count: mw * mh)
        mask.withUnsafeMutableBytes { buf in
            guard let m = CGContext(data: buf.baseAddress, width: mw, height: mh, bitsPerComponent: 8, bytesPerRow: mw,
                                    space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return }
            m.translateBy(x: 0, y: CGFloat(mh)); m.scaleBy(x: 1, y: -1)
            m.addPath(path(land, w: mw, h: mh, close: true)); m.setFillColor(gray: 1, alpha: 1); m.fillPath(using: .evenOdd)
        }
        // CGContext memory rows run top to bottom for this flipped drawing, matching Raster rows.
        return Result(texture: texture, landMask: mask)
    }

    private static func rgb(_ c: (UInt8, UInt8, UInt8), _ a: CGFloat = 1) -> CGColor {
        CGColor(srgbRed: CGFloat(c.0) / 255, green: CGFloat(c.1) / 255, blue: CGFloat(c.2) / 255, alpha: a)
    }

    /// Every ring or line of a GeoJSON file, as (lon, lat) points.
    private static func loadRings(_ name: String) -> [[CGPoint]] {
        guard let url = Bundle.main.url(forResource: name, withExtension: "geojson"),
              let data = try? Data(contentsOf: url),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let features = json["features"] as? [[String: Any]] else { return [] }

        func ring(_ any: Any) -> [CGPoint] {
            (any as? [[Double]] ?? []).compactMap { $0.count >= 2 ? CGPoint(x: $0[0], y: $0[1]) : nil }
        }
        var out: [[CGPoint]] = []
        for f in features {
            guard let g = f["geometry"] as? [String: Any], let type = g["type"] as? String, let coords = g["coordinates"] else { continue }
            switch type {
            case "Polygon", "MultiLineString":
                for r in coords as? [Any] ?? [] { out.append(ring(r)) }
            case "MultiPolygon":
                for poly in coords as? [Any] ?? [] { for r in poly as? [Any] ?? [] { out.append(ring(r)) } }
            case "LineString":
                out.append(ring(coords))
            default: break
            }
        }
        return out
    }
}
