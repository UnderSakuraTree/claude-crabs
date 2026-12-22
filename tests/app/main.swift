// App 端的逻辑测试，由 tests/run.sh 编译运行（和 app/Sources 除 main.swift 外的文件一起编译）。不会在屏幕上显示东西。
// 参数：临时目录、一个会睡觉的可执行文件（不能是系统自带的，读不到系统程序的环境变量）、hook 脚本
import AppKit

let tmp = CommandLine.arguments[1], sleeper = CommandLine.arguments[2]
var procs: [Process] = []
func spawn(_ env: [String: String] = [:]) -> Int32 {
    let p = Process()
    p.executableURL = URL(fileURLWithPath: sleeper)
    p.arguments = ["60"]
    p.environment = env
    try! p.run()
    procs.append(p)
    return p.processIdentifier
}
func write(_ path: String, _ j: Any) {
    try! JSONSerialization.data(withJSONObject: j).write(to: URL(fileURLWithPath: path))
}
var fails = 0
func check<T: Equatable>(_ name: String, _ got: T, _ want: T) {
    if got != want { fails += 1 }
    print(got == want ? "PASS" : "FAIL", name, got == want ? "" : "got \(got), want \(want)")
}

// MARK: 后台会话和标签页的合并

let cfg = tmp + "/cfg"
try! FileManager.default.createDirectory(atPath: cfg + "/sessions", withIntermediateDirectories: true)
func reg(_ pid: Int32, _ j: [String: Any]) { write("\(cfg)/sessions/\(pid).json", j) }
func rec(_ id: String, _ pid: Int32, pane: String?) -> SessionRecord {
    SessionRecord(sessionId: id, pid: pid, updatedAt: 1,
                  terminal: TerminalInfo(program: "", itermSessionId: pane.map { "w0t0p0:" + $0 } ?? ""))
}
func panes(_ r: [SessionRecord]) -> [String: String] {
    Dictionary(uniqueKeysWithValues: r.map { ($0.sessionId, $0.terminal?.paneKey ?? "-") })
}
let env = ["CLAUDE_CONFIG_DIR": cfg]
let a = spawn(env), b = spawn(env), c = spawn(env), d = spawn(env)
usleep(300_000)
let shell = rec("shell", a, pane: "AAA"), bg = rec("bg", b, pane: nil), other = rec("other", c, pane: "CCC"), bg2 = rec("bg2", d, pane: nil)
reg(a, ["sessionId": "shell", "kind": "interactive", "name": "x-45", "parkedJobId": "j"])
reg(b, ["sessionId": "bg", "kind": "bg", "name": "notes (v2)"])
reg(c, ["sessionId": "other", "kind": "interactive", "name": "notes"])
reg(d, ["sessionId": "bg2", "kind": "bg", "name": "second"])
let all = [shell, bg, other, bg2]
func merged(_ r: [SessionRecord], _ t: [String: String], discovered d: [SessionRecord] = []) -> [String: String] {
    panes(Background.merge(r, discovered: d, titles: t))
}
check("正在看后台会话：合并", merged(all, ["AAA": "notes (v2)", "CCC": "notes"]), ["bg": "iterm:AAA", "other": "iterm:CCC", "bg2": "-"])
check("标题被清洗过也能对上", merged(all, ["AAA": "notes", "CCC": "notes"]), ["bg": "iterm:AAA", "other": "iterm:CCC", "bg2": "-"])
check("改看另一个后台会话", merged(all, ["AAA": "second"]), ["bg": "-", "other": "iterm:CCC", "bg2": "iterm:AAA"])
check("切回原会话：空壳恢复", merged(all, ["AAA": "x-45"]), ["shell": "iterm:AAA", "bg": "-", "other": "iterm:CCC", "bg2": "-"])
check("同名但没切走的会话不藏", merged([bg, other], ["CCC": "notes"]), ["bg": "-", "other": "iterm:CCC"])
check("后台会话没显示时保留空壳", merged([shell, other], ["AAA": "notes (v2)"]), ["shell": "iterm:AAA", "other": "iterm:CCC"])
check("空壳只有进程占位", merged([bg], ["AAA": "notes (v2)"], discovered: [rec("proc-\(a)", a, pane: "AAA")]), ["bg": "iterm:AAA"])
reg(a, ["sessionId": "someone-else", "kind": "interactive", "parkedJobId": "j"])
check("pid 被复用：不合并", merged([shell, bg], ["AAA": "notes (v2)"]), ["shell": "iterm:AAA", "bg": "-"])
try? FileManager.default.removeItem(atPath: "\(cfg)/sessions/\(b).json")
check("登记读不到：不合并", merged([shell, bg], ["AAA": "notes (v2)"]), ["shell": "iterm:AAA", "bg": "-"])

// MARK: 哪些会话算占着终端、哪些显示

