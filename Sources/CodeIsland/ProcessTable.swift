import Foundation
import Darwin
import CodeIslandCore

/// A process as of when it was seen: a pid is only the same process while
/// its start time matches, since the kernel reuses pids.
struct ProcessIdentity: Equatable {
    let pid: pid_t
    let startTime: Date?
}

/// Reusable single-pass view of the local process table for one discovery scan.
/// Captures `proc_listpids` once, caches per-PID `proc_pidpath`, `KERN_PROCARGS2`,
/// `proc_vnodepathinfo`, and `proc_bsdinfo` lazily (including negative hits), and
/// reuses a single scratch buffer for `sysctl(KERN_PROCARGS2)` instead of allocating
/// up to `ARG_MAX` (1 MB) thousands of times per scan.
final class ProcessTableSnapshot {
    let pids: [pid_t]
    private var pathBuffer = [CChar](repeating: 0, count: Int(MAXPATHLEN))
    private var procArgsBuffer: [UInt8] = []
    private var executablePaths: [pid_t: String?] = [:]
    private var lowercasedPaths: [pid_t: String?] = [:]
    private var processArgs: [pid_t: [String]?] = [:]
    private var lowercasedArgs: [pid_t: [String]?] = [:]
    private var cwds: [pid_t: String?] = [:]
    private var bsdInfos: [pid_t: proc_bsdinfo?] = [:]

    init() {
        let fetched = ProcessTable.fetchAllProcessIds()
        self.pids = fetched
        let capacity = max(64, fetched.count)
        self.executablePaths.reserveCapacity(capacity)
        self.lowercasedPaths.reserveCapacity(capacity)
    }

    func executablePath(for pid: pid_t) -> String? {
        if let cached = executablePaths[pid] {
            return cached
        }
        let len = proc_pidpath(pid, &pathBuffer, UInt32(pathBuffer.count))
        let result: String? = len > 0 ? String(cString: pathBuffer) : nil
        executablePaths[pid] = result
        return result
    }

    func lowercasedExecutablePath(for pid: pid_t) -> String? {
        if let cached = lowercasedPaths[pid] {
            return cached
        }
        let lowered = executablePath(for: pid)?.lowercased()
        lowercasedPaths[pid] = lowered
        return lowered
    }

    func args(for pid: pid_t) -> [String]? {
        if let cached = processArgs[pid] {
            return cached
        }
        let parsed: [String]?
        if let size = ProcessTable.readProcArgs(for: pid, into: &procArgsBuffer) {
            parsed = ProcessTable.parseProcArgs(from: procArgsBuffer, size: size)
        } else {
            parsed = nil
        }
        processArgs[pid] = parsed
        return parsed
    }

    func lowercasedArgs(for pid: pid_t) -> [String]? {
        if let cached = lowercasedArgs[pid] {
            return cached
        }
        let lowered = args(for: pid)?.map { $0.lowercased() }
        lowercasedArgs[pid] = lowered
        return lowered
    }

    func cwd(for pid: pid_t) -> String? {
        if let cached = cwds[pid] {
            return cached
        }
        let value = ProcessTable.fetchCwd(for: pid)
        cwds[pid] = value
        return value
    }

    func bsdInfo(for pid: pid_t) -> proc_bsdinfo? {
        if let cached = bsdInfos[pid] {
            return cached
        }
        var info = proc_bsdinfo()
        let ret = proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, Int32(MemoryLayout<proc_bsdinfo>.size))
        let value: proc_bsdinfo? = ret > 0 ? info : nil
        bsdInfos[pid] = value
        return value
    }

    func environment(for pid: pid_t, keys: Set<String>) -> [String: String]? {
        guard pid > 1, let size = ProcessTable.readProcArgs(for: pid, into: &procArgsBuffer) else {
            return nil
        }
        return ProcArgsParser.completeEnvironment(Array(procArgsBuffer.prefix(size)), keys: keys)
    }
}

