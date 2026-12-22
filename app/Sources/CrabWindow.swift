import AppKit

/// 螃蟹外观由状态决定（含"已读"）
enum Look {
    case resting      // 待命 / 已读的完成
    case sleeping     // 刚开会话还没提问
    case walking      // 干活中
    case hopping      // 跑完了，未读
    case shaking      // 等授权/输入，未读
    case waiting      // 等授权/输入，已读
    case broken       // 出错
}

// MARK: - 螃蟹视图

/// 在"本地坐标"（脚朝下）里画 Clawd，再按所在的边旋转
final class CrabView: NSView {
    static let badgeSize: CGFloat = 16
    /// 名牌字号：跟着螃蟹大小缩放（中号约 8pt）
    static var tagFontSize: CGFloat { min(max(Sprites.unit * 2.5, 7), 12) }
    /// 脚下名牌的高度
    static var tagHeight: CGFloat { ceil(tagFontSize + 5) }
    /// 脚底离屏幕边的距离（脚下放名牌，再给 GIF 里的影子/道具留一点空间）
    static var baseline: CGFloat { 2 + tagHeight + 3 }

    /// 名牌配色：由 AppDelegate 按会话分配，同时在场的螃蟹尽量不撞色
    static let palette: [NSColor] = [
        NSColor(srgbRed: 0.85, green: 0.33, blue: 0.31, alpha: 1),   // 红
        NSColor(srgbRed: 0.93, green: 0.55, blue: 0.20, alpha: 1),   // 橙
        NSColor(srgbRed: 0.78, green: 0.62, blue: 0.10, alpha: 1),   // 金
        NSColor(srgbRed: 0.30, green: 0.66, blue: 0.36, alpha: 1),   // 绿
        NSColor(srgbRed: 0.16, green: 0.62, blue: 0.62, alpha: 1),   // 青
        NSColor(srgbRed: 0.26, green: 0.52, blue: 0.86, alpha: 1),   // 蓝
        NSColor(srgbRed: 0.53, green: 0.40, blue: 0.85, alpha: 1),   // 紫
        NSColor(srgbRed: 0.84, green: 0.38, blue: 0.64, alpha: 1),   // 粉
    ]

    /// 本地尺寸（横边时就是窗口尺寸；竖边时宽高互换）
    static var localSize: CGSize = computeLocalSize()

    static func computeLocalSize() -> CGSize {
        var half: CGFloat = 30, up: CGFloat = 60
        for name in Sprites.working + [Sprites.walking, Sprites.happy, Sprites.alert, Sprites.dizzy,
                                       Sprites.sleeping, Sprites.idle, Sprites.leaving] {
            guard let a = Sprites.named(name) else { continue }
            let r = Sprites.drawRect(a, centerX: 0, baseline: 0)
            half = max(half, -r.minX, r.maxX)
            up = max(up, r.maxY, Sprites.bodyRect(a, centerX: 0, baseline: 0).maxY + badgeSize + 6)
        }
        for agent in Agent.allCases {   // 图集的格子四周有空白，只要身体和徽章放得下就行
            guard let a = Pet.of(agent)?.anim(.idle) else { continue }
            let r = Sprites.drawRect(a, centerX: 0, baseline: 0)
            half = max(half, -r.minX, r.maxX)
            up = max(up, r.maxY, Sprites.bodyRect(a, centerX: 0, baseline: 0).maxY + badgeSize + 6)
        }
        return CGSize(width: ceil(half * 2), height: ceil(up + baseline))
    }

    /// 切换大小：更新像素单位并重算窗口尺寸
    static func setUnit(_ u: CGFloat) {
        Sprites.unit = u
        localSize = computeLocalSize()
    }

    var edge: Edge = .bottom { didSet { needsDisplay = true } }
    var anim: SpriteAnim?
    var image: CGImage?
    var badge: (color: NSColor, symbol: String)?
    /// 水平镜像（走路动画只有朝左的版本，往右走时翻过来）
    var mirrored = false
    /// 脚下名牌（文件夹名），nil 不画
    var nameTag: String? { didSet { if nameTag != oldValue { needsDisplay = true } } }
    /// 名牌文字前的小符号（SF Symbols 名），标明会话不在普通终端里
    var tagSymbol: String? { didSet { if tagSymbol != oldValue { needsDisplay = true } } }
    var tagColor: NSColor = palette[0] { didSet { if tagColor != oldValue { needsDisplay = true } } }

