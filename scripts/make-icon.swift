#!/usr/bin/env swift
// Draws the Atlas app icon from the bundled Natural Earth land: an orthographic globe in the
// atlas palette, ringed like a printed plate. Writes light, dark and tinted 1024 px PNGs.
//
//   swift scripts/make-icon.swift Atlas/Resources/land.geojson Atlas/Assets.xcassets/AppIcon.appiconset

import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

typealias RGB = (Double, Double, Double)
func hex(_ v: Int) -> RGB { (Double((v >> 16) & 255) / 255, Double((v >> 8) & 255) / 255, Double(v & 255) / 255) }
func mix(_ a: RGB, _ b: RGB, _ t: Double) -> RGB { (a.0 + (b.0 - a.0) * t, a.1 + (b.1 - a.1) * t, a.2 + (b.2 - a.2) * t) }

struct Style {
    let top: RGB, bottom: RGB, sea: RGB, land: RGB, coast: RGB, ink: RGB, ring: Double, graticule: Double
}
let light = Style(top: hex(0xE9EFF3), bottom: hex(0xD6E1E9), sea: hex(0xA9C2D4), land: hex(0xDCE4CF),
                  coast: hex(0x7F97A8), ink: hex(0x1F3442), ring: 0.75, graticule: 0.16)
let dark = Style(top: hex(0x15212A), bottom: hex(0x0B131A), sea: hex(0x1C3242), land: hex(0x3A4A40),
                 coast: hex(0x6A8496), ink: hex(0xE4EBEE), ring: 0.55, graticule: 0.12)

let args = CommandLine.arguments
guard args.count == 3 else { print("usage: make-icon.swift land.geojson outdir"); exit(1) }

// Land mask, equirectangular, 4096×2048.
let mw = 4096, mh = 2048
var mask = [UInt8](repeating: 0, count: mw * mh)
do {
    let json = try JSONSerialization.jsonObject(with: Data(contentsOf: URL(fileURLWithPath: args[1]))) as! [String: Any]
    let path = CGMutablePath()
    func ring(_ any: Any) {
        let pts = (any as? [[Double]] ?? []).map { CGPoint(x: ($0[0] + 180) / 360 * Double(mw), y: (90 - $0[1]) / 180 * Double(mh)) }
        if pts.count > 2 { path.addLines(between: pts); path.closeSubpath() }
    }
    for f in json["features"] as! [[String: Any]] {
        let g = f["geometry"] as! [String: Any]
        switch g["type"] as! String {
        case "Polygon": (g["coordinates"] as! [Any]).forEach(ring)
        case "MultiPolygon": (g["coordinates"] as! [Any]).forEach { ($0 as! [Any]).forEach(ring) }
        default: break
        }
    }
    mask.withUnsafeMutableBytes { buf in
        let ctx = CGContext(data: buf.baseAddress, width: mw, height: mh, bitsPerComponent: 8, bytesPerRow: mw,
                            space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)!
        ctx.translateBy(x: 0, y: CGFloat(mh)); ctx.scaleBy(x: 1, y: -1)
        ctx.addPath(path); ctx.setFillColor(gray: 1, alpha: 1); ctx.fillPath(using: .evenOdd)
    }
}
func land(_ lat: Double, _ lon: Double) -> Double {
    let x = min(mw - 1, max(0, Int((lon + 180) / 360 * Double(mw)))), y = min(mh - 1, max(0, Int((90 - lat) / 180 * Double(mh))))
    return Double(mask[y * mw + x]) / 255
}

// The view: the Atlantic with Europe and Africa, the way a school globe is first turned.
let lat0 = 28.0 * .pi / 180, lon0 = -18.0 * .pi / 180

