import Foundation

/// 各账号的额度。数据来自 ~/.claude/crabs/usage/*.json：
/// Claude 由状态栏脚本写（Claude Code 只把额度给状态栏），Codex 由 hook 从会话记录里取，agy 由本 App 调 `agy usage` 查。
/// Grok 目前没有能查订阅额度的命令。
final class UsageStore {
    struct Window: Codable, Equatable {
        var name: String        // "5h" / "7d" / agy 自己的名字
        var used: Double        // 百分比
        var resetsAt: Double?
    }
    struct Account: Codable, Equatable {
        var agent: String
        var account: String?
        var windows: [Window]
        var updatedAt: Double
    }

    private let dir: URL
    private var agyBusy = false
    private var agyTriedAt = Date.distantPast

    init(dir: URL) {
        self.dir = dir
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }

    func load(now: Double = Date().timeIntervalSince1970) -> [Account] {
        let names = ((try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? []).filter { $0.hasSuffix(".json") }.sorted()
        return names.compactMap { n -> Account? in
            guard let d = try? Data(contentsOf: dir.appendingPathComponent(n)),
                  var a = try? JSONDecoder().decode(Account.self, from: d) else { return nil }
            // 过了重置时间，旧数字就没意义了
            a.windows.removeAll { ($0.resetsAt ?? .infinity) < now }
            return a.windows.isEmpty || now - a.updatedAt > 7 * 86400 ? nil : a
        }
    }

    static func describe(_ a: Account, now: Double = Date().timeIntervalSince1970) -> String {
        let who = [Agent(rawValue: a.agent)?.label ?? a.agent, a.account ?? ""].filter { !$0.isEmpty }.joined(separator: " · ")
        let parts = a.windows.map { w -> String in
            let name = w.name == "5h" ? tr("5 小时", "5h") : w.name == "7d" ? tr("本周", "week") : w.name
            let reset = w.used >= 80 ? w.resetsAt.map { tr("，\(Crab.formatDuration($0 - now))后重置", ", resets in \(Crab.formatDuration($0 - now))") } ?? "" : ""
            return "\(name) \(Int(w.used.rounded()))%\(reset)"
        }
        return (a.windows.contains { $0.used >= 90 } ? "⚠️ " : "") + who + "　" + parts.joined(separator: " · ")
    }

    /// 有 agy 会话在跑时才查，最多 10 分钟一次；要联网，放后台做
    func refreshAgy(binary: String?) {
        guard !agyBusy, Date().timeIntervalSince(agyTriedAt) > 600 else { return }
        let fallback = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".local/bin/agy").path
        guard let bin = [binary, fallback].compactMap({ $0 }).first(where: FileManager.default.isExecutableFile) else { return }
        agyBusy = true
        agyTriedAt = Date()
        let out = dir.appendingPathComponent("agy.json")
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let a = Proc.run(bin, ["usage", "--json"], timeout: 30).flatMap(Self.parseAgy)
            if let a, let d = try? JSONEncoder().encode(a) { try? d.write(to: out, options: .atomic) }
            DispatchQueue.main.async { self?.agyBusy = false }
        }
    }

    static func parseAgy(_ json: String) -> Account? {
        struct Bucket: Decodable { var name: String?; var window: String?; var remaining_fraction: Double?; var reset_time: String? }
        struct Group: Decodable { var name: String?; var buckets: [Bucket]? }
        struct Payload: Decodable { var groups: [Group]? }
        struct Command: Decodable { var data: Payload? }
        struct Root: Decodable { var command: Command? }
        guard let r = try? JSONDecoder().decode(Root.self, from: Data(json.utf8)), let groups = r.command?.data?.groups else { return nil }
        let iso = ISO8601DateFormatter()
        let windows = groups.flatMap { g in
            (g.buckets ?? []).compactMap { b -> Window? in
                guard let left = b.remaining_fraction else { return nil }
                // b.name 是 "Weekly Limit Remaining"，而这里显示的是已用，所以用 window 起名
                let span = b.window == "weekly" ? "7d" : b.window ?? b.name ?? ""
                let name = groups.count > 1 ? "\(g.name ?? "") \(span)" : span
                return Window(name: name, used: (1 - left) * 100, resetsAt: b.reset_time.flatMap { iso.date(from: $0)?.timeIntervalSince1970 })
            }
        }
        return windows.isEmpty ? nil : Account(agent: "agy", account: nil, windows: windows, updatedAt: Date().timeIntervalSince1970)
    }
}
