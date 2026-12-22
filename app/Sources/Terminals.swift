import AppKit

/// 终端适配层：新增终端只需实现这个协议并注册到 Terminals.adapters（按顺序取第一个能处理的）
protocol TerminalAdapter {
    /// 能否处理这个会话
    func handles(_ t: TerminalInfo) -> Bool
    /// 跳转到该会话所在的标签/窗格；找不到返回 false
    func focus(_ t: TerminalInfo) -> Bool
    /// 用户此刻是否正盯着这个会话（用于静音、自动标记已读）
    func isFocused(_ t: TerminalInfo) -> Bool
}

enum Terminals {
    /// tmux 排最前：在 tmux 里时，外层是哪个终端要另外找
    static let adapters: [TerminalAdapter] = [TmuxAdapter(), ITerm2Adapter(), WezTermAdapter(), KittyAdapter(),
                                              GhosttyAdapter(), AppleTerminalAdapter(), GenericAppAdapter()]
    static let knownBundleIds: Set<String> = [ITerm2Adapter.bundleId, WezTermAdapter.bundleId, KittyAdapter.bundleId,
                                              GhosttyAdapter.bundleId, AppleTerminalAdapter.bundleId]

    static func adapter(for t: TerminalInfo?) -> TerminalAdapter? {
        guard let t else { return nil }
        return adapters.first { $0.handles(t) }
    }

    static func isFocused(_ t: TerminalInfo?) -> Bool {
        guard let t else { return false }
        return adapter(for: t)?.isFocused(t) ?? false
    }

    /// 会话所在的终端 App 是不是在最前面（不管看的是哪个标签页）
    static func isAppFrontmost(_ t: TerminalInfo?) -> Bool {
        guard var t else { return false }
        if TmuxAdapter().handles(t) {
            guard let h = TmuxAdapter().hostTerminal(t) else { return false }
            t = h
        }
        guard let front = frontmostBundleId() else { return false }
        if ITerm2Adapter().handles(t) { return front == ITerm2Adapter.bundleId }
        return front == t.bundleId
    }
}

func runningApp(_ bundleId: String) -> NSRunningApplication? {
    NSRunningApplication.runningApplications(withBundleIdentifier: bundleId).first
}

/// 拼进 AppleScript 字符串前转义
func appleScriptQuoted(_ s: String) -> String {
    "\"" + s.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\""
}

@discardableResult
func runAppleScript(_ source: String) -> NSAppleEventDescriptor? {
    var err: NSDictionary?
    let res = NSAppleScript(source: source)?.executeAndReturnError(&err)
    if let err { NSLog("Crabs AppleScript error: \(err)") }
    return res
}

func frontmostBundleId() -> String? {
    NSWorkspace.shared.frontmostApplication?.bundleIdentifier
}

@discardableResult
func activateApp(bundleId: String) -> Bool {
    guard let app = NSRunningApplication.runningApplications(withBundleIdentifier: bundleId).first else { return false }
    return app.activate()
}

// MARK: - iTerm2

struct ITerm2Adapter: TerminalAdapter {
    static let bundleId = "com.googlecode.iterm2"

    /// ITERM_SESSION_ID 形如 "w2t5p0:D90B7574-..."，冒号后是 AppleScript 里的 unique id
    private func uuid(_ t: TerminalInfo) -> String? {
        guard let raw = t.itermSessionId, !raw.isEmpty else { return nil }
        let u = String(raw.split(separator: ":").last ?? "")
        // 只允许十六进制和连字符，避免拼进 AppleScript 时出问题
        guard !u.isEmpty, u.allSatisfy({ $0.isHexDigit || $0 == "-" }) else { return nil }
        return u
    }

    private var running: Bool {
        !NSRunningApplication.runningApplications(withBundleIdentifier: Self.bundleId).isEmpty
    }

    func handles(_ t: TerminalInfo) -> Bool {
        uuid(t) != nil || (t.tmux ?? "").isEmpty && t.program == "iTerm.app" || t.bundleId == Self.bundleId
    }

    func focus(_ t: TerminalInfo) -> Bool {
        guard running else { return false }
        guard let u = uuid(t) else { return activateApp(bundleId: Self.bundleId) }
        let script = """
        tell application id "\(Self.bundleId)"
            repeat with w in windows
                repeat with tb in tabs of w
                    repeat with s in sessions of tb
                        if unique id of s is "\(u)" then
                            tell w to select
                            tell tb to select
                            tell s to select
                            activate
                            return true
                        end if
                    end repeat
                end repeat
            end repeat
        end tell
        return false
        """
        return runAppleScript(script)?.booleanValue ?? false
    }

