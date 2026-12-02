import Darwin
import Foundation
import XCTest
@testable import CodeIsland

/// Stand-ins for ssh: shell scripts in a folder of their own, which the
/// island runs in place of /usr/bin/ssh (`RemoteSSH.executable`). No host
/// is contacted. Each script can note its pid in a file, so a test can see
/// that the process it stands for is gone.
final class FakeCommands {
    let folder: URL

    init() throws {
        // Short: a path here may end up in a Unix socket's name.
        folder = URL(fileURLWithPath: "/tmp/ci-fake-\(UUID().uuidString.prefix(8))")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    /// An executable `/bin/sh` script named `name` running `body`.
    @discardableResult
    func script(_ name: String, _ body: String) throws -> URL {
        let url = folder.appendingPathComponent(name)
        try ("#!/bin/sh\n" + body + "\n").write(to: url, atomically: true, encoding: .utf8)
        guard chmod(url.path, 0o755) == 0 else { throw CocoaError(.fileWriteNoPermission) }
        return url
    }

    /// Where a script notes its pid: `echo $$ > \(pidFile("x"))`.
    func pidFile(_ name: String) -> String {
        folder.appendingPathComponent(name + ".pid").path
    }

    /// The pids noted in `name`'s file, one per line.
    func pids(_ name: String) -> [pid_t] {
        guard let text = try? String(contentsOfFile: pidFile(name), encoding: .utf8) else { return [] }
        return text.split(whereSeparator: \.isNewline).compactMap { pid_t($0.trimmingCharacters(in: .whitespaces)) }
    }

    /// Kills whatever the scripts noted and is still running, and removes
    /// the folder.
    func tearDown() {
        let files = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        for file in files where file.hasSuffix(".pid") {
            for pid in pids(String(file.dropLast(4))) where pid > 1 {
                kill(pid, SIGKILL)
            }
        }
        try? FileManager.default.removeItem(at: folder)
    }

    /// Whether `pid` names a live process (not one that has exited).
    static func isRunning(_ pid: pid_t) -> Bool {
        guard pid > 0 else { return false }
        if kill(pid, 0) != 0 { return errno == EPERM }
        // A zombie is not running: it has exited and waits to be reaped.
        var info = proc_bsdinfo()
        let size = Int32(MemoryLayout<proc_bsdinfo>.size)
        guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size else { return false }
        return info.pbi_status != 5 // SZOMB, <sys/proc.h>
    }
}

/// Waits until no command is in flight and every process the runner
/// started is gone: nothing waits on a command, nothing outlives it.
func waitUntilNoRemoteCommandIsInFlight(
    timeout: TimeInterval = 10,
    file: StaticString = #filePath,
    line: UInt = #line,
    isolation: isolated (any Actor)? = #isolation
) async {
    await waitUntil(timeout: timeout, "commands and processes still in flight: \(RemoteCommandRunner.inFlight)", file: file, line: line) {
        let now = RemoteCommandRunner.inFlight
        return now.commands == 0 && now.processes == 0
    }
}
