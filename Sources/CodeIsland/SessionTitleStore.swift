import Darwin
import Foundation
import CodeIslandCore

struct ResolvedSessionTitle: Sendable, Equatable {
    let title: String
    let source: SessionTitleSource
}

enum SessionTitleStore {
    static func supports(provider: String) -> Bool {
        switch provider {
        case "codex", "claude":
            return true
        default:
            return false
        }
    }

    static func title(
        for sessionId: String,
        provider: String,
        cwd: String? = nil,
        transcriptPath: String? = nil,
        claudeDesktopSessionId: String? = nil,
        desktopTitles: ClaudeDesktopTitles = .shared
    ) -> ResolvedSessionTitle? {
        switch provider {
        case "codex":
            guard let title = codexThreadName(sessionId: sessionId) else { return nil }
            return ResolvedSessionTitle(title: title, source: .codexThreadName)
        case "claude":
            // A Code-tab session's title is what the Claude app's sidebar
            // shows, renames included; any other session reads its transcript.
            if let claudeDesktopSessionId,
               let title = desktopTitles.title(hostSessionId: claudeDesktopSessionId, cliSessionId: sessionId) {
                return ResolvedSessionTitle(title: title, source: .claudeDesktopTitle)
            }
            return claudeTitle(sessionId: sessionId, cwd: cwd, transcriptPath: transcriptPath)
        default:
            return nil
        }
    }

    private struct CodexIndexEntry: Decodable {
        let id: String
        let thread_name: String?
        let updated_at: String?
    }

    private struct CodexIndexFileStamp: Equatable, Sendable {
        let inode: UInt64
        let mtimeSec: Int
        let mtimeNsec: Int
        let size: Int64
    }

    private final class LockedISO8601Parser: @unchecked Sendable {
        static let shared = LockedISO8601Parser()

        private let lock = NSLock()
        private let formatter = ISO8601DateFormatter()

        func withFormatter<T>(_ body: (ISO8601DateFormatter) -> T) -> T {
            lock.lock()
            defer { lock.unlock() }
            return body(formatter)
        }
    }

    private final class CodexThreadIndexCache: @unchecked Sendable {
        static let shared = CodexThreadIndexCache()

        private let lock = NSLock()
        private let maxPaths = 16
        private var tick: UInt64 = 0
        private var entries: [String: (stamp: CodexIndexFileStamp, titles: [String: String], tick: UInt64)] = [:]
        private var memoryPressureObserver: NSObjectProtocol?

        private init() {
            memoryPressureObserver = NotificationCenter.default.addObserver(
                forName: Notification.Name("CodeIslandMemoryPressure"),
                object: nil,
                queue: nil
            ) { [weak self] _ in
                self?.clear()
            }
        }

        deinit {
            if let memoryPressureObserver {
                NotificationCenter.default.removeObserver(memoryPressureObserver)
            }
        }

        func clear() {
            lock.lock()
            entries.removeAll(keepingCapacity: false)
            lock.unlock()
        }

        func titles(forPath path: String, stamp: CodexIndexFileStamp) -> [String: String]? {
            lock.lock()
            defer { lock.unlock() }
            guard var hit = entries[path], hit.stamp == stamp else { return nil }
            tick &+= 1
            hit.tick = tick
            entries[path] = hit
            return hit.titles
        }

        func store(_ titles: [String: String], stamp: CodexIndexFileStamp, forPath path: String) {
            lock.lock()
            defer { lock.unlock() }
            if entries[path] == nil, entries.count >= maxPaths {
                if let victim = entries.min(by: { $0.value.tick < $1.value.tick })?.key {
                    entries.removeValue(forKey: victim)
                }
            }
            tick &+= 1
            entries[path] = (stamp, titles, tick)
        }

        func remove(forPath path: String) {
            lock.lock()
            entries.removeValue(forKey: path)
            lock.unlock()
        }
    }

    private static func codexIndexFileStamp(atPath path: String) -> CodexIndexFileStamp? {
        var st = stat()
        guard stat(path, &st) == 0 else { return nil }
        return CodexIndexFileStamp(
            inode: UInt64(st.st_ino),
            mtimeSec: st.st_mtimespec.tv_sec,
            mtimeNsec: st.st_mtimespec.tv_nsec,
            size: Int64(st.st_size)
        )
    }

    static func clearCodexThreadIndexCache() {
        CodexThreadIndexCache.shared.clear()
    }

    static func codexThreadName(sessionId: String) -> String? {
        // Each Codex root (CODEX_HOME / account) keeps its own thread index.
        for root in SessionDiscovery.codexStateRoots() {
            let path = root + "/session_index.jsonl"
            if let title = codexThreadName(sessionId: sessionId, indexPath: path) {
                return title
            }
        }
        return nil
    }