check("脚本调用不占窗格", SessionRecord(sessionId: "h", updatedAt: 1, terminal: TerminalInfo(itermSessionId: "w0:AAA"), surface: "headless").paneKey, nil)
check("没有专门标识的终端用 tty", SessionRecord(sessionId: "t", updatedAt: 1, surface: "terminal", tty: "/dev/ttys9").paneKey, "tty:/dev/ttys9")
check("后台会话不用 tty", SessionRecord(sessionId: "t", updatedAt: 1, surface: "background", tty: "/dev/ttys9").paneKey, nil)
check("进程名：旧版本号", Discovery.agent(name: "2.1.355") { "/x/claude/versions/2.1.355" }, .claude)
check("进程名：不相干的数字", Discovery.agent(name: "7z") { "/opt/7z" }, nil)
check("进程名：grok 的下载文件", Discovery.agent(name: "grok-1.0.116-macos-aarch64") { nil }, .grok)
check("codex exec 是脚本调用", Discovery.isHeadless(.codex, ["codex", "exec", "hi"]), true)
check("codex 带提示词不是", Discovery.isHeadless(.codex, ["codex", "exec the plan"]), false)

// MARK: AppDelegate：同步、过滤、授权

_ = NSApplication.shared
let home = URL(fileURLWithPath: tmp + "/home")
let app = AppDelegate(home: home)
let sessions = home.appendingPathComponent("sessions").path, approvals = home.appendingPathComponent("approvals").path
func session(_ id: String, pid: Int32, _ extra: [String: Any]) {
    write("\(sessions)/\(id).json", ["sessionId": id, "pid": pid, "cwd": "/tmp/proj", "updatedAt": 10, "startedAt": 1, "state": "working"]
        .merging(extra) { $1 })
}
func ids() -> [String] { app.crabs.keys.sorted() }
let iterm: [String: Any] = ["itermSessionId": "w0t0p0:DDD"]
session("main", pid: c, ["terminal": iterm, "surface": "terminal"])
session("child", pid: d, ["terminal": iterm, "surface": "headless", "agent": "grok", "updatedAt": 20])
session("codex", pid: d, ["surface": "terminal", "agent": "codex", "tty": "/dev/ttys900"])
app.sync()
check("脚本调用默认不显示，也不顶掉所在标签页的会话", ids(), ["codex", "main"])
session("old", pid: b, ["surface": "terminal", "agent": "codex", "tty": "/dev/ttys900", "updatedAt": 5])
app.sync()
check("同一个 tty 只留最新的", ids(), ["codex", "main"])
app.config.hiddenAgents = ["codex"]
app.sync()
check("隐藏某一家", ids(), ["main"])
app.config.hiddenAgents = []
app.sync()

func request(_ sid: String, _ agent: String, _ n: Int, hook: Int32 = getpid(), at: Double = Date().timeIntervalSince1970) -> String {
    let f = "\(sid).k.\(n)"
    write("\(approvals)/\(f).json", ["sessionId": sid, "agent": agent, "hookPid": hook, "createdAt": at, "tool": "Bash", "command": "ls", "input": "{}"])
    return "\(approvals)/\(f)"
}
func reply(_ f: String) -> String { (try? String(contentsOfFile: f + ".answer", encoding: .utf8))?.trimmingCharacters(in: .newlines) ?? "-" }
let ready = approvals + "/.ready"
app.approvals.enabled = true
check("开着时告诉 hook 可以等", (try? String(contentsOfFile: ready, encoding: .utf8)), "\(getpid())\n")

var f = request("main", "claude", 1)
app.sync()
check("请求分到对应的螃蟹", app.crabs["main"]!.approvals.count, 1)
app.crabs["main"]!.onAnswer!(app.crabs["main"]!, app.crabs["main"]!.approvals[0], .allow)
check("允许写给 hook", reply(f), "allow")
check("答完面板就没内容了", app.crabs["main"]!.approvals.count, 0)
f = request("nobody", "codex", 2)
app.sync()
check("Codex 没有螃蟹可点：立刻放手", reply(f), "pass")
f = request("main", "claude", 3, hook: 999_999)
app.sync()
check("hook 已退出的请求清掉", FileManager.default.fileExists(atPath: f + ".json"), false)
f = request("main", "claude", 4, at: 1000)
reg(c, ["sessionId": "main", "status": "waiting", "statusUpdatedAt": 1_002_000])
app.sync()
check("Claude 还在等：保留", app.crabs["main"]!.approvals.count, 1)
session("main", pid: c, ["terminal": iterm, "state": "attention", "stateSince": 1000, "surface": "terminal"])
reg(c, ["sessionId": "main", "status": "busy", "statusUpdatedAt": 1_005_000])
app.sync()
check("在终端里批过了：撤掉请求", FileManager.default.fileExists(atPath: f + ".json"), false)
check("在终端里批过了：变回干活中", app.crabs["main"]!.record.crabState, .working)
f = request("main", "claude", 5)
reg(c, ["sessionId": "main", "status": "waiting", "statusUpdatedAt": 1_006_000])
app.sync()
app.approvals.enabled = false
check("关掉功能：放行等着的 hook，不再接新的", "\(reply(f)) \(FileManager.default.fileExists(atPath: ready))", "pass false")

