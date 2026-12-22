// Draws the built-in mascots for non-Claude agents:  swift scripts/make-pets.swift app/Resources/pets
// Output uses the Codex pet atlas layout (8 columns, 192x208 cells, 9 rows), so any Codex-style pet can replace them.
// Rows: idle, run right, run left, waving, jumping, failed, waiting, working, review.
import CoreGraphics
import Foundation
import ImageIO

typealias RGB = (Double, Double, Double)
func hex(_ v: Int) -> RGB { (Double(v >> 16 & 255) / 255, Double(v >> 8 & 255) / 255, Double(v & 255) / 255) }
func mix(_ a: RGB, _ b: RGB, _ t: Double) -> RGB {
    let k = min(max(t, 0), 1)
    return (a.0 + (b.0 - a.0) * k, a.1 + (b.1 - a.1) * k, a.2 + (b.2 - a.2) * k)
}

let px = 4, W = 48, H = 52          // one cell = 48x52 art pixels, 4x4 image pixels each
let ink = hex(0x17181C), cx = 24.0, ground = 48.0

/// One animation cell. Coordinates are art pixels, y down.
struct Cell {
    var p = [RGB?](repeating: nil, count: W * H)
    mutating func set(_ x: Int, _ y: Int, _ c: RGB) { if x >= 0, y >= 0, x < W, y < H { p[y * W + x] = c } }
    mutating func fill(_ path: CGPath, _ color: (Double, Double) -> RGB) {
        let b = path.boundingBox.insetBy(dx: -1, dy: -1)
        for y in max(0, Int(b.minY))..<min(H, max(0, Int(b.maxY) + 1)) {
            for x in max(0, Int(b.minX))..<min(W, max(0, Int(b.maxX) + 1))
            where path.contains(CGPoint(x: Double(x) + 0.5, y: Double(y) + 0.5)) { set(x, y, color(Double(x), Double(y))) }
        }
    }
    mutating func rect(_ x: Double, _ y: Double, _ w: Double, _ h: Double, _ c: RGB) {
        for j in Int(y.rounded())..<Int((y + h).rounded()) { for i in Int(x.rounded())..<Int((x + w).rounded()) { set(i, j, c) } }
    }
    /// Text-like stamp: '#' = c
    mutating func stamp(_ rows: [String], _ x: Double, _ y: Double, _ c: RGB) {
        for (j, r) in rows.enumerated() { for (i, ch) in r.enumerated() where ch == "#" { set(Int(x.rounded()) + i, Int(y.rounded()) + j, c) } }
    }
    mutating func outline(_ c: RGB) {
        let src = p
        for y in 0..<H { for x in 0..<W where src[y * W + x] == nil {
            let near = [(1, 0), (-1, 0), (0, 1), (0, -1)].contains { d in
                let i = x + d.0, j = y + d.1
                return i >= 0 && j >= 0 && i < W && j < H && src[j * W + i] != nil
            }
            if near { p[y * W + x] = c }
        } }
    }
    func mirrored() -> Cell {
        var o = Cell()
        for y in 0..<H { for x in 0..<W { o.p[y * W + x] = p[y * W + (W - 1 - x)] } }
        return o
    }
}

enum Eyes { case open, shut, happy, dead, side(Double), up }
struct Pose {
    var dx = 0.0, dy = 0.0          // body offset (dy < 0 = up)
    var squash = 0.0                // body gets this many pixels shorter
    var tilt = 0.0                  // degrees
    var step: Double? = nil         // walk phase 0..<1
    var eyes = Eyes.open
    var arm = 0.0                   // 0 = down, 1 = raised (right arm)
    var bothArms = false
    var airborne = false
}

protocol Mascot { func draw(_ c: inout Cell, _ p: Pose) ; var prop: RGB { get } }

