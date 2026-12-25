// app_icons.swift <the app's icon.png> <asset catalog folder> <bundle's icons folder> [only these ids]
// Draws the icons Settings offers for the Home Screen: the glowing mark in other colours (from the app's own icon), and the
// mark as a plain shape in styles of their own. Nothing here comes from a console maker.
import AppKit
import CoreImage

typealias Draw = (CGContext) -> Void
struct Icon { let id, title, group: String; let make: () -> CGImage }

let S = 1024, F = CGFloat(S), full = CGRect(x: 0, y: 0, width: 1024, height: 1024)
let srgb = CGColorSpace(name: CGColorSpace.sRGB)!
func rgb(_ hex: Int, _ alpha: CGFloat = 1) -> CGColor {
    CGColor(colorSpace: srgb, components: [CGFloat(hex >> 16 & 255) / 255, CGFloat(hex >> 8 & 255) / 255, CGFloat(hex & 255) / 255, alpha])!
}

// A picture drawn with y down, as the mark's points are given.
func picture(_ opaque: Bool = true, _ draw: Draw) -> CGImage {
    let c = CGContext(data: nil, width: S, height: S, bitsPerComponent: 8, bytesPerRow: S * 4, space: srgb,
                      bitmapInfo: (opaque ? CGImageAlphaInfo.noneSkipLast : .premultipliedLast).rawValue)!
    c.interpolationQuality = .high
    c.translateBy(x: 0, y: F); c.scaleBy(x: 1, y: -1)
    draw(c)
    return c.makeImage()!
}
func put(_ image: CGImage, _ c: CGContext, _ r: CGRect = full) {
    c.saveGState(); c.translateBy(x: r.minX, y: r.maxY); c.scaleBy(x: 1, y: -1)
    c.draw(image, in: CGRect(origin: .zero, size: r.size)); c.restoreGState()
}

// ---- the mark ----
func curve(_ path: CGMutablePath, _ points: [CGPoint]) {  // through the points, from where the path is
    let p = [path.currentPoint] + points
    for i in 0..<p.count - 1 {
        let a = p[max(i - 1, 0)], b = p[i], d = p[i + 1], e = p[min(i + 2, p.count - 1)]
        path.addCurve(to: d, control1: CGPoint(x: b.x + (d.x - a.x) / 6, y: b.y + (d.y - a.y) / 6),
                      control2: CGPoint(x: d.x - (e.x - b.x) / 6, y: d.y - (e.y - b.y) / 6))
    }
}
func P(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x, y: y) }
let backBand: CGPath = {
    let p = CGMutablePath(); p.move(to: P(58, 306)); p.addLine(to: P(380, 304)); p.addQuadCurve(to: P(412, 318), control: P(398, 304))
    p.addLine(to: P(975, 870)); curve(p, [P(1050, 935), P(1145, 976)]); p.addLine(to: P(865, 962))
    curve(p, [P(806, 952), P(765, 925)]); p.addLine(to: P(232, 397)); curve(p, [P(160, 335), P(58, 306)]); p.closeSubpath(); return p
}()
let frontBand: CGPath = {
    let p = CGMutablePath(); p.move(to: P(18, 1110)); curve(p, [P(110, 978), P(260, 806), P(455, 625), P(600, 502), P(760, 400), P(920, 340), P(1108, 305)])
    curve(p, [P(1000, 372), P(870, 467), P(705, 606), P(567, 735), P(330, 965)]); curve(p, [P(190, 1062), P(18, 1110)]); p.closeSubpath(); return p
}()
let swoosh: CGPath = {
    let p = CGMutablePath(); p.move(to: P(592, 347)); curve(p, [P(740, 283), P(900, 236), P(1060, 220), P(1172, 254), P(1210, 325), P(1172, 440), P(1040, 580), P(835, 722)])
    curve(p, [P(1000, 588), P(1112, 455), P(1157, 335), P(1128, 274), P(1052, 247), P(920, 254), P(760, 290), P(592, 347)]); p.closeSubpath(); return p
}()
struct Mark { let back, front, swoosh, all: CGPath }
func mark(_ width: CGFloat = 800, dx: CGFloat = 0, dy: CGFloat = 0) -> Mark {
    let k = width / 1192
    var t = CGAffineTransform(translationX: 512 + dx - 614 * k, y: 512 + dy - 665 * k).scaledBy(x: k, y: k)
    let parts = [backBand, frontBand, swoosh].map { $0.copy(using: &t)! }
    return Mark(back: parts[0], front: parts[1], swoosh: parts[2], all: parts[0].union(parts[1]).union(parts[2]))
}

