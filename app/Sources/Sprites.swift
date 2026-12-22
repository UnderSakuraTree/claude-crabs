import AppKit
import ImageIO

/// 一段 Clawd GIF 动画，加载时自动测量"Clawd 像素单位"，以便不同 GIF 显示成同样大小、脚底对齐
final class SpriteAnim {
    let name: String
    let frames: [CGImage]
    let delays: [Double]
    let duration: Double
    /// 源图里一个 Clawd 像素有多少图像像素（≈腿宽）
    let unitPx: CGFloat
    /// 身体包围盒（源图坐标，y 向上，所有帧的并集/中位数）
    let bodyCenterX: CGFloat
    let feetY: CGFloat
    let bodyTopY: CGFloat
    let bodyMinX: CGFloat
    let bodyMaxX: CGFloat

    /// Clawd 是硬边像素画，放大时不插值；其他吉祥物的图精细得多，缩小显示要平滑
    var smooth = false

    var canvas: CGSize { CGSize(width: frames[0].width, height: frames[0].height) }

    init?(url: URL) {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let n = CGImageSourceGetCount(src)
        guard n > 0 else { return nil }
        var frames: [CGImage] = [], delays: [Double] = []
        for i in 0..<n {
            guard let img = CGImageSourceCreateImageAtIndex(src, i, nil) else { continue }
            frames.append(img)
            let props = CGImageSourceCopyPropertiesAtIndex(src, i, nil) as? [CFString: Any]
            let gif = props?[kCGImagePropertyGIFDictionary] as? [CFString: Any]
            var d = (gif?[kCGImagePropertyGIFUnclampedDelayTime] as? Double) ?? 0
            if d < 0.011 { d = (gif?[kCGImagePropertyGIFDelayTime] as? Double) ?? 0.1 }
            delays.append(d < 0.011 ? 0.1 : d)
        }
        guard !frames.isEmpty else { return nil }
        self.name = url.deletingPathExtension().lastPathComponent
        self.frames = frames
        self.delays = delays
        self.duration = delays.reduce(0, +)

        let m = SpriteAnim.measure(frames)
        unitPx = m.unit
        bodyCenterX = m.centerX
        feetY = m.feetY
        bodyTopY = m.topY
        bodyMinX = m.minX
        bodyMaxX = m.maxX
    }

    /// 图集里的一行（见 Pets.swift），大小和位置由外面算好
    init(name: String, frames: [CGImage], delays: [Double], unitPx: CGFloat, body: CGRect) {
        self.name = name
        self.frames = frames
        self.delays = delays
        duration = delays.reduce(0, +)
        self.unitPx = unitPx
        bodyCenterX = body.midX
        feetY = body.minY
        bodyTopY = body.maxY
        bodyMinX = body.minX
        bodyMaxX = body.maxX
        smooth = true
    }

    func frame(at t: Double, loop: Bool = true) -> CGImage {
        guard frames.count > 1, duration > 0 else { return frames[0] }
        var x = loop ? t.truncatingRemainder(dividingBy: duration) : min(t, duration - 0.0001)
        for (i, d) in delays.enumerated() {
            if x < d { return frames[i] }
            x -= d
        }
        return frames[frames.count - 1]
    }