/// Point reads of the local process table (libproc / sysctl), for session
/// discovery and process liveness. Each is a syscall or two, callable from
/// any thread; the whole-table scans built on them (`AgentProcessFinder`)
/// run off the main actor.
enum ProcessTable {
    private static let snapshotThreadKey = "com.codeisland.ProcessTableSnapshot"

    static let maxArgSize: Int = {
        var mib: [Int32] = [CTL_KERN, KERN_ARGMAX]
        var argmax: Int32 = 0
        var len = MemoryLayout<Int32>.size
        if sysctl(&mib, 2, &argmax, &len, nil, 0) == 0, argmax > 0 {
            return Int(argmax)
        }
        return 1024 * 1024
    }()

    static var currentSnapshot: ProcessTableSnapshot? {
        Thread.current.threadDictionary[snapshotThreadKey] as? ProcessTableSnapshot
    }

    /// Run `body` with a thread-scoped `ProcessTableSnapshot` so every nested
    /// `ProcessTable` and `AgentProcessFinder` query shares a single `proc_listpids`,
    /// cached per-PID metadata, and a reused `KERN_PROCARGS2` scratch buffer.
    static func withSnapshot<T>(_ body: (ProcessTableSnapshot) throws -> T) rethrows -> T {
        if let existing = currentSnapshot {
            return try body(existing)
        }
        let snapshot = ProcessTableSnapshot()
        let dict = Thread.current.threadDictionary
        dict[snapshotThreadKey] = snapshot
        defer { dict.removeObject(forKey: snapshotThreadKey) }
        return try body(snapshot)
    }

    static func fetchAllProcessIds() -> [pid_t] {
        var bufferSize = proc_listpids(UInt32(PROC_ALL_PIDS), 0, nil, 0)
        guard bufferSize > 0 else { return [] }
        var pids = [pid_t](repeating: 0, count: Int(bufferSize) / MemoryLayout<pid_t>.size + 10)
        bufferSize = proc_listpids(UInt32(PROC_ALL_PIDS), 0, &pids, bufferSize)
        let count = Int(bufferSize) / MemoryLayout<pid_t>.size
        return Array(pids.prefix(count)).filter { $0 > 0 }
    }

    static func allProcessIds() -> [pid_t] {
        if let snapshot = currentSnapshot {
            return snapshot.pids
        }
        return fetchAllProcessIds()
    }

    static func executablePath(for pid: pid_t) -> String? {
        if let snapshot = currentSnapshot {
            return snapshot.executablePath(for: pid)
        }
        var pathBuffer = [CChar](repeating: 0, count: Int(MAXPATHLEN))
        let len = proc_pidpath(pid, &pathBuffer, UInt32(pathBuffer.count))
        guard len > 0 else { return nil }
        return String(cString: pathBuffer)
    }

    static func lowercasedExecutablePath(for pid: pid_t) -> String? {
        if let snapshot = currentSnapshot {
            return snapshot.lowercasedExecutablePath(for: pid)
        }
        return executablePath(for: pid)?.lowercased()
    }

    static func fetchCwd(for pid: pid_t) -> String? {
        var pathInfo = proc_vnodepathinfo()
        let size = MemoryLayout<proc_vnodepathinfo>.size
        let ret = proc_pidinfo(pid, PROC_PIDVNODEPATHINFO, 0, &pathInfo, Int32(size))
        guard ret > 0 else { return nil }
        return withUnsafePointer(to: pathInfo.pvi_cdir.vip_path) {
            $0.withMemoryRebound(to: CChar.self, capacity: Int(MAXPATHLEN)) {
                String(cString: $0)
            }
        }
    }

    /// Get the current working directory of a process using proc_pidinfo
    static func getCwd(for pid: pid_t) -> String? {
        if let snapshot = currentSnapshot {
            return snapshot.cwd(for: pid)
        }
        return fetchCwd(for: pid)
    }

