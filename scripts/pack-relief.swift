// Builds Atlas/Resources/relief.png: the height of the land and depth of the sea for the whole world,
// 2048×1024 equirectangular, from the open Terrarium terrain tiles on AWS (SRTM, GMTED2010, ETOPO1).
//   swift scripts/pack-relief.swift Atlas/Resources/relief.png
//
// One byte per pixel, rows from the north. 0–127 is sea, deepest first; 128–255 is land, highest last.
// Square-root steps keep the shallows and lowlands fine: see `Relief.decode` in the app.
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

let zoom = 3, tiles = 1 << zoom, tileSize = 256
let width = 2048, height = 1024
let mercSize = tiles * tileSize

// Fetch and decode the tiles into one mercator height map.
var merc = [Float](repeating: 0, count: mercSize * mercSize)
for ty in 0..<tiles {
    for tx in 0..<tiles {
        let url = URL(string: "https://s3.amazonaws.com/elevation-tiles-prod/terrarium/\(zoom)/\(tx)/\(ty).png")!
        let data = try! Data(contentsOf: url)
        let src = CGImageSourceCreateWithData(data as CFData, nil)!
        let img = CGImageSourceCreateImageAtIndex(src, 0, nil)!
        var px = [UInt8](repeating: 0, count: tileSize * tileSize * 4)
        let ctx = CGContext(data: &px, width: tileSize, height: tileSize, bitsPerComponent: 8, bytesPerRow: tileSize * 4,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        ctx.draw(img, in: CGRect(x: 0, y: 0, width: tileSize, height: tileSize))
        for y in 0..<tileSize {
            for x in 0..<tileSize {
                let i = (y * tileSize + x) * 4
                let h = Float(px[i]) * 256 + Float(px[i + 1]) + Float(px[i + 2]) / 256 - 32768
                merc[(ty * tileSize + y) * mercSize + tx * tileSize + x] = h
            }
        }
    }
    print("row \(ty + 1)/\(tiles)")
}

func encode(_ h: Float) -> UInt8 {
    if h < 0 { return UInt8(max(0, 127 - Int((sqrt(min(-h, 11000) / 11000) * 127).rounded()))) }
    return UInt8(min(255, 128 + Int((sqrt(min(h, 8800) / 8800) * 127).rounded())))
}

var out = [UInt8](repeating: 0, count: width * height)
for y in 0..<height {
    let lat = 90 - (Double(y) + 0.5) / Double(height) * 180
    let clamped = min(max(lat, -85.05), 85.05) * .pi / 180
    let my = (1 - log(tan(clamped) + 1 / cos(clamped)) / .pi) / 2 * Double(mercSize)
    for x in 0..<width {
        let mx = (Double(x) + 0.5) / Double(width) * Double(mercSize)
        // Bilinear, wrapping across the date line.
        let x0 = Int(floor(mx - 0.5)), y0 = min(max(Int(floor(my - 0.5)), 0), mercSize - 2)
        let fx = Float(mx - 0.5 - Double(x0)), fy = Float(min(max(my - 0.5 - Double(y0), 0), 1))
        func at(_ xx: Int, _ yy: Int) -> Float { merc[yy * mercSize + ((xx % mercSize) + mercSize) % mercSize] }
        let h = (at(x0, y0) * (1 - fx) + at(x0 + 1, y0) * fx) * (1 - fy) + (at(x0, y0 + 1) * (1 - fx) + at(x0 + 1, y0 + 1) * fx) * fy
        out[y * width + x] = encode(h)
    }
}

let ctx = CGContext(data: &out, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width,
                    space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)!
let dest = CGImageDestinationCreateWithURL(URL(fileURLWithPath: CommandLine.arguments[1]) as CFURL, UTType.png.identifier as CFString, 1, nil)!
CGImageDestinationAddImage(dest, ctx.makeImage()!, nil)
CGImageDestinationFinalize(dest)
print("done")
