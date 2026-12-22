import AppKit

/// 其他 CLI 的吉祥物。用 Codex 宠物的图集格式：8 列、每格 192x208，每行一种动作，没用到的格子全透明。
/// 换形象：把同格式的图放到 ~/.claude/crabs/pets/<codex|grok|agy>.png（或 .webp）
final class Pet {
    enum Row: Int, CaseIterable { case idle, runRight, runLeft, waving, jumping, failed, waiting, working, review }
    static let cell = CGSize(width: 192, height: 208)
    static let columns = 8

    /// 每行的（中间帧, 最后一帧）时长；idle 单独给
    private static let idleDelays = [0.28, 0.11, 0.11, 0.14, 0.14, 0.32]
    private static let delays: [Row: (Double, Double)] = [
        .runRight: (0.12, 0.22), .runLeft: (0.12, 0.22), .waving: (0.14, 0.28), .jumping: (0.14, 0.28),
        .failed: (0.14, 0.24), .waiting: (0.15, 0.26), .working: (0.12, 0.22), .review: (0.15, 0.28)]

    private let rows: [Row: SpriteAnim]
    func anim(_ r: Row) -> SpriteAnim { rows[r] ?? rows[.idle]! }

    init?(url: URL) {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil),
              let sheet = CGImageSourceCreateImageAtIndex(src, 0, nil).flatMap(Self.decoded),
              sheet.width == Int(Self.cell.width) * Self.columns,
              sheet.height >= Int(Self.cell.height) * Row.allCases.count else { return nil }

        var cells: [Row: [CGImage]] = [:]
        for r in Row.allCases {
            cells[r] = (0..<Self.columns).compactMap { c in
                sheet.cropping(to: CGRect(x: CGFloat(c) * Self.cell.width, y: CGFloat(r.rawValue) * Self.cell.height,
                                          width: Self.cell.width, height: Self.cell.height))
            }
        }
        // 所有动作共用站立时的大小和脚底位置，切换动作时不会忽大忽小
        guard let first = cells[.idle]?.first, let body = Self.opaqueBounds(first) else { return nil }
        let unitPx = max(body.height / 17, body.width / 17)   // 和 Clawd 差不多大，不超过一个排队间距
        var rows: [Row: SpriteAnim] = [:]
        for (r, all) in cells {
            let frames = Array(all.prefix { Self.opaqueBounds($0) != nil })
            guard !frames.isEmpty else { continue }
            let d = frames.indices.map { i -> Double in
                if r == .idle { return Self.idleDelays[i % Self.idleDelays.count] * 2 }   // 站着时慢一点，不抢眼
                return i == frames.count - 1 ? Self.delays[r]!.1 : Self.delays[r]!.0
            }
            rows[r] = SpriteAnim(name: "\(r)", frames: frames, delays: d, unitPx: unitPx, body: body)
        }
        self.rows = rows
    }

    /// 一次性解码到内存：直接从 webp 裁出来的小图，每画一次都会把整张重新解码一遍
    private static func decoded(_ img: CGImage) -> CGImage? {
        let ctx = CGContext(data: nil, width: img.width, height: img.height, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        ctx?.draw(img, in: CGRect(x: 0, y: 0, width: img.width, height: img.height))
        return ctx?.makeImage()
    }

    /// 不透明部分的范围（y 向上）；全透明返回 nil
    private static func opaqueBounds(_ img: CGImage) -> CGRect? {
        let w = img.width, h = img.height
        var buf = [UInt8](repeating: 0, count: w * h * 4)
        buf.withUnsafeMutableBytes { raw in
            CGContext(data: raw.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)?
                .draw(img, in: CGRect(x: 0, y: 0, width: w, height: h))
        }
        var x0 = Int.max, x1 = -1, y0 = Int.max, y1 = -1
        for y in 0..<h { for x in 0..<w where buf[(y * w + x) * 4 + 3] > 40 {
            x0 = min(x0, x); x1 = max(x1, x); y0 = min(y0, y); y1 = max(y1, y)
        } }
        guard x1 >= 0 else { return nil }
        return CGRect(x: x0, y: h - 1 - y1, width: x1 - x0 + 1, height: y1 - y0 + 1)
    }

    // MARK: 去哪找图

    private static var cache: [Agent: Pet] = [:]

    /// Clawd 没有图集，返回 nil
    static func of(_ agent: Agent) -> Pet? {
        guard agent != .claude else { return nil }
        if let p = cache[agent] { return p }
        let p = candidates(agent).lazy.compactMap { Pet(url: $0) }.first
        cache[agent] = p
        return p
    }

    private static func candidates(_ agent: Agent) -> [URL] {
        let custom = crabsHome.appendingPathComponent("pets")
        var out = ["png", "webp"].map { custom.appendingPathComponent("\(agent.rawValue).\($0)") }
        if agent == .codex, ProcessInfo.processInfo.environment["CRABS_BUILTIN_PETS"] == nil { out += officialCodex() }
        out.append(Sprites.directory.deletingLastPathComponent().appendingPathComponent("pets/\(agent.rawValue).png"))
        return out
    }

    /// 官方 Codex 宠物的图受 OpenAI 条款约束，不能打包进来；本机装了 Codex 的编辑器插件就直接读它自带的那份
    private static func officialCodex() -> [URL] {
        let fm = FileManager.default, home = fm.homeDirectoryForCurrentUser
        var found: [(URL, Date)] = []
        for editor in [".vscode", ".cursor", ".windsurf", ".vscode-insiders"] {
            let ext = home.appendingPathComponent("\(editor)/extensions")
            for dir in (try? fm.contentsOfDirectory(atPath: ext.path)) ?? [] where dir.hasPrefix("openai.chatgpt-") {
                let assets = ext.appendingPathComponent("\(dir)/webview/assets")
                for f in (try? fm.contentsOfDirectory(atPath: assets.path)) ?? []
                where f.hasPrefix("codex-spritesheet-") && f.hasSuffix(".webp") {
                    let u = assets.appendingPathComponent(f)
                    let date = (try? fm.attributesOfItem(atPath: u.path))?[.modificationDate] as? Date
                    found.append((u, date ?? .distantPast))
                }
            }
        }
        return found.sorted { $0.1 > $1.1 }.map(\.0)
    }
}

