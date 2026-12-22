import Foundation

/// 界面语言
enum Language: String, Codable, CaseIterable {
    case system, zh, en

    /// 当前生效的语言（由 AppDelegate 按配置设置）
    static var current: Language = .system

    /// 实际是不是英文：跟随系统时看系统首选语言
    static var isEnglish: Bool {
        switch current {
        case .en: return true
        case .zh: return false
        case .system: return !(Locale.preferredLanguages.first ?? "en").hasPrefix("zh")
        }
    }

    var label: String {
        switch self {
        case .system: return tr("跟随系统", "System")
        case .zh: return "中文"
        case .en: return "English"
        }
    }
}

/// 按当前语言二选一
func tr(_ zh: String, _ en: String) -> String { Language.isEnglish ? en : zh }

enum CrabState: String {
    case idle, working, attention, done, error

    var label: String {
        switch self {
        case .idle: return tr("待命", "Idle")
        case .working: return tr("干活中", "Working")
        case .attention: return tr("等你处理", "Needs you")
        case .done: return tr("跑完了", "Done")
        case .error: return tr("出错了", "Error")
        }
    }
}

/// 会话是哪家的 CLI
enum Agent: String, CaseIterable {
    case claude, codex, grok, agy

    var label: String {
        switch self {
        case .claude: return "Claude"
        case .codex: return "Codex"
        case .grok: return "Grok"
        case .agy: return "Antigravity"
        }
    }
}

/// 会话跑在哪
enum Surface: String, CaseIterable {
    case terminal, background, app, ide, headless

    var label: String {
        switch self {
        case .terminal: return tr("终端", "Terminal")
        case .background: return tr("后台", "Background")
        case .app: return tr("桌面 App", "Desktop app")
        case .ide: return tr("编辑器", "Editor")
        case .headless: return tr("脚本调用", "Headless")
        }
    }

    /// 名牌上的小符号（SF Symbols）；普通终端会话不标
    var symbol: String? {
        switch self {
        case .terminal: return nil
        case .background: return "moon.fill"
        case .app: return "macwindow"
        case .ide: return "curlybraces"
        case .headless: return "gearshape.fill"
        }
    }
}

/// hook 采集到的终端环境，用来决定"点一下跳去哪"
struct TerminalInfo: Decodable, Equatable {
    var program: String?
    var itermSessionId: String?
    var bundleId: String?
    var tmux: String?
    var tmuxPane: String?
    var weztermPane: String?
    var weztermSocket: String?
    var kittyWindow: String?
    var kittyListen: String?
    /// 下面两项 hook 写在会话记录的顶层，用 SessionRecord.target 取时才填进来
    var tty: String?
    var cwd: String?

    /// 同一个终端窗格的唯一标识，用于同一窗格里新会话顶掉旧会话
    var paneKey: String? {
        if let s = itermSessionId, !s.isEmpty { return "iterm:" + (s.split(separator: ":").last.map(String.init) ?? s) }
        if let p = tmuxPane, !p.isEmpty, let t = tmux, !t.isEmpty { return "tmux:\(t)#\(p)" }
        if let p = weztermPane, !p.isEmpty { return "wezterm:\(weztermSocket ?? "")#\(p)" }
        if let w = kittyWindow, !w.isEmpty { return "kitty:\(kittyListen ?? "")#\(w)" }
        return nil
    }
}

/// ~/.claude/crabs/sessions/<id>.json 的内容（由 hooks/crab-hook.sh 写入）
struct SessionRecord: Decodable, Equatable {
    var sessionId: String
    var cwd: String?
    var pid: Int32?
    var updatedAt: Double
    var startedAt: Double?
    var state: String?
    var stateSince: Double?
    var detail: String?
    var firstPrompt: String?
    var lastPrompt: String?
    var terminal: TerminalInfo?
    /// thinking / tool / compacting
    var activity: String?
    var tool: String?
    var subagents: [String]?
    var turnStartedAt: Double?
    var turnDuration: Double?
    var lastFailureAt: Double?
    /// 旧版 hook 写的文件没有这几项
    var agent: String?
    var surface: String?
    var tty: String?
    var event: String?

    var agentKind: Agent { Agent(rawValue: agent ?? "") ?? .claude }
    var surfaceKind: Surface { Surface(rawValue: surface ?? "") ?? .terminal }

    /// 所在的终端窗格：同一窗格里新会话顶掉旧会话。脚本调用的会话只是借了别人的终端环境，不算占着窗格
    var paneKey: String? {
        if surfaceKind == .headless { return nil }
        if let k = terminal?.paneKey { return k }
        if surfaceKind == .terminal, let tty, !tty.isEmpty { return "tty:" + tty }
        return nil
    }

    /// 交给终端适配层的完整信息
    var target: TerminalInfo? {
        guard var t = terminal else { return nil }
        t.tty = tty
        t.cwd = cwd
        return t
    }

    var crabState: CrabState { CrabState(rawValue: state ?? "") ?? .idle }

    /// 文件夹名：会话当前目录的最后一段（进了 worktree 就是 worktree 名）
    var projectName: String {
        guard let cwd, !cwd.isEmpty else { return agentKind.label }
        return URL(fileURLWithPath: cwd).lastPathComponent
    }

    /// 某个状态的唯一标识；用户点过之后记下它，状态变化后自动失效
    var stateKey: String { "\(state ?? "")@\(stateSince ?? updatedAt)" }
}
