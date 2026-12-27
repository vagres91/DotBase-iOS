import UIKit

/// Random cover for songs with no cover: shapes in their own colour mix, like DotBase on the computer (src/gencover.js).
/// Seeded by the song, so a song keeps the same cover, but every song gets a different one.
/// Songs that have a cover never use this.
enum GenCover {
    private static let cache: NSCache<NSString, UIImage> = {
        let c = NSCache<NSString, UIImage>()
        c.countLimit = 300
        return c
    }()

    static func cached(_ key: String) -> UIImage? { cache.object(forKey: key as NSString) }

    static func image(_ key: String, size: CGFloat = 512) async -> UIImage {
        if let c = cached(key) { return c }
        let img = await Task.detached(priority: .userInitiated) { render(key, size: size) }.value
        cache.setObject(img, forKey: key as NSString)
        return img
    }

    // MARK: - Random numbers (FNV-1a seed + mulberry32)

    private struct RNG {
        var a: UInt32
        init(_ s: String) {
            var h: UInt32 = 2166136261
            for u in s.unicodeScalars { h ^= u.value; h = h &* 16777619 }
            a = h
        }
        mutating func next() -> Double {
            a = a &+ 0x6D2B79F5
            var t = (a ^ (a >> 15)) &* (1 | a)
            t = (t &+ ((t ^ (t >> 7)) &* (61 | t))) ^ t
            return Double(t ^ (t >> 14)) / 4294967296
        }
        mutating func int(_ n: Int) -> Int { min(n - 1, Int(next() * Double(n))) }
    }

    private struct HSL { var h, s, l: Double }

    private static func color(_ c: HSL, _ alpha: Double = 1) -> CGColor {
        let s = c.s / 100, l = c.l / 100
        let k = { (n: Double) -> Double in (n + c.h / 30).truncatingRemainder(dividingBy: 12) }
        let a = s * min(l, 1 - l)
        let f = { (n: Double) -> CGFloat in CGFloat(l - a * max(-1, min(k(n) - 3, 9 - k(n), 1))) }
        return UIColor(red: f(0), green: f(8), blue: f(4), alpha: CGFloat(alpha)).cgColor
    }

    // MARK: - Drawing (on a 100 × 100 canvas, scaled)

    static func render(_ key: String, size: CGFloat) -> UIImage {
        var r = RNG(key.isEmpty ? "DotBase" : key)
        let base = r.next() * 360
        let schemes: [[Double]] = [[0, 30, -30, 60], [0, 180, 150, 30], [0, 120, 240, 60], [0, 150, 210, -20], [0, 90, 180, 270], [0, 40, 200, 160]]
        let sc = schemes[r.int(schemes.count)]
        let cols = sc.map { d in HSL(h: (base + d + (r.next() * 16 - 8) + 720).truncatingRemainder(dividingBy: 360), s: 55 + r.next() * 35, l: 42 + r.next() * 26) }
        let bg0 = HSL(h: cols[0].h, s: 45 + r.next() * 30, l: 12 + r.next() * 12)
        let bg1 = HSL(h: cols[1].h, s: 45 + r.next() * 30, l: 20 + r.next() * 14)
        let dirs: [(CGPoint, CGPoint)] = [(.init(x: 0, y: 0), .init(x: 100, y: 100)), (.init(x: 100, y: 0), .init(x: 0, y: 100)),
                                         (.init(x: 0, y: 0), .init(x: 0, y: 100)), (.init(x: 0, y: 0), .init(x: 100, y: 0))]
        let dir = dirs[r.int(4)]

        let fmt = UIGraphicsImageRendererFormat()
        fmt.scale = 1
        fmt.opaque = true
        return UIGraphicsImageRenderer(size: CGSize(width: size, height: size), format: fmt).image { ctx in
            let g = ctx.cgContext
            g.scaleBy(x: size / 100, y: size / 100)
            if let grad = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: [color(bg0), color(bg1)] as CFArray, locations: [0, 1]) {
                g.drawLinearGradient(grad, start: dir.0, end: dir.1, options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
            }
            var rr = r
            drawShapes(g, &rr, cols)
        }
    }