func place(_ path: CGPath, _ p: Pose, pivotY: Double) -> CGPath {
    var t = CGAffineTransform(translationX: cx + p.dx, y: pivotY + p.dy)
        .rotated(by: p.tilt * .pi / 180).translatedBy(x: -cx, y: -pivotY)
    return path.copy(using: &t)!
}
func eyes(_ c: inout Cell, _ e: Eyes, _ x: Double, _ y: Double, gap: Double, color: RGB, w: Int = 2, h: Int = 5) {
    let bar = [String](repeating: String(repeating: "#", count: w), count: h)
    for s in [-1.0, 1.0] {
        let ex = x + s * gap - Double(w) / 2
        switch e {
        case .open: c.stamp(bar, ex, y, color)
        case .side(let d): c.stamp(bar, ex + d, y, color)
        case .up: c.stamp(bar, ex, y - 2, color)
        case .shut: c.stamp(["####"], ex - 1, y + 3, color)
        case .happy: c.stamp([".##.", "#..#"], ex - 1, y + 1, color)
        case .dead: c.stamp(["#..#", ".##.", ".##.", "#..#"], ex - 1, y, color)
        }
    }
}
/// Two feet; `step` alternates them
func feet(_ p: Pose, spread: Double) -> [(x: Double, y: Double)] {
    guard let s = p.step else { return [(-spread, 0), (spread, 0)].map { (cx + p.dx + $0.0, ground + ($0.1) + (p.airborne ? p.dy : 0)) } }
    return [s, s + 0.5].enumerated().map { i, q in
        let a = q * 2 * .pi
        return (cx + p.dx + (i == 0 ? -spread * 0.5 : spread * 0.5) + cos(a) * 5, ground - max(0, sin(a)) * 4)
    }
}

/// Grok: a round white ghost with two slanted eyes
struct Ghost: Mascot {
    let prop = hex(0x8B8F9A)
    let light = hex(0xFBFBFD), shade = hex(0xC9CCD6)
    func draw(_ c: inout Cell, _ p: Pose) {
        for f in feet(p, spread: 7) { c.rect(f.x - 3, f.y - 4, 6, 4, shade) }
        let top = 12 + p.squash, bottom = 46.0, w = 16 + p.squash / 2
        let b = CGMutablePath()
        b.move(to: CGPoint(x: cx - w, y: bottom - 4))
        b.addCurve(to: CGPoint(x: cx, y: top), control1: CGPoint(x: cx - w - 1, y: top + 9), control2: CGPoint(x: cx - 11, y: top))
        b.addCurve(to: CGPoint(x: cx + w, y: bottom - 4), control1: CGPoint(x: cx + 11, y: top), control2: CGPoint(x: cx + w + 1, y: top + 9))
        b.addQuadCurve(to: CGPoint(x: cx + w - 5, y: bottom), control: CGPoint(x: cx + w, y: bottom))
        b.addLine(to: CGPoint(x: cx - w + 5, y: bottom))
        b.addQuadCurve(to: CGPoint(x: cx - w, y: bottom - 4), control: CGPoint(x: cx - w, y: bottom))
        let body = place(b, p, pivotY: 46)
        c.fill(body) { x, y in x - cx - p.dx > 9 - (y - 30) * 0.15 || y - p.dy > 42 ? shade : light }
        for s in p.bothArms ? [-1.0, 1.0] : [1.0] where p.arm > 0 {
            c.rect(cx + p.dx + s * (w + 1) - 2.5, 30 - p.arm * 11 + p.dy, 5, 7, light)
        }
        // slanted capsule eyes, like the app icon
        let ex = cx + p.dx + sin(p.tilt * .pi / 180) * 16, ey = 25 + p.dy + p.squash
        func slanted(_ d: Double, _ up: Double) {
            for s in [-1.0, 1.0] { c.stamp(["##...", "####.", "####.", ".####", ".####", "..###"], ex + s * 6 - 2 + d, ey - 1 - up + (s > 0 ? -1 : 0), ink) }
        }
        switch p.eyes {
        case .open: slanted(0, 0)
        case .side(let d): slanted(d, 0)
        case .up: slanted(0, 2)
        default: eyes(&c, p.eyes, ex, ey, gap: 6, color: ink)
        }
    }
}

