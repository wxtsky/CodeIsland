import Foundation
import CodeIslandCore

/// Gemini CLI sessions: running processes matched to the chats under
/// `<runtime dir>/tmp/<project>/chats`, the runtime dir being `~/.gemini` or,
/// for a run in Gemini CLI's macOS sandbox, `~/.cache/.gemini` (see
/// `runtimeRoots(home:)`).
enum GeminiDiscovery {
    /// Where Gemini CLI keeps its chats (`tmp/`) and its project map
    /// (`projects.json`): `~/.gemini`, and `~/.cache/.gemini` when it runs in
    /// its macOS Seatbelt sandbox (`SANDBOX=sandbox-exec`), whose profile
    /// doesn't let it write the home `.gemini` (google-gemini/gemini-cli
    /// packages/core/src/config/storage.ts, `getGlobalRuntimeDir`, since
    /// 2026-09). Settings and hooks stay in `~/.gemini` either way.
    static func runtimeRoots(home: String) -> [String] {
        ["\(home)/.gemini", "\(home)/.cache/.gemini"]
    }

    /// A runtime dir that has chats, with its project map.
    struct ChatStore: Equatable {
        let tmpBase: String
        let projects: [String: String]
    }

    static func chatStores(home: String, fm: FileManager = .default) -> [ChatStore] {
        runtimeRoots(home: home).compactMap { root in
            let tmpBase = "\(root)/tmp"
            guard fm.fileExists(atPath: tmpBase) else { return nil }
            return ChatStore(tmpBase: tmpBase, projects: readGeminiProjectsMap(path: "\(root)/projects.json"))
        }
    }

    /// The newest chat of the project at `cwd`, whichever runtime dir has it.
    static func mostRecentChat(
        for cwd: String,
        after processStart: Date?,
        in stores: [ChatStore],
        fm: FileManager = .default
    ) -> (path: String, modified: Date)? {
        var best: (path: String, modified: Date)?
        for store in stores {
            guard let projectDir = findGeminiProjectDirectory(
                    for: cwd, tmpBase: store.tmpBase, projects: store.projects, fm: fm),
                  let chat = findMostRecentGeminiSession(
                    in: "\(store.tmpBase)/\(projectDir)/chats", after: processStart, fm: fm)
            else { continue }
            if chat.modified > (best?.modified ?? .distantPast) { best = chat }
        }
        return best
    }

    static func readModelFromGeminiStore(cwd: String?, processStart: Date?) -> String? {
        guard let cwd else { return nil }
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let fm = FileManager.default
        guard let best = mostRecentChat(for: cwd, after: processStart, in: chatStores(home: home, fm: fm), fm: fm) else {
            return nil
        }
        return readRecentFromGeminiTranscript(path: best.path).1
    }

    static func findActiveGeminiSessions(candidatePids: [pid_t]? = nil) -> [DiscoveredSession] {
        let geminiPids = AgentProcessFinder.findGeminiPids(candidatePids: candidatePids)
        guard !geminiPids.isEmpty else { return [] }

        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let fm = FileManager.default
        let stores = chatStores(home: home, fm: fm)
        guard !stores.isEmpty else { return [] }

        var results: [DiscoveredSession] = []
        var seenSessionIds: Set<String> = []

        for pid in geminiPids {
            guard let cwd = ProcessTable.getCwd(for: pid), !cwd.isEmpty, !SessionDiscovery.isSubagentWorktree(cwd) else { continue }

            let processStart = ProcessTable.getProcessStartTime(pid)
            guard let best = mostRecentChat(for: cwd, after: processStart, in: stores, fm: fm) else { continue }
            let geminiFreshnessLimit: TimeInterval = processStart != nil ? -300 : -30
            if best.modified.timeIntervalSinceNow < geminiFreshnessLimit { continue }

            let (sessionId, model, messages) = readRecentFromGeminiTranscript(path: best.path)
            guard !sessionId.isEmpty, !seenSessionIds.contains(sessionId) else { continue }
            seenSessionIds.insert(sessionId)

            results.append(DiscoveredSession(
                sessionId: sessionId,
                cwd: cwd,
                tty: nil,
                model: model,
                pid: pid,
                modifiedAt: best.modified,
                recentMessages: messages,
                source: "gemini"
            ))
        }

        return results
    }

