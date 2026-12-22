import Foundation
import Darwin

/// 标签页切去看后台会话时（在 claude 里 /resume 选中后台会话，或从后台列表点进去），标签页原来的会话只剩空壳，
/// 真正在用的是后台会话。两边都有状态文件，不合并的话一个标签页会有两只螃蟹，而且后台那只点了没反应。
enum Background {
    /// Claude Code 给每个运行中的会话写的登记 <配置目录>/sessions/<pid>.json。
    /// 不是公开格式，所以字段全部可选：读不到就不合并，最多多一只，不会少
    private struct Entry: Decodable {
        var sessionId: String?
        var kind: String?          // interactive / bg
        var name: String?
        var parkedJobId: String?   // 有值 = 这个终端已经切到后台会话去了
    }

    /// 把空壳的标签页交给它正在看的后台会话，并去掉空壳。只影响显示，不删状态文件：切回原会话后螃蟹会回来。
    /// titles：iTerm2 会话 unique id → 标签标题。标题就是正在看的那个会话的名字，用它判断看的是哪一个
    static func merge(_ records: [SessionRecord], discovered: [SessionRecord],
                      titles: [String: String]) -> [SessionRecord] {
        var out = records
        let bg: [(index: Int, name: String)] = records.indices.compactMap { i in
            guard records[i].terminal?.paneKey == nil, let e = entry(records[i]), e.kind == "bg",
                  let name = e.name, !name.isEmpty else { return nil }
            return (i, name)
        }
        guard !bg.isEmpty else { return out }

        var hidden = Set<String>()
        for shell in records + discovered {
            guard let raw = shell.terminal?.itermSessionId, let uuid = raw.split(separator: ":").last,
                  let title = titles[String(uuid)], entry(shell)?.parkedJobId != nil,
                  let target = bg.first(where: {
                      out[$0.index].terminal?.paneKey == nil
                          && ($0.name == title || ITerm2Adapter.cleanTitle($0.name) == title)
                  }) else { continue }
            out[target.index].terminal = shell.terminal
            hidden.insert(shell.sessionId)
        }
        return out.filter { !hidden.contains($0.sessionId) }
    }

    private static func entry(_ r: SessionRecord) -> Entry? {
        guard let pid = r.pid else { return nil }
        let url = configDir(pid).appendingPathComponent("sessions/\(pid).json")
        guard let data = try? Data(contentsOf: url),
              let e = try? JSONDecoder().decode(Entry.self, from: data) else { return nil }
        // pid 可能被复用，会话对不上就不算（进程发现的占位记录没有真实会话 id，跳过这项检查）
        if !r.sessionId.hasPrefix(Discovery.prefix), e.sessionId != r.sessionId { return nil }
        return e
    }

    /// 会话进程用的配置目录：CLAUDE_CONFIG_DIR，没设就是 ~/.claude
    private static func configDir(_ pid: Int32) -> URL {
        if let dir = environment(pid, "CLAUDE_CONFIG_DIR"), !dir.isEmpty { return URL(fileURLWithPath: dir) }
        return FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".claude")
    }

    /// 读同一用户下某个进程的环境变量。KERN_PROCARGS2 的布局：argc、可执行文件路径、若干 \0、argv…、env…
    private static func environment(_ pid: Int32, _ key: String) -> String? {
        var mib: [Int32] = [CTL_KERN, KERN_PROCARGS2, pid]
        var size = 0
        guard sysctl(&mib, 3, nil, &size, nil, 0) == 0, size > MemoryLayout<Int32>.size else { return nil }
        var buf = [UInt8](repeating: 0, count: size)
        guard sysctl(&mib, 3, &buf, &size, nil, 0) == 0, size > MemoryLayout<Int32>.size else { return nil }
        let argc = Int(buf.withUnsafeBytes { $0.loadUnaligned(as: Int32.self) })
        let body = buf[MemoryLayout<Int32>.size..<size]
        guard let pathEnd = body.firstIndex(of: 0),
              let argStart = body[pathEnd...].firstIndex(where: { $0 != 0 }) else { return nil }
        let prefix = Array((key + "=").utf8)
        for part in body[argStart...].split(separator: 0, omittingEmptySubsequences: false).dropFirst(argc)
        where part.starts(with: prefix) {
            return String(decoding: part.dropFirst(prefix.count), as: UTF8.self)
        }
        return nil
    }
}