    /// Get the start time of a process using proc_pidinfo
    static func getProcessStartTime(_ pid: pid_t) -> Date? {
        if let snapshot = currentSnapshot {
            guard let info = snapshot.bsdInfo(for: pid) else { return nil }
            return Date(timeIntervalSince1970: TimeInterval(info.pbi_start_tvsec))
        }
        var info = proc_bsdinfo()
        let ret = proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, Int32(MemoryLayout<proc_bsdinfo>.size))
        guard ret > 0 else { return nil }
        return Date(timeIntervalSince1970: TimeInterval(info.pbi_start_tvsec))
    }

    /// Read raw `KERN_PROCARGS2` bytes into a reusable scratch buffer using a
    /// single syscall for the common (< 64 KB) case. On macOS XNU, `sysctl`
    /// silently truncates and returns 0 with `size == buffer.count` when the
    /// buffer is too small (rather than failing with `ENOMEM`), so treat a
    /// full buffer below `maxArgSize` as truncated, grow, and re-read.
    static func readProcArgs(for pid: pid_t, into buffer: inout [UInt8]) -> Int? {
        if buffer.isEmpty {
            buffer = [UInt8](repeating: 0, count: 65_536)
        }
        var mib: [Int32] = [CTL_KERN, KERN_PROCARGS2, pid]
        var size = buffer.count
        let rc = sysctl(&mib, 3, &buffer, &size, nil, 0)
        if rc == 0 {
            if size <= 0 { return nil }
            if size < buffer.count || buffer.count >= maxArgSize {
                return size
            }
            // Buffer was completely filled below `maxArgSize` — likely truncated.
        } else if errno != ENOMEM {
            return nil
        }

        var required = 0
        guard sysctl(&mib, 3, nil, &required, nil, 0) == 0, required > 0 else { return nil }
        let targetSize = min(max(required, buffer.count * 2), maxArgSize)
        if buffer.count < targetSize {
            buffer = [UInt8](repeating: 0, count: targetSize)
        }
        size = buffer.count
        guard sysctl(&mib, 3, &buffer, &size, nil, 0) == 0, size > 0 else { return nil }
        return size
    }

    static func parseProcArgs(from buffer: [UInt8], size: Int) -> [String]? {
        // First 4 bytes = argc (as int32)
        guard size > MemoryLayout<Int32>.size else { return nil }
        let argc = buffer.withUnsafeBytes { $0.load(as: Int32.self) }
        guard argc > 0, argc < 256 else { return nil }

        // Skip past argc + executable path + padding nulls to reach argv
        var offset = MemoryLayout<Int32>.size
        // Skip executable path
        while offset < size && buffer[offset] != 0 { offset += 1 }
        // Skip null padding
        while offset < size && buffer[offset] == 0 { offset += 1 }

        // Parse null-terminated argv strings
        var args: [String] = []
        args.reserveCapacity(Int(argc))
        var argStart = offset
        for _ in 0..<argc {
            while offset < size && buffer[offset] != 0 { offset += 1 }
            if offset > argStart {
                args.append(String(bytes: buffer[argStart..<offset], encoding: .utf8) ?? "")
            }
            offset += 1
            argStart = offset
        }
        return args
    }

    /// Get command-line arguments for a process via sysctl KERN_PROCARGS2.
    static func getProcessArgs(_ pid: pid_t) -> [String]? {
        if let snapshot = currentSnapshot {
            return snapshot.args(for: pid)
        }
        var buffer: [UInt8] = []
        guard let size = readProcArgs(for: pid, into: &buffer) else { return nil }
        return parseProcArgs(from: buffer, size: size)
    }

    static func lowercasedProcessArgs(_ pid: pid_t) -> [String]? {
        if let snapshot = currentSnapshot {
            return snapshot.lowercasedArgs(for: pid)
        }
        return getProcessArgs(pid)?.map { $0.lowercased() }
    }

    /// `keys` from another process's environment, read from the same
    /// `KERN_PROCARGS2` block `getProcessArgs` uses. Nil when the process is
    /// gone, another user's, or the kernel withheld the block.
    static func environment(for pid: pid_t, keys: Set<String>) -> [String: String]? {
        guard pid > 1 else { return nil }
        if let snapshot = currentSnapshot {
            return snapshot.environment(for: pid, keys: keys)
        }
        var buffer: [UInt8] = []
        guard let size = readProcArgs(for: pid, into: &buffer) else { return nil }
        return ProcArgsParser.completeEnvironment(Array(buffer.prefix(size)), keys: keys)
    }

    /// Current ppid of `pid`, or nil if the process is gone / info is unavailable.
    static func parentPid(of pid: pid_t) -> pid_t? {
        if let snapshot = currentSnapshot {
            return snapshot.bsdInfo(for: pid).map { pid_t($0.pbi_ppid) }
        }
        var info = proc_bsdinfo()
        let ret = proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, Int32(MemoryLayout<proc_bsdinfo>.size))
        guard ret > 0 else { return nil }
        return pid_t(info.pbi_ppid)
    }

    /// The parent to walk up to from `pid`: nil once there is none (ppid 0).
    static func parentPID(for pid: pid_t) -> pid_t? {
        if let snapshot = currentSnapshot {
            guard let info = snapshot.bsdInfo(for: pid), info.pbi_ppid > 0 else { return nil }
            return pid_t(info.pbi_ppid)
        }
        var info = proc_bsdinfo()
        let ret = proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, Int32(MemoryLayout<proc_bsdinfo>.size))
        guard ret > 0, info.pbi_ppid > 0 else { return nil }
        return pid_t(info.pbi_ppid)
    }

    static func liveProcessIdentity(for pid: pid_t) -> ProcessIdentity? {
        guard pid > 0, kill(pid, 0) == 0 else { return nil }
        return ProcessIdentity(pid: pid, startTime: getProcessStartTime(pid))
    }

    static func isLiveProcess(_ process: ProcessIdentity) -> Bool {
        guard process.pid > 0, kill(process.pid, 0) == 0 else { return false }
        guard let expectedStart = process.startTime else { return true }
        return getProcessStartTime(process.pid) == expectedStart
    }

    /// The process a session's recorded pid stands for: the nearest of it
    /// and up to five ancestors whose executable is `source`'s CLI, or the
    /// pid itself when none is (hook shells and wrappers sit in between).
    /// A Claude Code tool (`grep` run as `ugrep` by its binary) is not the
    /// CLI either: the walk goes on to the session that ran it.
    static func trackedProcessIdentity(for pid: pid_t, source: String?) -> ProcessIdentity? {
        guard pid > 0 else { return nil }

        var currentPid: pid_t? = pid
        var visited = Set<pid_t>()
        var firstLiveProcess: ProcessIdentity?

        for _ in 0..<6 {
            guard let candidatePid = currentPid,
                  candidatePid > 0,
                  !visited.contains(candidatePid),
                  let process = liveProcessIdentity(for: candidatePid) else {
                break
            }

            visited.insert(candidatePid)
            if firstLiveProcess == nil {
                firstLiveProcess = process
            }
            if let path = executablePath(for: candidatePid),
               CLIProcessResolver.sourceMatchesExecutablePath(path, source: source),
               !isClaudeCodeTool(candidatePid, source: source) {
                return process
            }
            currentPid = parentPID(for: candidatePid)
        }

        return firstLiveProcess
    }

    private static func isClaudeCodeTool(_ pid: pid_t, source: String?) -> Bool {
        guard SessionSnapshot.normalizedSupportedSource(source) == "claude",
              let argv0 = getProcessArgs(pid)?.first else { return false }
        return AgentProcessFinder.claudeCodeToolNames.contains((argv0 as NSString).lastPathComponent)
    }
}