    var onClick: (() -> Void)?
    var onMenu: ((NSEvent) -> NSMenu?)?
    var onDrag: ((NSPoint, NSPoint) -> Void)?   // (鼠标屏幕坐标, 按下时鼠标相对窗口原点的偏移)
    var onDrop: ((NSPoint) -> Void)?

    private var downPoint: NSPoint?
    private var grabOffset = NSPoint.zero
    private(set) var dragging = false

    override var isFlipped: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    private var toView: CGAffineTransform { EdgeGeometry.transform(edge, local: Self.localSize) }

    private var localBody: CGRect {
        guard let anim else { return .zero }
        return Sprites.bodyRect(anim, centerX: Self.localSize.width / 2, baseline: Self.baseline)
    }

    /// Clawd 身体所在矩形（视图坐标）
    var bodyRect: NSRect { localBody.applying(toView) }

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext, let anim, let image else { return }
        ctx.saveGState()
        ctx.concatenate(toView)
        ctx.interpolationQuality = anim.smooth ? .high : .none
        if mirrored {   // 绕身体中线左右翻转
            ctx.translateBy(x: Self.localSize.width, y: 0)
            ctx.scaleBy(x: -1, y: 1)
        }
        ctx.draw(image, in: Sprites.drawRect(anim, centerX: Self.localSize.width / 2, baseline: Self.baseline))
        ctx.restoreGState()

        if let nameTag, !nameTag.isEmpty { drawTag(nameTag, in: ctx) }

        // 徽章不旋转：放在身体"头顶"方向
        guard let badge else { return }
        let s = Self.badgeSize, b = localBody
        let localCenter = CGPoint(x: b.maxX - s * 0.1, y: min(b.maxY + s / 2 + 2, Self.localSize.height - s / 2 - 1))
        let c = localCenter.applying(toView)
        // 夹在窗口范围内
        let r = NSRect(x: min(max(c.x - s / 2, 0), bounds.width - s),
                       y: min(max(c.y - s / 2, 0), bounds.height - s), width: s, height: s)
        badge.color.setFill()
        NSBezierPath(ovalIn: r).fill()
        let str = NSAttributedString(string: badge.symbol, attributes: [
            .font: NSFont.systemFont(ofSize: 11, weight: .heavy), .foregroundColor: NSColor.white])
        let sz = str.size()
        str.draw(at: NSPoint(x: r.midX - sz.width / 2, y: r.midY - sz.height / 2))
    }

    /// 脚下的彩色名牌。位置跟着边旋转，但文字始终保持可读（顶边不倒着写，竖边沿边竖排）
    private func drawTag(_ text: String, in ctx: CGContext) {
        let font = NSFont.systemFont(ofSize: Self.tagFontSize, weight: .semibold, width: .condensed)
        let attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: NSColor.white]
        // 不超过一个排队间距（20 单位，留 2pt 缝），免得和邻居的名牌叠在一起；用窄体字多塞几个字
        let icon = tagSymbol.flatMap { Self.symbol($0, size: Self.tagFontSize - 1) }
        let iconW = icon.map { ceil($0.size.width) + 2 } ?? 0
        let padX: CGFloat = 3, full = min(Self.localSize.width - 2, Sprites.unit * 20 - 2), maxW = full - iconW
        func fits(_ t: String) -> Bool { (t as NSString).size(withAttributes: attrs).width + padX * 2 <= maxW }
        // 放不下就从尾部删字，直到"剩下的 + …"放得下
        var s = text
        if !fits(s) {
            while s.count > 1, !fits(s + "…") { s.removeLast() }
            s += "…"
        }
        let str = NSAttributedString(string: s, attributes: attrs)
        let sz = str.size()
        let w = min(maxW, ceil(sz.width) + padX * 2) + iconW, h = Self.tagHeight

        // 名牌中心（本地坐标：身体正下方、贴近屏幕边）→ 视图坐标
        let center = CGPoint(x: Self.localSize.width / 2, y: 2 + h / 2).applying(toView)
        let angle: CGFloat
        switch edge {
        case .bottom, .top: angle = 0
        case .left: angle = .pi / 2
        case .right: angle = -.pi / 2
        }
        ctx.saveGState()
        ctx.translateBy(x: center.x, y: center.y)
        ctx.rotate(by: angle)
        let r = CGRect(x: -w / 2, y: -h / 2, width: w, height: h)
        tagColor.withAlphaComponent(0.9).setFill()
        NSBezierPath(roundedRect: r, xRadius: h / 2, yRadius: h / 2).fill()
        icon?.draw(at: NSPoint(x: -w / 2 + padX, y: -icon!.size.height / 2), from: .zero, operation: .sourceOver, fraction: 1)
        str.draw(at: NSPoint(x: (iconW - sz.width) / 2, y: -sz.height / 2 + 0.5))
        ctx.restoreGState()
    }

    private static func symbol(_ name: String, size: CGFloat) -> NSImage? {
        let conf = NSImage.SymbolConfiguration(pointSize: size, weight: .bold).applying(.init(paletteColors: [.white]))
        return NSImage(systemSymbolName: name, accessibilityDescription: nil)?.withSymbolConfiguration(conf)
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        let p = convert(point, from: superview).applying(toView.inverted())
        return localBody.insetBy(dx: -4, dy: -4).contains(p) ? self : nil
    }

    // MARK: 点击 / 拖拽

    override func mouseDown(with event: NSEvent) {
        downPoint = NSEvent.mouseLocation
        let o = window?.frame.origin ?? .zero
        grabOffset = NSPoint(x: downPoint!.x - o.x, y: downPoint!.y - o.y)
        dragging = false
    }

    override func mouseDragged(with event: NSEvent) {
        guard let start = downPoint else { return }
        let p = NSEvent.mouseLocation
        if !dragging, hypot(p.x - start.x, p.y - start.y) > 4 { dragging = true }
        if dragging { onDrag?(p, grabOffset) }
    }

    override func mouseUp(with event: NSEvent) {
        defer { downPoint = nil; dragging = false }
        if dragging { return onDrop?(NSEvent.mouseLocation) ?? () }
        if event.modifierFlags.contains(.control) { return rightMouseDown(with: event) }
        onClick?()
    }

    override func rightMouseDown(with event: NSEvent) {
        if let menu = onMenu?(event) { NSMenu.popUpContextMenu(menu, with: event, for: self) }
    }
}

