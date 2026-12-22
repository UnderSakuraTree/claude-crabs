import AppKit
import QuartzCore

final class AppDelegate: NSObject, NSApplicationDelegate {
    let store: SessionStore
    let approvals: Approvals
    let usage: UsageStore
    let configURL: URL
    var config: Config
    private var configMTime: Date?
    var crabs: [String: Crab] = [:]
    var leaving: [Crab] = []
    var timer: Timer?
    var tick = 0
    /// 间距随大小缩放（Clawd 宽 15 个像素单位）
    var spacing: CGFloat { Sprites.unit * 20 }
    var margin: CGFloat { Sprites.unit * 15 }   // 队首 Clawd 中心离对齐点的最小距离
    var demo = false
    /// 进程发现的结果（每 5 秒刷新一次）
    var discovered: [SessionRecord] = []
    private var tabTitles: [String: String] = [:]
    private var lastSoundAt: Date = .distantPast
    private var statusMenu: StatusMenu?
    /// 换边/换屏后让所有螃蟹直接瞬移到新位置
    private var snapNextLayout = true

    init(home: URL) {
        store = SessionStore(dir: home.appendingPathComponent("sessions"))
        approvals = Approvals(dir: home.appendingPathComponent("approvals"))
        usage = UsageStore(dir: home.appendingPathComponent("usage"))
        configURL = home.appendingPathComponent("config.json")
        config = Config.load(configURL)
        configMTime = Self.mtime(configURL)
        CrabView.setUnit(config.size)
        Language.current = config.language
    }

    var screen: NSScreen? { config.targetScreen }

    var geometry: EdgeGeometry? {
        screen.map { EdgeGeometry(edge: config.edge, vf: $0.visibleFrame, local: CrabView.localSize) }
    }

