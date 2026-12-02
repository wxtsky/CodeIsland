import Foundation
import SQLite3
import CodeIslandCore

/// Reads the `steps` table of a Google Antigravity conversation database
/// (see `AntigravityToolCallStore`). Read-only, like every other agent store.
enum AntigravityStepReader {
    /// The status of each of `steps` the database has, and its last step's
    /// index; nil when there is no database there or it is not shaped as
    /// expected (an older Antigravity kept conversations as `.pb` files).
    static func read(databasePath: String, steps: Set<Int>) -> AntigravityToolCallStore.Steps? {
        guard !steps.isEmpty, FileManager.default.fileExists(atPath: databasePath) else { return nil }
        return SQLiteReader.withSQLiteDatabase(at: databasePath) { db -> AntigravityToolCallStore.Steps? in
            let columns = SQLiteReader.sqliteTableColumns(db: db, tableName: "steps")
            guard columns.contains("idx"), columns.contains("status") else { return nil }

            // One statement, so the asked steps and the last step are read
            // from the same snapshot of a store Antigravity is writing to.
            let indexes = steps.sorted().map(String.init).joined(separator: ",")
            guard let statement = SQLiteReader.prepareSQLiteStatement(
                db: db,
                sql: """
                    SELECT idx, status FROM steps
                    WHERE idx IN (\(indexes)) OR idx = (SELECT MAX(idx) FROM steps);
                    """
            ) else { return nil }
            defer { sqlite3_finalize(statement) }
            var statuses: [Int: Int] = [:]
            var lastStepIndex: Int?
            var result = sqlite3_step(statement)
            while result == SQLITE_ROW {
                guard sqlite3_column_type(statement, 0) == SQLITE_INTEGER,
                      sqlite3_column_type(statement, 1) == SQLITE_INTEGER else { return nil }
                let index = Int(sqlite3_column_int64(statement, 0))
                if steps.contains(index) {
                    statuses[index] = Int(sqlite3_column_int64(statement, 1))
                }
                lastStepIndex = max(lastStepIndex ?? index, index)
                result = sqlite3_step(statement)
            }
            guard result == SQLITE_DONE else { return nil }
            return AntigravityToolCallStore.Steps(statuses: statuses, lastStepIndex: lastStepIndex)
        }
    }
}

extension AntigravityStepReader {
    /// What a read of a conversation database depends on: the database file
    /// and its write-ahead log, each by inode, size and modification time.
    /// Antigravity commits a step's status to one of the two and a reader
    /// writes to neither (a WAL reader's marks go to `-shm`, left out on
    /// purpose), so a store whose stamp has not moved still says what it
    /// said.
    struct Stamp: Equatable, Sendable {
        var database: FileStamp
        var writeAheadLog: FileStamp?
    }

    struct FileStamp: Equatable, Sendable {
        var inode: UInt64
        var size: Int64
        var modifiedNanoseconds: Int64
    }

    /// nil when there is no database at `databasePath`.
    static func stamp(databasePath: String) -> Stamp? {
        guard let database = fileStamp(atPath: databasePath) else { return nil }
        return Stamp(database: database, writeAheadLog: fileStamp(atPath: databasePath + "-wal"))
    }

    private static func fileStamp(atPath path: String) -> FileStamp? {
        var info = stat()
        guard stat(path, &info) == 0 else { return nil }
        let modified = info.st_mtimespec
        return FileStamp(
            inode: UInt64(info.st_ino),
            size: Int64(info.st_size),
            modifiedNanoseconds: Int64(modified.tv_sec) * 1_000_000_000 + Int64(modified.tv_nsec)
        )
    }
}
