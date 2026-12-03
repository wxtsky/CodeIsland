import AppKit
import SQLite3
import CodeIslandCore

/// Cline sessions. Cline's SDK — the `cline` CLI, the desktop app and, from
/// v4, the VS Code extension — keeps them in `~/.cline/data`: a `sessions`
/// table in `db/sessions.db` (or, where SQLite can't be had,
/// `sessions/sessions.index.json`), and each session's messages in
/// `sessions/<id>/<id>.messages.json` (cline/cline sdk/packages/shared/src/
/// storage/paths.ts, sdk/packages/core/src/services/session-artifacts.ts).
/// The extension's tasks from before v4 stay in its own storage's task
/// history (`saoudrizwan.claude-dev`), read after.
enum ClineDiscovery {
    static func clineStorageRoot() -> String {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?.path ?? ""
        return "\(appSupport)/Code/User/globalStorage/saoudrizwan.claude-dev"
    }

    /// Cline's SDK data, `~/.cline/data`.
    static func clineDataRoot(home: String = NSHomeDirectory()) -> String {
        "\(home)/.cline/data"
    }

    /// The hosts whose hooks name the session they run in
    /// (`sessionContext.rootSessionId`, see `ClineHookPayload`): the CLI and
    /// the SDK's desktop and Kanban hosts. The VS Code extension's hooks name
    /// only the agent's conversation, so a card found here for one of its
    /// tasks would stand as a second card next to the one its hooks keep.
    static let hookNamedSessionSources: Set<String> = ["cli", "desktop", "kanban"]

    /// A session the SDK hasn't finished: between turns, in one, or waiting.
    static let unfinishedStatuses: Set<String> = ["idle", "running", "pending"]

    /// Cline has no process to follow — allow 10 min staleness.
    static let freshness: TimeInterval = 600

    static func findActiveClineSessions(candidatePids: [pid_t]? = nil) -> [DiscoveredSession] {
        let sessions = findActiveSDKSessions(dataRoot: clineDataRoot())
        let found = Set(sessions.map(\.sessionId))
        return sessions + findActiveLegacySessions().filter { !found.contains($0.sessionId) }
    }

    // MARK: - Cline's SDK (~/.cline/data)

    /// One row of the SDK's `sessions` table, as far as discovery reads it.
    struct SDKSessionRow: Equatable {
        var sessionId: String
        var source: String
        var pid: pid_t?
        var status: String
        var cwd: String
        var model: String?
        var isSubagent: Bool
        var messagesPath: String?
        var updatedAt: Date?
    }

    /// The SDK's unfinished root sessions of the hosts whose hooks name them,
    /// whose store moved in the last ten minutes. One whose host process is
    /// gone is left out: the SDK marks it failed on its next start. The host
    /// may be Cline's Hub daemon, which runs every session at once, so the
    /// card is never bound to it (`pid` stays nil).
    ///
    /// A desktop app's session carries the app's bundle id: this record is
    /// the only thing that says a session is the app's, since its hooks carry
    /// the Hub's (`ClineDesktop`). It is found only while the app runs: the
    /// island lets an app's sessions go when the app quits, and one found
    /// again would only be let go again.
    static func findActiveSDKSessions(
        dataRoot: String,
        now: Date = Date(),
        isLive: (pid_t) -> Bool = { ProcessTable.liveProcessIdentity(for: $0) != nil },
        desktopAppIsRunning: () -> Bool = { ClineDiscovery.desktopAppIsRunning() },
        fm: FileManager = .default
    ) -> [DiscoveredSession] {
        var desktopAppRuns: Bool?
        return sdkSessionRows(dataRoot: dataRoot, fm: fm).compactMap { row -> DiscoveredSession? in
            guard hookNamedSessionSources.contains(row.source),
                  !row.isSubagent,
                  unfinishedStatuses.contains(row.status) else { return nil }
            if let pid = row.pid, pid > 0, !isLive(pid) { return nil }
            let messagesPath = row.messagesPath
                ?? "\(dataRoot)/sessions/\(row.sessionId)/\(row.sessionId).messages.json"
            let messagesModified = (try? fm.attributesOfItem(atPath: messagesPath))?[.modificationDate] as? Date
            guard let modifiedAt = [row.updatedAt, messagesModified].compactMap({ $0 }).max(),
                  now.timeIntervalSince(modifiedAt) < freshness else { return nil }
            let isDesktopApps = row.source == "desktop"
            if isDesktopApps {
                // Asked once a scan, and only when the app has a session
                // that would be shown: one that is current.
                let runs = desktopAppRuns ?? desktopAppIsRunning()
                desktopAppRuns = runs
                if !runs { return nil }
            }
            return DiscoveredSession(
                sessionId: row.sessionId,
                cwd: row.cwd,
                tty: nil,
                model: row.model,
                pid: nil,
                modifiedAt: modifiedAt,
                recentMessages: readRecentSDKMessages(path: messagesPath, fm: fm),
                source: "cline",
                status: row.status == "idle" ? .idle : .processing,
                termBundleId: isDesktopApps ? ClineDesktop.bundleId : nil
            )
        }
    }

