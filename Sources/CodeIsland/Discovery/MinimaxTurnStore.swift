import Foundation
import SQLite3

/// MiniMax Code's own record of its turns, read only. A turn that is stopped
/// or fails sends no Stop hook, and the app's process lives on, so this is
/// the only evidence that the turn is over.
enum MinimaxTurnStore {
    static func databasePath(home: String = ConfigInstaller.minimaxHome()) -> String {
        home + "/v2/sqlite/runtime-state.sqlite"
    }

    /// Those of `sessionIds` whose latest turn has ended. A session the store
    /// doesn't know, or a store that can't be read, is never reported.
    static func endedSessions(among sessionIds: Set<String>, databasePath: String = databasePath()) -> Set<String> {
        guard !sessionIds.isEmpty, FileManager.default.fileExists(atPath: databasePath) else { return [] }
        return SQLiteReader.withSQLiteDatabase(at: databasePath) { db -> Set<String>? in
            guard let statement = SQLiteReader.prepareSQLiteStatement(db: db, sql: """
                SELECT status FROM local_runtime_turn_ingress
                WHERE session_id = ?1 ORDER BY accepted_at_ms DESC, rowid DESC LIMIT 1;
                """) else { return nil }
            defer { sqlite3_finalize(statement) }
            return sessionIds.filter { id in
                sqlite3_reset(statement)
                SQLiteReader.bindSQLiteText(id, to: statement, index: 1)
                guard sqlite3_step(statement) == SQLITE_ROW,
                      let status = SQLiteReader.sqliteColumnString(statement, index: 0) else { return false }
                return ["completed", "failed", "aborted"].contains(status)
            }
        } ?? []
    }
}
