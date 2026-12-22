import AppKit

/// 状态目录，默认 ~/.claude/crabs
let crabsHome = ProcessInfo.processInfo.environment["CRABS_HOME"].map { URL(fileURLWithPath: $0) }
    ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".claude/crabs")

enum Edge: String, Codable, CaseIterable {
    case bottom, top, left, right

    var label: String {
        switch self {
        case .bottom: return tr("底部", "Bottom")
        case .top: return tr("顶部（倒挂）", "Top (upside down)")
        case .left: return tr("左侧（爬墙）", "Left (wall climb)")
        case .right: return tr("右侧（爬墙）", "Right (wall climb)")
        }
    }
    var vertical: Bool { self == .left || self == .right }
}

/// 旧版的三档大小（只用来读旧配置，以及当作默认值）
enum CrabSize: String, Codable, CaseIterable {
    case small, medium, large

    /// 一个 Clawd 像素对应的屏幕点数
    var unit: CGFloat { [CrabSize.small: 2.4, .medium: 3.2, .large: 4.2][self]! }
}

enum Anchor: String, Codable, CaseIterable {
    case start, center, end

    func label(for edge: Edge) -> String {
        switch self {
        case .start: return edge.vertical ? tr("靠上", "Top") : tr("靠左", "Left")
        case .center: return tr("居中", "Center")
        case .end: return edge.vertical ? tr("靠下", "Bottom") : tr("靠右", "Right")
        }
    }
}

/// ~/.claude/crabs/config.json；菜单栏和拖拽都会写它，手改后 App 会自动重新读取
struct Config: Codable, Equatable {
    var edge: Edge = .bottom
    var anchor: Anchor = .end
    /// 离对齐点的距离（pt）。start/end 为向内的距离，center 为沿边方向的偏移（左/上为负）
    var offset: CGFloat = 0
    /// 显示器名称（NSScreen.localizedName），nil = 主显示器
    var screen: String?
    var sound: Bool = true
    /// 大小：一个 Clawd 像素对应的屏幕点数，连续可调（中号 = 3.2）
    var size: CGFloat = CrabSize.medium.unit
    static let sizeRange: ClosedRange<CGFloat> = 1.6...6.4
    /// 一轮短于这么多秒就不响、不弹气泡（Clawd 照样蹦）
    var minTurnSeconds: Double = 20
    /// 自定义名字：key 为终端窗格（paneKey）或 sessionId
    var aliases: [String: String] = [:]
    /// 界面语言：跟随系统 / 中文 / English
    var language: Language = .system
    /// 不显示的 CLI / 会话来源（Agent、Surface 的 rawValue）。脚本调用（claude -p、codex exec…）来去匆匆，默认不显示
    var hiddenAgents: Set<String> = []
    var hiddenSurfaces: Set<String> = [Surface.headless.rawValue]
    /// 在螃蟹上直接允许 / 拒绝授权
    var approvals: Bool = true

    init() {}

    func shows(_ r: SessionRecord) -> Bool {
        !hiddenAgents.contains(r.agentKind.rawValue) && !hiddenSurfaces.contains(r.surfaceKind.rawValue)
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = Config()
        edge = (try? c.decodeIfPresent(Edge.self, forKey: .edge)) ?? d.edge
        anchor = (try? c.decodeIfPresent(Anchor.self, forKey: .anchor)) ?? d.anchor
        offset = (try? c.decodeIfPresent(CGFloat.self, forKey: .offset)) ?? d.offset
        screen = try? c.decodeIfPresent(String.self, forKey: .screen)
        sound = (try? c.decodeIfPresent(Bool.self, forKey: .sound)) ?? d.sound
        if let v = try? c.decodeIfPresent(CGFloat.self, forKey: .size) {
            size = min(max(v, Self.sizeRange.lowerBound), Self.sizeRange.upperBound)
        } else {
            size = ((try? c.decodeIfPresent(CrabSize.self, forKey: .size)) ?? nil)?.unit ?? d.size  // 旧配置 "small"/"medium"/"large"
        }
        minTurnSeconds = (try? c.decodeIfPresent(Double.self, forKey: .minTurnSeconds)) ?? d.minTurnSeconds
        aliases = (try? c.decodeIfPresent([String: String].self, forKey: .aliases)) ?? d.aliases
        language = (try? c.decodeIfPresent(Language.self, forKey: .language)) ?? d.language
        hiddenAgents = (try? c.decodeIfPresent(Set<String>.self, forKey: .hiddenAgents)) ?? d.hiddenAgents
        hiddenSurfaces = (try? c.decodeIfPresent(Set<String>.self, forKey: .hiddenSurfaces)) ?? d.hiddenSurfaces
        approvals = (try? c.decodeIfPresent(Bool.self, forKey: .approvals)) ?? d.approvals
    }