    /// Is Cline's desktop app running?
    static func desktopAppIsRunning() -> Bool {
        !NSRunningApplication.runningApplications(withBundleIdentifier: ClineDesktop.bundleId).isEmpty
    }

    /// The `sessions` table of `db/sessions.db`, or the file store's index
    /// when there is no database.
    static func sdkSessionRows(dataRoot: String, fm: FileManager = .default) -> [SDKSessionRow] {
        let dbPath = "\(dataRoot)/db/sessions.db"
        if fm.fileExists(atPath: dbPath),
           let rows = SQLiteReader.withSQLiteDatabase(at: dbPath, body: { readSessionRows(db: $0) }) {
            return rows
        }
        return readSessionIndex(path: "\(dataRoot)/sessions/sessions.index.json", fm: fm)
    }

    private static func readSessionRows(db: OpaquePointer) -> [SDKSessionRow]? {
        let columns = SQLiteReader.sqliteTableColumns(db: db, tableName: "sessions")
        guard columns.contains("session_id"), columns.contains("status") else { return nil }
        // Columns a store of another version may not have read as NULL.
        func column(_ name: String) -> String { columns.contains(name) ? name : "NULL" }
        let sql = """
            SELECT session_id, \(column("source")), \(column("pid")), status, \(column("cwd")),
                   \(column("workspace_root")), \(column("model")), \(column("is_subagent")),
                   \(column("parent_session_id")), \(column("messages_path")), \(column("updated_at"))
            FROM sessions
            WHERE status IN ('idle', 'running', 'pending')
            LIMIT 200;
            """
        guard let statement = SQLiteReader.prepareSQLiteStatement(db: db, sql: sql) else { return nil }
        defer { sqlite3_finalize(statement) }
        var rows: [SDKSessionRow] = []
        while sqlite3_step(statement) == SQLITE_ROW {
            guard let sessionId = SQLiteReader.nonEmptySQLiteColumnString(statement, index: 0),
                  let status = SQLiteReader.nonEmptySQLiteColumnString(statement, index: 3) else { continue }
            let pid = sqlite3_column_type(statement, 2) == SQLITE_NULL ? nil : pid_t(sqlite3_column_int(statement, 2))
            let isSubagent = sqlite3_column_int(statement, 7) != 0
                || SQLiteReader.nonEmptySQLiteColumnString(statement, index: 8) != nil
            rows.append(SDKSessionRow(
                sessionId: sessionId,
                source: SQLiteReader.nonEmptySQLiteColumnString(statement, index: 1) ?? "",
                pid: pid,
                status: status,
                cwd: SQLiteReader.nonEmptySQLiteColumnString(statement, index: 4)
                    ?? SQLiteReader.nonEmptySQLiteColumnString(statement, index: 5) ?? "",
                model: SQLiteReader.nonEmptySQLiteColumnString(statement, index: 6),
                isSubagent: isSubagent,
                messagesPath: SQLiteReader.nonEmptySQLiteColumnString(statement, index: 9),
                updatedAt: SQLiteReader.nonEmptySQLiteColumnString(statement, index: 10)
                    .flatMap(SessionDiscovery.parseISO8601Timestamp)
            ))
        }
        return rows
    }

    /// `{"version": 1, "sessions": {"<id>": {"sessionId": …, "status": …}}}`
    static func readSessionIndex(path: String, fm: FileManager = .default) -> [SDKSessionRow] {
        guard let data = fm.contents(atPath: path),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let sessions = root["sessions"] as? [String: Any] else { return [] }
        return sessions.values.compactMap { value -> SDKSessionRow? in
            guard let row = value as? [String: Any],
                  let sessionId = nonEmpty(row["sessionId"]),
                  let status = nonEmpty(row["status"]) else { return nil }
            return SDKSessionRow(
                sessionId: sessionId,
                source: nonEmpty(row["source"]) ?? "",
                pid: (row["pid"] as? NSNumber).map { pid_t(truncating: $0) },
                status: status,
                cwd: nonEmpty(row["cwd"]) ?? nonEmpty(row["workspaceRoot"]) ?? "",
                model: nonEmpty(row["model"]),
                isSubagent: row["isSubagent"] as? Bool == true || nonEmpty(row["parentSessionId"]) != nil,
                messagesPath: nonEmpty(row["messagesPath"]),
                updatedAt: nonEmpty(row["updatedAt"]).flatMap(SessionDiscovery.parseISO8601Timestamp)
            )
        }
    }

    /// The recent messages read from each session's messages file, kept
    /// until the file changes. The file holds the whole conversation as one
    /// JSON document, and discovery passes every few seconds.
    private static let sdkMessagesCache = SDKMessagesCache()

    /// A messages file past this size isn't read: a card's last few lines
    /// aren't worth parsing a conversation that long each time it changes.
    static let maxSDKMessagesFileSize: Int64 = 32 * 1024 * 1024