    func isFocused(_ t: TerminalInfo) -> Bool {
        guard let u = uuid(t), frontmostBundleId() == Self.bundleId else { return false }
        return Self.currentSessionId() == u
    }

    struct SessionInfo { let tty: String; let uuid: String; let title: String? }

    /// 所有 iTerm2 会话（iTerm2 没在运行时返回空，不会把它拉起来）
    static func sessions() -> [SessionInfo] {
        guard !NSRunningApplication.runningApplications(withBundleIdentifier: bundleId).isEmpty else { return [] }
        guard let list = runAppleScript("""
        set out to {}
        tell application id "\(bundleId)"
            repeat with w in windows
                repeat with tb in tabs of w
                    repeat with s in sessions of tb
                        set end of out to (tty of s) & "|" & (unique id of s) & "|" & (name of s)
                    end repeat
                end repeat
            end repeat
        end tell
        return out
        """), list.numberOfItems > 0 else { return [] }
        return (1...list.numberOfItems).compactMap { i in
            let parts = (list.atIndex(i)?.stringValue ?? "").split(separator: "|", maxSplits: 2).map(String.init)
            guard parts.count >= 2 else { return nil }
            return SessionInfo(tty: parts[0], uuid: parts[1], title: parts.count > 2 ? cleanTitle(parts[2]) : nil)
        }
    }

    /// "✳ 模型无关DSE求解 (claude)" → "模型无关DSE求解"；通用标题/路径返回 nil
    static func cleanTitle(_ raw: String) -> String? {
        var s = raw.replacingOccurrences(of: #"\s*\([^()]*\)\s*$"#, with: "", options: .regularExpression)
        while let c = s.unicodeScalars.first, !CharacterSet.alphanumerics.contains(c) { s.unicodeScalars.removeFirst() }
        s = s.trimmingCharacters(in: .whitespaces)
        if s.isEmpty || s == "Claude Code" || s.contains("/") { return nil }
        return s
    }

    /// 当前 iTerm2 前台会话的 unique id（调用方需确认 iTerm2 已在运行）
    static func currentSessionId() -> String? {
        runAppleScript("""
        tell application id "\(bundleId)" to return unique id of current session of current window
        """)?.stringValue
    }
}

// MARK: - tmux

/// 先在 tmux 里切到那个窗格，再找到正连着这个 tmux 会话的客户端，跳到它所在的外层终端
struct TmuxAdapter: TerminalAdapter {
    struct Target { let socket: String; let serverPid: Int32; let pane: String }

    /// TMUX 形如 "/private/tmp/tmux-501/default,1234,0"，TMUX_PANE 形如 "%3"
    static func parse(_ t: TerminalInfo) -> Target? {
        guard let raw = t.tmux, let pane = t.tmuxPane, pane.hasPrefix("%"), pane.dropFirst().allSatisfy(\.isNumber) else { return nil }
        let parts = raw.split(separator: ",").map(String.init)
        guard parts.count >= 2, parts[0].hasPrefix("/"), let pid = Int32(parts[1]) else { return nil }
        return Target(socket: parts[0], serverPid: pid, pane: pane)
    }

    /// 直接用正在跑的 server 自己的可执行文件，不用猜 tmux 装在哪、版本对不对
    private func tmux(_ x: Target, _ args: [String]) -> String? {
        guard let bin = Proc.path(x.serverPid), bin.hasSuffix("/tmux") else { return nil }
        return Proc.run(bin, ["-S", x.socket] + args)
    }

    private struct Client { let tty: String; let pid: Int32; let session: String; let activity: Double }

    private func clients(_ x: Target) -> [Client] {
        let f = "#{client_tty}\t#{client_pid}\t#{session_id}\t#{client_activity}\t#{client_control_mode}"
        return (tmux(x, ["list-clients", "-F", f]) ?? "").split(separator: "\n").compactMap { line in
            let c = line.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
            guard c.count == 5, let pid = Int32(c[1]) else { return nil }
            return Client(tty: c[0], pid: pid, session: c[2], activity: Double(c[3]) ?? 0)
        }.sorted { $0.activity > $1.activity }
    }