    private static func readGeminiProjectsMap(path: String) -> [String: String] {
        guard let data = FileManager.default.contents(atPath: path),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let projects = json["projects"] as? [String: String] else {
            return [:]
        }
        return projects
    }

    private static func findGeminiProjectDirectory(
        for cwd: String,
        tmpBase: String,
        projects: [String: String],
        fm: FileManager
    ) -> String? {
        if let mapped = projects[cwd], fm.fileExists(atPath: "\(tmpBase)/\(mapped)") {
            return mapped
        }

        guard let dirs = try? fm.contentsOfDirectory(atPath: tmpBase) else { return nil }
        for dir in dirs {
            let projectRootPath = "\(tmpBase)/\(dir)/.project_root"
            guard let data = fm.contents(atPath: projectRootPath),
                  let root = String(data: data, encoding: .utf8)?
                    .trimmingCharacters(in: .whitespacesAndNewlines),
                  root == cwd else { continue }
            return dir
        }
        return nil
    }

    /// A chat file: `session-*.jsonl` (Gemini CLI 0.39 and later) or
    /// `session-*.json` (before it; such a file becomes `.jsonl` when the
    /// session is resumed). Subagents' chats sit in a folder of their own.
    static func isChatFile(_ name: String) -> Bool {
        name.hasPrefix("session-") && (name.hasSuffix(".jsonl") || name.hasSuffix(".json"))
    }

    static func findMostRecentGeminiSession(
        in directory: String,
        after processStart: Date?,
        fm: FileManager
    ) -> (path: String, modified: Date)? {
        guard let files = try? fm.contentsOfDirectory(atPath: directory) else { return nil }

        var bestPath: String?
        var bestDate = Date.distantPast
        for file in files where isChatFile(file) {
            let fullPath = "\(directory)/\(file)"
            guard let attrs = try? fm.attributesOfItem(atPath: fullPath),
                  let modified = attrs[.modificationDate] as? Date,
                  modified > bestDate else { continue }
            if let start = processStart, modified < start.addingTimeInterval(-10) {
                continue
            }
            bestPath = fullPath
            bestDate = modified
        }

        guard let bestPath else { return nil }
        return (bestPath, bestDate)
    }

    /// The session id, the model and the last three messages of a chat file.
    /// Only the user's prompts and Gemini's replies count: `info`, `error` and
    /// `warning` records are the CLI's own notices. The model is the latest
    /// reply's (`model` on a `gemini` message); a chat file has none of its own.
    static func readRecentFromGeminiTranscript(path: String) -> (String, String?, [ChatMessage]) {
        let fileId = ((path as NSString).lastPathComponent as NSString).deletingPathExtension
        let chat: (sessionId: String?, model: String?, messages: [[String: Any]])
        if path.hasSuffix(".jsonl") {
            guard let log = readJSONLChat(path: path) else { return (fileId, nil, []) }
            chat = (log.sessionId, nil, log.messages)
        } else {
            guard let data = FileManager.default.contents(atPath: path),
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                return (fileId, nil, [])
            }
            chat = (json["sessionId"] as? String, json["model"] as? String, (json["messages"] as? [[String: Any]]) ?? [])
        }

