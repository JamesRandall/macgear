// Draws the app icon's layers:  swiftc Tools/icon/draw.swift -o build/draw-icon && build/draw-icon
// (Apps/MacGear/Resources/AppIcon.icon/icon.json puts them together.)
import AppKit

let out = URL(fileURLWithPath: "Apps/MacGear/Resources/AppIcon.icon/Assets")
let size = 1024.0
func layer(_ name: String, _ draw: (CGContext) -> Void) {
    let c = CGContext(data: nil, width: Int(size), height: Int(size), bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    draw(c)
    try! NSBitmapImageRep(cgImage: c.makeImage()!).representation(using: .png, properties: [:])!.write(to: out.appendingPathComponent(name + ".png"))
}
func colour(_ r: Double, _ g: Double, _ b: Double, _ a: Double = 1) -> CGColor { CGColor(srgbRed: r, green: g, blue: b, alpha: a) }
func circle(_ c: CGContext, _ p: CGPoint, _ r: Double) { c.addEllipse(in: CGRect(x: p.x - r, y: p.y - r, width: r * 2, height: r * 2)) }
func rounded(_ c: CGContext, _ r: CGRect, _ k: Double) { c.addPath(CGPath(roundedRect: r, cornerWidth: k, cornerHeight: k, transform: nil)) }
func shade(_ c: CGContext, _ a: CGColor, _ b: CGColor, from: CGPoint, to: CGPoint) {
    c.drawLinearGradient(CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB)!, colors: [a, b] as CFArray, locations: [0, 1])!, start: from, end: to, options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
}

// A little screen, under the sea, in dots as large as the fish's.
let dot = 34.0
layer("screen") { c in
    let r = CGRect(x: 142, y: 306, width: 740, height: 560)
    c.saveGState(); rounded(c, r, 72); c.clip()
    shade(c, colour(0.36, 0.86, 0.95), colour(0.05, 0.20, 0.62), from: CGPoint(x: 0, y: r.maxY), to: CGPoint(x: 0, y: r.minY))
    // Light on the top of it, and weed at the bottom
    for (i, h) in [2, 1, 1, 3, 2, 1, 2, 4, 2, 1, 1, 2, 3, 1, 2, 2, 1, 3, 2, 1, 1, 2].enumerated() {
        c.setFillColor(colour(1, 1, 1, 0.30)); c.fill(CGRect(x: r.minX + Double(i) * dot, y: r.maxY - Double(h) * dot, width: dot, height: Double(h) * dot))
    }
    for (x, h) in [(1, 5), (2, 3), (4, 2), (15, 3), (16, 6), (18, 4), (19, 2)] {
        for y in 0..<h { c.setFillColor(colour(0.16, 0.78 - Double(h - y) * 0.03, 0.42)); c.fill(CGRect(x: r.minX + (Double(x) + (y % 3 == 1 ? 0.35 : 0)) * dot, y: r.minY + Double(y) * dot, width: dot, height: dot)) }
    }
    // The gaps between its dots
    c.setFillColor(colour(0, 0.05, 0.2, 0.13))
    for x in stride(from: r.minX, to: r.maxX, by: dot) { c.fill(CGRect(x: x, y: r.minY, width: 4, height: r.height)) }
    for y in stride(from: r.minY, to: r.maxY, by: dot) { c.fill(CGRect(x: r.minX, y: y, width: r.width, height: 4)) }
    c.restoreGState()
}

// A fish, too big for it.
layer("fish") { c in
    let rows = [
        "......rrrr........",
        ".....rrrrrr.......",
        "r...oooooooooo....",
        "rr.ooooooooooooo..",
        "rrroooloooowwwooo.",
        "rroooloolooowkwooo",
        "rrooooloooowwwoooo",
        "rroooloolooooooook",
        "rrryyyylyyyyyyyyy.",
        "rr.yyyyyyyyyyyyy..",
        "r...yyyyyyyyyy....",
        "......rr...rr.....",
    ]
    let inks: [Character: CGColor] = ["r": colour(0.80, 0.10, 0.18), "o": colour(0.97, 0.29, 0.27), "l": colour(1, 0.60, 0.42), "y": colour(1, 0.80, 0.44), "w": colour(1, 1, 1), "k": colour(0.10, 0.08, 0.14)]
    let s = 42.0
    for (y, row) in rows.enumerated() {
        for (x, k) in row.enumerated() {
            guard let ink = inks[k] else { continue }
            c.setFillColor(ink)
            // (A little over, so that there's no seam.)
            c.fill(CGRect(x: 200 + Double(x) * s, y: 802 - Double(y) * s, width: s + 0.5, height: s + 0.5))
        }
    }
}

// Red, green and blue: what every dot's made of, and some buttons.
layer("buttons") { c in
    for (i, (a, b)) in [(colour(1, 0.42, 0.42), colour(0.78, 0.09, 0.15)), (colour(0.42, 0.94, 0.58), colour(0.06, 0.56, 0.28)), (colour(0.45, 0.70, 1), colour(0.10, 0.33, 0.90))].enumerated() {
        let p = CGPoint(x: 332 + Double(i) * 180, y: 178), r = 62.0
        c.saveGState(); circle(c, p, r); c.clip()
        shade(c, a, b, from: CGPoint(x: p.x - 20, y: p.y + r), to: CGPoint(x: p.x + 20, y: p.y - r))
        c.restoreGState()
    }
}
