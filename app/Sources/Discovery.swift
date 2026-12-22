import AppKit

/// 发现"已经在跑、但还没触发过 hook"的会话（例如 Crabs 重启后、正在等输入的会话；Codex 要到第一次提问才触发 hook）。
/// 做法：找出占着终端标签页的 claude / codex / grok / agy 进程，生成占位记录。
enum Discovery {
    static let prefix = "proc-"

    struct Result {
        var records: [SessionRecord] = []
        /// iTerm2 会话 unique id → 清洗后的标签标题（Claude Code 会把对话主题写进标题）
        var titles: [String: String] = [:]
    }

    static func scan() -> Result {
        let sessions = ITerm2Adapter.sessions()
        var titles: [String: String] = [:]
        for s in sessions { if let t = s.title { titles[s.uuid] = t } }
        let itermTTY = Dictionary(sessions.map { ($0.tty, $0.uuid) }, uniquingKeysWith: { a, _ in a })

        // 每个 tty 只取最外层（pid 最小）的进程
        var byTTY: [String: (pid: Int32, agent: Agent, start: Double)] = [:]
        for pid in Proc.all() {
            guard let info = Proc.info(pid), let tty = Proc.tty(info),
                  let agent = agent(name: Proc.name(info), path: { Proc.path(pid) }) else { continue }
            if let old = byTTY[tty], old.pid < pid { continue }
            byTTY[tty] = (pid, agent, Double(info.pbi_start_tvsec))
        }

        let records: [SessionRecord] = byTTY.compactMap { tty, p in
            var term: TerminalInfo
            if let uuid = itermTTY[tty] {
                term = TerminalInfo(program: "iTerm.app", itermSessionId: uuid, bundleId: ITerm2Adapter.bundleId)
            } else {
                guard let t = host(p.pid) else { return nil }
                term = t
            }
            if let args = Proc.launch(p.pid)?.args, isHeadless(p.agent, args) { return nil }
            term.tty = tty
            return SessionRecord(
                sessionId: "\(prefix)\(p.pid)", cwd: Proc.cwd(p.pid), pid: p.pid,
                updatedAt: 0, startedAt: p.start, state: "done", stateSince: 0,
                detail: tr("空闲，等你输入", "Idle, waiting for input"),
                terminal: term, agent: p.agent.rawValue, surface: Surface.terminal.rawValue, tty: tty)
        }
        return Result(records: records, titles: titles)
    }

    /// 进程名认出是哪家。Claude 升级后还在跑的旧进程，名字是版本号（…/claude/versions/2.1.355）
    static func agent(name: String, path: () -> String?) -> Agent? {
        switch name {
        case "claude": return .claude
        case "codex": return .codex
        case "agy": return .agy
        case _ where name == "grok" || name.hasPrefix("grok-"): return .grok
        case _ where name.first?.isNumber == true && path()?.contains("/claude/versions/") == true: return .claude
        default: return nil
        }
    }

    static func isHeadless(_ agent: Agent, _ args: [String]) -> Bool {
        let a = Set(args.dropFirst())
        switch agent {
        case .claude: return !a.isDisjoint(with: ["-p", "--print"])
        case .codex: return ["exec", "e", "review", "app-server", "mcp-server"].contains(args.dropFirst().first ?? "")
        case .grok: return args.dropFirst().first == "agent" || !a.isDisjoint(with: ["-p", "--single"])
        case .agy: return !a.isDisjoint(with: ["-p", "--print", "--prompt"])
        }
    }

    /// 不在 iTerm2 里的进程：环境变量是一路继承下来的，不能单凭它认终端。
    /// 父进程链上真有那个终端 App 或 tmux server 才算，否则会把 Claude 的后台会话（跑在隐藏的 pty 里）也算进来
    private static func host(_ pid: Int32) -> TerminalInfo? {
        guard let env = Proc.launch(pid)?.env else { return nil }
        let t = TerminalInfo(env: env)
        let up = Proc.ancestors(of: pid, depth: 12)
        if up.contains(where: { Proc.launch($0)?.args.contains { $0.contains("bg-pty-host") } ?? false }) { return nil }
        if let server = TmuxAdapter.parse(t)?.serverPid { return up.contains(server) ? t : nil }
        for p in up {
            if let id = NSRunningApplication(processIdentifier: p)?.bundleIdentifier, Terminals.knownBundleIds.contains(id) {
                var t = t
                t.bundleId = id
                return t
            }
        }
        return nil
    }
}

extension TerminalInfo {
    /// 从进程的环境变量还原 hook 会记录的那些信息
    init(env: [String: String]) {
        let tmux = env["TMUX"] ?? ""
        // tmux 里的这些变量是启动 tmux 时留下的，不代表现在在哪个标签页
        func v(_ k: String) -> String? { tmux.isEmpty ? env[k] : nil }
        self.init(program: env["TERM_PROGRAM"], itermSessionId: v("ITERM_SESSION_ID"), bundleId: env["__CFBundleIdentifier"],
                  tmux: tmux, tmuxPane: env["TMUX_PANE"], weztermPane: v("WEZTERM_PANE"),
                  weztermSocket: env["WEZTERM_UNIX_SOCKET"], kittyWindow: v("KITTY_WINDOW_ID"), kittyListen: env["KITTY_LISTEN_ON"])
    }
}