    func applicationDidFinishLaunching(_ note: Notification) {
        demo = CommandLine.arguments.contains("--demo")
        statusMenu = StatusMenu(app: self)
        approvals.enabled = config.approvals
        rescan()
        sync()
        timer = Timer.scheduledTimer(withTimeInterval: 0.05, repeats: true) { [weak self] _ in self?.frame() }
        RunLoop.main.add(timer!, forMode: .common)
        NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification,
                                               object: nil, queue: .main) { [weak self] _ in self?.snapNextLayout = true }
    }

    func applicationWillTerminate(_ note: Notification) { approvals.enabled = false }

    private func frame() {
        tick += 1
        if tick % 100 == 0 { rescan() }               // 5s 扫一次空闲的 claude 进程和标签标题
        if tick % 8 == 0 { sync() }                   // 0.4s 读一次状态
        if tick % 20 == 0 {                           // 1s
            autoMarkSeenIfLooking()
            reloadConfigIfChanged()
        }
        guard let screen, let geo = geometry else { return }
        let now = CACurrentMediaTime()
        layout(geo)
        crabs.values.forEach { $0.step(geo: geo, screen: screen, now: now) }
        leaving.forEach { $0.step(geo: geo, screen: screen, now: now) }
        leaving.removeAll { crab in
            let done = crab.finishedLeaving(now: now)
            if done { crab.close() }
            return done
        }
    }

    // MARK: 配置

    func apply(_ new: Config) {
        guard new != config else { return }
        willChange(to: new)
        config = new
        config.save(configURL)
        configMTime = Self.mtime(configURL)
    }

    private func reloadConfigIfChanged() {
        let m = Self.mtime(configURL)
        guard m != configMTime else { return }
        configMTime = m
        let new = Config.load(configURL)
        willChange(to: new)
        config = new
    }

    private func willChange(to new: Config) {
        if new.edge != config.edge || new.screen != config.screen || new.size != config.size { snapNextLayout = true }
        if new.size != config.size { CrabView.setUnit(new.size) }
        Language.current = new.language
        approvals.enabled = new.approvals
    }

    private func rescan() {
        let r = Discovery.scan()
        discovered = r.records
        tabTitles = r.titles
        if let agy = crabs.values.first(where: { $0.record.agentKind == .agy }) {
            usage.refreshAgy(binary: agy.record.pid.flatMap(Proc.path))
        }
    }

    /// 自定义名的 key：优先按终端窗格（/clear 后仍保留），否则按会话
    func aliasKey(_ crab: Crab) -> String { crab.record.paneKey ?? crab.id }

    private func displayName(for crab: Crab) -> String {
        if let a = config.aliases[aliasKey(crab)], !a.isEmpty { return a }
        if let raw = crab.record.terminal?.itermSessionId, let uuid = raw.split(separator: ":").last,
           let title = tabTitles[String(uuid)] { return title }
        return crab.record.projectName
    }

    /// 按队伍顺序排好的螃蟹（菜单栏列表用）
    var orderedCrabs: [Crab] {
        crabs.values.sorted { ($0.record.startedAt ?? 0, $0.id) < ($1.record.startedAt ?? 0, $1.id) }
    }

    private static func mtime(_ url: URL) -> Date? {
        (try? FileManager.default.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date
    }

    // MARK: 状态同步

    func sync() {
        var records = store.load()
        let now = Date().timeIntervalSince1970

        // 清理：进程已死 / 没 pid 且 12h 没动静
        records.removeAll { r in
            let dead = r.pid.map { !processAlive($0) } ?? (now - r.updatedAt > 12 * 3600)
            if dead { store.remove(r.sessionId) }
            return dead
        }
        // hook 拿不到终端信息的会话（如在 claude 子进程里跑的会话）：沿父进程链找到发现的 claude，继承它的标签页
        let discoveredByPid = Dictionary(discovered.compactMap { d in d.pid.map { ($0, d) } }, uniquingKeysWith: { a, _ in a })
        for i in records.indices where records[i].terminal?.paneKey == nil {
            guard let pid = records[i].pid,
                  let d = ([pid] + Proc.ancestors(of: pid)).lazy.compactMap({ discoveredByPid[$0] }).first else { continue }
            records[i].terminal = d.terminal
        }
        // 标签页正看着后台会话：只留后台会话那只，并让它认得这个标签页
        records = Background.merge(records, discovered: discovered, titles: tabTitles)
        for i in records.indices { settleAnswered(&records[i]) }
        // 同一个终端窗格只保留最新的会话（/clear、重开 claude）
        var byPane: [String: SessionRecord] = [:]
        for r in records {
            guard let key = r.paneKey else { continue }
            if let old = byPane[key] {
                let (keep, drop) = r.updatedAt >= old.updatedAt ? (r, old) : (old, r)
                byPane[key] = keep
                store.remove(drop.sessionId)
                records.removeAll { $0.sessionId == drop.sessionId }
            } else {
                byPane[key] = r
            }
        }
        // 还没触发过 hook 的会话：用进程发现补上（同一窗格已有真实记录就跳过）
        let realPids = Set(records.compactMap(\.pid))
        for d in discovered where !realPids.contains(d.pid ?? -1) {
            if let key = d.paneKey, byPane[key] != nil { continue }
            records.append(d)
        }
        records.removeAll { !config.shows($0) }
        if demo { records += Demo.records(now: now) }

        let ids = Set(records.map(\.sessionId))
        for (id, crab) in crabs where !ids.contains(id) {
            send(away: crab)
        }
        for r in records {
            if let crab = crabs[r.sessionId] {
                if crab.record.turnStartedAt != r.turnStartedAt, let t = r.target { GhosttyAdapter.noteActive(t) }
                if crab.update(r) { alert(crab) }
            } else if !r.sessionId.hasPrefix(Discovery.prefix), let key = r.paneKey,
                      let placeholder = crabs.values.first(where: {
                          $0.id.hasPrefix(Discovery.prefix) && $0.record.paneKey == key }) {
                crabs[placeholder.id] = nil
                if placeholder.adopt(r) { alert(placeholder) }
                crabs[r.sessionId] = placeholder
            } else {
                // 从队尾方向的屏幕外走进来
                let L = geometry?.length ?? 1000
                let startT = config.anchor == .start ? -CrabView.localSize.width : L + CrabView.localSize.width
                let crab = Crab(record: r, startT: startT)
                crab.seenKey = r.crabState == .done ? r.stateKey : nil  // 启动时已完成的不再闹
                crab.onActivate = { [weak self] in self?.activate($0) }
                crab.onDismiss = { [weak self] in self?.dismiss($0) }
                crab.onDrop = { [weak self] crab, p in self?.drop(crab, at: p) }
                crab.onRename = { [weak self] in self?.rename($0) }
                crab.onAnswer = { [weak self] crab, r, a in self?.answer(crab, r, a) }
                crabs[r.sessionId] = crab
            }
        }
        for crab in crabs.values { crab.displayName = displayName(for: crab) }
        assignColors()
        syncApprovals()
    }

    /// 在终端里点了允许之后，要等工具跑完才有下一个 hook 事件，这期间状态文件还停在"等你处理"。
    /// Claude 的登记文件会立刻变回 busy（按 Esc 则变 idle），以它为准
    private func settleAnswered(_ r: inout SessionRecord) {
        guard r.crabState == .attention, let e = ClaudeRegistry.entry(r), let at = e.statusUpdatedAt.map({ $0 / 1000 }),
              at > (r.stateSince ?? r.updatedAt) + 1 else { return }
        switch e.status {
        case "busy": r.state = CrabState.working.rawValue
        case "idle": r.state = CrabState.idle.rawValue
        default: return
        }
        r.stateSince = at
    }

    /// 把等着回话的授权请求分给对应的螃蟹；已经在终端里处理了的撤掉
    private func syncApprovals() {
        let pending = approvals.load()
        for (id, list) in pending {
            let crab = crabs[id]
            let open = list.filter { r in
                if approvals.isAnswered(r) { return false }
                // Codex 等 hook 返回才弹自己的授权框：没有螃蟹可点，或者你已经在看终端了，就马上放手
                if r.agent == Agent.codex.rawValue, crab == nil || Terminals.isAppFrontmost(crab?.record.target) {
                    approvals.answer(r, .pass)
                    return false
                }
                if let c = crab, let e = ClaudeRegistry.entry(c.record), let s = e.status, s != "waiting",
                   (e.statusUpdatedAt ?? 0) / 1000 > r.createdAt + 1 {
                    approvals.withdraw(r)
                    return false
                }
                return true
            }
            crab?.setApprovals(open) { !Terminals.isFocused(crab?.record.target) }
        }
        for crab in crabs.values where pending[crab.id] == nil { crab.setApprovals([]) { false } }
    }

    private func answer(_ crab: Crab, _ r: ApprovalRequest, _ a: Approvals.Answer) {
        if a == .pass { return activate(crab) }
        approvals.answer(r, a)
        crab.markSeen()
        syncApprovals()
    }

    /// 名牌颜色按会话（终端窗格）分：已分过的保持不变；新来的优先挑在场螃蟹没用过的颜色，
    /// 都用过了就挑用得最少的。所以同一个文件夹开的几个会话也是不同颜色
    private var colorOf: [String: Int] = [:]
    private func assignColors() {
        let n = CrabView.palette.count
        var used = [Int](repeating: 0, count: n)
        var pending: [Crab] = []
        for crab in orderedCrabs {
            if let c = colorOf[aliasKey(crab)] { crab.colorIndex = c; used[c] += 1 } else { pending.append(crab) }
        }
        for crab in pending {
            let c = used.indices.min { used[$0] < used[$1] }!
            colorOf[aliasKey(crab)] = c
            crab.colorIndex = c
            used[c] += 1
        }
        // 已经离开的会话不再占着颜色
        let live = Set(crabs.values.map(aliasKey))
        colorOf = colorOf.filter { live.contains($0.key) }
    }

    /// 按会话开始时间排队，最早的离对齐点最近
    private func layout(_ geo: EdgeGeometry) {
        let ordered = orderedCrabs
        let n = CGFloat(ordered.count), L = geo.length
        for (i, crab) in ordered.enumerated() {
            let k = CGFloat(i)
            switch config.anchor {
            case .start: crab.homeT = margin + config.offset + k * spacing
            case .end: crab.homeT = L - margin - config.offset - k * spacing
            case .center: crab.homeT = L / 2 + config.offset + (k - (n - 1) / 2) * spacing
            }
            if snapNextLayout { crab.t = crab.homeT }
        }
        snapNextLayout = false

        // 按当前位置给每只螃蟹划出不碰到左右邻居的活动范围（身体宽 15 单位，留 1 单位缝）。
        // 被拖着的、还在远处赶路的不算邻居，免得把别人卡住
        let minGap = Sprites.unit * 16
        let settled = ordered.filter { !$0.dragging && abs($0.homeT - $0.t) <= 30 }.sorted { $0.t < $1.t }
        for c in ordered { c.lo = -.infinity; c.hi = .infinity }
        for (i, c) in settled.enumerated() {
            if i > 0 { c.lo = settled[i - 1].t + minGap }
            if i + 1 < settled.count { c.hi = settled[i + 1].t - minGap }
        }
    }

    // MARK: 交互

    func activate(_ crab: Crab) {
        crab.markSeen()
        // 要去终端里答了：让 Codex 把自己的授权框弹出来（Claude 的一直都在，留着请求，两边都能答）
        for r in crab.approvals where r.agent == Agent.codex.rawValue { approvals.answer(r, .pass) }
        guard let t = crab.record.target, let adapter = Terminals.adapter(for: t) else { return NSSound.beep() }
        if !adapter.focus(t) { NSSound.beep() }
    }

    func rename(_ crab: Crab) {
        let alert = NSAlert()
        alert.messageText = tr("给这只 Clawd 起个名字", "Name this Clawd")
        alert.informativeText = tr("留空则恢复默认（终端标签标题或项目名）。",
                                   "Leave empty to use the default (terminal tab title or folder name).")
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 260, height: 24))
        field.stringValue = config.aliases[aliasKey(crab)] ?? crab.displayName
        alert.accessoryView = field
        alert.addButton(withTitle: tr("确定", "OK"))
        alert.addButton(withTitle: tr("取消", "Cancel"))
        NSApp.activate(ignoringOtherApps: true)
        alert.window.initialFirstResponder = field
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        var c = config
        let name = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        c.aliases[aliasKey(crab)] = name.isEmpty ? nil : name
        apply(c)
        crab.displayName = displayName(for: crab)
    }

    private func dismiss(_ crab: Crab) {
        store.remove(crab.id)
        send(away: crab)
    }

    /// 拖到哪条边、哪个位置，整排就搬过去
    private func drop(_ crab: Crab, at p: NSPoint) {
        let target = NSScreen.screens.first { $0.frame.contains(p) } ?? screen ?? NSScreen.screens[0]
        let (edge, anchor, offset) = EdgeGeometry.placement(for: p, in: target.visibleFrame, margin: margin)
        var c = config
        c.edge = edge
        c.anchor = anchor
        c.offset = offset
        c.screen = target == NSScreen.screens.first ? nil : target.localizedName
        apply(c)
        // 立刻按新配置排队（换边/换屏时其他螃蟹直接瞬移），被拖的那只从放下的位置走回队伍
        if let geo = geometry {
            layout(geo)
            crab.t = min(max(geo.t(of: p), 0), geo.length)
        }
    }

    /// 播放离场动画后关闭
    private func send(away crab: Crab) {
        crabs[crab.id] = nil
        crab.leave(now: CACurrentMediaTime())
        leaving.append(crab)
    }

    /// 新进入"跑完了/要处理"：如果你正看着那个会话就直接已读，否则响一声
    private func alert(_ crab: Crab) {
        if Terminals.isFocused(crab.record.target) {
            crab.markSeen()
            return
        }
        // 短回合：不响、不弹气泡（Clawd 照样蹦）。"要你处理"不受此限制
        if crab.record.crabState == .done, let d = crab.record.turnDuration, d < config.minTurnSeconds {
            crab.quiet()
            return
        }
        // 提示音冷却 10 秒，避免几个会话同时结束时连响
        guard config.sound, !crab.id.hasPrefix(Demo.prefix), Date().timeIntervalSince(lastSoundAt) > 10 else { return }
        lastSoundAt = Date()
        NSSound(named: crab.record.crabState == .done ? "Glass" : "Funk")?.play()
    }

    /// 你自己切到那个会话时，自动把对应螃蟹标记已读
    private func autoMarkSeenIfLooking() {
        let pending = crabs.values.filter { $0.unseen && ($0.look == .hopping || $0.look == .shaking) }
        guard !pending.isEmpty, let front = frontmostBundleId(), Terminals.knownBundleIds.contains(front) else { return }
        for crab in pending where Terminals.isFocused(crab.record.target) { crab.markSeen() }
    }
}
