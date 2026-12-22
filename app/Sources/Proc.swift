import AppKit
import Darwin

/// 读同一用户下其他进程的信息（libproc / sysctl），不用起 ps
enum Proc {
    static func all() -> [Int32] {
        let n = proc_listallpids(nil, 0)
        guard n > 0 else { return [] }
        var pids = [Int32](repeating: 0, count: Int(n) + 64)
        let got = proc_listallpids(&pids, Int32(pids.count * MemoryLayout<Int32>.size))
        return Array(pids.prefix(Int(max(got, 0)))).filter { $0 > 0 }
    }

    static func info(_ pid: Int32) -> proc_bsdinfo? {
        var info = proc_bsdinfo()
        let size = Int32(MemoryLayout<proc_bsdinfo>.size)
        return proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size ? info : nil
    }

    static func name(_ info: proc_bsdinfo) -> String {
        var name = info.pbi_name
        return cString(&name)
    }

    /// 控制终端，如 "/dev/ttys004"
    static func tty(_ info: proc_bsdinfo) -> String? {
        let dev = dev_t(bitPattern: info.e_tdev)
        guard dev != -1, dev != 0, let p = devname(dev, S_IFCHR) else { return nil }
        return "/dev/" + String(cString: p)
    }

    /// 可执行文件的完整路径
    static func path(_ pid: Int32) -> String? {
        var buf = [CChar](repeating: 0, count: 4 * Int(MAXPATHLEN))
        return proc_pidpath(pid, &buf, UInt32(buf.count)) > 0 ? String(cString: buf) : nil
    }

    static func cwd(_ pid: Int32) -> String? {
        var info = proc_vnodepathinfo()
        let size = Int32(MemoryLayout<proc_vnodepathinfo>.size)
        guard proc_pidinfo(pid, PROC_PIDVNODEPATHINFO, 0, &info, size) == size else { return nil }
        var path = info.pvi_cdir.vip_path
        return cString(&path)
    }

    /// 父进程链（不含自己），最多 depth 层
    static func ancestors(of pid: Int32, depth: Int = 8) -> [Int32] {
        var out: [Int32] = [], p = pid
        for _ in 0..<depth {
            guard let info = info(p) else { break }
            p = Int32(bitPattern: info.pbi_ppid)
            if p <= 1 { break }
            out.append(p)
        }
        return out
    }

    /// 命令行参数和环境变量。KERN_PROCARGS2 的布局：argc、可执行文件路径、若干 \0、argv…、env…
    static func launch(_ pid: Int32) -> (args: [String], env: [String: String])? {
        var mib: [Int32] = [CTL_KERN, KERN_PROCARGS2, pid]
        var size = 0
        guard sysctl(&mib, 3, nil, &size, nil, 0) == 0, size > MemoryLayout<Int32>.size else { return nil }
        var buf = [UInt8](repeating: 0, count: size)
        guard sysctl(&mib, 3, &buf, &size, nil, 0) == 0, size > MemoryLayout<Int32>.size else { return nil }
        let argc = Int(buf.withUnsafeBytes { $0.loadUnaligned(as: Int32.self) })
        let body = buf[MemoryLayout<Int32>.size..<size]
        guard let pathEnd = body.firstIndex(of: 0),
              let argStart = body[pathEnd...].firstIndex(where: { $0 != 0 }) else { return nil }
        let parts = body[argStart...].split(separator: 0, omittingEmptySubsequences: false)
            .map { String(decoding: $0, as: UTF8.self) }
        var env: [String: String] = [:]
        for kv in parts.dropFirst(argc) {
            guard let eq = kv.firstIndex(of: "=") else { continue }
            env[String(kv[..<eq])] = String(kv[kv.index(after: eq)...])
        }
        return (Array(parts.prefix(argc)), env)
    }

    /// 起一个短命的小工具拿它的输出；超时就杀掉。找不到、失败、超时都返回 nil
    static func run(_ path: String, _ args: [String], env: [String: String] = [:], timeout: Double = 1.5) -> String? {
        guard FileManager.default.isExecutableFile(atPath: path) else { return nil }
        let p = Process(), out = Pipe()
        p.executableURL = URL(fileURLWithPath: path)
        p.arguments = args
        p.environment = ProcessInfo.processInfo.environment.merging(env) { $1 }
        p.standardInput = FileHandle.nullDevice
        p.standardOutput = out
        p.standardError = FileHandle.nullDevice
        guard (try? p.run()) != nil else { return nil }
        let killer = DispatchWorkItem { p.terminate() }
        DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: killer)
        let data = out.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        killer.cancel()
        return p.terminationStatus == 0 ? String(decoding: data, as: UTF8.self) : nil
    }

    private static func cString<T>(_ tuple: inout T) -> String {
        let n = MemoryLayout<T>.size
        return withUnsafePointer(to: &tuple) {
            $0.withMemoryRebound(to: CChar.self, capacity: n) { String(cString: $0) }
        }
    }
}