/// Antigravity: the rainbow arch, walking on its own two feet
struct Arch: Mascot {
    let prop = hex(0x5F7FB8)
    func color(_ x: Double, _ y: Double) -> RGB {
        let u = (x - 8) / 32, v = (y - 8) / 40     // 0..1 across the mascot
        let top = mix(mix(hex(0x7CC04B), hex(0xF5B52E), u * 2.2), hex(0xF4513B), (u - 0.42) * 3)
        let mid = mix(hex(0x35B37E), hex(0x9A6BE8), (u - 0.25) * 1.6)
        return v < 0.32 ? mix(top, mid, (v - 0.12) / 0.2) : mix(mid, hex(0x3186FF), (v - 0.32) / 0.22)
    }
    func draw(_ c: inout Cell, _ p: Pose) {
        let f = feet(p, spread: 15), top = 9 + p.squash, dy = p.airborne ? 0 : p.dy
        let a = f[0].x <= f[1].x ? f[0] : f[1], b = f[0].x <= f[1].x ? f[1] : f[0]
        let ax = p.step == nil ? a.x : a.x - 6, bx = p.step == nil ? b.x : b.x + 6
        let m = cx + p.dx, t = top + (p.airborne ? p.dy : dy)
        let s = CGMutablePath()
        s.move(to: CGPoint(x: ax - 4, y: a.y - 1))
        s.addCurve(to: CGPoint(x: m, y: t), control1: CGPoint(x: ax + 7, y: a.y - 8), control2: CGPoint(x: m - 13, y: t))
        s.addCurve(to: CGPoint(x: bx + 4, y: b.y - 1), control1: CGPoint(x: m + 13, y: t), control2: CGPoint(x: bx - 7, y: b.y - 8))
        s.addQuadCurve(to: CGPoint(x: bx - 2, y: b.y), control: CGPoint(x: bx + 3, y: b.y + 1))
        s.addCurve(to: CGPoint(x: m, y: t + 24), control1: CGPoint(x: bx - 8, y: b.y - 4), control2: CGPoint(x: m + 7, y: t + 24))
        s.addCurve(to: CGPoint(x: ax + 2, y: a.y), control1: CGPoint(x: m - 7, y: t + 24), control2: CGPoint(x: ax + 8, y: a.y - 4))
        s.addQuadCurve(to: CGPoint(x: ax - 4, y: a.y - 1), control: CGPoint(x: ax - 3, y: a.y + 1))
        c.fill(place(s, Pose(tilt: p.tilt), pivotY: 48)) { x, y in color(x - p.dx, y - (p.airborne ? p.dy : 0)) }
        for side in p.bothArms ? [-1.0, 1.0] : [1.0] where p.arm > 0 {
            for k in 0..<3 { let q = Double(k)
                c.rect(m + side * (10 + q * 2.5) - 1.5, t + 20 - p.arm * (5 + q * 4), 4, 4, color(cx + side * 10, 30)) }
        }
        eyes(&c, p.eyes, m + sin(p.tilt * .pi / 180) * 28 - (p.step == nil ? 0 : 2), t + 12, gap: p.step == nil ? 4.5 : 3.5, color: hex(0x101A3A))
    }
}

/// Codex stand-in, used only when no official Codex pet is installed locally: a small terminal with legs
struct Terminal: Mascot {
    let prop = hex(0x7C89A6)
    let shell = hex(0x6E7BF2), dark = hex(0x4F59C7), screen = hex(0x171A38), glow = hex(0xA9F3FF)
    func draw(_ c: inout Cell, _ p: Pose) {
        for f in feet(p, spread: 7) { c.rect(f.x - 3, f.y - 7, 5, 7, dark) }
        func box(_ x: Double, _ y: Double, _ w: Double, _ h: Double, _ r: Double) -> CGPath {
            place(CGPath(roundedRect: CGRect(x: x, y: y, width: w, height: h), cornerWidth: r, cornerHeight: r, transform: nil), p, pivotY: 44)
        }
        let t = 14 + p.squash
        c.fill(box(cx - 17, t, 34, 43 - t, 6)) { _, y in y - p.dy > 40 ? dark : shell }
        c.fill(box(cx - 13, t + 4, 26, 18, 3)) { _, _ in screen }
        for s in p.bothArms ? [-1.0, 1.0] : [1.0] where p.arm > 0 { c.rect(cx + p.dx + s * 18.5 - 2, 32 - p.arm * 12 + p.dy, 4, 7, shell) }
        let x = cx + p.dx + sin(p.tilt * .pi / 180) * 16, y = t + 10 + p.dy
        func prompt(_ d: Double, _ up: Double) {
            c.stamp(["#...", ".#..", "..#.", ".#..", "#..."], x - 8 + d, y - up, glow); c.stamp(["#####"], x + 1 + d, y + 4 - up, glow)
        }
        switch p.eyes {
        case .open: prompt(0, 0)
        case .side(let d): prompt(d, 0)
        case .up: prompt(0, 2)
        default: eyes(&c, p.eyes, x, y, gap: 5, color: glow)
        }
    }
}

// MARK: - Rows

