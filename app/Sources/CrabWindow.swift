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
    /// 脚底离屏幕边的距离（给 GIF 里脚下的影子/道具留一点空间）
    static let baseline: CGFloat = 4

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
        ctx.interpolationQuality = .none
        ctx.draw(image, in: Sprites.drawRect(anim, centerX: Self.localSize.width / 2, baseline: Self.baseline))
        ctx.restoreGState()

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
        let vf = screen.visibleFrame
        var x: CGFloat, y: CGFloat
        switch edge {
        case .bottom: x = anchor.midX - w / 2; y = anchor.maxY + 4
        case .top: x = anchor.midX - w / 2; y = anchor.minY - h - 4
        case .left: x = anchor.maxX + 4; y = anchor.midY - h / 2
        case .right: x = anchor.minX - w - 4; y = anchor.midY - h / 2
        }
        x = max(vf.minX + 4, min(x, vf.maxX - w - 4))
        y = max(vf.minY + 4, min(y, vf.maxY - h - 4))
        panel.setFrame(NSRect(x: x, y: y, width: w, height: h), display: true)
        panel.orderFrontRegardless()
    }

    func hide() { panel.orderOut(nil) }
    func close() { panel.close() }
}