    private static func drawShapes(_ g: CGContext, _ r: inout RNG, _ cols: [HSL]) {
        func pick() -> HSL { cols[r.int(cols.count)] }
        func op() -> Double { 0.55 + r.next() * 0.4 }
        func circle(_ x: Double, _ y: Double, _ rad: Double, _ c: CGColor) {
            g.setFillColor(c); g.fillEllipse(in: CGRect(x: x - rad, y: y - rad, width: rad * 2, height: rad * 2))
        }
        func ring(_ x: Double, _ y: Double, _ rad: Double, _ w: Double, _ c: CGColor) {
            g.setStrokeColor(c); g.setLineWidth(w); g.strokeEllipse(in: CGRect(x: x - rad, y: y - rad, width: rad * 2, height: rad * 2))
        }
        switch r.int(5) {
        case 0: // bubbles
            for _ in 0..<(5 + r.int(5)) {
                let x = r.next() * 100, y = r.next() * 100, rad = 10 + r.next() * 32
                circle(x, y, rad, color(pick(), op()))
            }
        case 1: // rings
            let cx = 20 + r.next() * 60, cy = 20 + r.next() * 60, k = 4 + r.int(4), w = 4 + r.next() * 6
            for i in stride(from: k, to: 0, by: -1) { ring(cx, cy, Double(i) * (w + 4), w, color(pick(), op())) }
            let x = r.next() * 100, y = r.next() * 100, rad = 6 + r.next() * 10
            circle(x, y, rad, color(pick()))
        case 2: // stripes
            let ang = Double(r.int(4)) * 45 + (r.next() < 0.5 ? 0 : 22.5), k = 4 + r.int(4)
            g.saveGState()
            g.translateBy(x: 50, y: 50); g.rotate(by: CGFloat(ang * .pi / 180)); g.translateBy(x: -50, y: -50)
            for i in 0..<k {
                let y = -60 + Double(i) * (220 / Double(k)) + r.next() * 8, h = 8 + r.next() * (180 / Double(k))
                g.setFillColor(color(pick(), op())); g.fill(CGRect(x: -60, y: y, width: 220, height: h))
            }
            g.restoreGState()
            let x = 25 + r.next() * 50, y = 25 + r.next() * 50, rad = 10 + r.next() * 16
            circle(x, y, rad, color(pick()))
        case 3: // squares and triangles
            for _ in 0..<(4 + r.int(5)) {
                let x = r.next() * 100, y = r.next() * 100, s = 14 + r.next() * 36, rot = r.next() * 90
                let square = r.next() < 0.5
                g.saveGState()
                g.translateBy(x: x, y: y); g.rotate(by: CGFloat(rot * .pi / 180))
                let path: CGPath
                if square {
                    let rx = r.next() < 0.3 ? s / 6 : 0
                    path = CGPath(roundedRect: CGRect(x: -s / 2, y: -s / 2, width: s, height: s), cornerWidth: rx, cornerHeight: rx, transform: nil)
                } else {
                    let p = CGMutablePath()
                    p.move(to: CGPoint(x: 0, y: -s / 1.6)); p.addLine(to: CGPoint(x: s / 1.8, y: s / 2.6)); p.addLine(to: CGPoint(x: -s / 1.8, y: s / 2.6)); p.closeSubpath()
                    path = p
                }
                g.setFillColor(color(pick(), op())); g.addPath(path); g.fillPath()
                g.restoreGState()
            }
        default: // a big quarter circle, arcs and dots
            let c = pick()
            let x = r.next() < 0.5 ? 0.0 : 100.0, y = r.next() < 0.5 ? 0.0 : 100.0, rad = 55 + r.next() * 25
            circle(x, y, rad, color(c, op()))
            for _ in 0..<(2 + r.int(3)) {
                let cx = r.next() * 100, cy = r.next() * 100, rr = 14 + r.next() * 26
                let a0 = r.next() * .pi * 2, a1 = a0 + .pi * (0.6 + r.next())
                let col = color(pick()), w = 5 + r.next() * 7, o = op()
                g.setStrokeColor(col.copy(alpha: CGFloat(o)) ?? col); g.setLineWidth(w); g.setLineCap(.round)
                g.addArc(center: CGPoint(x: cx, y: cy), radius: rr, startAngle: a0, endAngle: a1, clockwise: false)
                g.strokePath()
            }
            for _ in 0..<(3 + r.int(5)) {
                let x = r.next() * 100, y = r.next() * 100, rad = 3 + r.next() * 7
                circle(x, y, rad, color(pick()))
            }
        }
    }
}
