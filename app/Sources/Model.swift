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

/// hook 采集到的终端环境，用来决定"点一下跳去哪"
struct TerminalInfo: Decodable, Equatable {
    var program: String?
    var itermSessionId: String?
    var bundleId: String?
    var tmux: String?
    var tmuxPane: String?

    /// 同一个终端窗格的唯一标识，用于同一窗格里新会话顶掉旧会话
    var paneKey: String? {
        if let s = itermSessionId, !s.isEmpty { return "iterm:" + (s.split(separator: ":").last.map(String.init) ?? s) }
        if let p = tmuxPane, !p.isEmpty, let t = tmux, !t.isEmpty { return "tmux:\(t)#\(p)" }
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

    var crabState: CrabState { CrabState(rawValue: state ?? "") ?? .idle }

    /// 文件夹名：会话当前目录的最后一段（进了 worktree 就是 worktree 名）
    var projectName: String {
        guard let cwd, !cwd.isEmpty else { return "claude" }
        return URL(fileURLWithPath: cwd).lastPathComponent
    }

    /// 某个状态的唯一标识；用户点过之后记下它，状态变化后自动失效
    var stateKey: String { "\(state ?? "")@\(stateSince ?? updatedAt)" }
}
