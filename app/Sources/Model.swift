import Foundation

enum CrabState: String {
    case idle, working, attention, done, error

    var label: String {
        switch self {
        case .idle: return "待命"
        case .working: return "干活中"
        case .attention: return "等你处理"
        case .done: return "跑完了"
        case .error: return "出错了"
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

    var projectName: String {
        guard let cwd, !cwd.isEmpty else { return "claude" }
        return URL(fileURLWithPath: cwd).lastPathComponent
    }

    /// 某个状态的唯一标识；用户点过之后记下它，状态变化后自动失效
    var stateKey: String { "\(state ?? "")@\(stateSince ?? updatedAt)" }
}