// ---- drawing helpers ----
func ramp(_ c: CGContext, _ colors: [CGColor], _ a: CGPoint, _ b: CGPoint, _ at: [CGFloat]? = nil) {
    let g = CGGradient(colorsSpace: srgb, colors: colors as CFArray, locations: at)!
    c.drawLinearGradient(g, start: a, end: b, options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
}
func ground(_ c: CGContext, _ colors: [Int], diagonal: Bool = false) {
    ramp(c, colors.map { rgb($0) }, P(diagonal ? 0 : 512, 0), P(diagonal ? 1024 : 512, 1024))
}
func glowSpot(_ c: CGContext, _ at: CGPoint, _ radius: CGFloat, _ color: Int, _ alpha: CGFloat) {
    let g = CGGradient(colorsSpace: srgb, colors: [rgb(color, alpha), rgb(color, 0)] as CFArray, locations: nil)!
    c.drawRadialGradient(g, startCenter: at, startRadius: 0, endCenter: at, endRadius: radius, options: [])
}
func clipped(_ c: CGContext, _ path: CGPath, _ draw: () -> Void) { c.saveGState(); c.addPath(path); c.clip(); draw(); c.restoreGState() }
func fill(_ c: CGContext, _ path: CGPath, _ color: CGColor, shadow: CGColor? = nil, blur: CGFloat = 0, down: CGFloat = 0) {
    c.saveGState(); if let shadow { c.setShadow(offset: CGSize(width: 0, height: -down), blur: blur, color: shadow) }
    c.setFillColor(color); c.addPath(path); c.fillPath(); c.restoreGState()
}
func stroke(_ c: CGContext, _ path: CGPath, _ color: CGColor, _ width: CGFloat, glow: CGColor? = nil, blur: CGFloat = 0) {
    c.saveGState(); if let glow { c.setShadow(offset: .zero, blur: blur, color: glow) }
    c.setStrokeColor(color); c.setLineWidth(width); c.setLineJoin(.round); c.addPath(path); c.strokePath(); c.restoreGState()
}
// The mark in one colour, the front band parted from the back one by a gap.
func flat(_ m: Mark, _ paint: (CGContext) -> Void) -> CGImage {
    picture(false) { c in
        clipped(c, m.all) { paint(c) }
        c.setBlendMode(.clear); c.saveGState(); c.addPath(m.back); c.clip()
        c.addPath(m.front); c.setLineWidth(22); c.strokePath(); c.restoreGState(); c.setBlendMode(.normal)
        clipped(c, m.front) { paint(c) }
        clipped(c, m.swoosh) { paint(c) }
    }
}
func plain(_ grounds: [Int], _ colors: [Int], shadow: CGFloat = 0.25, diagonal: Bool = true) -> CGImage {
    picture { c in
        ground(c, grounds, diagonal: diagonal)
        glowSpot(c, P(250, 120), 800, 0xffffff, 0.12)
        let shape = flat(mark()) { ramp($0, colors.map { rgb($0) }, P(200, 250), P(850, 800)) }
        c.setShadow(offset: CGSize(width: 0, height: -16), blur: 40, color: rgb(0, shadow)); put(shape, c)
    }
}
var seed: UInt64 = 7
func chance() -> CGFloat { seed = seed &* 6364136223846793005 &+ 1442695040888963407; return CGFloat(seed >> 40) / CGFloat(1 << 24) }
func pixels(_ image: CGImage) -> [UInt8] {
    var data = [UInt8](repeating: 0, count: S * S * 4)
    let c = CGContext(data: &data, width: S, height: S, bitsPerComponent: 8, bytesPerRow: S * 4, space: srgb, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    c.interpolationQuality = .high; c.draw(image, in: full); return data
}
func image(_ data: [UInt8]) -> CGImage {
    CGImage(width: S, height: S, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: S * 4, space: srgb,
            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
            provider: CGDataProvider(data: Data(data) as CFData)!, decode: nil, shouldInterpolate: true, intent: .defaultIntent)!
}
func covered(_ path: CGPath, _ cells: Int) -> [[CGFloat]] {  // how much of each cell the shape covers
    let data = pixels(picture(false) { fill($0, path, rgb(0xffffff)) }), size = S / cells
    return (0..<cells).map { y in (0..<cells).map { x in
        var sum = 0; for j in stride(from: 1, to: size, by: 3) { for i in stride(from: 1, to: size, by: 3) { sum += Int(data[((y * size + j) * S + x * size + i) * 4 + 3]) } }
        let n = stride(from: 1, to: size, by: 3).underestimatedCount; return CGFloat(sum) / CGFloat(n * n * 255) } }
}

// ---- the glowing mark in other colours ----
let original = NSImage(contentsOfFile: CommandLine.arguments[1])!.cgImage(forProposedRect: nil, context: nil, hints: nil)!
let lit = pixels(original)
// The icon runs from green over yellow-green to white: green takes `deep`, yellow-green `bright`, white stays.
func glow(_ deep: Int, _ bright: Int, across: Bool = false, on base: Int = 0) -> CGImage {
    func part(_ hex: Int) -> [Double] { [Double(hex >> 16 & 255), Double(hex >> 8 & 255), Double(hex & 255)] }
    let d = part(deep), b = part(bright), g = part(base)
    var out = [UInt8](repeating: 255, count: S * S * 4)
    for y in 0..<S { for x in 0..<S {
        let i = (y * S + x) * 4, red = Double(lit[i]), green = Double(lit[i + 1]), blue = Double(lit[i + 2])
        let v = max(red, green, blue) / 255; var white = 0.0, t = 0.0
        if v > 0 { white = min(red, green, blue) / 255 / v; t = min(1, max(0, (red / 255 / v - white) / max(0.001, 1 - white)) * 1.5) }
        if across { t = min(1, max(0, Double(x + (S - y)) / Double(2 * S) * 1.5 - 0.25)) }
        for k in 0..<3 {
            let color = (d[k] + (b[k] - d[k]) * t) / 255, light = v * (color + (1 - color) * white)
            out[i + k] = UInt8(max(0, min(255, 255 * (1 - (1 - light) * (1 - g[k] / 255)))))
        }
    } }
    return image(out)
}

// ---- metal ----
func metal(_ grounds: [Int], _ colors: [Int], _ edge: Int, weave: Bool = false) -> CGImage {
    picture { c in
        ground(c, grounds)
        if weave {
            for y in 0..<32 { for x in 0..<32 {
                let r = CGRect(x: x * 32, y: y * 32, width: 32, height: 32), up = (x + y) % 2 == 0
                clipped(c, CGPath(rect: r, transform: nil)) { ramp(c, [rgb(0x34383d), rgb(0x0d0f11)], r.origin, up ? P(r.minX, r.maxY) : P(r.maxX, r.minY)) }
            } }
            glowSpot(c, P(512, 160), 760, 0xffffff, 0.13)
        } else { glowSpot(c, P(512, 420), 640, edge, 0.16) }
        let m = mark(820), at: [CGFloat] = [0, 0.22, 0.42, 0.5, 0.58, 0.8, 1]
        for part in [m.back, m.swoosh, m.front] {
            fill(c, part, rgb(colors[0]), shadow: rgb(0, 0.75), blur: 34, down: 14)
            clipped(c, part) {
                let b = part.boundingBox
                ramp(c, colors.map { rgb($0) }, P(b.minX, b.minY), P(b.minX + b.width * 0.35, b.maxY), at)
                stroke(c, part, rgb(edge, 0.9), 7); stroke(c, part, rgb(0xffffff, 0.55), 2.5)
            }
        }
    }
}

let icons: [Icon] = [
    Icon(id: "Azure", title: "Azure", group: "Glow") { glow(0x0040ff, 0x20b4ff) },
    Icon(id: "Ice", title: "Ice", group: "Glow") { glow(0x0098c8, 0x7cf4ff) },
    Icon(id: "Violet", title: "Violet", group: "Glow") { glow(0x5a10ff, 0xb45cff) },
    Icon(id: "Rose", title: "Rose", group: "Glow") { glow(0xe0107c, 0xff62b4) },
    Icon(id: "Crimson", title: "Crimson", group: "Glow") { glow(0xc80018, 0xff3c34) },
    Icon(id: "Amber", title: "Amber", group: "Glow") { glow(0xe07000, 0xffc020) },
    Icon(id: "Silver", title: "Silver", group: "Glow") { glow(0x7c8894, 0xe4ecf4) },
    Icon(id: "Sunset", title: "Sunset", group: "Glow") { glow(0xff1470, 0xffa818, across: true, on: 0x16040f) },
    Icon(id: "Aurora", title: "Aurora", group: "Glow") { glow(0x7a28ff, 0x18ffb0, across: true, on: 0x040a16) },

    Icon(id: "Paper", title: "Paper", group: "Clean") { plain([0xffffff, 0xe9ebee], [0x17191c, 0x17191c], shadow: 0.12) },
    Icon(id: "Ink", title: "Ink", group: "Clean") { plain([0x1b1d21, 0x050607], [0xffffff, 0xffffff]) },
    Icon(id: "Meadow", title: "Meadow", group: "Clean") { plain([0x7be32c, 0x0a8f3a], [0xffffff, 0xf0ffe6]) },
    Icon(id: "Ocean", title: "Ocean", group: "Clean") { plain([0x2fd0ff, 0x1440d8], [0xffffff, 0xe6f6ff]) },
    Icon(id: "Dawn", title: "Dawn", group: "Clean") { plain([0xffb03a, 0xff2d78], [0xffffff, 0xfff0e6]) },
    Icon(id: "Grape", title: "Grape", group: "Clean") { plain([0xb06cff, 0x4312b4], [0xffffff, 0xf2e8ff]) },
    Icon(id: "Peach", title: "Peach", group: "Clean") { plain([0xffe9dc, 0xffc9b4], [0xff5a4c, 0xe0308a], shadow: 0.12) },
    Icon(id: "Stealth", title: "Stealth", group: "Clean") { picture { c in
        ground(c, [0x17181a, 0x0b0c0d]); let m = mark()
        for part in [m.back, m.swoosh, m.front] {
            fill(c, part, rgb(0x0e0f10), shadow: rgb(0, 0.8), blur: 30, down: 10)
            clipped(c, part) { ramp(c, [rgb(0x2b2d31), rgb(0x141517)], P(300, 250), P(700, 850)); stroke(c, part, rgb(0x4a4d53), 4) } }
    } },

    Icon(id: "GoldLeaf", title: "Gold Leaf", group: "Metal") { metal([0x1c1408, 0x070502], [0x7a4a0c, 0xd9a13a, 0xffe9a0, 0xfff8dc, 0xf2c860, 0xa56a16, 0xe8bd5c], 0xffdf90) },
    Icon(id: "Chrome", title: "Chrome", group: "Metal") { metal([0x3a4552, 0x0c1016], [0x5b6773, 0xdfe7ee, 0xffffff, 0x4a5561, 0x8c98a5, 0xf4f8fb, 0x9aa6b2], 0xe8f2fc) },
    Icon(id: "Copper", title: "Copper", group: "Metal") { metal([0x2a120a, 0x0a0403], [0x6d2a12, 0xd0703c, 0xffc49c, 0xffe4d0, 0xe08a58, 0x8a3a1a, 0xe09468], 0xffb48a) },
    Icon(id: "Carbon", title: "Carbon", group: "Metal") { metal([0x101214, 0x101214], [0x4d7a12, 0x8fe01e, 0xd8ff8c, 0xf2ffd8, 0xa4f030, 0x4f8c10, 0x9ae82c], 0xc8ff70, weave: true) },

    Icon(id: "Synthwave", title: "Synthwave", group: "Retro") { picture { c in
        ramp(c, [rgb(0x12052e), rgb(0x4a0f6e), rgb(0xd42a8a)], P(512, 0), P(512, 660)); c.setFillColor(rgb(0x0c0320)); c.fill(CGRect(x: 0, y: 660, width: 1024, height: 364))
        clipped(c, CGPath(ellipseIn: CGRect(x: 232, y: 150, width: 560, height: 560), transform: nil)) {
            c.clip(to: CGRect(x: 0, y: 0, width: 1024, height: 660)); ramp(c, [rgb(0xffe45c), rgb(0xff8a3c), rgb(0xff2d8c)], P(512, 150), P(512, 660)) }
        for i in 0..<7 { c.setFillColor(rgb(0x7a1a78)); c.fill(CGRect(x: 0, y: 420 + CGFloat(i) * 36, width: 1024, height: 5 + CGFloat(i) * 2.2)) }
        c.setShadow(offset: .zero, blur: 14, color: rgb(0xff3cf0)); c.setStrokeColor(rgb(0xff5cf4, 0.85)); c.setLineWidth(4)
        for i in -14...14 { c.move(to: P(512 + CGFloat(i) * 42, 660)); c.addLine(to: P(512 + CGFloat(i) * 230, 1024)) }
        for i in 0..<8 { let y = 660 + 364 * pow(CGFloat(i) / 8, 1.8); c.move(to: P(0, y)); c.addLine(to: P(1024, y)) }
        c.strokePath(); c.setShadow(offset: .zero, blur: 0, color: nil)
        let shape = flat(mark(840)) { ramp($0, [rgb(0xffffff), rgb(0x9ff4ff), rgb(0x2a6cff), rgb(0xf4fbff), rgb(0x38c8ff)], P(512, 220), P(512, 800), [0, 0.35, 0.52, 0.56, 1]) }
        c.setShadow(offset: .zero, blur: 46, color: rgb(0x12052e)); put(shape, c); c.setShadow(offset: .zero, blur: 24, color: rgb(0x40e0ff)); put(shape, c)
    } },
    Icon(id: "Pixel", title: "Pixel", group: "Retro") { picture { c in
        ground(c, [0x1c2350, 0x0d1030]); let n = 32, side = F / CGFloat(n), m = mark(880), all = covered(m.all, n), front = covered(m.front, n), swooshed = covered(m.swoosh, n)
        for _ in 0..<26 { c.setFillColor(rgb(0xffffff, 0.5)); c.fill(CGRect(x: floor(chance() * 32) * side, y: floor(chance() * 32) * side, width: side / 2, height: side / 2)) }
        func on(_ x: Int, _ y: Int) -> Bool { x >= 0 && y >= 0 && x < n && y < n && (all[y][x] > 0.42 || swooshed[y][x] > 0.3) }
        for y in 0..<n { for x in 0..<n where on(x, y) { c.setFillColor(rgb(0x05061a)); c.fill(CGRect(x: CGFloat(x) * side + side * 0.75, y: CGFloat(y) * side + side * 0.75, width: side, height: side)) } }
        for y in 0..<n { for x in 0..<n where on(x, y) {
            let color = !on(x, y - 1) ? 0xf4ffc0 : !on(x, y + 1) ? 0x1c8c3c : front[y][x] > 0.42 ? 0xa8f03c : 0x48c840
            c.setFillColor(rgb(color)); c.fill(CGRect(x: CGFloat(x) * side, y: CGFloat(y) * side, width: side, height: side)) } }
    } },
    Icon(id: "Pocket", title: "Pocket", group: "Retro") { picture { c in
        c.setFillColor(rgb(0xa3b41c)); c.fill(full); let n = 64, side = F / CGFloat(n), m = mark(860), all = covered(m.all, n), front = covered(m.front, n), thin = covered(m.swoosh, n)
        for (dx, tone) in [(2, 0x86991a), (0, 0)] { for y in 0..<n { for x in 0..<n where all[y][x] > 0.45 || thin[y][x] > 0.22 {
            c.setFillColor(rgb(tone != 0 ? tone : front[y][x] > 0.45 ? 0x16381a : 0x35642c))
            c.fill(CGRect(x: CGFloat(x + dx) * side, y: CGFloat(y + dx) * side, width: side, height: side)) } } }
        c.setStrokeColor(rgb(0xb4c43a, 0.55)); c.setLineWidth(2); for i in 0...n { let v = CGFloat(i) * side; c.move(to: P(v, 0)); c.addLine(to: P(v, 1024)); c.move(to: P(0, v)); c.addLine(to: P(1024, v)) }; c.strokePath()
        glowSpot(c, P(200, 100), 900, 0xffffff, 0.16)
    } },
    Icon(id: "Seventies", title: "Seventies", group: "Retro") { picture { c in
        c.setFillColor(rgb(0xf6e7c8)); c.fill(full)
        for (i, color) in [0x2f6f73, 0xe8b23a, 0xe4772e, 0xc23b2a].enumerated() {
            c.setStrokeColor(rgb(color)); c.setLineWidth(66); let r = 760 - CGFloat(i) * 66
            c.addArc(center: P(1024, 1100), radius: r, startAngle: 0, endAngle: .pi * 2, clockwise: false); c.strokePath() }
        c.setShadow(offset: CGSize(width: 0, height: -10), blur: 0, color: rgb(0xf6e7c8)); put(flat(mark(800, dy: -20)) { ramp($0, [rgb(0x3a2418), rgb(0x3a2418)], .zero, P(1, 1)) }, c)
    } },
    Icon(id: "Terminal", title: "Terminal", group: "Retro") { picture { c in
        ground(c, [0x04140a, 0x010502]); glowSpot(c, P(512, 512), 700, 0x18a040, 0.35); let n = 40, side = F / CGFloat(n), all = covered(mark(860).all, n)
        let look: [NSAttributedString.Key: Any] = [.font: NSFont.monospacedSystemFont(ofSize: 27, weight: .bold)]
        NSGraphicsContext.current = NSGraphicsContext(cgContext: c, flipped: true); c.setShadow(offset: .zero, blur: 12, color: rgb(0x38ff78))
        for y in 0..<n { for x in 0..<n { let on = all[y][x] > 0.4; if !on && chance() > 0.16 { continue }
            var l = look; l[.foregroundColor] = NSColor(cgColor: rgb(on ? 0x9cffb8 : 0x1c6a34, on ? 1 : 0.6))
            ("01XENITH".map(String.init)[Int(chance() * 7.99)] as NSString).draw(at: P(CGFloat(x) * side + 4, CGFloat(y) * side - 4), withAttributes: l) } }
        c.setShadow(offset: .zero, blur: 0, color: nil); c.setFillColor(rgb(0, 0.22)); for y in stride(from: 0, to: 1024, by: 8) { c.fill(CGRect(x: 0, y: y, width: 1024, height: 3)) }
    } },
    Icon(id: "Blueprint", title: "Blueprint", group: "Retro") { picture { c in
        ground(c, [0x1c5fb8, 0x0f3f86], diagonal: true); for (step, a) in [(32, 0.12), (128, 0.28)] { c.setStrokeColor(rgb(0xffffff, a)); c.setLineWidth(2)
            for v in stride(from: 0, through: 1024, by: step) { c.move(to: P(CGFloat(v), 0)); c.addLine(to: P(CGFloat(v), 1024)); c.move(to: P(0, CGFloat(v))); c.addLine(to: P(1024, CGFloat(v))) }; c.strokePath() }
        let m = mark(800), b = m.all.boundingBox; c.setStrokeColor(rgb(0xffffff, 0.6)); c.setLineWidth(3); c.setLineDash(phase: 0, lengths: [18, 12]); c.stroke(b); c.addEllipse(in: b.insetBy(dx: 180, dy: 80)); c.strokePath(); c.setLineDash(phase: 0, lengths: [])
        for part in [m.back, m.swoosh, m.front] { fill(c, part, rgb(0x1a58ac, 0.92)); stroke(c, part, rgb(0xffffff), 9) }
    } },

    Icon(id: "Galaxy", title: "Galaxy", group: "Special") { picture { c in
        ground(c, [0x0a0824, 0x04030e]); for _ in 0..<60 { let t = chance(), color = [0x5a2cff, 0xc82cc0, 0x2868ff, 0xff5c9c][Int(chance() * 3.99)]
            glowSpot(c, P(t * 1024, 1024 - t * 1024 + (chance() - 0.5) * 460), 90 + chance() * 230, color, 0.12) }
        for _ in 0..<420 { let r = 0.8 + pow(chance(), 6) * 6; fill(c, CGPath(ellipseIn: CGRect(x: chance() * 1024, y: chance() * 1024, width: r * 2, height: r * 2), transform: nil), rgb(0xffffff, 0.35 + chance() * 0.65), shadow: rgb(0xb0c8ff), blur: r * 4) }
        let shape = flat(mark(820)) { ramp($0, [rgb(0xffffff), rgb(0xd8ccff), rgb(0x9cd8ff)], P(200, 250), P(850, 800)) }
        c.setShadow(offset: .zero, blur: 60, color: rgb(0xa070ff)); put(shape, c)
    } },
    Icon(id: "Prism", title: "Prism", group: "Special") { picture { c in
        ground(c, [0x16171c, 0x08090b]); let colors = [0xff3b5c, 0xff9a2c, 0xffe23c, 0x3ce070, 0x2cb8ff, 0x7a5cff, 0xff4cd0].map { rgb($0) }
        let shape = flat(mark(840)) { ramp($0, colors, P(120, 350), P(900, 700)) }
        c.setAlpha(0.55); put(NSImageBlur(shape, 46), c); c.setAlpha(1); put(shape, c)
    } },
    Icon(id: "NeonSign", title: "Neon Sign", group: "Special") { picture { c in
        c.setFillColor(rgb(0x1a0f16)); c.fill(full)
        for row in 0..<16 { for col in -1..<9 { let k = chance() * 0.35; c.setFillColor(rgb(0x4a2230, 0.45 + k)); c.fill(CGRect(x: CGFloat(col) * 128 + (row % 2 == 0 ? 0 : 64) + 4, y: CGFloat(row) * 64 + 4, width: 120, height: 56)) } }
        glowSpot(c, P(512, 500), 640, 0xff2c9c, 0.35); let m = mark(780)
        for (part, color) in [(m.back, 0x20d8ff), (m.swoosh, 0xffd23c), (m.front, 0xff3ca8)] { for blur in [70.0, 30.0] { stroke(c, part, rgb(color), 20, glow: rgb(color), blur: blur) }; stroke(c, part, rgb(0xffffff, 0.9), 7) }
    } },
    Icon(id: "Comic", title: "Comic", group: "Special") { picture { c in
        c.setFillColor(rgb(0xffd21c)); c.fill(full); c.setFillColor(rgb(0xff8a14))
        for y in 0..<34 { for x in 0..<34 { let r = 15 * CGFloat(y) / 34 + 1; c.fillEllipse(in: CGRect(x: CGFloat(x) * 32 + (y % 2 == 0 ? 0 : 16) - r, y: CGFloat(y) * 32 - r, width: r * 2, height: r * 2)) } }
        let m = mark(830), black = rgb(0x120c08); c.saveGState(); c.translateBy(x: 20, y: 22); for p in [m.back, m.swoosh, m.front] { fill(c, p, black); stroke(c, p, black, 30) }; c.restoreGState()
        for (p, color) in [(m.back, 0x1c8cf0), (m.swoosh, 0xffffff), (m.front, 0xf0283c)] { stroke(c, p, black, 30); fill(c, p, rgb(color)); clipped(c, p) { c.saveGState(); c.translateBy(x: 0, y: 26); c.setBlendMode(.softLight); stroke(c, p, rgb(0xffffff), 34); c.restoreGState() } }
    } },
    Icon(id: "Glass", title: "Glass", group: "Special") { picture { c in
        func scene(_ c: CGContext) { ground(c, [0x3c7cff, 0x9a3cff], diagonal: true); for (x, y, r, k) in [(180, 820, 420, 0xff4ca0), (860, 200, 420, 0x30e8d0), (820, 880, 360, 0xffa03c)] as [(CGFloat, CGFloat, CGFloat, Int)] { glowSpot(c, P(x, y), r, k, 0.95) } }
        scene(c); let m = mark(820)
        for part in [m.back, m.swoosh, m.front] { fill(c, part, rgb(0xffffff, 0.30), shadow: rgb(0x180a40, 0.45), blur: 40, down: 18)
            clipped(c, part) { let b = part.boundingBox; ramp(c, [rgb(0xffffff, 0.62), rgb(0xffffff, 0.10)], P(b.minX, b.minY), P(b.maxX, b.maxY)); stroke(c, part, rgb(0xffffff, 0.95), 6) } }
    } },
    Icon(id: "Circuit", title: "Circuit", group: "Special") { picture { c in
        ground(c, [0x0a3a26, 0x04180f]); c.setLineCap(.round)
        for i in 0..<30 { var x = floor(chance() * 32) * 32, y = floor(chance() * 32) * 32; let line = CGMutablePath(); line.move(to: P(x, y)); var ends = [P(x, y)]
            for _ in 0..<3 { let k = (2 + floor(chance() * 5)) * 32, way = Int(chance() * 3.99); x += [k, -k, 0, k][way]; y += [0, 0, k, k][way]; line.addLine(to: P(x, y)) }; ends.append(P(x, y))
            stroke(c, line, rgb(i % 5 == 0 ? 0xd8b048 : 0x2c9c62, 0.75), 7); for e in ends { c.setFillColor(rgb(0xd8b048)); c.fillEllipse(in: CGRect(x: e.x - 12, y: e.y - 12, width: 24, height: 24)); c.setFillColor(rgb(0x04180f)); c.fillEllipse(in: CGRect(x: e.x - 5, y: e.y - 5, width: 10, height: 10)) } }
        glowSpot(c, P(512, 512), 560, 0x03120b, 0.8); let m = mark(820)
        for part in [m.back, m.swoosh, m.front] { fill(c, part, rgb(0xd8b048), shadow: rgb(0, 0.7), blur: 26, down: 10); clipped(c, part) { ramp(c, [rgb(0xfff0b0), rgb(0xd0a03a), rgb(0xf4d880)], P(200, 250), P(800, 850)); stroke(c, part, rgb(0x7a5410), 8) } }
    } },
    Icon(id: "Lava", title: "Lava", group: "Special") { picture { c in
        c.setFillColor(rgb(0x140a08)); c.fill(full); glowSpot(c, P(512, 1100), 900, 0xff3c08, 0.7); let points = (0..<70).map { _ in P(chance() * 1100 - 38, chance() * 1100 - 38) }
        var data = [UInt8](repeating: 0, count: S * S * 4)
        for y in 0..<S { for x in 0..<S { var a = CGFloat.infinity, b = a; for p in points { let d = hypot(p.x - CGFloat(x), p.y - CGFloat(y)); if d < a { b = a; a = d } else if d < b { b = d } }
            let heat = exp(-(b - a) / 9), i = (y * S + x) * 4; data[i] = UInt8(min(255, 26 + 229 * heat)); data[i + 1] = UInt8(min(255, 14 + 130 * heat * heat)); data[i + 2] = UInt8(12 + 20 * heat); data[i + 3] = 255 } }
        c.setAlpha(0.8); put(image(data), c); c.setAlpha(1)
        let shape = flat(mark(840)) { ramp($0, [rgb(0xfff6c8), rgb(0xffc83c), rgb(0xff5a14)], P(512, 230), P(512, 830)) }
        c.setShadow(offset: .zero, blur: 30, color: rgb(0x140402)); put(shape, c); c.setShadow(offset: .zero, blur: 70, color: rgb(0xff6a14)); put(shape, c)
    } },
]

func NSImageBlur(_ picture: CGImage, _ radius: Double) -> CGImage {
    let soft = CIImage(cgImage: picture).applyingGaussianBlur(sigma: radius)
    return CIContext(options: [.workingColorSpace: srgb]).createCGImage(soft, from: full, format: .RGBA8, colorSpace: srgb)!
}
func save(_ picture: CGImage, _ side: Int, _ path: URL, _ kind: NSBitmapImageRep.FileType) {
    let c = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0, space: srgb, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
    c.interpolationQuality = .high; c.draw(picture, in: CGRect(x: 0, y: 0, width: side, height: side))
    try! NSBitmapImageRep(cgImage: c.makeImage()!).representation(using: kind, properties: [.compressionFactor: 0.88])!.write(to: path)
}

let files = FileManager.default, catalog = URL(fileURLWithPath: CommandLine.arguments[2]), shown = URL(fileURLWithPath: CommandLine.arguments[3])
let only = Set(CommandLine.arguments.dropFirst(4))
try! files.createDirectory(at: shown, withIntermediateDirectories: true)
save(original, 240, shown.appendingPathComponent("Original.jpg"), .jpeg)
for icon in icons where only.isEmpty || only.contains(icon.id) {
    seed = 7
    let folder = catalog.appendingPathComponent("\(icon.id).appiconset"), drawn = icon.make()
    try! files.createDirectory(at: folder, withIntermediateDirectories: true)
    save(drawn, 1024, folder.appendingPathComponent("\(icon.id).png"), .png)
    let contents = #"{"images":[{"filename":"\#(icon.id).png","idiom":"universal","platform":"ios","size":"1024x1024"}],"info":{"author":"xcode","version":1}}"#
    try! contents.write(to: folder.appendingPathComponent("Contents.json"), atomically: true, encoding: .utf8)
    save(drawn, 240, shown.appendingPathComponent("\(icon.id).jpg"), .jpeg)
}
let list = [["id": "", "file": "Original", "title": "Original", "group": "Glow"]] + icons.map { ["id": $0.id, "file": $0.id, "title": $0.title, "group": $0.group] }
try! JSONSerialization.data(withJSONObject: list, options: [.prettyPrinted, .sortedKeys]).write(to: shown.appendingPathComponent("icons.json"))