    static func load(_ url: URL) -> Config {
        guard let data = try? Data(contentsOf: url), let c = try? JSONDecoder().decode(Config.self, from: data) else {
            return Config()
        }
        return c
    }

    func save(_ url: URL) {
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        try? enc.encode(self).write(to: url, options: .atomic)
    }

    var targetScreen: NSScreen? {
        if let name = screen, let s = NSScreen.screens.first(where: { $0.localizedName == name }) { return s }
        return NSScreen.screens.first
    }
}

/// 沿某条屏幕边的几何。螃蟹在"本地坐标"里画（脚朝下，宽 W 高 H），再按边旋转到屏幕上。
/// t = 沿边距离：横边从左往右，竖边从上往下。
struct EdgeGeometry {
    let edge: Edge
    let vf: CGRect          // 屏幕可用区域（去掉菜单栏和 Dock）
    let local: CGSize       // 螃蟹窗口的本地尺寸

    var length: CGFloat { edge.vertical ? vf.height : vf.width }

    func t(of p: NSPoint) -> CGFloat { edge.vertical ? vf.maxY - p.y : p.x - vf.minX }

    func windowFrame(t: CGFloat) -> NSRect {
        let W = local.width, H = local.height
        let c = edge.vertical ? vf.maxY - t : vf.minX + t
        switch edge {
        case .bottom: return NSRect(x: c - W / 2, y: vf.minY, width: W, height: H)
        case .top: return NSRect(x: c - W / 2, y: vf.maxY - H, width: W, height: H)
        case .left: return NSRect(x: vf.minX, y: c - W / 2, width: H, height: W)
        case .right: return NSRect(x: vf.maxX - H, y: c - W / 2, width: H, height: W)
        }
    }

    /// 本地坐标 → 窗口视图坐标（纯旋转，保证 Clawd 不被镜像）
    static func transform(_ edge: Edge, local: CGSize) -> CGAffineTransform {
        let W = local.width, H = local.height
        switch edge {
        case .bottom: return .identity
        case .top: return CGAffineTransform(a: -1, b: 0, c: 0, d: -1, tx: W, ty: H)    // 倒挂
        case .left: return CGAffineTransform(a: 0, b: -1, c: 1, d: 0, tx: 0, ty: W)    // 脚朝左
        case .right: return CGAffineTransform(a: 0, b: 1, c: -1, d: 0, tx: H, ty: 0)   // 脚朝右
        }
    }

    /// 把屏幕上任意一点换算成"最近的边 + 对齐 + 偏移"（拖拽放下时用）
    static func placement(for p: NSPoint, in vf: CGRect, margin: CGFloat) -> (Edge, Anchor, CGFloat) {
        let d: [(Edge, CGFloat)] = [(.bottom, p.y - vf.minY), (.top, vf.maxY - p.y),
                                    (.left, p.x - vf.minX), (.right, vf.maxX - p.x)]
        let edge = d.min { $0.1 < $1.1 }!.0
        let g = EdgeGeometry(edge: edge, vf: vf, local: .zero)
        let t = min(max(g.t(of: p), 0), g.length), L = g.length
        if t < L / 3 { return (edge, .start, max(0, t - margin)) }
        if t > L * 2 / 3 { return (edge, .end, max(0, L - t - margin)) }
        return (edge, .center, (t - L / 2).rounded())
    }
}
