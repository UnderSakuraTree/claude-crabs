import Foundation

/// 读取 hook 写下的会话状态文件；按 mtime 缓存，轮询代价很低
final class SessionStore {
    let dir: URL
    private var cache: [String: (mtime: Date, record: SessionRecord)] = [:]

    init(dir: URL) {
        self.dir = dir
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }

    func load() -> [SessionRecord] {
        let fm = FileManager.default
        guard let names = try? fm.contentsOfDirectory(atPath: dir.path) else { return [] }
        var out: [SessionRecord] = []
        var seen = Set<String>()
        for name in names where name.hasSuffix(".json") {
            let path = dir.appendingPathComponent(name).path
            seen.insert(path)
            guard let attrs = try? fm.attributesOfItem(atPath: path),
                  let mtime = attrs[.modificationDate] as? Date else { continue }
            if let c = cache[path], c.mtime == mtime {
                out.append(c.record)
                continue
            }
            guard let data = fm.contents(atPath: path),
                  let rec = try? JSONDecoder().decode(SessionRecord.self, from: data) else { continue }
            cache[path] = (mtime, rec)
            out.append(rec)
        }
        cache = cache.filter { seen.contains($0.key) }
        return out
    }

    func remove(_ sessionId: String) {
        // sessionId 来自文件内容，防御一下路径穿越
        guard !sessionId.contains("/"), !sessionId.contains("..") else { return }
        try? FileManager.default.removeItem(at: dir.appendingPathComponent(sessionId + ".json"))
    }
}

func processAlive(_ pid: Int32) -> Bool {
    if pid <= 1 { return false }
    if kill(pid, 0) == 0 { return true }
    return errno == EPERM
}