    private func query(_ x: Target, _ format: String) -> String? {
        tmux(x, ["display-message", "-p", "-t", x.pane, format])?.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// 某个 tmux 客户端跑在哪个终端里：看它自己的环境变量
    private func host(of c: Client) -> TerminalInfo? {
        guard let env = Proc.launch(c.pid)?.env else { return nil }
        var t = TerminalInfo(env: env)
        t.tmux = nil      // 从 tmux 里再连 tmux 时也只看外层
        t.tmuxPane = nil
        t.tty = c.tty
        return t
    }

    /// 正显示着这个会话的外层终端
    func hostTerminal(_ t: TerminalInfo) -> TerminalInfo? {
        guard let x = Self.parse(t), let s = query(x, "#{session_id}") else { return nil }
        return clients(x).first { $0.session == s }.flatMap(host)
    }

    func handles(_ t: TerminalInfo) -> Bool { Self.parse(t) != nil }

    func focus(_ t: TerminalInfo) -> Bool {
        guard let x = Self.parse(t), let session = query(x, "#{session_id}"), !session.isEmpty else { return false }
        _ = tmux(x, ["select-window", "-t", x.pane])
        _ = tmux(x, ["select-pane", "-t", x.pane])
        let all = clients(x)
        guard let c = all.first(where: { $0.session == session }) ?? all.first else { return false }   // 没有终端连着
        if c.session != session { _ = tmux(x, ["switch-client", "-c", c.tty, "-t", session]) }
        guard let h = host(of: c), let a = Terminals.adapter(for: h) else { return false }
        return a.focus(h)
    }

    func isFocused(_ t: TerminalInfo) -> Bool {
        guard let x = Self.parse(t), query(x, "#{pane_active}#{window_active}") == "11",
              let h = hostTerminal(t) else { return false }
        return Terminals.isFocused(h)
    }
}

// MARK: - WezTerm

struct WezTermAdapter: TerminalAdapter {
    static let bundleId = "com.github.wez.wezterm"

    private func pane(_ t: TerminalInfo) -> String? {
        guard let p = t.weztermPane, !p.isEmpty, p.allSatisfy(\.isNumber) else { return nil }
        return p
    }

    private func cli(_ t: TerminalInfo, _ args: [String]) -> String? {
        guard let dir = runningApp(Self.bundleId)?.executableURL?.deletingLastPathComponent() else { return nil }
        var env: [String: String] = [:]
        if let s = t.weztermSocket, !s.isEmpty { env["WEZTERM_UNIX_SOCKET"] = s }
        return Proc.run(dir.appendingPathComponent("wezterm").path, ["cli", "--no-auto-start"] + args, env: env)
    }

    func handles(_ t: TerminalInfo) -> Bool { pane(t) != nil || t.program == "WezTerm" || t.bundleId == Self.bundleId }

    func focus(_ t: TerminalInfo) -> Bool {
        if let p = pane(t) { _ = cli(t, ["activate-pane", "--pane-id", p]) }
        return activateApp(bundleId: Self.bundleId)
    }

    func isFocused(_ t: TerminalInfo) -> Bool {
        struct Client: Decodable { var focused_pane_id: Int? }
        guard let p = pane(t), frontmostBundleId() == Self.bundleId,
              let out = cli(t, ["list-clients", "--format", "json"]),
              let list = try? JSONDecoder().decode([Client].self, from: Data(out.utf8)) else { return false }
        return list.contains { $0.focused_pane_id.map(String.init) == p }
    }
}

// MARK: - kitty

/// 只有在 kitty.conf 里开了远程控制（allow_remote_control + listen_on）才能跳到具体窗格，否则只切到 kitty
struct KittyAdapter: TerminalAdapter {
    static let bundleId = "net.kovidgoyal.kitty"

    func handles(_ t: TerminalInfo) -> Bool { !(t.kittyWindow ?? "").isEmpty || t.bundleId == Self.bundleId }

    private func remote(_ t: TerminalInfo, _ args: [String]) -> String? {
        guard let listen = t.kittyListen, !listen.isEmpty,
              let dir = runningApp(Self.bundleId)?.executableURL?.deletingLastPathComponent() else { return nil }
        return Proc.run(dir.appendingPathComponent("kitty").path, ["@", "--to", listen] + args)
    }

    func focus(_ t: TerminalInfo) -> Bool {
        if let w = t.kittyWindow, !w.isEmpty, w.allSatisfy(\.isNumber) { _ = remote(t, ["focus-window", "--match", "id:\(w)"]) }
        return activateApp(bundleId: Self.bundleId)
    }