extension Sprites {
    /// 某家吉祥物做某个动作的动画。name 用 Clawd 的动画名；right = 正往（本地坐标的）右边走
    static func anim(_ name: String, _ agent: Agent, right: Bool = false) -> SpriteAnim? {
        guard let pet = Pet.of(agent) else { return named(name) }
        switch name {
        case walking: return pet.anim(right ? .runRight : .runLeft)
        case happy: return pet.anim(.jumping)
        case alert: return pet.anim(.waiting)
        case dizzy: return pet.anim(.failed)
        case leaving: return pet.anim(.waving)
        case idle, sleeping, base: return pet.anim(.idle)
        case "working-debugger", "working-beacon", "working-thinking": return pet.anim(.review)
        default: return pet.anim(.working)
        }
    }

    /// 菜单里用的小图标
    static func icon(_ agent: Agent, height: CGFloat = 16) -> NSImage? {
        guard let a = anim(base, agent) else { return nil }
        // 只取身体部分，四周的空白不要
        let body = CGRect(x: a.bodyMinX, y: a.canvas.height - a.bodyTopY, width: a.bodyMaxX - a.bodyMinX, height: a.bodyTopY - a.feetY)
        guard let img = agent == .claude ? a.frames[0] : a.frames[0].cropping(to: body) else { return nil }
        let w = (CGFloat(img.width) / CGFloat(img.height) * height).rounded()
        return NSImage(size: NSSize(width: w, height: height), flipped: false) { rect in
            guard let ctx = NSGraphicsContext.current?.cgContext else { return false }
            ctx.interpolationQuality = agent == .claude ? .none : .high
            ctx.draw(img, in: rect)
            return true
        }
    }
}
