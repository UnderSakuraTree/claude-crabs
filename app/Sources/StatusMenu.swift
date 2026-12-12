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
        m.addItem(disabled(crabs.isEmpty ? "没有 Claude 会话" : "\(crabs.count) 个会话 · 点击跳转"))
        for crab in crabs {
            let time = crab.timeInfo
            let title = "\(Self.emoji(crab.look))  \(crab.displayName)　\(crab.record.crabState.label)\(time.isEmpty ? "" : " · " + time)"
            let i = ClosureMenuItem(title) { [unowned app] in app.activate(crab) }
            i.toolTip = [crab.record.projectName, crab.record.detail ?? ""].filter { !$0.isEmpty }.joined(separator: "\n")
            m.addItem(i)
        }
        m.addItem(.separator())

        m.addItem(submenu("位置", Edge.allCases.map { e in
            check(e.label, c.edge == e) { [unowned app] in var n = app.config; n.edge = e; app.apply(n) }
        }))
        m.addItem(submenu("对齐", Anchor.allCases.map { a in
            check(a.label(for: c.edge), c.anchor == a) { [unowned app] in var n = app.config; n.anchor = a; app.apply(n) }
        }))
        let offsets: [CGFloat] = c.anchor == .center ? [-400, -200, -100, 0, 100, 200, 400] : [0, 40, 100, 200, 400, 800]
        var offItems = offsets.map { o in
            check("\(Int(o)) pt", c.offset == o) { [unowned app] in var n = app.config; n.offset = o; app.apply(n) }
        }
        if !offsets.contains(c.offset) { offItems.insert(check("\(Int(c.offset)) pt（自定义）", true) {}, at: 0) }
        m.addItem(submenu("偏移", offItems))

        var screens = [check("主显示器", c.screen == nil) { [unowned app] in var n = app.config; n.screen = nil; app.apply(n) }]
        for s in NSScreen.screens.dropFirst() {
            let name = s.localizedName
            screens.append(check(name, c.screen == name) { [unowned app] in var n = app.config; n.screen = name; app.apply(n) })
        }
        m.addItem(submenu("显示器", screens))
        m.addItem(submenu("大小", CrabSize.allCases.map { s in
            check(s.label, c.size == s) { [unowned app] in var n = app.config; n.size = s; app.apply(n) }
        }))
        m.addItem(.separator())

        m.addItem(check("提示音", c.sound) { [unowned app] in var n = app.config; n.sound.toggle(); app.apply(n) })
        m.addItem(submenu("短回合不提醒", [0.0, 10, 20, 60, 180].map { sec in
            check(sec == 0 ? "总是提醒" : "短于 \(Int(sec)) 秒", c.minTurnSeconds == sec) { [unowned app] in
                var n = app.config; n.minTurnSeconds = sec; app.apply(n)
            }
        }))
        m.addItem(check("演示模式（5 只假 Clawd 轮流切换状态）", app.demo) { [unowned app] in app.demo.toggle() })
        m.addItem(.separator())
        m.addItem(disabled("提示：直接把 Clawd 拖到屏幕任意边即可换位置"))
        m.addItem(ClosureMenuItem("打开配置文件") { [unowned app] in
            if !FileManager.default.fileExists(atPath: app.configURL.path) { app.config.save(app.configURL) }
            NSWorkspace.shared.open(app.configURL)
        })
        m.addItem(ClosureMenuItem("退出 Crabs") { NSApp.terminate(nil) })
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

/// 演示模式：不依赖真实会话，5 只 Clawd 每 6 秒轮换一次状态
enum Demo {
    static let prefix = "demo-"
    private static let states: [(String, String)] = [
        ("working", "🔧 Bash"),
        ("done", "搞定了：修好了收敛问题，测试全部通过。"),
        ("attention", "Claude needs your permission to use Bash"),
        ("error", "API overloaded"),
        ("idle", ""),
    ]

    static func records(now: Double) -> [SessionRecord] {
        let cycle = Int(now / 6)
        return (0..<5).map { i in
            let (state, detail) = states[(cycle + i) % states.count]
            return SessionRecord(
                sessionId: "\(prefix)\(i)", cwd: "/demo/演示项目-\(i + 1)", pid: getpid(),
                updatedAt: now, startedAt: Double(i), state: state, stateSince: Double(cycle * 6),
                detail: detail, firstPrompt: "演示：第 \(i + 1) 个会话", lastPrompt: nil, terminal: nil)
        }
    }
}
