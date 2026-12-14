import Foundation
import Darwin
import CodeIslandCore

extension AppState {
    /// Recover metadata for a locally discovered Claude process whose hooks have
    /// not supplied terminal information yet. Use its own environment, never the
    /// CodeIsland process environment or a different process with the same CWD.
    @discardableResult
    func backfillClaudeTerminalMetadata(
        sessionId: String,
        process: ProcessIdentity,
        readEnvironment: (pid_t) -> [String: String]? = AppState.claudeTerminalEnvironment
    ) -> Bool {
        let cmuxBundleId = "com.cmuxterm.app"
        guard var session = sessions[sessionId], session.source == "claude",
              !session.isRemote, !session.isNativeAppMode, session.hostHarness == nil,
              session.claudeDesktopSessionId == nil,
              session.cliPid == process.pid, session.cliStartTime == process.startTime,
              session.termApp == nil || session.termBundleId == nil
                || session.tmuxPane == nil || session.tmuxEnv == nil
                || (session.termBundleId == cmuxBundleId
                    && (session.cmuxSurfaceId == nil || session.cmuxWorkspaceId == nil)),
              // Fixed at exec: a second read can't find what the first didn't.
              claudeTerminalProbes[sessionId] != process,
              ProcessTable.isLiveProcess(process) else { return false }
        let environment = readEnvironment(process.pid)
        claudeTerminalProbes[sessionId] = process
        guard let env = environment, ProcessTable.isLiveProcess(process) else { return false }
        let tmux = env["TMUX"], pane = env["TMUX_PANE"]
        let hasTmux = tmux?.isEmpty == false && pane?.isEmpty == false
        // cmux can report TERM_PROGRAM=ghostty. Match the bundle and keep
        // both parts of the jump target consistent with any hook metadata.
        let surface = env["CMUX_SURFACE_ID"], workspace = env["CMUX_WORKSPACE_ID"]
        let hasCmux = env["__CFBundleIdentifier"] == cmuxBundleId && surface?.isEmpty == false
            && (session.termBundleId == nil || session.termBundleId == cmuxBundleId)
            && (session.cmuxSurfaceId == nil || session.cmuxSurfaceId == surface)
            && (session.cmuxWorkspaceId == nil || session.cmuxWorkspaceId == workspace)
        guard hasTmux || hasCmux else { return false }

        var changed = false
        func fill(_ field: WritableKeyPath<SessionSnapshot, String?>, _ value: String?) {
            guard session[keyPath: field] == nil, let value, !value.isEmpty else { return }
            session[keyPath: field] = value
            changed = true
        }
        fill(\.termApp, env["TERM_PROGRAM"])
        fill(\.termBundleId, env["__CFBundleIdentifier"])
        // Do not combine a pane from one tmux server with a socket from another.
        if hasTmux, (session.tmuxEnv == nil && session.tmuxPane == nil)
            || session.tmuxEnv == tmux || session.tmuxPane == pane {
            fill(\.tmuxEnv, tmux)
            fill(\.tmuxPane, pane)
        }
        if hasCmux {
            fill(\.cmuxSurfaceId, surface)
            fill(\.cmuxWorkspaceId, workspace)
        }
        if changed { sessions[sessionId] = session }
        return changed
    }

    nonisolated static func claudeTerminalEnvironment(for pid: pid_t) -> [String: String]? {
        // A detached service may retain an old terminal environment. Only
        // recover from a process that still has a controlling terminal.
        var info = proc_bsdinfo()
        let infoSize = Int32(MemoryLayout<proc_bsdinfo>.size)
        guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, infoSize) == infoSize,
              info.e_tdev != UInt32.max else { return nil }
        var mib = [CTL_KERN, KERN_PROCARGS2, pid]
        var size = 0
        guard sysctl(&mib, 3, nil, &size, nil, 0) == 0, size > 0 else { return nil }
        var buffer = [UInt8](repeating: 0, count: size)
        guard sysctl(&mib, 3, &buffer, &size, nil, 0) == 0 else { return nil }
        return ProcArgsParser.completeEnvironment(Array(buffer.prefix(size)),
            keys: ["TERM_PROGRAM", "__CFBundleIdentifier", "TMUX", "TMUX_PANE",
                   "CMUX_SURFACE_ID", "CMUX_WORKSPACE_ID"])
    }
}