func render(_ s: Style, size: Int = 2048) -> CGImage {
    let n = size
    var px = [UInt8](repeating: 0, count: n * n * 4)
    var landAt = [UInt8](repeating: 0, count: n * n)
    let c = Double(n) / 2, r = Double(n) * 0.355
    let ringR = Double(n) * 0.405, ringW = Double(n) * 0.0032
    for j in 0..<n {
        for i in 0..<n {
            let dx = (Double(i) + 0.5 - c), dy = (Double(j) + 0.5 - c)
            let t = Double(j) / Double(n)
            var col = mix(s.top, s.bottom, t)
            let d = (dx * dx + dy * dy).squareRoot()
            // The plate ring.
            let ringA = min(1, max(0, ringW - abs(d - ringR) + 0.5)) * s.ring
            if ringA > 0 { col = mix(col, s.ink, ringA) }
            // A soft shadow under the globe.
            if d > r && d < r * 1.04 { col = mix(col, s.top.0 > 0.5 ? s.ink : hex(0x000000), 0.08 * (1 - (d - r) / (r * 0.04))) }
            if d <= r + 1 {
                let x = dx / r, y = -dy / r
                let rho = min(1, (x * x + y * y).squareRoot())
                let cc = asin(rho)
                var lat = 0.0, lon = 0.0
                if rho > 0 {
                    lat = asin(cos(cc) * sin(lat0) + y * sin(cc) * cos(lat0) / rho)
                    lon = lon0 + atan2(x * sin(cc), rho * cos(lat0) * cos(cc) - y * sin(cc) * sin(lat0))
                } else { lat = lat0; lon = lon0 }
                let latD = lat * 180 / .pi
                var lonD = lon * 180 / .pi; if lonD > 180 { lonD -= 360 } else if lonD < -180 { lonD += 360 }
                let l = land(latD, lonD)
                landAt[j * n + i] = l > 0.5 ? 1 : 0
                var g = mix(s.sea, s.land, l)
                // Graticule every 30°, about two pixels wide on screen.
                let px1 = 1.0 / r * 180 / .pi / max(0.2, cos(cc))   // degrees per pixel, roughly
                let dLat = abs(latD - (latD / 30).rounded() * 30)
                let dLon = abs(lonD - (lonD / 30).rounded() * 30) * cos(lat)
                let line = max(0, 1 - min(dLat, dLon) / (px1 * 2.2))
                g = mix(g, s.ink, line * s.graticule)
                // Light from the upper left, with a gentle limb.
                let z = (max(0, 1 - x * x - y * y)).squareRoot()
                let lit = 0.80 + 0.20 * max(0, -0.45 * x + 0.55 * y + 0.70 * z)
                g = (g.0 * lit, g.1 * lit, g.2 * lit)
                let edge = min(1, max(0, r + 0.5 - d))
                col = mix(col, g, edge)
            }
            let k = (j * n + i) * 4
            px[k] = UInt8(min(255, col.0 * 255)); px[k + 1] = UInt8(min(255, col.1 * 255)); px[k + 2] = UInt8(min(255, col.2 * 255)); px[k + 3] = 255
        }
    }
    // Coastlines: darken pixels where land meets sea.
    var out = px
    for j in 1..<(n - 1) {
        for i in 1..<(n - 1) {
            let dx = Double(i) - c, dy = Double(j) - c
            guard dx * dx + dy * dy < (r - 2) * (r - 2) else { continue }
            func isLand(_ a: Int, _ b: Int) -> Bool { landAt[b * n + a] == 1 }
            let me = isLand(i, j)
            if me != isLand(i + 1, j) || me != isLand(i, j + 1) || me != isLand(i - 1, j) || me != isLand(i, j - 1) {
                let k = (j * n + i) * 4
                for ch in 0..<3 { out[k + ch] = UInt8(Double(out[k + ch]) * 0.35 + [s.coast.0, s.coast.1, s.coast.2][ch] * 255 * 0.65) }
            }
        }
    }
    let big = CGImage(width: n, height: n, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: n * 4,
                      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
                      provider: CGDataProvider(data: Data(out) as CFData)!, decode: nil, shouldInterpolate: true, intent: .defaultIntent)!
    let small = CGContext(data: nil, width: 1024, height: 1024, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                          bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
    small.interpolationQuality = .high
    small.draw(big, in: CGRect(x: 0, y: 0, width: 1024, height: 1024))
    return small.makeImage()!
}

func grayscale(_ img: CGImage) -> CGImage {
    let ctx = CGContext(data: nil, width: img.width, height: img.height, bitsPerComponent: 8, bytesPerRow: 0,
                        space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)!
    ctx.draw(img, in: CGRect(x: 0, y: 0, width: img.width, height: img.height))
    return ctx.makeImage()!
}

func write(_ img: CGImage, _ name: String) {
    let url = URL(fileURLWithPath: args[2]).appendingPathComponent(name)
    let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)!
    CGImageDestinationAddImage(dest, img, nil)
    CGImageDestinationFinalize(dest)
    print("wrote \(url.path)")
}

write(render(light), "AppIcon.png")
let night = render(dark)
write(night, "AppIcon-Dark.png")
write(grayscale(night), "AppIcon-Tinted.png")