    func isFocused(_ t: TerminalInfo) -> Bool {
        struct Win: Decodable { var id: Int; var is_focused: Bool? }
        struct Tab: Decodable { var windows: [Win] }
        struct OSWin: Decodable { var tabs: [Tab] }
        guard frontmostBundleId() == Self.bundleId, let w = t.kittyWindow.flatMap(Int.init),
              let out = remote(t, ["ls"]),
              let list = try? JSONDecoder().decode([OSWin].self, from: Data(out.utf8)) else { return false }
        return list.contains { $0.tabs.contains { $0.windows.contains { $0.id == w && $0.is_focused == true } } }
    }
}

// MARK: - Ghostty

/// Ghostty 的脚本接口给不出 tty，对不上"哪个会话在哪个窗格"。办法：你在某个会话里刚按下回车时，
/// 最前面的窗格就是它，记下来（noteActive）；没记到的按工作目录找，只有唯一一个对得上才跳过去
struct GhosttyAdapter: TerminalAdapter {
    static let bundleId = "com.mitchellh.ghostty"
    private static var ids: [String: String] = [:]   // tty → Ghostty 的 terminal id

    func handles(_ t: TerminalInfo) -> Bool { t.program == "ghostty" || t.bundleId == Self.bundleId }

    static func noteActive(_ t: TerminalInfo) {
        guard let tty = t.tty, !tty.isEmpty, GhosttyAdapter().handles(t), frontmostBundleId() == bundleId,
              let id = focusedId() else { return }
        ids[tty] = id
    }

    private static func focusedId() -> String? {
        runAppleScript("tell application id \"\(bundleId)\" to return id of focused terminal of selected tab of front window")?.stringValue
    }

    private func id(_ t: TerminalInfo) -> String? {
        let list = runAppleScript("""
        set out to {}
        tell application id "\(Self.bundleId)"
            repeat with x in terminals
                set end of out to (id of x) & linefeed & (working directory of x)
            end repeat
        end tell
        return out
        """)
        guard let list, list.numberOfItems > 0 else { return nil }
        let all = (1...list.numberOfItems).compactMap { i -> (id: String, cwd: String)? in
            let p = (list.atIndex(i)?.stringValue ?? "").split(separator: "\n", maxSplits: 1, omittingEmptySubsequences: false).map(String.init)
            return p.count == 2 ? (p[0], p[1]) : nil
        }
        if let tty = t.tty, let known = Self.ids[tty], all.contains(where: { $0.id == known }) { return known }
        let same = all.filter { $0.cwd == t.cwd }
        return same.count == 1 ? same[0].id : nil
    }

    func focus(_ t: TerminalInfo) -> Bool {
        guard runningApp(Self.bundleId) != nil else { return false }
        if let id = id(t) {
            runAppleScript("tell application id \"\(Self.bundleId)\" to focus (first terminal whose id is \(appleScriptQuoted(id)))")
        }
        return activateApp(bundleId: Self.bundleId)
    }

    func isFocused(_ t: TerminalInfo) -> Bool {
        guard frontmostBundleId() == Self.bundleId, let now = Self.focusedId() else { return false }
        return id(t) == now
    }
}

// MARK: - 系统自带的 Terminal.app

struct AppleTerminalAdapter: TerminalAdapter {
    static let bundleId = "com.apple.Terminal"

    func handles(_ t: TerminalInfo) -> Bool { t.program == "Apple_Terminal" || t.bundleId == Self.bundleId }

    func focus(_ t: TerminalInfo) -> Bool {
        guard runningApp(Self.bundleId) != nil else { return false }
        guard let tty = t.tty, !tty.isEmpty else { return activateApp(bundleId: Self.bundleId) }
        return runAppleScript("""
        tell application id "\(Self.bundleId)"
            repeat with w in windows
                repeat with tb in tabs of w
                    if tty of tb is \(appleScriptQuoted(tty)) then
                        set selected of tb to true
                        set index of w to 1
                        activate
                        return true
                    end if
                end repeat
            end repeat
        end tell
        return false
        """)?.booleanValue ?? false
    }

    func isFocused(_ t: TerminalInfo) -> Bool {
        guard let tty = t.tty, !tty.isEmpty, frontmostBundleId() == Self.bundleId else { return false }
        return runAppleScript("""
        tell application id "\(Self.bundleId)" to return tty of selected tab of front window
        """)?.stringValue == tty
    }
}

// MARK: - 兜底：只把对应终端 App 切到前台

struct GenericAppAdapter: TerminalAdapter {
    func handles(_ t: TerminalInfo) -> Bool { !(t.bundleId ?? "").isEmpty }
    func focus(_ t: TerminalInfo) -> Bool { activateApp(bundleId: t.bundleId ?? "") }
    func isFocused(_ t: TerminalInfo) -> Bool { false }
}
