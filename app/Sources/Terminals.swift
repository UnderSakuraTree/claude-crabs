import AppKit

/// 终端适配层：新增终端（Ghostty、WezTerm、Terminal.app、tmux…）只需实现这个协议并注册到 Terminals.adapters
protocol TerminalAdapter {
    /// 能否处理这个会话
    func handles(_ t: TerminalInfo) -> Bool
    /// 跳转到该会话所在的标签/窗格；找不到返回 false
    func focus(_ t: TerminalInfo) -> Bool
    /// 用户此刻是否正盯着这个会话（用于静音、自动标记已读）
    func isFocused(_ t: TerminalInfo) -> Bool
}

enum Terminals {
    static let adapters: [TerminalAdapter] = [ITerm2Adapter(), GenericAppAdapter()]

    static func adapter(for t: TerminalInfo?) -> TerminalAdapter? {
        guard let t else { return nil }
        return adapters.first { $0.handles(t) }
    }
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
        uuid(t) != nil || t.program == "iTerm.app" || t.bundleId == Self.bundleId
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

// MARK: - 兜底：只把对应终端 App 切到前台

struct GenericAppAdapter: TerminalAdapter {
    func handles(_ t: TerminalInfo) -> Bool { !(t.bundleId ?? "").isEmpty }
    func focus(_ t: TerminalInfo) -> Bool { activateApp(bundleId: t.bundleId ?? "") }
    func isFocused(_ t: TerminalInfo) -> Bool { false }
}
