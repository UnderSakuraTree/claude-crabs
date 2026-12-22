import AppKit

/// 菜单栏里的 Clawd：会话列表、位置、大小、提示音、演示模式
final class StatusMenu: NSObject, NSMenuDelegate {
    private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private unowned let app: AppDelegate
    private let menu = NSMenu()

    init(app: AppDelegate) {
        self.app = app
        super.init()
        item.button?.image = Self.icon()
        item.button?.toolTip = "Crabs"
        menu.delegate = self
        item.menu = menu
    }

    /// 每次打开菜单时重建，保证会话列表和耗时是最新的
    func menuNeedsUpdate(_ m: NSMenu) {
        m.removeAllItems()
        let c = app.config
        let crabs = app.orderedCrabs
        m.addItem(disabled(crabs.isEmpty ? tr("没有会话", "No sessions")
                                 : tr("\(crabs.count) 个会话 · 点击跳转", "\(crabs.count) session\(crabs.count == 1 ? "" : "s") · click to jump")))
        for crab in crabs {
            let time = crab.timeInfo
            let title = "\(Self.emoji(crab.look))  \(crab.displayName)　\(crab.stateLine)\(time.isEmpty ? "" : " · " + time)"
            let i = ClosureMenuItem(title) { [unowned app] in app.activate(crab) }
            i.image = Sprites.icon(crab.record.agentKind)
            i.toolTip = [crab.record.projectName, crab.record.detail ?? ""].filter { !$0.isEmpty }.joined(separator: "\n")
            m.addItem(i)
        }
        let accounts = app.usage.load()
        if !accounts.isEmpty {
            m.addItem(.separator())
            m.addItem(disabled(tr("已用额度", "Usage")))
            for a in accounts {
                let i = disabled(UsageStore.describe(a))
                i.image = Agent(rawValue: a.agent).flatMap { Sprites.icon($0) }
                i.toolTip = tr("更新于 ", "Updated ") + Crab.formatDuration(Date().timeIntervalSince1970 - a.updatedAt) + tr("前", " ago")
                m.addItem(i)
            }
        }
        m.addItem(.separator())

        m.addItem(submenu(tr("显示哪些会话", "Show sessions from"), Agent.allCases.map { a in
            let i = check(a.label, !c.hiddenAgents.contains(a.rawValue)) { [unowned app] in
                var n = app.config; n.hiddenAgents.formSymmetricDifference([a.rawValue]); app.apply(n)
            }
            i.image = Sprites.icon(a)
            return i
        } + [.separator()] + Surface.allCases.map { s in
            let i = check(s.label, !c.hiddenSurfaces.contains(s.rawValue)) { [unowned app] in
                var n = app.config; n.hiddenSurfaces.formSymmetricDifference([s.rawValue]); app.apply(n)
            }
            i.image = s.symbol.flatMap { NSImage(systemSymbolName: $0, accessibilityDescription: nil) }
            return i
        }))
        m.addItem(check(tr("在螃蟹上直接授权（Claude、Codex）", "Approve permissions from the crab (Claude, Codex)"), c.approvals) { [unowned app] in
            var n = app.config; n.approvals.toggle(); app.apply(n)
        })
        m.addItem(.separator())

        m.addItem(submenu(tr("位置", "Edge"), Edge.allCases.map { e in
            check(e.label, c.edge == e) { [unowned app] in var n = app.config; n.edge = e; app.apply(n) }
        }))
        m.addItem(submenu(tr("对齐", "Align"), Anchor.allCases.map { a in
            check(a.label(for: c.edge), c.anchor == a) { [unowned app] in var n = app.config; n.anchor = a; app.apply(n) }
        }))
        let offsets: [CGFloat] = c.anchor == .center ? [-400, -200, -100, 0, 100, 200, 400] : [0, 40, 100, 200, 400, 800]
        var offItems = offsets.map { o in
            check("\(Int(o)) pt", c.offset == o) { [unowned app] in var n = app.config; n.offset = o; app.apply(n) }
        }
        if !offsets.contains(c.offset) { offItems.insert(check("\(Int(c.offset)) pt" + tr("（自定义）", " (custom)"), true) {}, at: 0) }
        m.addItem(submenu(tr("偏移", "Offset"), offItems))

        var screens = [check(tr("主显示器", "Main display"), c.screen == nil) { [unowned app] in var n = app.config; n.screen = nil; app.apply(n) }]
        for s in NSScreen.screens.dropFirst() {
            let name = s.localizedName
            screens.append(check(name, c.screen == name) { [unowned app] in var n = app.config; n.screen = name; app.apply(n) })
        }
        m.addItem(submenu(tr("显示器", "Display"), screens))
        // 大小：滑块无极调节 + 常用档位（百分比相对中号）
        let base = CrabSize.medium.unit
        let setSize: (CGFloat) -> Void = { [unowned app] v in var n = app.config; n.size = v; app.apply(n) }
        let slider = NSMenuItem()
        slider.view = SizeSlider(value: c.size, range: Config.sizeRange, base: base, onChange: setSize)
        let pct = Int((c.size / base * 100).rounded())
        let presets: [CGFloat] = [0.5, 0.75, 1, 1.25, 1.5, 1.75, 2]
        m.addItem(submenu(tr("大小（\(pct)%）", "Size (\(pct)%)"), [slider, .separator()] + presets.map { p in
            check(p == 1 ? "100%" + tr("（默认）", " (default)") : "\(Int(p * 100))%", abs(c.size - base * p) < 0.01) { setSize(base * p) }
        }))
        m.addItem(.separator())

        m.addItem(check(tr("提示音", "Sound"), c.sound) { [unowned app] in var n = app.config; n.sound.toggle(); app.apply(n) })
        m.addItem(submenu(tr("短回合不提醒", "Skip alerts for short turns"), [0.0, 10, 20, 60, 180].map { sec in
            check(sec == 0 ? tr("总是提醒", "Always alert") : tr("短于 \(Int(sec)) 秒", "Shorter than \(Int(sec))s"), c.minTurnSeconds == sec) { [unowned app] in
                var n = app.config; n.minTurnSeconds = sec; app.apply(n)
            }
        }))
        m.addItem(check(tr("演示模式（5 只假的轮流切换状态）", "Demo mode (5 fake sessions cycling states)"), app.demo) { [unowned app] in app.demo.toggle() })
        m.addItem(submenu("Language / 语言", Language.allCases.map { l in
            check(l.label, c.language == l) { [unowned app] in var n = app.config; n.language = l; app.apply(n) }
        }))
        m.addItem(.separator())
        m.addItem(disabled(tr("提示：直接把 Clawd 拖到屏幕任意边即可换位置", "Tip: drag a Clawd to any screen edge to move the row")))
        m.addItem(ClosureMenuItem(tr("打开配置文件", "Open config file")) { [unowned app] in
            if !FileManager.default.fileExists(atPath: app.configURL.path) { app.config.save(app.configURL) }
            NSWorkspace.shared.open(app.configURL)
        })
        m.addItem(ClosureMenuItem(tr("退出 Crabs", "Quit Crabs")) { NSApp.terminate(nil) })
    }