// 面板按钮和回答的对应关系不能错
let edit = ApprovalRequest(sessionId: "s", agent: "claude", hookPid: 1, createdAt: 0, tool: "Edit", command: nil, filePath: "/a/b.txt",
                           reason: nil, input: #"{"file_path":"/a/b.txt","old_string":"x","new_string":"y\nz"}"#)
check("改文件时显示前后内容", edit.body, "/a/b.txt\n\n- x\n+ y\n+ z")
let long = ApprovalRequest(sessionId: "s", agent: "claude", hookPid: 1, createdAt: 0, tool: "Bash",
                           command: String(repeating: "echo hi; ", count: 2000) + "rm -rf ~", filePath: nil, reason: nil, input: "{}")
check("长命令不截断", long.body.hasSuffix("rm -rf ~"), true)
if let screen = NSScreen.screens.first {
    let p = ApprovalPanel()
    p.panel.alphaValue = 0   // 测试时不让人看见
    var got: [String] = []
    p.onAnswer = { got.append($1.rawValue) }
    p.show(edit, name: "n", more: 0, beside: .zero, edge: .bottom, on: screen)
    p.buttons.forEach { $0.performClick(nil) }
    check("刚弹出来时点了不算", got, [])
    usleep(700_000)
    let titles = p.buttons.map(\.title)
    p.buttons.forEach { $0.performClick(nil) }
    p.hide()
    let want = ["pass": tr("去终端", "Terminal"), "deny": tr("拒绝", "Deny"), "allow": tr("允许", "Allow")]
    check("按钮和回答对得上", zip(titles, got).map { want[$1] == $0 }, [true, true, true])
}

// MARK: 额度

let agy = UsageStore.parseAgy(#"{"command":{"data":{"groups":[{"name":"Gemini Models","buckets":[{"name":"Weekly Limit Remaining","window":"weekly","remaining_fraction":0.94,"reset_time":"2099-12-27T10:11:31Z"}]}]}}}"#)
check("agy 剩余换算成已用", agy.map { "\($0.windows[0].name) \(Int($0.windows[0].used.rounded()))" }, "7d 6")
write(home.appendingPathComponent("usage/claude-work.json").path, ["agent": "claude", "account": "work", "updatedAt": 1000,
    "windows": [["name": "5h", "used": 31, "resetsAt": 900], ["name": "7d", "used": 28, "resetsAt": 5000]]] as [String: Any])
check("过了重置时间的不显示", app.usage.load(now: 1100).map { $0.windows.map(\.name) }, [["7d"]])

// MARK: tmux（没装就跳过）

if let bin = ["/opt/homebrew/bin/tmux", "/usr/local/bin/tmux"].first(where: FileManager.default.isExecutableFile) {
    let sock = tmp + "/tmux.sock"
    func tmux(_ args: String...) -> String { (Proc.run(bin, ["-S", sock, "-f", "/dev/null"] + args, timeout: 5) ?? "?").trimmingCharacters(in: .newlines) }
    _ = tmux("new-session", "-d", "-s", "one", "-x", "80", "-y", "24", "/bin/cat")
    let pane = tmux("display-message", "-p", "-t", "one", "#{pane_id}")
    _ = tmux("new-window", "-t", "one", "/bin/cat")
    let info = TerminalInfo(itermSessionId: "", tmux: "\(sock),\(tmux("display-message", "-p", "#{pid}")),0", tmuxPane: pane)
    let ad = TmuxAdapter()
    check("tmux：选中窗口", { _ = ad.focus(info); return tmux("display-message", "-p", "-t", "one", "#{window_index}") }(), "0")
    check("tmux：没有终端连着时说跳不过去", ad.focus(info), false)
    // 用一个带着 iTerm2 变量的客户端连上去，应该认出外层是哪个标签页
    let client = Process()
    client.executableURL = URL(fileURLWithPath: "/usr/bin/script")
    client.arguments = ["-q", "/dev/null", bin, "-S", sock, "attach", "-t", "one"]
    client.environment = ["TERM": "xterm-256color", "ITERM_SESSION_ID": "w9t9p9:ABCD-12", "TERM_PROGRAM": "iTerm.app"]
    client.standardInput = Pipe(); client.standardOutput = FileHandle.nullDevice; client.standardError = FileHandle.nullDevice
    try! client.run()
    for _ in 0..<30 where ad.hostTerminal(info) == nil { usleep(100_000) }
    check("tmux：找到外层终端", ad.hostTerminal(info)?.paneKey, "iterm:ABCD-12")
    _ = tmux("kill-server")
    client.terminate()
} else { print("SKIP tmux") }

procs.forEach { $0.terminate() }
print(fails == 0 ? "all passed" : "\(fails) failed")
exit(fails == 0 ? 0 : 1)
