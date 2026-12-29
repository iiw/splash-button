// What macOS knows: the processes of the Splash server, memory, free ports.
import Darwin
import Foundation

struct ServerProcesses {
    var roots: [pid_t] = []           // the servers themselves
    var all: [pid_t] = []             // with everything they started
    var modelID: String?              // the --model of the server

    var isEmpty: Bool { roots.isEmpty }
    var footprint: UInt64 { all.reduce(0) { $0 + processFootprint($1) } }
}

private struct ProcessEntry { let pid: pid_t; let parent: pid_t }

private func ownProcesses() -> [ProcessEntry] {
    var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_ALL, 0]
    var size = 0
    guard sysctl(&mib, 4, nil, &size, nil, 0) == 0 else { return [] }
    let stride = MemoryLayout<kinfo_proc>.stride
    var list = [kinfo_proc](repeating: kinfo_proc(), count: size / stride + 32)
    size = list.count * stride
    guard sysctl(&mib, 4, &list, &size, nil, 0) == 0 else { return [] }
    let uid = getuid()
    return list[0..<(size / stride)]
        .filter { $0.kp_eproc.e_ucred.cr_uid == uid }
        .map { ProcessEntry(pid: $0.kp_proc.p_pid, parent: $0.kp_eproc.e_ppid) }
}

private func arguments(of pid: pid_t) -> [String] {
    var mib: [Int32] = [CTL_KERN, KERN_PROCARGS2, pid]
    var size = 0
    guard sysctl(&mib, 3, nil, &size, nil, 0) == 0, size > 4 else { return [] }
    var buf = [UInt8](repeating: 0, count: size)
    guard sysctl(&mib, 3, &buf, &size, nil, 0) == 0, size > 4 else { return [] }
    let count = buf.withUnsafeBytes { $0.load(as: Int32.self) }
    var i = 4
    while i < size && buf[i] != 0 { i += 1 }   // path of the executable
    while i < size && buf[i] == 0 { i += 1 }
    var out: [String] = []
    var start = i
    while i < size && out.count < count {
        if buf[i] == 0 { out.append(String(decoding: buf[start..<i], as: UTF8.self)); start = i + 1 }
        i += 1
    }
    return out
}

private func value(of option: String, in arguments: [String]) -> String? {
    for (i, a) in arguments.enumerated() {
        if a == option { return i + 1 < arguments.count ? arguments[i + 1] : nil }
        if a.hasPrefix(option + "=") { return String(a.dropFirst(option.count + 1)) }
    }
    return nil
}

/// Is this command line a Splash server on that port? A shell or an editor that only mentions one is not.
func isSplashServer(_ arguments: [String], port: Int) -> Bool {
    let isSplash = arguments.prefix(2).contains { ($0 as NSString).lastPathComponent == "splash" || $0.contains("/splash/") }
        || arguments.contains("server.server")
    return isSplash && value(of: "--port", in: arguments) == String(port)
}

func serverProcesses(port: Int) -> ServerProcesses {
    let processes = ownProcesses()
    let me = getpid()
    var found: [pid_t: [String]] = [:]
    for p in processes where p.pid != me {
        let a = arguments(of: p.pid)
        if isSplashServer(a, port: port) { found[p.pid] = a }
    }
    var all = Set(found.keys)
    var changed = true
    while changed {
        changed = false
        for p in processes where all.contains(p.parent) && !all.contains(p.pid) { all.insert(p.pid); changed = true }
    }
    // A server started by a wrapper that also matches (splash → python) counts once.
    let roots = processes.filter { found[$0.pid] != nil && found[$0.parent] == nil }.map(\.pid)
    return ServerProcesses(roots: roots, all: Array(all),
                           modelID: roots.compactMap { value(of: "--model", in: found[$0] ?? []) }.first)
}

/// The same number as the Memory column of Activity Monitor.
func processFootprint(_ pid: pid_t) -> UInt64 {
    var info = rusage_info_v4()
    let r = withUnsafeMutablePointer(to: &info) { p in
        p.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(pid, RUSAGE_INFO_V4, $0) }
    }
    return r == 0 ? info.ri_phys_footprint : 0
}

/// Memory still free: all of it less what Activity Monitor calls Memory Used (apps, wired, compressed).
func systemMemory() -> (available: UInt64, total: UInt64) {
    var stats = vm_statistics64()
    var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64_data_t>.size / MemoryLayout<integer_t>.size)
    let kr = withUnsafeMutablePointer(to: &stats) {
        $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
            host_statistics64(mach_host_self(), HOST_VM_INFO64, $0, &count)
        }
    }
    let total = ProcessInfo.processInfo.physicalMemory
    guard kr == KERN_SUCCESS else { return (0, total) }
    let app = UInt64(stats.internal_page_count) - min(UInt64(stats.purgeable_count), UInt64(stats.internal_page_count))
    let used = (app + UInt64(stats.wire_count) + UInt64(stats.compressor_page_count)) * UInt64(vm_kernel_page_size)
    return (total > used ? total - used : 0, total)
}

func gigabytes(_ bytes: UInt64) -> String { String(format: "%.1f GB", Double(bytes) / 1_073_741_824) }

/// Can a server listen on this local port now?
func isPortFree(_ port: Int) -> Bool {
    let fd = socket(AF_INET, SOCK_STREAM, 0)
    guard fd >= 0 else { return true }
    defer { close(fd) }
    var yes: Int32 = 1
    setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &yes, socklen_t(MemoryLayout<Int32>.size))
    var address = sockaddr_in()
    address.sin_family = sa_family_t(AF_INET)
    address.sin_port = in_port_t(UInt16(port).bigEndian)
    address.sin_addr.s_addr = inet_addr("127.0.0.1")
    return withUnsafePointer(to: &address) {
        $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) }
    } == 0
}

/// The splash program: the one from the settings, else the one Homebrew installed.
func findSplash(_ settings: Settings) -> String? {
    let places = settings.splashPath.isEmpty ? ["/opt/homebrew/bin/splash", "/usr/local/bin/splash"] : [expandPath(settings.splashPath)]
    return places.first { FileManager.default.isExecutableFile(atPath: $0) }
}
