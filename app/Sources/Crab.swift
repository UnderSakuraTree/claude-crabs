import AppKit

/// 一只螃蟹 = 一个会话（Claude Code 是 Clawd，其他 CLI 是各自的吉祥物）
final class Crab {
    private(set) var id: String
    private(set) var record: SessionRecord
    let panel: NSPanel
    let view = CrabView(frame: NSRect(origin: .zero, size: CrabView.localSize))
    private let bubble = Bubble()

    /// 用户点过/看过的状态（record.stateKey），用来区分"未读"
    var seenKey: String?
    var homeT: CGFloat = 0   // 沿边的目标位置（见 EdgeGeometry.t）
    var t: CGFloat           // 沿边的当前位置
    /// 原地走动（溜达/归位）允许的范围，由 AppDelegate 按左右邻居的当前位置每帧设置，防止叠在一起
    var lo: CGFloat = -.infinity
    var hi: CGFloat = .infinity
    private var dir: CGFloat = 1
    /// 最近一次移动的方向（沿边 t 的正负），用来决定走路动画朝哪边
    private var moveDir: CGFloat = -1
    private var tick = 0
    private var hovering = false
    private var bubbleUntil: Date?

    /// 这个会话正等着回话的授权请求（由 AppDelegate 每次同步时设置）
    private(set) var approvals: [ApprovalRequest] = []
    private var approvalPanel: ApprovalPanel?
    /// 在这之前自动显示授权面板；之后鼠标移到螃蟹上才显示
    private var approvalUntil = Date.distantPast
    /// 鼠标从螃蟹移到面板的路上，面板先别收
    private var approvalLinger = Date.distantPast
    var onAnswer: ((Crab, ApprovalRequest, Approvals.Answer) -> Void)?

    // 动画
    private var animName = ""
    private var animStart: Double = 0
    // 干活时偶尔溜达一下（大部分时间显示当前在干什么）
    private var strolling = false
    private var phaseUntil: Double = 0
    // 离场
    private(set) var leaving = false
    private var leaveStart: Double = 0

    /// 显示名：自定义名 > 终端标签标题 > 项目目录名（由 AppDelegate 每次同步时设置）
    var displayName = ""
    /// 名牌颜色（CrabView.palette 的下标），由 AppDelegate 分配
    var colorIndex = 0
    var onActivate: ((Crab) -> Void)?
    var onDismiss: ((Crab) -> Void)?
    var onRename: ((Crab) -> Void)?
    /// 拖拽放下：(被拖的螃蟹, 鼠标屏幕坐标)
    var onDrop: ((Crab, NSPoint) -> Void)?

    var dragging: Bool { view.dragging }

    init(record: SessionRecord, startT: CGFloat) {
        self.id = record.sessionId
        self.record = record
        self.t = startT
        panel = makeFloatingPanel(size: CrabView.localSize, clickable: true)
        panel.ignoresMouseEvents = true
        panel.contentView = view
        tick = Int.random(in: 0..<100)
        dir = Bool.random() ? 1 : -1
        view.onClick = { [weak self] in self.map { $0.onActivate?($0) } }
        view.onMenu = { [weak self] _ in self?.makeMenu() }
        view.onDrag = { [weak self] p, grab in
            guard let self else { return }
            self.bubble.hide()
            self.panel.setFrameOrigin(NSPoint(x: p.x - grab.x, y: p.y - grab.y))
        }
        view.onDrop = { [weak self] p in self.map { $0.onDrop?($0, p) } }
    }

    var unseen: Bool { seenKey != record.stateKey }

    var look: Look {
        switch record.crabState {
        case .working: return .walking
        case .done: return unseen ? .hopping : .resting
        case .attention: return unseen ? .shaking : .waiting
        case .error: return .broken
        case .idle: return .sleeping
        }
    }

    /// 返回 true 表示进入了一个"需要提醒"的新状态
    @discardableResult
    func update(_ rec: SessionRecord) -> Bool {
        let changed = rec.stateKey != record.stateKey
        record = rec
        if changed, look == .hopping || look == .shaking {
            bubbleUntil = Date().addingTimeInterval(6)
            return true
        }
        return false
    }

    /// 占位螃蟹（进程发现）被真正的 hook 会话接管：沿用同一只，不重新进场
    func adopt(_ rec: SessionRecord) -> Bool {
        id = rec.sessionId
        return update(rec)
    }

