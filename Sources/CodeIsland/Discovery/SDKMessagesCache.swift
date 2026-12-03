import Foundation
import CodeIslandCore

/// Each Cline session's recent messages by its messages file, as last read,
/// until the file changes (`ClineDiscovery.readRecentSDKMessages`).
final class SDKMessagesCache: @unchecked Sendable {
    /// What tells a changed file: the SDK rewrites it as the conversation
    /// grows, in place or by replacing it.
    struct Stamp: Equatable {
        var inode: UInt64
        var size: Int64
        var modifiedNanoseconds: Int64

        init?(path: String) {
            var info = stat()
            guard stat(path, &info) == 0, (info.st_mode & S_IFMT) == S_IFREG else { return nil }
            inode = UInt64(info.st_ino)
            size = Int64(info.st_size)
            modifiedNanoseconds = Int64(info.st_mtimespec.tv_sec) * 1_000_000_000 + Int64(info.st_mtimespec.tv_nsec)
        }
    }

    /// Files kept at most; past it the one used longest ago goes.
    static let capacity = 64

    private struct Entry {
        var stamp: Stamp
        var messages: [ChatMessage]
        var used: UInt64
    }

    private let lock = NSLock()
    private var entries: [String: Entry] = [:]
    private var clock: UInt64 = 0

    /// The messages last read from the file, while it is as it was then.
    func messages(path: String, stamp: Stamp) -> [ChatMessage]? {
        lock.lock()
        defer { lock.unlock() }
        guard var entry = entries[path], entry.stamp == stamp else { return nil }
        clock += 1
        entry.used = clock
        entries[path] = entry
        return entry.messages
    }

    func keep(_ messages: [ChatMessage], path: String, stamp: Stamp) {
        lock.lock()
        defer { lock.unlock() }
        clock += 1
        entries[path] = Entry(stamp: stamp, messages: messages, used: clock)
        if entries.count > Self.capacity,
           let oldest = entries.min(by: { $0.value.used < $1.value.used })?.key {
            entries.removeValue(forKey: oldest)
        }
    }
}
