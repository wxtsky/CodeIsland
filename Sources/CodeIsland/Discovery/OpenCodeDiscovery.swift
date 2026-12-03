import Foundation
import SQLite3
import CodeIslandCore

/// OpenCode sessions, and Xiaomi MiMo Code's (the same store): running
/// processes matched to sessions in the store's SQLite database.
enum OpenCodeDiscovery {
    /// `storeSessionId`, when the card's key names the store row, is read
    /// first; the cwd match is the fallback.
    static func readModelFromOpenCodeStore(
        cwd: String?,
        processStart: Date?,
        dbPath: String = openCodeDatabasePath(),
        rootSessionsOnly: Bool = false,
        storeSessionId: String? = nil
    ) -> String? {
        return SQLiteReader.withSQLiteDatabase(at: dbPath) { db in
            if let storeSessionId,
               let model = readRecentFromOpenCodeSession(db: db, sessionId: storeSessionId).0 {
                return model
            }
            guard let cwd, let session = findRecentOpenCodeSession(
                in: db, cwd: cwd, after: processStart, rootSessionsOnly: rootSessionsOnly
            ) else {
                return nil
            }
            return readRecentFromOpenCodeSession(db: db, sessionId: session.sessionId).0
        }
    }

    static func openCodeDatabasePath() -> String {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".local/share/opencode/opencode.db").path
    }

    /// MiMo Code keeps OpenCode's SQLite layout under its own name; release
    /// builds (channels latest / beta / prod) write `mimocode.db`.
    static func mimoDatabasePath() -> String {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".local/share/mimocode/mimocode.db").path
    }

    static func findActiveOpenCodeSessions(candidatePids: [pid_t]? = nil) -> [DiscoveredSession] {
        findActiveOpenCodeStoreSessions(
            pids: AgentProcessFinder.findOpenCodePids(candidatePids: candidatePids),
            dbPath: openCodeDatabasePath(),
            source: "opencode",
            sessionIdPrefix: "",
            rootSessionsOnly: false
        )
    }

    /// Running `mimo` CLIs, matched to their session in MiMo Code's store.
    /// Keyed `mimo-<id>`, the id the plugin reports, so a session found here
    /// and the plugin's events for it land on one card.
    static func findActiveMimoSessions(candidatePids: [pid_t]? = nil) -> [DiscoveredSession] {
        findActiveOpenCodeStoreSessions(
            pids: AgentProcessFinder.findMimoPids(candidatePids: candidatePids),
            dbPath: mimoDatabasePath(),
            source: "mimo",
            sessionIdPrefix: "mimo-",
            rootSessionsOnly: true
        )
    }

    private static func findActiveOpenCodeStoreSessions(
        pids: [pid_t],
        dbPath: String,
        source: String,
        sessionIdPrefix: String,
        rootSessionsOnly: Bool
    ) -> [DiscoveredSession] {
        guard !pids.isEmpty else { return [] }
        guard FileManager.default.fileExists(atPath: dbPath) else { return [] }

        return SQLiteReader.withSQLiteDatabase(at: dbPath) { db in
            var results: [DiscoveredSession] = []
            var seenSessionIds: Set<String> = []

            for pid in pids {
                guard let cwd = ProcessTable.getCwd(for: pid), !cwd.isEmpty, !SessionDiscovery.isSubagentWorktree(cwd) else { continue }
                let processStart = ProcessTable.getProcessStartTime(pid)
                guard let session = findRecentOpenCodeSession(
                    in: db, cwd: cwd, after: processStart, rootSessionsOnly: rootSessionsOnly
                ) else { continue }
                guard !seenSessionIds.contains(session.sessionId) else { continue }
                seenSessionIds.insert(session.sessionId)

                let (model, messages) = readRecentFromOpenCodeSession(db: db, sessionId: session.sessionId)
                results.append(DiscoveredSession(
                    sessionId: sessionIdPrefix + session.sessionId,
                    cwd: cwd,
                    tty: nil,
                    model: model,
                    pid: pid,
                    modifiedAt: session.modifiedAt,
                    recentMessages: messages,
                    source: source
                ))
            }

            return results
        } ?? []
    }

    /// `rootSessionsOnly` skips child sessions (`parent_id` set): MiMo Code
    /// spawns subagent sessions in the same directory, and while one runs it
    /// is the most recently updated row — but it is never the CLI's own.
    ///
    /// OpenCode 2 keeps its sessions in `session_v2`, with `session_message`
    /// and `session_part` (anomalyco/opencode packages/core/src/session/sql.ts),
    /// in the same `opencode.db` as the 1.x `session` / `message` / `part`
    /// tables. MiMo Code and OpenCode 1.x have only the older layout. Each
    /// layout the store has is searched, and the more recently updated row
    /// wins.
    static func findRecentOpenCodeSession(
        in db: OpaquePointer,
        cwd: String,
        after processStart: Date?,
        rootSessionsOnly: Bool = false
    ) -> (sessionId: String, modifiedAt: Date)? {
        let rootFilter = rootSessionsOnly ? "AND parent_id IS NULL" : ""
        let minUpdatedAtMs = processStart.map { Int64($0.timeIntervalSince1970 * 1000) - 10_000 }
        let legacy = firstRecentSession(
            in: db,
            sql: """
                SELECT id, time_updated
                FROM session
                WHERE time_archived IS NULL
                  \(rootFilter)
                  AND (
                    directory = ?
                    OR EXISTS (
                        SELECT 1
                        FROM message m
                        WHERE m.session_id = session.id
                          AND json_extract(m.data, '$.path.cwd') = ?
                    )
                  )
                ORDER BY time_updated DESC
                LIMIT 20;
                """,
            cwd: cwd,
            cwdBindings: 2,
            minUpdatedAtMs: minUpdatedAtMs
        )
        // OpenCode 2's messages carry no working directory; the session row's
        // `directory` is where it runs.
        let current = firstRecentSession(
            in: db,
            sql: """
                SELECT id, time_updated
                FROM session_v2
                WHERE time_archived IS NULL
                  \(rootFilter)
                  AND directory = ?
                ORDER BY time_updated DESC
                LIMIT 20;
                """,
            cwd: cwd,
            cwdBindings: 1,
            minUpdatedAtMs: minUpdatedAtMs
        )
        guard let current else { return legacy }
        guard let legacy, legacy.modifiedAt > current.modifiedAt else { return current }
        return legacy
    }

    /// The first row of `sql` (`id, time_updated` in ms, newest first) not
    /// older than `minUpdatedAtMs`. nil when the store has no such table.
    private static func firstRecentSession(
        in db: OpaquePointer,
        sql: String,
        cwd: String,
        cwdBindings: Int32,
        minUpdatedAtMs: Int64?
    ) -> (sessionId: String, modifiedAt: Date)? {
        guard let statement = SQLiteReader.prepareSQLiteStatement(db: db, sql: sql) else { return nil }
        defer { sqlite3_finalize(statement) }

        for index in 1...cwdBindings {
            SQLiteReader.bindSQLiteText(cwd, to: statement, index: index)
        }

        while sqlite3_step(statement) == SQLITE_ROW {
            guard let sessionId = SQLiteReader.sqliteColumnString(statement, index: 0) else { continue }
            let updatedAtMs = sqlite3_column_int64(statement, 1)
            if let minUpdatedAtMs, updatedAtMs < minUpdatedAtMs { continue }
            let modifiedAt = Date(timeIntervalSince1970: TimeInterval(updatedAtMs) / 1000)
            return (sessionId, modifiedAt)
        }
        return nil
    }

    /// The model and the last three user/assistant texts of a store session.
    /// An id that is an OpenCode 2 session is read from the 2.x tables; any
    /// other — MiMo Code's, OpenCode 1.x's — from the 1.x ones.
    static func readRecentFromOpenCodeSession(
        db: OpaquePointer,
        sessionId: String
    ) -> (String?, [ChatMessage]) {
        if let current = readRecentFromOpenCodeV2Session(db: db, sessionId: sessionId) {
            return current
        }
        return readRecentFromLegacyOpenCodeSession(db: db, sessionId: sessionId)
    }

    /// An OpenCode 2 session's model and recent texts, or nil when
    /// `sessionId` is no `session_v2` row (or the row has neither). The
    /// session row names its model (`{id, providerID, variant?}`), as does
    /// each assistant message. A user message keeps its text in `data.text`;
    /// an assistant message's text is in its `session_part` rows of type
    /// `text`, or inline in `data.content` for messages stored before
    /// parts got a table of their own — the two places OpenCode's own search
    /// index reads (packages/core/src/session/search-index.ts).
    private static func readRecentFromOpenCodeV2Session(
        db: OpaquePointer,
        sessionId: String
    ) -> (String?, [ChatMessage])? {
        guard let sessionStatement = SQLiteReader.prepareSQLiteStatement(
            db: db,
            sql: "SELECT model FROM session_v2 WHERE id = ? LIMIT 1;"
        ) else { return nil }
        defer { sqlite3_finalize(sessionStatement) }
        SQLiteReader.bindSQLiteText(sessionId, to: sessionStatement, index: 1)
        guard sqlite3_step(sessionStatement) == SQLITE_ROW else { return nil }
        var model = SQLiteReader.sqliteColumnString(sessionStatement, index: 0)
            .flatMap(jsonObject)
            .flatMap { $0["id"] as? String }

        let recentMessages = """
            SELECT id, seq, type, data
            FROM session_message
            WHERE session_id = ? AND type IN ('user', 'assistant')
            ORDER BY seq DESC
            LIMIT 40
            """
        // A store from before `session_part` existed keeps every assistant
        // message's content inline.
        guard let statement = SQLiteReader.prepareSQLiteStatement(
            db: db,
            sql: """
                SELECT m.id, m.type, m.data, p.data
                FROM (\(recentMessages)) AS m
                LEFT JOIN session_part AS p ON p.message_id = m.id AND p.type = 'text'
                ORDER BY m.seq DESC, p.ordinal DESC;
                """
        ) ?? SQLiteReader.prepareSQLiteStatement(
            db: db,
            sql: "SELECT id, type, data, NULL FROM (\(recentMessages)) ORDER BY seq DESC;"
        ) else {
            return model == nil ? nil : (model, [])
        }
        defer { sqlite3_finalize(statement) }
        SQLiteReader.bindSQLiteText(sessionId, to: statement, index: 1)

        var seenMessageIds: Set<String> = []
        var newestFirst: [ChatMessage] = []
        while sqlite3_step(statement) == SQLITE_ROW {
            guard let messageId = SQLiteReader.sqliteColumnString(statement, index: 0),
                  !seenMessageIds.contains(messageId),
                  let type = SQLiteReader.sqliteColumnString(statement, index: 1) else { continue }
            let isUser = type == "user"
            let message = SQLiteReader.sqliteColumnString(statement, index: 2).flatMap(jsonObject)
            if model == nil, !isUser {
                model = (message?["model"] as? [String: Any])?["id"] as? String
            }
            let text: String?
            if isUser {
                text = message?["text"] as? String
            } else if let part = SQLiteReader.sqliteColumnString(statement, index: 3) {
                text = jsonObject(part)?["text"] as? String
            } else {
                text = (message?["content"] as? [[String: Any]])?
                    .compactMap { $0["type"] as? String == "text" ? $0["text"] as? String : nil }
                    .last { !$0.isEmpty }
            }
            guard let text, !text.isEmpty else { continue }
            seenMessageIds.insert(messageId)
            newestFirst.append(ChatMessage(isUser: isUser, text: text))
        }

        guard model != nil || !newestFirst.isEmpty else { return nil }
        return (model, Array(newestFirst.prefix(3).reversed()))
    }

    private static func jsonObject(_ text: String) -> [String: Any]? {
        guard let data = text.data(using: .utf8) else { return nil }
        return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
    }

    /// OpenCode 1.x's and MiMo Code's layout: `message.data` carries the
    /// role and model, `part.data` the text.
    private static func readRecentFromLegacyOpenCodeSession(
        db: OpaquePointer,
        sessionId: String
    ) -> (String?, [ChatMessage]) {
        var model: String?

        if let messageStatement = SQLiteReader.prepareSQLiteStatement(
            db: db,
            sql: """
                SELECT data
                FROM message
                WHERE session_id = ?
                ORDER BY time_updated DESC
                LIMIT 12;
                """
        ) {
            defer { sqlite3_finalize(messageStatement) }
            SQLiteReader.bindSQLiteText(sessionId, to: messageStatement, index: 1)
            while sqlite3_step(messageStatement) == SQLITE_ROW {
                guard model == nil,
                      let data = SQLiteReader.sqliteColumnString(messageStatement, index: 0),
                      let jsonData = data.data(using: .utf8),
                      let json = try? JSONSerialization.jsonObject(with: jsonData) as? [String: Any] else { continue }
                model = json["modelID"] as? String
                if model == nil,
                   let modelInfo = json["model"] as? [String: Any] {
                    model = modelInfo["modelID"] as? String
                }
            }
        }

        var seenMessageIds: Set<String> = []
        var combined: [(Int64, ChatMessage)] = []
        if let partStatement = SQLiteReader.prepareSQLiteStatement(
            db: db,
            sql: """
                SELECT p.message_id, json_extract(m.data, '$.role'), p.time_created, p.data
                FROM part p
                JOIN message m ON m.id = p.message_id
                WHERE p.session_id = ?
                ORDER BY p.time_created DESC
                LIMIT 80;
                """
        ) {
            defer { sqlite3_finalize(partStatement) }
            SQLiteReader.bindSQLiteText(sessionId, to: partStatement, index: 1)
            while sqlite3_step(partStatement) == SQLITE_ROW {
                guard let messageId = SQLiteReader.sqliteColumnString(partStatement, index: 0),
                      !seenMessageIds.contains(messageId),
                      let role = SQLiteReader.sqliteColumnString(partStatement, index: 1),
                      let data = SQLiteReader.sqliteColumnString(partStatement, index: 3),
                      let jsonData = data.data(using: .utf8),
                      let json = try? JSONSerialization.jsonObject(with: jsonData) as? [String: Any],
                      json["type"] as? String == "text",
                      let text = json["text"] as? String, !text.isEmpty else { continue }

                let isUser = role == "user"
                guard isUser || role == "assistant" else { continue }

                seenMessageIds.insert(messageId)
                combined.append((sqlite3_column_int64(partStatement, 2), ChatMessage(isUser: isUser, text: text)))
            }
        }

        combined.sort { $0.0 < $1.0 }
        return (model, Array(combined.suffix(3).map { $0.1 }))
    }
}