// MARK: - 透明悬浮面板

func makeFloatingPanel(size: CGSize, clickable: Bool) -> NSPanel {
    let p = NSPanel(contentRect: NSRect(origin: .zero, size: size),
                    styleMask: [.borderless, .nonactivatingPanel],
                    backing: .buffered, defer: false)
    p.isOpaque = false
    p.backgroundColor = .clear
    p.hasShadow = false
    p.level = .floating
    p.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
    p.hidesOnDeactivate = false
    p.isReleasedWhenClosed = false
    p.ignoresMouseEvents = !clickable
    p.becomesKeyOnlyIfNeeded = true
    return p
}

// MARK: - 气泡

final class Bubble {
    private let panel = makeFloatingPanel(size: CGSize(width: 10, height: 10), clickable: false)
    private let label = NSTextField(wrappingLabelWithString: "")
    private let box = NSView()
    static let maxWidth: CGFloat = 280

    init() {
        box.wantsLayer = true
        box.layer?.cornerRadius = 8
        box.layer?.backgroundColor = NSColor(white: 0.12, alpha: 0.92).cgColor
        label.isSelectable = false
        label.maximumNumberOfLines = 5
        label.lineBreakMode = .byTruncatingTail
        box.addSubview(label)
        panel.contentView = box
    }

    var isVisible: Bool { panel.isVisible }

    /// anchor：螃蟹身体在屏幕上的矩形；气泡朝屏幕内侧弹出
    func show(_ text: NSAttributedString, beside anchor: NSRect, edge: Edge, on screen: NSScreen) {
        label.attributedStringValue = text
        label.preferredMaxLayoutWidth = Self.maxWidth
        let fit = label.sizeThatFits(NSSize(width: Self.maxWidth, height: 400))
        let pad: CGFloat = 8
        let w = min(Self.maxWidth, ceil(fit.width)) + pad * 2
        let h = ceil(fit.height) + pad * 2
        label.frame = NSRect(x: pad, y: pad, width: w - pad * 2, height: h - pad * 2)
        panel.setFrame(floatingFrame(size: CGSize(width: w, height: h), beside: anchor, edge: edge, on: screen), display: true)
        panel.orderFrontRegardless()
    }

    func hide() { panel.orderOut(nil) }
    func close() { panel.close() }
}
