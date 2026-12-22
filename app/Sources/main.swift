import AppKit

// MARK: - 入口

let args = CommandLine.arguments
if let i = args.firstIndex(of: "--preview"), i + 1 < args.count {
    renderPreview(to: URL(fileURLWithPath: args[i + 1]))
    exit(0)
}
if let i = args.firstIndex(of: "--preview-edges"), i + 1 < args.count {
    renderEdgePreview(to: URL(fileURLWithPath: args[i + 1]))
    exit(0)
}
if let i = args.firstIndex(of: "--preview-pets"), i + 1 < args.count {
    renderPetPreview(to: URL(fileURLWithPath: args[i + 1]))
    exit(0)
}
if args.contains("--discover") {   // 调试：打印发现到的空闲 claude 会话，以及哪些状态文件会显示
    let res = Discovery.scan()
    for r in res.records.sorted(by: { ($0.startedAt ?? 0) < ($1.startedAt ?? 0) }) {
        let uuid = r.terminal?.itermSessionId ?? "-"
        print(r.agentKind.label, r.pid ?? 0, r.paneKey ?? "-", r.cwd ?? "-", res.titles[uuid].map { "「\($0)」" } ?? "")
    }
    print("-- 状态文件（合并标签页和后台会话之后）")
    let stored = SessionStore(dir: crabsHome.appendingPathComponent("sessions")).load()
    let shown = Background.merge(stored, discovered: res.records, titles: res.titles)
    for r in stored {
        let s = shown.first { $0.sessionId == r.sessionId }
        print(s == nil ? "隐藏" : "显示", r.agentKind.label, r.surfaceKind.label, r.sessionId.prefix(8), r.pid ?? 0,
              r.projectName, s?.paneKey ?? "-")
    }
    print("-- 额度")
    UsageStore(dir: crabsHome.appendingPathComponent("usage")).load().forEach { print(UsageStore.describe($0)) }
    exit(0)
}
if let i = args.firstIndex(of: "--make-icon"), i + 1 < args.count {
    renderIconSet(to: URL(fileURLWithPath: args[i + 1]))
    exit(0)
}

// 单实例
if let bid = Bundle.main.bundleIdentifier,
   NSRunningApplication.runningApplications(withBundleIdentifier: bid).count > 1 {
    exit(0)
}

try? FileManager.default.createDirectory(at: crabsHome, withIntermediateDirectories: true)
let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let delegate = AppDelegate(home: crabsHome)
app.delegate = delegate
app.run()
