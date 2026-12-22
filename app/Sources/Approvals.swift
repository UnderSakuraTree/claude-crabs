import AppKit

/// hook 写下的一个授权请求（approvals/<会话>.<指纹>.<hook pid>.json），hook 正等着我们回话
struct ApprovalRequest: Decodable, Equatable {
    var file = ""
    let sessionId: String
    let agent: String
    let hookPid: Int32
    let createdAt: Double
    let tool: String
    let command: String?
    let filePath: String?
    let reason: String?
    let input: String

    private enum CodingKeys: String, CodingKey { case sessionId, agent, hookPid, createdAt, tool, command, filePath, reason, input }

    /// 要批准的完整内容，不截断：看不全就不该点允许
    var body: String {
        if let command { return command }
        let obj = (try? JSONSerialization.jsonObject(with: Data(input.utf8))) as? [String: Any] ?? [:]
        var lines = filePath.map { [$0] } ?? []
        let old = obj["old_string"] as? String, new = obj["new_string"] as? String
        if old != nil || new != nil {
            func mark(_ s: String?, _ p: String) -> [String] { (s ?? "").components(separatedBy: "\n").map { p + $0 } }
            return (lines + [""] + mark(old, "- ") + mark(new, "+ ")).joined(separator: "\n")
        }
        if let c = obj["content"] as? String, filePath != nil { return (lines + ["", c]).joined(separator: "\n") }
        let rest = obj.filter { $0.key != "file_path" || filePath == nil }
        if !rest.isEmpty, let d = try? JSONSerialization.data(withJSONObject: rest, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]) {
            lines.append(String(decoding: d, as: UTF8.self))
        }
        return lines.joined(separator: "\n")
    }
}

/// 和 hook 之间的收发。目录里的 .ready 写着本 App 的 pid：有它，hook 才会停下来等；否则直接走终端里原来的授权流程
final class Approvals {
    enum Answer: String { case allow, deny, pass }   // pass = 我不管，你在终端里问

    private let dir: URL
    private var ready: URL { dir.appendingPathComponent(".ready") }
    private var cache: [String: ApprovalRequest] = [:]
    var enabled = false { didSet { if enabled != oldValue { announce() } } }

    init(dir: URL) {
        self.dir = dir
        let fm = FileManager.default
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        try? fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: dir.path)
    }

    private func announce() {
        if enabled {
            try? "\(getpid())\n".write(to: ready, atomically: true, encoding: .utf8)
        } else {
            load().values.joined().forEach { answer($0, .pass) }
            try? FileManager.default.removeItem(at: ready)
        }
    }

    /// 会话 id → 还没回话的请求，先来的在前
    func load() -> [String: [ApprovalRequest]] {
        let fm = FileManager.default
        let names = ((try? fm.contentsOfDirectory(atPath: dir.path)) ?? []).filter { $0.hasSuffix(".json") }
        cache = cache.filter { names.contains($0.key) }
        for name in names {
            let url = dir.appendingPathComponent(name)
            if cache[name] == nil, let data = try? Data(contentsOf: url) {
                cache[name] = try? JSONDecoder().decode(ApprovalRequest.self, from: data)
                cache[name]?.file = name
            }
            // hook 已经不在了（会话退出、被中断、超时）：没人等回话
            if let r = cache[name], !processAlive(r.hookPid) { withdraw(r) }
        }
        return Dictionary(grouping: cache.values, by: \.sessionId)
            .mapValues { $0.sorted { ($0.createdAt, $0.file) < ($1.createdAt, $1.file) } }
    }

    func answer(_ r: ApprovalRequest, _ a: Answer) {
        let url = dir.appendingPathComponent(String(r.file.dropLast(5)) + ".answer")
        try? (a.rawValue + "\n").write(to: url, atomically: true, encoding: .utf8)
        cache[r.file] = nil
        // 请求文件由 hook 自己删；先藏起来，免得它删之前又显示一次
        answered.insert(r.file)
    }

    /// 已经在终端里答过了：删掉请求，hook 会自己退出
    func withdraw(_ r: ApprovalRequest) {
        try? FileManager.default.removeItem(at: dir.appendingPathComponent(r.file))
        cache[r.file] = nil
    }

    private var answered = Set<String>()
    func isAnswered(_ r: ApprovalRequest) -> Bool { answered.contains(r.file) }
}

// MARK: - 授权面板

/// 螃蟹旁边的小面板：完整内容 + 允许 / 拒绝 / 去终端
final class ApprovalPanel {
    let panel = makeFloatingPanel(size: CGSize(width: 10, height: 10), clickable: true)
    private let box = NSView()
    private let title = NSTextField(labelWithString: "")
    private let note = NSTextField(wrappingLabelWithString: "")
    private let scroll = NSScrollView()
    private let text = NSTextView()
    private(set) var buttons: [NSButton] = []
    private var shown: ApprovalRequest?
    private var shownAt = Date.distantPast
    var onAnswer: ((ApprovalRequest, Approvals.Answer) -> Void)?

    private static let width: CGFloat = 340, pad: CGFloat = 10

