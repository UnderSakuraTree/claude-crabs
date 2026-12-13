import Foundation
import Darwin

/// 发现"已经在跑、但还没触发过 hook"的 Claude 会话（例如 Crabs 重启后、正在等输入的会话）。
/// 做法：列出 iTerm2 每个会话的 tty，找出跑在这些 tty 上的 claude 进程，生成占位记录。
enum Discovery {
    static let prefix = "proc-"

    struct Result {
        var records: [SessionRecord] = []
        /// iTerm2 会话 unique id → 清洗后的标签标题（Claude Code 会把对话主题写进标题）
        var titles: [String: String] = [:]
    }

    static func scan() -> Result {
        let sessions = ITerm2Adapter.sessions()
        guard !sessions.isEmpty else { return Result() }
        var titles: [String: String] = [:]
        for s in sessions { if let t = s.title { titles[s.uuid] = t } }
        let ttyToSession = Dictionary(sessions.map { ($0.tty, $0.uuid) }, uniquingKeysWith: { a, _ in a })

        // 每个 tty 只取最外层（pid 最小）的 claude 进程
        var byTTY: [String: Int32] = [:]
        for pid in allPids() {
            guard let info = bsdInfo(pid), processName(info) == "claude",
                  let tty = ttyName(info), ttyToSession[tty] != nil else { continue }
            if let old = byTTY[tty], old < pid { continue }
            byTTY[tty] = pid
        }

        let records: [SessionRecord] = byTTY.compactMap { tty, pid in
            guard let uuid = ttyToSession[tty] else { return nil }
            let start = bsdInfo(pid).map { Double($0.pbi_start_tvsec) }
            return SessionRecord(
                sessionId: "\(prefix)\(pid)", cwd: cwd(pid), pid: pid,
                updatedAt: 0, startedAt: start, state: "done", stateSince: 0,
                detail: tr("空闲，等你输入", "Idle, waiting for input"), firstPrompt: nil, lastPrompt: nil,
                terminal: TerminalInfo(program: "iTerm.app", itermSessionId: uuid,
                                       bundleId: ITerm2Adapter.bundleId, tmux: nil, tmuxPane: nil))
        }
        return Result(records: records, titles: titles)
    }

    // MARK: libproc

    private static func allPids() -> [Int32] {
        let n = proc_listallpids(nil, 0)
        guard n > 0 else { return [] }
        var pids = [Int32](repeating: 0, count: Int(n) + 64)
        let got = proc_listallpids(&pids, Int32(pids.count * MemoryLayout<Int32>.size))
        return Array(pids.prefix(Int(max(got, 0)))).filter { $0 > 0 }
    }

    /// 父进程链（不含自己），最多 depth 层
    static func ancestors(of pid: Int32, depth: Int = 8) -> [Int32] {
        var out: [Int32] = [], p = pid
        for _ in 0..<depth {
            guard let info = bsdInfo(p) else { break }
            p = Int32(bitPattern: info.pbi_ppid)
            if p <= 1 { break }
            out.append(p)
        }
        return out
    }

    private static func bsdInfo(_ pid: Int32) -> proc_bsdinfo? {
        var info = proc_bsdinfo()
        let size = Int32(MemoryLayout<proc_bsdinfo>.size)
        return proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size ? info : nil
    }

    private static func processName(_ info: proc_bsdinfo) -> String {
        var name = info.pbi_name
        let n = MemoryLayout.size(ofValue: name)
        return withUnsafePointer(to: &name) {
            $0.withMemoryRebound(to: CChar.self, capacity: n) { String(cString: $0) }
        }
    }

    /// 控制终端，如 "/dev/ttys004"
    private static func ttyName(_ info: proc_bsdinfo) -> String? {
        let dev = dev_t(bitPattern: info.e_tdev)
        guard dev != -1, dev != 0, let p = devname(dev, S_IFCHR) else { return nil }
        return "/dev/" + String(cString: p)
    }

    private static func cwd(_ pid: Int32) -> String? {
        var info = proc_vnodepathinfo()
        let size = Int32(MemoryLayout<proc_vnodepathinfo>.size)
        guard proc_pidinfo(pid, PROC_PIDVNODEPATHINFO, 0, &info, size) == size else { return nil }
        var path = info.pvi_cdir.vip_path
        let n = MemoryLayout.size(ofValue: path)
        return withUnsafePointer(to: &path) {
            $0.withMemoryRebound(to: CChar.self, capacity: n) { String(cString: $0) }
        }
    }
}