    static func codexThreadName(
        sessionId: String,
        indexPath path: String,
        onCacheMiss: (() -> Void)? = nil
    ) -> String? {
        guard let stamp = codexIndexFileStamp(atPath: path) else {
            CodexThreadIndexCache.shared.remove(forPath: path)
            return nil
        }
        if let cached = CodexThreadIndexCache.shared.titles(forPath: path, stamp: stamp) {
            return cached[sessionId]
        }
        onCacheMiss?()
        let parsed: [String: String]? = autoreleasepool {
            guard let data = try? Data(contentsOf: URL(fileURLWithPath: path)) else { return nil }
            return parseCodexThreadIndex(data: data)
        }
        guard let titles = parsed else { return nil }
        CodexThreadIndexCache.shared.store(titles, stamp: stamp, forPath: path)
        return titles[sessionId]
    }

    static func codexThreadName(sessionId: String, indexContents: String) throws -> String? {
        autoreleasepool {
            parseCodexThreadIndex(data: Data(indexContents.utf8))[sessionId]
        }
    }

    private static func parseCodexThreadIndex(data: Data) -> [String: String] {
        let decoder = JSONDecoder()
        return LockedISO8601Parser.shared.withFormatter { iso8601 in
            var latestById: [String: (updatedAt: Date, title: String)] = [:]
            for line in data.split(whereSeparator: { $0 == 0x0A || $0 == 0x0D }) {
                guard let entry = try? decoder.decode(CodexIndexEntry.self, from: line),
                      let rawTitle = entry.thread_name?.trimmingCharacters(in: .whitespacesAndNewlines),
                      !rawTitle.isEmpty
                else {
                    continue
                }

                let updatedAt = entry.updated_at.flatMap { iso8601.date(from: $0) } ?? .distantPast
                if let latestMatch = latestById[entry.id], latestMatch.updatedAt > updatedAt {
                    continue
                }

                latestById[entry.id] = (updatedAt, rawTitle)
            }
            return latestById.mapValues(\.title)
        }
    }

    static func claudeTitle(sessionId: String, cwd: String?, transcriptPath: String? = nil) -> ResolvedSessionTitle? {
        // The hook's transcript_path first: a session whose cwd changed keeps
        // its transcript under the project dir it started in.
        let path: String?
        if let transcriptPath, FileManager.default.fileExists(atPath: transcriptPath) {
            path = transcriptPath
        } else if let cwd {
            // The transcript sits under whichever config dir (account) ran it.
            path = ClaudeConfigPaths.transcriptPath(projectDir: cwd.claudeProjectDirEncoded(), sessionId: sessionId)
        } else {
            path = nil
        }
        guard let path, let handle = FileHandle(forReadingAtPath: path) else {
            return nil
        }
        defer { handle.closeFile() }

        let fileSize = handle.seekToEndOfFile()
        let readSize: UInt64 = min(fileSize, 65536)

        handle.seek(toFileOffset: 0)
        let headData = handle.readData(ofLength: Int(readSize))

        let tailData: Data
        if fileSize > readSize {
            handle.seek(toFileOffset: fileSize - readSize)
            tailData = handle.readDataToEndOfFile()
        } else {
            tailData = headData
        }

        guard let head = String(data: headData, encoding: .utf8),
              let tail = String(data: tailData, encoding: .utf8)
        else {
            return nil
        }

        let tailTitles = latestClaudeTitles(in: tail)
        let headTitles = latestClaudeTitles(in: head)

        if let customTitle = tailTitles.custom ?? headTitles.custom {
            return ResolvedSessionTitle(title: customTitle, source: .claudeCustomTitle)
        }
        if let aiTitle = tailTitles.ai ?? headTitles.ai {
            return ResolvedSessionTitle(title: aiTitle, source: .claudeAiTitle)
        }
        return nil
    }

    private static func latestClaudeTitles(in contents: String) -> (custom: String?, ai: String?) {
        var latestCustomTitle: String?
        var latestAiTitle: String?

        for line in contents.split(whereSeparator: \.isNewline) {
            guard let data = String(line).data(using: .utf8),
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let type = json["type"] as? String
            else {
                continue
            }

            switch type {
            case "custom-title":
                if let title = trimmedTitle(json["customTitle"]) {
                    latestCustomTitle = title
                }
            case "ai-title":
                if let title = trimmedTitle(json["aiTitle"]) {
                    latestAiTitle = title
                }
            default:
                continue
            }
        }

        return (latestCustomTitle, latestAiTitle)
    }

    private static func trimmedTitle(_ value: Any?) -> String? {
        guard let raw = value as? String else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}