    /// autoShow：有新请求时自动弹出面板（你正看着那个会话时不弹）
    func setApprovals(_ list: [ApprovalRequest], autoShow: () -> Bool) {
        guard list != approvals else { return }
        let fresh = list.contains { r in !approvals.contains(r) }
        approvals = list
        if fresh, autoShow() { approvalUntil = Date().addingTimeInterval(20) }
        if list.isEmpty { approvalPanel?.hide() }
    }

    /// 不弹自动气泡（短回合）
    func quiet() { bubbleUntil = nil }

    func markSeen() {
        seenKey = record.stateKey
        bubbleUntil = nil
    }

    /// 播放离场动画；结束后 finishedLeaving 为 true
    func leave(now: Double) {
        guard !leaving else { return }
        leaving = true
        leaveStart = now
        hovering = false
        bubble.hide()
        approvalPanel?.hide()
        panel.ignoresMouseEvents = true
    }

    func finishedLeaving(now: Double) -> Bool {
        guard leaving else { return false }
        // Clawd 的离场动画自己会走出画面；其他吉祥物是挥手，挥两下再消失
        let d = Sprites.anim(Sprites.leaving, record.agentKind)?.duration ?? 0
        return now - leaveStart > max(record.agentKind == .claude ? d : d * 2, 0.3)
    }

    /// 往某个方向走一步会不会挤进邻居的身位（只拦"往里挤"，往外让开总是允许）
    private func canMove(by step: CGFloat) -> Bool {
        step > 0 ? t + step <= hi : t + step >= lo
    }

    // MARK: 动画（20fps）

    func step(geo: EdgeGeometry, screen: NSScreen, now: Double) {
        tick += 1
        var name = Sprites.idle
        var badge: (NSColor, String)?
        var jitter: CGFloat = 0
        var loop = true

        // 离家太远（刚出生/队伍重排）就走回去；干活时允许在家附近溜达
        let wandering = look == .walking
        let dist = homeT - t
        var moving = false
        if !leaving, !dragging, abs(dist) > (wandering ? 24 : 0.5) {
            let step = (dist > 0 ? 1 : -1) * min(abs(dist) > 30 ? 4 : 1.5, abs(dist))
            // 远距离（进场/拖放后归队）直接穿过去；近处归位时别挤到邻居身上，等它让开
            if abs(dist) > 30 || canMove(by: step) {
                t += step
                moveDir = step > 0 ? 1 : -1
                moving = true
            }
        }

        if leaving {
            name = Sprites.leaving
            loop = record.agentKind != .claude
        } else {
            switch look {
            case .walking:
                if now >= phaseUntil {
                    strolling.toggle()
                    phaseUntil = now + (strolling ? .random(in: 2...3.5) : .random(in: 12...25))
                    if strolling { dir = Bool.random() ? 1 : -1 }
                }
                // 只在"思考"时溜达，正在用工具/压缩时专心干活
                if strolling && record.activity == "thinking" && !moving && !dragging {
                    if canMove(by: dir * 0.8) {
                        t += dir * 0.8
                        moveDir = dir
                        moving = true
                    }
                    // 走太远或碰到邻居就掉头
                    if abs(t - homeT) > 20 || !canMove(by: dir * 0.8) { dir = t > homeT ? -1 : 1 }
                }
                name = Crab.workAnim(for: record)
                // 工具刚失败：晕一下
                if let f = record.lastFailureAt, Date().timeIntervalSince1970 - f < 2.5 { name = Sprites.dizzy }
            case .hopping:
                name = Sprites.happy
                badge = (.systemGreen, "✓")
            case .shaking:
                name = Sprites.alert
                jitter = (tick / 2) % 2 == 0 ? 1.5 : -1.5
                badge = (.systemRed, "!")
            case .waiting:
                name = Sprites.alert
                badge = (.systemOrange, "!")
            case .broken:
                name = Sprites.dizzy
                badge = (.systemGray, "×")
            case .sleeping:
                name = Sprites.sleeping
            case .resting:
                name = Sprites.idle
            }
            if moving { name = Sprites.walking }
        }

        if name != animName {
            animName = name
            animStart = now
        }
        // 走路动画默认朝左（本地坐标 -x）。t 增大在底边/左边是本地 +x，在顶边/右边是本地 -x
        let localDir = moveDir * (geo.edge == .top || geo.edge == .right ? -1 : 1)
        let agent = record.agentKind
        let anim = Sprites.anim(animName, agent, right: localDir > 0) ?? Sprites.named(Sprites.base)
        view.anim = anim
        view.image = anim?.frame(at: now - animStart, loop: loop)
        view.badge = badge.map { (color: $0.0, symbol: $0.1) }
        view.mirrored = agent == .claude && animName == Sprites.walking && localDir > 0   // 图集里有朝右的，不用翻
        view.nameTag = leaving ? nil : record.projectName
        view.tagSymbol = record.surfaceKind.symbol
        view.tagColor = CrabView.palette[colorIndex % CrabView.palette.count]
        view.needsDisplay = true

        if view.edge != geo.edge { view.edge = geo.edge }
        if !dragging {
            var f = geo.windowFrame(t: (t + jitter).rounded())
            f.origin = NSPoint(x: f.origin.x.rounded(), y: f.origin.y.rounded())
            if panel.frame != f { panel.setFrame(f, display: false) }
        }
        if !panel.isVisible { panel.orderFrontRegardless() }

        // 只有鼠标在 Clawd 身上时才接收鼠标事件，其余透明区域点击穿透
        let body = view.bodyRect.offsetBy(dx: panel.frame.minX, dy: panel.frame.minY)
        let inside = dragging || (!leaving && body.insetBy(dx: -4, dy: -4).contains(NSEvent.mouseLocation))
        if panel.ignoresMouseEvents == inside { panel.ignoresMouseEvents = !inside }
        if inside != hovering {
            hovering = inside
            if inside { bubbleUntil = nil }
        }

        if showApproval(beside: body, edge: geo.edge, on: screen) {
            if bubble.isVisible { bubble.hide() }
            return
        }
        let wantBubble = !leaving && !dragging && (hovering || (bubbleUntil.map { $0 > Date() } ?? false))
        if wantBubble { bubble.show(bubbleText(), beside: body, edge: geo.edge, on: screen) }
        else if bubble.isVisible { bubble.hide() }
    }