func frames(_ m: Mascot) -> [[Cell]] {
    func cell(_ p: Pose, _ extra: (inout Cell) -> Void = { _ in }) -> Cell {
        var c = Cell(); m.draw(&c, p); extra(&c)
        c.outline(m is Ghost ? ink : mix(m.prop, ink, 0.55))
        return c
    }
    let idle = [(0.0, Eyes.open), (0, .shut), (1, .open), (1, .open), (0, .open), (0, .shut)].map { q in cell(Pose(squash: q.0, eyes: q.1)) }
    let right = (0..<8).map { i -> Cell in
        let s = Double(i) / 8
        return cell(Pose(dy: -abs(sin(s * 2 * .pi)) * 1.6, tilt: 5, step: s, eyes: .side(2)))
    }
    let wave = [0.4, 1.0, 0.7, 1.0].map { a in cell(Pose(tilt: a > 0.8 ? -3 : 0, eyes: .happy, arm: a)) }
    let jump = [(0.0, 4.0), (-5, 0), (-8, 0), (-4, 0), (0, 3)].map { q in
        cell(Pose(dy: q.0, squash: q.1, eyes: .happy, arm: q.0 < 0 ? 1 : 0, bothArms: true, airborne: true)) }
    let star = [".#.", "###", ".#."]
    let failed = (0..<8).map { i -> Cell in
        let a = Double(i) / 8 * 2 * .pi
        return cell(Pose(squash: 2, tilt: sin(a) * 6, eyes: .dead)) { c in
            for k in 0..<3 { let b = a + Double(k) * 2.1; c.stamp(star, cx - 1 + cos(b) * 15, 5 + sin(b) * 3, hex(0xF5C02E)) }
        }
    }
    let waiting = (0..<6).map { i -> Cell in
        let up = i % 3 == 1 ? 1.0 : 0
        return cell(Pose(dy: -up, eyes: i < 4 ? .up : .open, arm: 0.6 + up * 0.4))
    }
    let work = (0..<6).map { i -> Cell in
        cell(Pose(squash: i % 2 == 0 ? 0 : 1, eyes: i == 3 ? .shut : .side(i < 3 ? -1 : 1))) { c in
            let lid = hex(0x4A5268), lit = hex(0x8FE3FF)
            c.rect(cx - 11, 34, 22, 12, lid); c.rect(cx - 9, 36, 18, 8, mix(lid, ink, 0.45)); c.rect(cx - 14, 46, 28, 2, hex(0x9AA3B5))
            for r in 0..<3 { c.rect(cx - 7, 37 + Double(r) * 2, Double([5, 9, 12, 7, 11, 4][(i + r * 2) % 6]), 1, lit) }
        }
    }
    let review = (0..<6).map { i -> Cell in
        let x = [0.0, 2, 4, 4, 2, 0][i]
        return cell(Pose(eyes: .side(x / 2 - 1))) { c in
            let gx = cx + 5 + x, gy = 33.0
            let ring = CGPath(ellipseIn: CGRect(x: gx - 7, y: gy - 7, width: 14, height: 14), transform: nil)
            let glass = CGPath(ellipseIn: CGRect(x: gx - 5, y: gy - 5, width: 10, height: 10), transform: nil)
            c.fill(ring) { _, _ in hex(0x5B6478) }; c.fill(glass) { u, v in u + v < gx + gy - 4 ? hex(0xF2FBFF) : hex(0xBFE6F5) }
            for k in 0..<5 { c.rect(gx + 4 + Double(k), gy + 4 + Double(k), 3, 3, hex(0x8A5A3C)) }
        }
    }
    return [idle, right, right.map { $0.mirrored() }, wave, jump, failed, waiting, work, review]
}

let out = URL(fileURLWithPath: CommandLine.arguments.dropFirst().first ?? "app/Resources/pets")
for (name, m) in [("grok", Ghost() as Mascot), ("agy", Arch()), ("codex", Terminal())] {
    let rows = frames(m), w = 8 * W * px, h = rows.count * H * px
    var buf = [UInt8](repeating: 0, count: w * h * 4)
    for (r, cells) in rows.enumerated() { for (k, cell) in cells.enumerated() {
        for y in 0..<H * px { for x in 0..<W * px {
            guard let c = cell.p[(y / px) * W + x / px] else { continue }
            let o = ((r * H * px + y) * w + k * W * px + x) * 4
            buf[o] = UInt8(c.0 * 255); buf[o + 1] = UInt8(c.1 * 255); buf[o + 2] = UInt8(c.2 * 255); buf[o + 3] = 255
        } }
    } }
    let ctx = CGContext(data: &buf, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                        space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    let d = CGImageDestinationCreateWithURL(out.appendingPathComponent(name + ".png") as CFURL, "public.png" as CFString, 1, nil)!
    CGImageDestinationAddImage(d, ctx.makeImage()!, nil)
    CGImageDestinationFinalize(d)
}
