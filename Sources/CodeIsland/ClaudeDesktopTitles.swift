import Darwin
import Foundation
import CodeIslandCore

/// The titles the Claude desktop app's Code tab gives Claude Code sessions.
///
/// The app keeps one JSON file per Code-tab session, named for its own id
/// for the session:
///
///     ~/Library/Application Support/Claude/claude-code-sessions/
///         <account>/<org>/local_<id>.json     top-level `cliSessionId`, `title`, …
///
/// It hands that id (`local_<id>`) to the session's CLI in
/// CLAUDE_CODE_HOST_SESSION_ID, and the bridge forwards it with every hook
/// (`SessionSnapshot.claudeDesktopSessionId`). `cliSessionId` is the
/// `session_id` Claude Code's hooks send, and `title` is what the app's
/// sidebar shows, renames included. A card that carries the id finds its
/// file directly — a listing of the account and org folders, then that one
/// file — and a session the app never ran reads nothing here at all. The
/// file must name the card's own CLI session, so a process that inherited
/// the id from a Code-tab session doesn't take that session's title.
///
/// Read-only. Only regular files are read — no symlink is followed, a FIFO
/// never blocks the read — and none larger than `maxFileBytes`; a file is
/// parsed again only when its modification date or size changes.
final class ClaudeDesktopTitles: @unchecked Sendable {
    static let shared = ClaudeDesktopTitles()

    static let rootDirectoryName = "claude-code-sessions"
    /// The app's session files are a few KB; nothing larger is read.
    static let maxFileBytes = 1 << 20

    private let root: String
    private let lock = NSLock()
    /// Where each host id's file was found; checked again on every read.
    private var located: [String: String] = [:]
    /// What each file said, by path, while its stamp holds.
    private var parsed: [String: Entry] = [:]

    private struct Stamp: Equatable {
        let seconds: Int
        let nanoseconds: Int
        let size: Int
    }

    private struct Entry {
        let stamp: Stamp
        let cliSessionId: String?
        let title: String?
    }

    init(root: URL = URL(fileURLWithPath: CoworkPaths.claudeSupportDirectory())
            .appendingPathComponent(ClaudeDesktopTitles.rootDirectoryName)) {
        self.root = root.path
    }

    /// The Code tab title of the session Claude Desktop knows as
    /// `hostSessionId` (`local_…`), when its file names `cliSessionId` as
    /// the session's CLI.
    func title(hostSessionId: String, cliSessionId: String) -> String? {
        guard ClaudeDesktopCodeSession.isValidHostSessionId(hostSessionId) else { return nil }
        lock.lock(); defer { lock.unlock() }
        if let path = located[hostSessionId], let entry = read(path) {
            return entry.cliSessionId == cliSessionId ? entry.title : nil
        }
        located[hostSessionId] = nil
        let fileName = hostSessionId + ".json"
        for org in Self.subdirectories(of: root).flatMap(Self.subdirectories(of:)) {
            let path = (org as NSString).appendingPathComponent(fileName)
            guard let entry = read(path) else { continue }
            located[hostSessionId] = path
            return entry.cliSessionId == cliSessionId ? entry.title : nil
        }
        return nil
    }

    // MARK: - With `lock` held

    /// What the file at `path` says, when it is a regular file of at most
    /// `maxFileBytes`: opened without following a symlink or waiting on a
    /// FIFO, and parsed again only once its modification date or size changed.
    private func read(_ path: String) -> Entry? {
        let fd = open(path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        guard fd >= 0 else { return nil }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG,
              info.st_size <= off_t(Self.maxFileBytes) else { return nil }
        let stamp = Stamp(seconds: Int(info.st_mtimespec.tv_sec), nanoseconds: Int(info.st_mtimespec.tv_nsec),
                          size: Int(info.st_size))
        if let cached = parsed[path], cached.stamp == stamp { return cached }
        let data = (try? handle.read(upToCount: Self.maxFileBytes)) ?? nil
        let json = data.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
        let entry = Entry(stamp: stamp, cliSessionId: json?["cliSessionId"] as? String,
                          title: Self.trimmedTitle(json?["title"]))
        parsed[path] = entry
        return entry
    }

    /// The folders in `path` — folders themselves, not symlinks to one.
    private static func subdirectories(of path: String) -> [String] {
        let fm = FileManager.default
        guard let names = try? fm.contentsOfDirectory(atPath: path) else { return [] }
        return names.sorted().compactMap { name in
            let child = (path as NSString).appendingPathComponent(name)
            // attributesOfItem does not follow a symlink at the path.
            guard (try? fm.attributesOfItem(atPath: child))?[.type] as? FileAttributeType == .typeDirectory
            else { return nil }
            return child
        }
    }

    private static func trimmedTitle(_ value: Any?) -> String? {
        guard let raw = value as? String else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}