    /// 有授权请求时，用授权面板代替气泡。返回 true = 面板正显示着
    private func showApproval(beside body: NSRect, edge: Edge, on screen: NSScreen) -> Bool {
        guard !leaving, !dragging, let r = approvals.first else { return false }
        let now = Date()
        let overPanel = approvalPanel.map { $0.isVisible && $0.frame.insetBy(dx: -6, dy: -6).contains(NSEvent.mouseLocation) } ?? false
        if hovering || overPanel { approvalLinger = now.addingTimeInterval(0.8) }
        guard now < approvalUntil || now < approvalLinger else {
            approvalPanel?.hide()
            return false
        }
        if approvalPanel == nil {
            let p = ApprovalPanel()
            p.onAnswer = { [weak self] r, a in self.map { $0.onAnswer?($0, r, a) } }
            approvalPanel = p
        }
        approvalPanel?.show(r, name: displayName.isEmpty ? record.projectName : displayName,
                            more: approvals.count - 1, beside: body, edge: edge, on: screen)
        return true
    }

    // MARK: 文案 & 菜单

    /// 干活时显示什么动画：子代理 > 压缩 > 具体工具 > 思考
    static func workAnim(for r: SessionRecord) -> String {
        let subs = r.subagents?.count ?? 0
        if subs >= 2 { return "working-juggling" }
        if subs == 1 { return "working-conducting" }
        if r.activity == "compacting" { return "working-sweeping" }
        guard r.activity == "tool", let tool = r.tool else { return "working-thinking" }
        switch tool {
        case "Bash", "BashOutput", "KillShell": return "working-building"
        case "Edit", "Write", "MultiEdit", "NotebookEdit": return "working-typing"
        case "Read", "Grep", "Glob", "LS", "LSP": return "working-debugger"
        case "WebFetch", "WebSearch": return "working-beacon"
        case "Task", "Agent": return "working-conducting"
        case "TodoWrite", "TaskCreate", "TaskUpdate": return "working-pushing"
        case "EnterWorktree", "ExitWorktree": return "working-carrying"
        default: return tool.hasPrefix("mcp__") ? "working-wizard" : "working-typing"
        }
    }