    /// `{"version": 1, "messages": [{"role": …, "content": …, "metadata": …}]}`.
    /// Hook context the SDK adds as user messages for the model
    /// (`displayRole: system`) and display-only notices aren't the chat.
    /// Read again only once the file changed (`sdkMessagesCache`).
    static func readRecentSDKMessages(
        path: String,
        fm: FileManager = .default,
        maxFileSize: Int64 = maxSDKMessagesFileSize
    ) -> [ChatMessage] {
        guard let stamp = SDKMessagesCache.Stamp(path: path) else { return [] }
        if let kept = sdkMessagesCache.messages(path: path, stamp: stamp) { return kept }
        let messages = stamp.size > maxFileSize ? [] : parseRecentSDKMessages(path: path, fm: fm)
        sdkMessagesCache.keep(messages, path: path, stamp: stamp)
        return messages
    }

    private static func parseRecentSDKMessages(path: String, fm: FileManager) -> [ChatMessage] {
        guard let data = fm.contents(atPath: path),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let entries = root["messages"] as? [[String: Any]] else { return [] }
        let chat = entries.filter { entry in
            let metadata = entry["metadata"] as? [String: Any]
            return metadata?["displayRole"] as? String != "system"
                && metadata?["displayOnly"] as? Bool != true
        }
        return recentMessages(from: chat, userText: ClineHookPayload.displayPrompt)
    }

    // MARK: - The VS Code extension before v4 (its task history)

    static func findActiveLegacySessions() -> [DiscoveredSession] {
        let clineRoot = clineStorageRoot()
        let fm = FileManager.default
        let historyPath = "\(clineRoot)/state/taskHistory.json"
        guard fm.fileExists(atPath: historyPath),
              let data = try? Data(contentsOf: URL(fileURLWithPath: historyPath)),
              let history = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]],
              !history.isEmpty
        else { return [] }

        // Sort by ts descending, take the most recent task
        let sorted = history.sorted {
            ($0["ts"] as? Double ?? 0) > ($1["ts"] as? Double ?? 0)
        }
        guard let latest = sorted.first,
              let taskId = latest["id"] as? String
        else { return [] }

        // Use the conversation file's mtime for freshness — more accurate than taskHistory ts.
        let conversationPath = "\(clineRoot)/tasks/\(taskId)/api_conversation_history.json"
        let fileDate: Date
        if let attrs = try? fm.attributesOfItem(atPath: conversationPath),
           let mtime = attrs[.modificationDate] as? Date {
            fileDate = mtime
        } else if let taskTs = latest["ts"] as? Double {
            fileDate = Date(timeIntervalSince1970: taskTs / 1000.0)
        } else {
            return []
        }

        guard fileDate.timeIntervalSinceNow > -freshness else { return [] }

        let (model, messages) = readRecentFromClineHistory(
            path: conversationPath,
            modelFromHistory: latest["modelId"] as? String
        )

        let cwd = latest["cwdOnTaskInitialization"] as? String ?? ""
        // No PID: the extension runs in VS Code's own processes.
        let pid: pid_t? = nil

        return [DiscoveredSession(
            sessionId: taskId,
            cwd: cwd,
            tty: nil,
            model: model,
            pid: pid,
            modifiedAt: fileDate,
            recentMessages: messages,
            source: "cline"
        )]
    }

    private static func readRecentFromClineHistory(
        path: String,
        modelFromHistory: String?
    ) -> (String?, [ChatMessage]) {
        guard let data = try? Data(contentsOf: URL(fileURLWithPath: path)),
              let entries = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]]
        else { return (modelFromHistory, []) }
        return (modelFromHistory, recentMessages(from: entries))
    }

    /// The last three of the user's and the assistant's text messages, in
    /// order.
    private static func recentMessages(
        from entries: [[String: Any]],
        userText: (String) -> String = { $0 }
    ) -> [ChatMessage] {
        var userMessages: [(Int, String)] = []
        var assistantMessages: [(Int, String)] = []
        var index = 0

        for entry in entries {
            guard let role = entry["role"] as? String,
                  let textContent = SessionDiscovery.extractTextContent(from: entry["content"])
            else { continue }

            if role == "user" {
                let text = userText(textContent)
                if !text.isEmpty {
                    userMessages.append((index, text))
                }
            } else if role == "assistant" {
                assistantMessages.append((index, textContent))
            }
            index += 1
        }

        var combined: [(Int, ChatMessage)] = []
        for (i, text) in userMessages.suffix(3) {
            combined.append((i, ChatMessage(isUser: true, text: text)))
        }
        for (i, text) in assistantMessages.suffix(3) {
            combined.append((i, ChatMessage(isUser: false, text: text)))
        }
        combined.sort { $0.0 < $1.0 }
        return Array(combined.suffix(3).map { $0.1 })
    }

    private static func nonEmpty(_ value: Any?) -> String? {
        guard let string = value as? String else { return nil }
        let trimmed = string.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}