    /// 扫描 Clawd 身体色（#DE886D 附近）的像素：
    /// - 单位：出现最多的短横向色段长度（腿/轮廓都是 1 单位），与相邻长度加权平均以处理非整数缩放
    /// - 位置：身体最低点（脚底）、最高点、水平中心（各帧中位数）
    private static func measure(_ frames: [CGImage]) -> (unit: CGFloat, centerX: CGFloat, feetY: CGFloat, topY: CGFloat, minX: CGFloat, maxX: CGFloat) {
        var runs: [Int: Int] = [:]
        var centers: [CGFloat] = []
        var lowest = Int.max, highest = Int.min, minXAll = Int.max, maxXAll = Int.min
        let w = frames[0].width, h = frames[0].height
        var buf = [UInt8](repeating: 0, count: w * h * 4)
        for img in frames {
            guard img.width == w, img.height == h else { continue }
            for i in buf.indices { buf[i] = 0 }
            buf.withUnsafeMutableBytes { raw in
                let ctx = CGContext(data: raw.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                    space: CGColorSpaceCreateDeviceRGB(),
                                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
                ctx?.draw(img, in: CGRect(x: 0, y: 0, width: w, height: h))
            }
            var fMin = Int.max, fMax = Int.min
            // 缓冲区第 0 行是图像顶部
            for row in 0..<h {
                var run = 0
                for x in 0...w {
                    var body = false
                    if x < w {
                        let p = (row * w + x) * 4
                        let r = Int(buf[p]), g = Int(buf[p + 1]), b = Int(buf[p + 2]), a = Int(buf[p + 3])
                        body = a > 200 && abs(r - 222) < 30 && abs(g - 136) < 30 && abs(b - 109) < 30
                    }
                    if body {
                        run += 1
                        fMin = min(fMin, x); fMax = max(fMax, x)
                        let yUp = h - 1 - row
                        lowest = min(lowest, yUp); highest = max(highest, yUp)
                    } else if run > 0 {
                        runs[run, default: 0] += 1
                        run = 0
                    }
                }
            }
            if fMax >= fMin {
                centers.append(CGFloat(fMin + fMax + 1) / 2)
                minXAll = min(minXAll, fMin); maxXAll = max(maxXAll, fMax + 1)
            }
        }
        guard !centers.isEmpty else {
            return (CGFloat(w) / 15, CGFloat(w) / 2, 0, CGFloat(h), 0, CGFloat(w))
        }
        let short = runs.filter { (3...14).contains($0.key) }
        var unit = CGFloat(w) / 15
        if let (l, c) = short.max(by: { $0.value < $1.value }) {
            let nb = [l - 1, l + 1].compactMap { k in short[k].map { (k, $0) } }.max { $0.1 < $1.1 }
            if let (k, ck) = nb, Double(ck) > Double(c) * 0.3 {
                unit = CGFloat(l * c + k * ck) / CGFloat(c + ck)
            } else {
                unit = CGFloat(l)
            }
        }
        centers.sort()
        return (unit, centers[centers.count / 2], CGFloat(lowest), CGFloat(highest + 1), CGFloat(minXAll), CGFloat(maxXAll))
    }
}

enum Sprites {
    /// 一个 Clawd 像素在屏幕上占多少点（Clawd 宽 15 单位 → 约 48pt）
    static var unit: CGFloat = CrabSize.medium.unit

    static let walking = "crab-walking"
    static let happy = "happy"
    static let alert = "notification"
    static let dizzy = "dizzy"
    static let sleeping = "sleeping"
    static let idle = "idle-living"
    static let leaving = "going-away"
    static let base = "static-base"
    static let working = ["working-typing", "working-building", "working-thinking", "working-sweeping",
                          "working-carrying", "working-juggling", "working-conducting", "working-debugger",
                          "working-wizard", "working-beacon", "working-pushing"]

    static var directory: URL = {
        if let env = ProcessInfo.processInfo.environment["CRABS_SPRITES"] { return URL(fileURLWithPath: env) }
        return Bundle.main.resourceURL!.appendingPathComponent("clawd")
    }()

    private static var cache: [String: SpriteAnim] = [:]

    static func named(_ name: String) -> SpriteAnim? {
        if let a = cache[name] { return a }
        let a = SpriteAnim(url: directory.appendingPathComponent(name + ".gif"))
        cache[name] = a
        return a
    }

    /// 实际存在的干活动画
    static var availableWorking: [String] { working.filter { named($0) != nil } }

    /// 动画在屏幕上的绘制矩形：身体水平中心对齐 centerX，脚底对齐 baseline
    static func drawRect(_ a: SpriteAnim, centerX: CGFloat, baseline: CGFloat) -> CGRect {
        let s = unit / a.unitPx
        return CGRect(x: centerX - a.bodyCenterX * s, y: baseline - a.feetY * s,
                      width: a.canvas.width * s, height: a.canvas.height * s)
    }

    /// 身体在屏幕上的矩形（用于点击/徽章定位）
    static func bodyRect(_ a: SpriteAnim, centerX: CGFloat, baseline: CGFloat) -> CGRect {
        let s = unit / a.unitPx
        let r = drawRect(a, centerX: centerX, baseline: baseline)
        return CGRect(x: r.minX + a.bodyMinX * s, y: baseline,
                      width: (a.bodyMaxX - a.bodyMinX) * s, height: (a.bodyTopY - a.feetY) * s)
    }
}