    static func formatDuration(_ s: Double) -> String {
        let s = Int(max(0, s))
        if Language.isEnglish {
            if s < 60 { return "\(s)s" }
            if s < 3600 { return "\(s / 60)m \(s % 60)s" }
            return "\(s / 3600)h \(s % 3600 / 60)m"
        }
        if s < 60 { return "\(s) 秒" }
        if s < 3600 { return "\(s / 60) 分 \(s % 60) 秒" }
        return "\(s / 3600) 小时 \(s % 3600 / 60) 分"
    }

    /// 状态附带的时间信息，如"已跑 2 分 3 秒" / "用时 45 秒 · 闲置 10 分 2 秒"
    var timeInfo: String {
        let now = Date().timeIntervalSince1970
        switch record.crabState {
        case .working, .attention:
            guard let s = record.turnStartedAt else { return "" }
            return tr("已跑 ", "Running ") + Crab.formatDuration(now - s)
        case .done, .error:
            var parts: [String] = []
            if let d = record.turnDuration, d > 0 { parts.append(tr("用时 ", "Took ") + Crab.formatDuration(d)) }
            if let s = record.stateSince, s > 0 { parts.append(tr("闲置 ", "Idle ") + Crab.formatDuration(now - s)) }
            return parts.joined(separator: " · ")
        case .idle:
            return ""
        }
    }

    /// 气泡第一行用的短时间：干活/等你时"已跑多久"，跑完/出错时"用时多久"（没有就"闲置多久"）
    private var shortTime: String {
        let now = Date().timeIntervalSince1970
        switch record.crabState {
        case .working, .attention:
            return record.turnStartedAt.map { tr("已跑 ", "Running ") + Crab.formatDuration(now - $0) } ?? ""
        case .done, .error:
            if let d = record.turnDuration, d > 0 { return tr("用时 ", "Took ") + Crab.formatDuration(d) }
            return record.stateSince.map { tr("闲置 ", "Idle ") + Crab.formatDuration(now - $0) } ?? ""
        case .idle:
            return ""
        }
    }

    /// "干活中"；不是普通的 Claude 终端会话就标明来源："Grok · 后台 · 干活中"
    var stateLine: String {
        var parts: [String] = []
        if record.agentKind != .claude { parts.append(record.agentKind.label) }
        if record.surfaceKind != .terminal { parts.append(record.surfaceKind.label) }
        return (parts + [record.crabState.label]).joined(separator: " · ")
    }

    /// 气泡只放三行：名字 / 状态 / 时间
    private func bubbleText() -> NSAttributedString {
        let name = displayName.isEmpty ? record.projectName : displayName
        let out = NSMutableAttributedString(string: name, attributes: [
            .font: NSFont.systemFont(ofSize: 12, weight: .semibold), .foregroundColor: NSColor.white])
        out.append(NSAttributedString(string: "\n" + stateLine, attributes: [
            .font: NSFont.systemFont(ofSize: 11), .foregroundColor: NSColor(white: 0.9, alpha: 1)]))
        let time = shortTime
        if !time.isEmpty {
            out.append(NSAttributedString(string: "\n" + time, attributes: [
                .font: NSFont.systemFont(ofSize: 11), .foregroundColor: NSColor(white: 0.7, alpha: 1)]))
        }
        return out
    }

    private func makeMenu() -> NSMenu {
        let m = NSMenu()
        m.addItem(ClosureMenuItem(tr("跳到这个会话", "Go to this session")) { [weak self] in self.map { $0.onActivate?($0) } })
        m.addItem(ClosureMenuItem(tr("标记已读", "Mark as read")) { [weak self] in self?.markSeen() })
        m.addItem(ClosureMenuItem(tr("重命名…", "Rename…")) { [weak self] in self.map { $0.onRename?($0) } })
        m.addItem(ClosureMenuItem(tr("赶走这只螃蟹", "Shoo this crab away")) { [weak self] in self.map { $0.onDismiss?($0) } })
        m.addItem(.separator())
        m.addItem(ClosureMenuItem(tr("退出 Crabs", "Quit Crabs")) { NSApp.terminate(nil) })
        return m
    }

    func close() {
        bubble.close()
        approvalPanel?.close()
        panel.close()
    }
}

final class ClosureMenuItem: NSMenuItem {
    private let handler: () -> Void
    init(_ title: String, _ handler: @escaping () -> Void) {
        self.handler = handler
        super.init(title: title, action: #selector(fire), keyEquivalent: "")
        target = self
    }
    required init(coder: NSCoder) { fatalError() }
    @objc private func fire() { handler() }
}