    init() {
        box.wantsLayer = true
        box.layer?.cornerRadius = 10
        box.layer?.backgroundColor = NSColor(white: 0.12, alpha: 0.96).cgColor
        box.appearance = NSAppearance(named: .darkAqua)
        title.font = .systemFont(ofSize: 12, weight: .semibold)
        title.textColor = .white
        title.lineBreakMode = .byTruncatingTail
        note.font = .systemFont(ofSize: 11)
        note.textColor = NSColor(white: 0.75, alpha: 1)
        note.maximumNumberOfLines = 3
        note.isSelectable = false
        text.isEditable = false
        text.drawsBackground = false
        text.font = .monospacedSystemFont(ofSize: 11, weight: .regular)
        text.textColor = NSColor(white: 0.95, alpha: 1)
        text.textContainerInset = NSSize(width: 4, height: 5)
        text.isVerticallyResizable = true
        text.autoresizingMask = [.width]
        scroll.documentView = text
        scroll.hasVerticalScroller = true
        scroll.drawsBackground = true
        scroll.backgroundColor = NSColor(white: 0, alpha: 0.35)
        scroll.wantsLayer = true
        scroll.layer?.cornerRadius = 5
        for (i, label) in ["", "", ""].enumerated() {
            let b = NSButton(title: label, target: self, action: #selector(tap))
            b.bezelStyle = .rounded
            b.controlSize = .regular
            b.tag = i
            buttons.append(b)
        }
        ([title, note, scroll] + buttons).forEach(box.addSubview)
        panel.contentView = box
    }

    var isVisible: Bool { panel.isVisible }
    var frame: NSRect { panel.frame }

    func show(_ r: ApprovalRequest, name: String, more: Int, beside anchor: NSRect, edge: Edge, on screen: NSScreen) {
        if r != shown || !panel.isVisible { shownAt = Date() }
        if r != shown {
            shown = r
            fill(r, name: name, more: more)
        }
        let f = floatingFrame(size: box.frame.size, beside: anchor, edge: edge, on: screen)
        if panel.frame != f { panel.setFrame(f, display: true) }
        if !panel.isVisible { panel.orderFrontRegardless() }
    }

    private func fill(_ r: ApprovalRequest, name: String, more: Int) {
        let w = Self.width, pad = Self.pad, inner = w - pad * 2
        let who = Agent(rawValue: r.agent)?.label ?? r.agent
        title.stringValue = tr("\(name) · \(who) 想用 \(r.tool)", "\(name) · \(who) wants to use \(r.tool)")
        var notes = [r.reason ?? ""].filter { !$0.isEmpty }
        if more > 0 { notes.append(tr("后面还有 \(more) 个请求", "\(more) more request\(more == 1 ? "" : "s") after this")) }
        note.stringValue = notes.joined(separator: "\n")
        text.string = r.body
        text.frame = NSRect(x: 0, y: 0, width: inner, height: 10)
        text.textContainer?.containerSize = NSSize(width: inner - 8, height: .greatestFiniteMagnitude)
        text.layoutManager?.ensureLayout(for: text.textContainer!)
        let need = ceil(text.layoutManager?.usedRect(for: text.textContainer!).height ?? 20) + 12
        let bodyH = min(max(need, 26), 190)

        for (b, (s, color)) in zip(buttons, [(tr("去终端", "Terminal"), NSColor.white), (tr("拒绝", "Deny"), .systemRed), (tr("允许", "Allow"), .systemGreen)]) {
            b.attributedTitle = NSAttributedString(string: s, attributes: [
                .foregroundColor: color, .font: NSFont.systemFont(ofSize: 13, weight: .medium)])
        }
        var y = pad
        let bw = (inner - 12) / 3
        for (i, b) in buttons.enumerated() { b.frame = NSRect(x: pad + CGFloat(i) * (bw + 6), y: y, width: bw, height: 26) }
        y += 26 + 8
        scroll.frame = NSRect(x: pad, y: y, width: inner, height: bodyH)
        y += bodyH + 6
        if notes.isEmpty { note.isHidden = true } else {
            note.isHidden = false
            let h = ceil(note.sizeThatFits(NSSize(width: inner, height: 60)).height)
            note.frame = NSRect(x: pad, y: y, width: inner, height: h)
            y += h + 5
        }
        title.frame = NSRect(x: pad, y: y, width: inner, height: 16)
        box.frame = NSRect(x: 0, y: 0, width: w, height: y + 16 + pad)
        text.scroll(.zero)
    }

    @objc private func tap(_ b: NSButton) {
        // 面板刚冒出来的一瞬间不接受点击，免得本来要点别处却点成了"允许"
        guard let r = shown, Date().timeIntervalSince(shownAt) > 0.6 else { return }
        onAnswer?(r, [.pass, .deny, .allow][b.tag])
    }

    func hide() { panel.orderOut(nil) }
    func close() { panel.close() }

    /// 预览用：把面板内容画进图片
    func snapshot(_ r: ApprovalRequest, name: String, more: Int) -> NSBitmapImageRep? {
        fill(r, name: name, more: more)
        panel.setFrame(NSRect(origin: NSPoint(x: -5000, y: -5000), size: box.frame.size), display: true)
        guard let rep = box.bitmapImageRepForCachingDisplay(in: box.bounds) else { return nil }
        box.cacheDisplay(in: box.bounds, to: rep)
        return rep
    }
}

/// 贴着螃蟹、朝屏幕内侧弹出的浮窗位置
func floatingFrame(size: CGSize, beside anchor: NSRect, edge: Edge, on screen: NSScreen) -> NSRect {
    let w = size.width, h = size.height, vf = screen.visibleFrame
    var x: CGFloat, y: CGFloat
    switch edge {
    case .bottom: x = anchor.midX - w / 2; y = anchor.maxY + 4
    case .top: x = anchor.midX - w / 2; y = anchor.minY - h - 4
    case .left: x = anchor.maxX + 4; y = anchor.midY - h / 2
    case .right: x = anchor.minX - w - 4; y = anchor.midY - h / 2
    }
    x = max(vf.minX + 4, min(x, vf.maxX - w - 4))
    y = max(vf.minY + 4, min(y, vf.maxY - h - 4))
    return NSRect(x: x, y: y, width: w, height: h)
}