        var recent: [ChatMessage] = []
        var model = chat.model
        for message in chat.messages {
            let type = (message["type"] as? String)?.lowercased() ?? ""
            guard type == "user" || type == "gemini" else { continue }
            if type == "gemini", chat.model == nil, let replyModel = message["model"] as? String, !replyModel.isEmpty {
                model = replyModel
            }
            let text = SessionDiscovery.extractTextContent(from: message["content"])
                ?? (message["content"] as? String)
            guard let text, !text.isEmpty else { continue }
            recent.append(ChatMessage(isUser: type == "user", text: text))
        }
        return (chat.sessionId ?? fileId, model, Array(recent.suffix(3)))
    }

    /// A chat log as Gemini CLI writes it since 0.39 (google-gemini/gemini-cli
    /// #23749, packages/core/src/services/chatRecordingService.ts): one JSON
    /// record a line. The session's metadata comes first; then each message
    /// (`{id, type, content, …}`, a repeated id replacing the earlier copy in
    /// its place), `{"$patch": …}` edits to earlier messages, `{"$set": …}`
    /// metadata (a `messages` list there replaces them all) and
    /// `{"$rewindTo": id}`, which drops that message and every one after it.
    /// A long session's log runs to megabytes; the island shows three
    /// messages, so a file over `tailBytes` is read from its first line (the
    /// metadata) and its last `tailBytes`.
    static func readJSONLChat(
        path: String,
        tailBytes: UInt64 = 256 * 1024
    ) -> (sessionId: String?, messages: [[String: Any]])? {
        guard let handle = FileHandle(forReadingAtPath: path) else { return nil }
        defer { try? handle.close() }
        guard let size = try? handle.seekToEnd() else { return nil }

        var chunks: [Data] = []
        if size <= tailBytes {
            if size > 0, (try? handle.seek(toOffset: 0)) != nil,
               let full = try? handle.read(upToCount: Int(size)), !full.isEmpty {
                chunks.append(full)
            }
        } else {
            if (try? handle.seek(toOffset: 0)) != nil,
               let head = try? handle.read(upToCount: 64 * 1024),
               let newline = head.firstIndex(of: 0x0A) {
                chunks.append(Data(head[head.startIndex..<newline]))
            }
            if (try? handle.seek(toOffset: size - tailBytes)) != nil,
               let tail = try? handle.read(upToCount: Int(tailBytes)),
               let newline = tail.firstIndex(of: 0x0A) {
                // The window starts inside a record: skip to the next line.
                chunks.append(Data(tail[tail.index(after: newline)...]))
            }
        }

        var sessionId: String?
        var order: [String] = []
        var byId: [String: [String: Any]] = [:]
        func add(_ message: [String: Any]) {
            guard let id = message["id"] as? String, message["$patch"] == nil else { return }
            if byId[id] == nil { order.append(id) }
            byId[id] = message
        }
        func patch(_ change: [String: Any]) {
            guard let id = change["id"] as? String, var message = byId[id] else { return }
            if let content = change["content"] { message["content"] = content }
            byId[id] = message
        }

        for chunk in chunks {
            chunk.withUnsafeBytes { raw in
                guard let base = raw.baseAddress?.assumingMemoryBound(to: UInt8.self) else { return }
                let total = raw.count
                var lineStart = 0
                while lineStart < total {
                    let lineEnd: Int
                    if let newline = memchr(base + lineStart, 0x0A, total - lineStart) {
                        lineEnd = UnsafeRawPointer(base).distance(to: UnsafeRawPointer(newline))
                    } else {
                        lineEnd = total
                    }
                    let length = lineEnd - lineStart
                    defer { lineStart = lineEnd + 1 }
                    guard length > 0 else { continue }

                    autoreleasepool {
                        let lineData = Data(bytes: base + lineStart, count: length)
                        guard let record = (try? JSONSerialization.jsonObject(with: lineData)) as? [String: Any] else { return }
                        if let target = record["$rewindTo"] as? String {
                            if let index = order.firstIndex(of: target) {
                                for id in order[index...] { byId[id] = nil }
                                order.removeSubrange(index...)
                            } else {
                                order = []
                                byId = [:]
                            }
                        } else if let change = record["$patch"] as? [String: Any] {
                            patch(change)
                            for case let update as [String: Any] in change["updates"] as? [Any] ?? [] { patch(update) }
                            for case let id as String in change["removeIds"] as? [Any] ?? [] {
                                byId[id] = nil
                                order.removeAll { $0 == id }
                            }
                            if let orderIds = change["orderIds"] as? [Any] {
                                let moved = orderIds.compactMap { $0 as? String }.filter { byId[$0] != nil }
                                let movedSet = Set(moved)
                                order = order.filter { !movedSet.contains($0) } + moved
                            }
                        } else if record["id"] is String {
                            add(record)
                        } else if let set = record["$set"] as? [String: Any] {
                            if let id = set["sessionId"] as? String { sessionId = id }
                            if let messages = set["messages"] as? [Any] {
                                order = []
                                byId = [:]
                                for case let message as [String: Any] in messages { add(message) }
                            }
                        } else if let id = record["sessionId"] as? String, record["projectHash"] is String {
                            sessionId = id
                            for case let message as [String: Any] in record["messages"] as? [Any] ?? [] { add(message) }
                        }
                    }
                }
            }
        }
        return (sessionId, order.compactMap { byId[$0] })
    }
}