    private static func emoji(_ look: Look) -> String {
        switch look {
        case .walking: return "🔨"
        case .hopping: return "✅"
        case .shaking, .waiting: return "❗"
        case .broken: return "❌"
        case .resting, .sleeping: return "💤"
        }
    }

    private func disabled(_ title: String) -> NSMenuItem {
        let i = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        i.isEnabled = false
        return i
    }

    private func check(_ title: String, _ on: Bool, _ handler: @escaping () -> Void) -> NSMenuItem {
        let i = ClosureMenuItem(title, handler)
        i.state = on ? .on : .off
        return i
    }

    private func submenu(_ title: String, _ items: [NSMenuItem]) -> NSMenuItem {
        let i = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        let sub = NSMenu()
        items.forEach(sub.addItem)
        i.submenu = sub
        return i
    }

    /// 静态 Clawd 缩成菜单栏大小（最近邻，保持像素感）
    private static func icon() -> NSImage? {
        guard let a = Sprites.named(Sprites.base) else { return nil }
        let h: CGFloat = 16
        let w = (a.canvas.width / a.canvas.height * h).rounded()
        return NSImage(size: NSSize(width: w, height: h), flipped: false) { rect in
            guard let ctx = NSGraphicsContext.current?.cgContext else { return false }
            ctx.interpolationQuality = .none
            ctx.draw(a.frames[0], in: rect)
            return true
        }
    }
}

/// 菜单里的大小滑块：拖动时实时生效
final class SizeSlider: NSView {
    private let label = NSTextField(labelWithString: "")
    private let slider: NSSlider
    private let base: CGFloat
    private let onChange: (CGFloat) -> Void

    init(value: CGFloat, range: ClosedRange<CGFloat>, base: CGFloat, onChange: @escaping (CGFloat) -> Void) {
        self.base = base
        self.onChange = onChange
        slider = NSSlider(value: Double(value), minValue: Double(range.lowerBound), maxValue: Double(range.upperBound),
                          target: nil, action: nil)
        super.init(frame: NSRect(x: 0, y: 0, width: 220, height: 48))
        label.font = .menuFont(ofSize: 0)
        label.textColor = .secondaryLabelColor
        label.frame = NSRect(x: 20, y: 26, width: 180, height: 16)
        slider.frame = NSRect(x: 18, y: 4, width: 184, height: 20)
        slider.isContinuous = true
        slider.target = self
        slider.action = #selector(changed)
        addSubview(label)
        addSubview(slider)
        updateLabel()
    }
    required init?(coder: NSCoder) { fatalError() }

    private func updateLabel() {
        label.stringValue = tr("拖动调节：", "Drag to resize: ") + "\(Int((CGFloat(slider.doubleValue) / base * 100).rounded()))%"
    }

    @objc private func changed() {
        updateLabel()
        onChange((CGFloat(slider.doubleValue) * 100).rounded() / 100)
    }
}

/// 演示模式：不依赖真实会话，5 只 Clawd 每 6 秒轮换一次状态
enum Demo {
    static let prefix = "demo-"
    private static let states: [(String, String)] = [
        ("working", "🔧 Bash"),
        ("done", "Fixed the convergence issue; all tests pass."),
        ("attention", "Claude needs your permission to use Bash"),
        ("error", "API overloaded"),
        ("idle", ""),
    ]

    static func records(now: Double) -> [SessionRecord] {
        let cycle = Int(now / 6)
        return (0..<5).map { i in
            let (state, detail) = states[(cycle + i) % states.count]
            return SessionRecord(
                sessionId: "\(prefix)\(i)", cwd: "/demo/demo-project-\(i + 1)", pid: getpid(),
                updatedAt: now, startedAt: Double(i), state: state, stateSince: Double(cycle * 6),
                detail: detail, firstPrompt: "Demo session \(i + 1)",
                agent: [Agent.claude, .codex, .grok, .agy, .claude][i].rawValue,
                surface: [Surface.terminal, .terminal, .background, .terminal, .app][i].rawValue)
        }
    }
}
