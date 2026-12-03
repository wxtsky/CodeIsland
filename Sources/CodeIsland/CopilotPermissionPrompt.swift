import Foundation
import CodeIslandCore

/// Copilot CLI's terminal permission prompt, which reaches the island only
/// as its `notification` hook's `permission_prompt`: CodeIsland installs
/// no `permissionRequest` hook for Copilot (ConfigInstaller's Copilot entry
/// says why), so nothing else rings for it.
///
/// What that notification means has changed with Copilot CLI's versions
/// (github/copilot-cli changelog.md):
/// - 1.0.18 added it, fired asynchronously, so it can land after the tool
///   ran or after the turn ended;
/// - before 1.0.26 it fired for every permission check, prompt or not;
/// - before 1.0.111 it still fired for a request Assisted Permissions
///   approved without asking.
/// So the island takes it for a prompt on the user's screen only from a
/// session Copilot 1.0.111 or later runs, while that session is in a turn
/// (`AppState.admitsCopilotPermissionPrompt`).
enum CopilotPermissionPrompt {
    /// The first Copilot CLI whose `permission_prompt` is only ever a
    /// prompt someone was asked: "A permission_prompt notification hook no
    /// longer runs for a request that Assisted Permissions approves without
    /// asking" (1.0.111, 2026-11-13).
    static let reliableSince = [1, 0, 111]

    /// Whether a Copilot CLI version (`1.0.119`) is `reliableSince` or
    /// later. Numeric parts compare in order; a prerelease of that version
    /// (`1.0.111-0`) comes before it. Not a version: no.
    static func isReliable(version: String) -> Bool {
        var text = version.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.hasPrefix("v") { text.removeFirst() }
        if let build = text.firstIndex(of: "+") { text = String(text[..<build]) }
        let prerelease = text.firstIndex(of: "-")
        let core = prerelease.map { String(text[..<$0]) } ?? text
        let parts = core.split(separator: ".", omittingEmptySubsequences: false).map { Int($0) }
        guard !parts.isEmpty, parts.allSatisfy({ $0 != nil }) else { return false }
        let numbers = parts.compactMap { $0 }
        for index in 0..<max(numbers.count, reliableSince.count) {
            let own = index < numbers.count ? numbers[index] : 0
            let gate = index < reliableSince.count ? reliableSince[index] : 0
            if own != gate { return own > gate }
        }
        return prerelease == nil
    }

    /// The Copilot CLI version a session started on: `copilotVersion` of the
    /// `session.start` event Copilot writes first to the session's
    /// `~/.copilot/session-state/<id>/events.jsonl`, whose directory is the
    /// `sessionId` its hooks send. A resumed session records no version
    /// again (`session.resume` has none, session-events.d.ts of 1.0.119), so
    /// one resumed on a newer CLI keeps the version it started on. Nil when
    /// the id can't be a directory of that folder, or there is no such event.
    ///
    /// This runs on the main actor, for a hook: the file is opened without
    /// following a symlink or waiting on a FIFO, and read only when it is a
    /// regular file, so nothing left at the path can hold the island.
    static func sessionVersion(
        sessionId: String,
        home: String = FileManager.default.homeDirectoryForCurrentUser.path
    ) -> String? {
        guard !sessionId.isEmpty, !sessionId.contains("/"), !sessionId.hasPrefix(".") else { return nil }
        let path = "\(home)/.copilot/session-state/\(sessionId)/events.jsonl"
        let fd = open(path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        guard fd >= 0 else { return nil }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG else { return nil }
        // The first event is a few hundred bytes; a line past this is no
        // session.start of Copilot's.
        guard let head = try? handle.read(upToCount: 65_536) else { return nil }
        let firstLine = head.prefix { $0 != UInt8(ascii: "\n") }
        guard let event = (try? JSONSerialization.jsonObject(with: firstLine)) as? [String: Any],
              event["type"] as? String == "session.start",
              let data = event["data"] as? [String: Any],
              let version = (data["copilotVersion"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
              !version.isEmpty else { return nil }
        return version
    }
}
