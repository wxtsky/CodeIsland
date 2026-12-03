import XCTest
import SQLite3
@testable import CodeIsland
import CodeIslandCore

/// OpenCode 2 keeps sessions in `session_v2` / `session_message` /
/// `session_part` (anomalyco/opencode packages/core/src/session/sql.ts), in
/// the same `opencode.db` as the 1.x `session` / `message` / `part`
/// tables, which OpenCode 1.x and MiMo Code still write. Discovery reads
/// whichever layout a store has. Temp DBs only.
final class OpenCodeV2SessionStoreTests: XCTestCase {
    private var dbPaths: [String] = []

    override func tearDownWithError() throws {
        for path in dbPaths {
            try? FileManager.default.removeItem(atPath: path)
        }
    }

    private static let v2Tables = """
        CREATE TABLE session_v2 (id TEXT PRIMARY KEY, project_id TEXT NOT NULL, parent_id TEXT,
                                 slug TEXT NOT NULL, directory TEXT NOT NULL, path TEXT, title TEXT,
                                 version TEXT NOT NULL, model TEXT,
                                 time_created INTEGER NOT NULL, time_updated INTEGER NOT NULL,
                                 time_archived INTEGER);
        CREATE TABLE session_message (id TEXT PRIMARY KEY, session_id TEXT NOT NULL, type TEXT NOT NULL,
                                      seq INTEGER NOT NULL, time_created INTEGER NOT NULL,
                                      time_updated INTEGER NOT NULL, data TEXT NOT NULL);
        """
    private static let v2PartTable = """
        CREATE TABLE session_part (message_id TEXT NOT NULL, session_id TEXT NOT NULL,
                                   ordinal INTEGER NOT NULL, type TEXT NOT NULL, call_id TEXT,
                                   time_created INTEGER NOT NULL, time_updated INTEGER NOT NULL,
                                   data TEXT NOT NULL, PRIMARY KEY (message_id, ordinal));
        """
    private static let v1Tables = """
        CREATE TABLE session (id TEXT PRIMARY KEY, parent_id TEXT, directory TEXT NOT NULL,
                              time_created INTEGER NOT NULL, time_updated INTEGER NOT NULL,
                              time_archived INTEGER);
        CREATE TABLE message (id TEXT PRIMARY KEY, session_id TEXT NOT NULL,
                              time_created INTEGER NOT NULL, time_updated INTEGER NOT NULL,
                              data TEXT NOT NULL);
        CREATE TABLE part (id TEXT PRIMARY KEY, message_id TEXT NOT NULL, session_id TEXT NOT NULL,
                           time_created INTEGER NOT NULL, time_updated INTEGER NOT NULL,
                           data TEXT NOT NULL);
        """

    /// A store holding `sql`.
    private func store(_ sql: String) -> String {
        let path = NSTemporaryDirectory() + "codeisland-opencode2-\(UUID().uuidString).db"
        dbPaths.append(path)
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open(path, &db), SQLITE_OK)
        defer { sqlite3_close(db) }
        XCTAssertEqual(sqlite3_exec(db, sql, nil, nil, nil), SQLITE_OK, String(cString: sqlite3_errmsg(db)))
        return path
    }

    private func recentSession(
        _ path: String,
        cwd: String = "/Users/u/proj",
        after processStart: Date? = nil,
        rootSessionsOnly: Bool = false
    ) -> String? {
        SQLiteReader.withSQLiteDatabase(at: path) { db in
            OpenCodeDiscovery.findRecentOpenCodeSession(
                in: db, cwd: cwd, after: processStart, rootSessionsOnly: rootSessionsOnly
            )?.sessionId
        }
    }

    private func recent(_ path: String, _ sessionId: String) -> (model: String?, texts: [String], isUser: [Bool]) {
        let read = SQLiteReader.withSQLiteDatabase(at: path) { db in
            OpenCodeDiscovery.readRecentFromOpenCodeSession(db: db, sessionId: sessionId)
        }
        return (read?.0, read?.1.map(\.text) ?? [], read?.1.map(\.isUser) ?? [])
    }

    // MARK: - OpenCode 2

    func testOpenCode2SessionIsFoundByItsDirectory() {
        let path = store(Self.v2Tables + Self.v2PartTable + """
            INSERT INTO session_v2 VALUES ('ses_old', 'prj', NULL, 'old', '/Users/u/proj', NULL, NULL, '2.4.4', NULL, 1000, 2000, NULL);
            INSERT INTO session_v2 VALUES ('ses_new', 'prj', NULL, 'new', '/Users/u/proj', NULL, NULL, '2.4.4', NULL, 1000, 5000, NULL);
            INSERT INTO session_v2 VALUES ('ses_archived', 'prj', NULL, 'gone', '/Users/u/proj', NULL, NULL, '2.4.4', NULL, 1000, 9000, 9500);
            INSERT INTO session_v2 VALUES ('ses_elsewhere', 'prj', NULL, 'else', '/Users/u/other', NULL, NULL, '2.4.4', NULL, 1000, 8000, NULL);
            """)
        XCTAssertEqual(recentSession(path), "ses_new", "the newest unarchived session in the folder")
        XCTAssertEqual(recentSession(path, cwd: "/Users/u/other"), "ses_elsewhere")
        XCTAssertNil(recentSession(path, cwd: "/Users/u/none"))
        XCTAssertNil(
            recentSession(path, after: Date(timeIntervalSince1970: 60)),
            "a session last updated well before the process started is not its own"
        )
    }

    func testOpenCode2SubagentSessionsAreSkippedOnlyWhenAsked() {
        let path = store(Self.v2Tables + """
            INSERT INTO session_v2 VALUES ('ses_root', 'prj', NULL, 'root', '/Users/u/proj', NULL, NULL, '2.4.4', NULL, 1000, 2000, NULL);
            INSERT INTO session_v2 VALUES ('ses_child', 'prj', 'ses_root', 'child', '/Users/u/proj', NULL, NULL, '2.4.4', NULL, 1500, 3000, NULL);
            """)
        XCTAssertEqual(recentSession(path, rootSessionsOnly: true), "ses_root")
        XCTAssertEqual(recentSession(path, rootSessionsOnly: false), "ses_child", "OpenCode's own lookup, as with 1.x")
    }

    /// A user message keeps its text in `data.text`; an assistant message's
    /// text is in its `session_part` rows (the latest text part shows), and
    /// reasoning, tools and other message kinds are not chat.
    func testOpenCode2ModelAndRecentMessages() {
        let path = store(Self.v2Tables + Self.v2PartTable + """
            INSERT INTO session_v2 VALUES ('ses_a', 'prj', NULL, 'a', '/Users/u/proj', NULL, NULL, '2.4.4',
                                           '{"id":"claude-sonnet-4-5","providerID":"anthropic"}', 1000, 9000, NULL);
            INSERT INTO session_message VALUES ('msg_1', 'ses_a', 'user', 1, 1000, 1000, '{"text":"first question"}');
            INSERT INTO session_message VALUES ('msg_2', 'ses_a', 'assistant', 2, 1100, 1200,
                                                '{"agent":"build","model":{"id":"claude-sonnet-4-5","providerID":"anthropic"},"content":[]}');
            INSERT INTO session_message VALUES ('msg_3', 'ses_a', 'user', 3, 2000, 2000, '{"text":"second question"}');
            INSERT INTO session_message VALUES ('msg_4', 'ses_a', 'assistant', 4, 2100, 2600,
                                                '{"agent":"build","model":{"id":"claude-sonnet-4-5","providerID":"anthropic"},"content":[]}');
            INSERT INTO session_message VALUES ('msg_5', 'ses_a', 'synthetic', 5, 2700, 2700, '{"text":"injected context"}');
            INSERT INTO session_part VALUES ('msg_2', 'ses_a', 0, 'text', NULL, 1100, 1200, '{"type":"text","text":"first answer"}');
            INSERT INTO session_part VALUES ('msg_4', 'ses_a', 0, 'reasoning', NULL, 2100, 2150, '{"type":"reasoning","text":"thinking"}');
            INSERT INTO session_part VALUES ('msg_4', 'ses_a', 1, 'text', NULL, 2200, 2250, '{"type":"text","text":"let me look"}');
            INSERT INTO session_part VALUES ('msg_4', 'ses_a', 2, 'tool', 'call_1', 2300, 2400,
                                             '{"type":"tool","name":"read","state":{"status":"completed","input":{}}}');
            INSERT INTO session_part VALUES ('msg_4', 'ses_a', 3, 'text', NULL, 2500, 2600, '{"type":"text","text":"final answer"}');
            INSERT INTO session_part VALUES ('msg_4', 'ses_a', 4, 'text', NULL, 2600, 2600, '{"type":"text","text":""}');
            """)
        let read = recent(path, "ses_a")
        XCTAssertEqual(read.model, "claude-sonnet-4-5")
        XCTAssertEqual(read.texts, ["first answer", "second question", "final answer"])
        XCTAssertEqual(read.isUser, [false, true, false])
    }

    func testOpenCode2ModelFallsBackToTheNewestAssistantMessage() {
        let path = store(Self.v2Tables + Self.v2PartTable + """
            INSERT INTO session_v2 VALUES ('ses_a', 'prj', NULL, 'a', '/Users/u/proj', NULL, NULL, '2.4.4', NULL, 1000, 9000, NULL);
            INSERT INTO session_message VALUES ('msg_1', 'ses_a', 'assistant', 1, 1000, 1000,
                                                '{"agent":"build","model":{"id":"gpt-5","providerID":"openai"},"content":[]}');
            INSERT INTO session_message VALUES ('msg_2', 'ses_a', 'assistant', 2, 2000, 2000,
                                                '{"agent":"build","model":{"id":"gpt-5.1","providerID":"openai"},"content":[]}');
            """)
        XCTAssertEqual(recent(path, "ses_a").model, "gpt-5.1")
        XCTAssertEqual(
            OpenCodeDiscovery.readModelFromOpenCodeStore(cwd: "/Users/u/proj", processStart: nil, dbPath: path),
            "gpt-5.1",
            "a card found by its folder"
        )
    }

    /// Assistant messages stored before OpenCode 2 split parts into a table
    /// of their own carry their content inline — in a store with
    /// `session_part` and in one without it.
    func testOpenCode2InlineAssistantContent() {
        let rows = """
            INSERT INTO session_v2 VALUES ('ses_a', 'prj', NULL, 'a', '/Users/u/proj', NULL, NULL, '2.0.0',
                                           '{"id":"kimi-k2","providerID":"moonshot"}', 1000, 9000, NULL);
            INSERT INTO session_message VALUES ('msg_1', 'ses_a', 'user', 1, 1000, 1000, '{"text":"hello"}');
            INSERT INTO session_message VALUES ('msg_2', 'ses_a', 'assistant', 2, 1100, 1200,
                '{"agent":"build","model":{"id":"kimi-k2","providerID":"moonshot"},"content":[{"type":"text","text":"hi there"},{"type":"tool","name":"bash"},{"type":"text","text":"done"},{"type":"text","text":""}]}');
            """
        for sql in [Self.v2Tables + Self.v2PartTable + rows, Self.v2Tables + rows] {
            let read = recent(store(sql), "ses_a")
            XCTAssertEqual(read.model, "kimi-k2")
            XCTAssertEqual(read.texts, ["hello", "done"])
            XCTAssertEqual(read.isUser, [true, false])
        }
    }

    // MARK: - OpenCode 1.x and mixed stores

    func testOpenCode1StoreIsReadAsBefore() {
        let path = store(Self.v1Tables + """
            INSERT INTO session VALUES ('ses_1', NULL, '/Users/u/proj', 1000, 4000, NULL);
            INSERT INTO message VALUES ('msg_u', 'ses_1', 1000, 1000, '{"role":"user"}');
            INSERT INTO message VALUES ('msg_a', 'ses_1', 1100, 1300, '{"role":"assistant","modelID":"claude-opus-4-1"}');
            INSERT INTO part VALUES ('prt_1', 'msg_u', 'ses_1', 1000, 1000, '{"type":"text","text":"fix the bug"}');
            INSERT INTO part VALUES ('prt_2', 'msg_a', 'ses_1', 1100, 1100, '{"type":"text","text":"looking"}');
            INSERT INTO part VALUES ('prt_3', 'msg_a', 'ses_1', 1200, 1200, '{"type":"tool","tool":"read"}');
            INSERT INTO part VALUES ('prt_4', 'msg_a', 'ses_1', 1300, 1300, '{"type":"text","text":"fixed it"}');
            """)
        XCTAssertEqual(recentSession(path), "ses_1")
        XCTAssertEqual(recentSession(path, cwd: "/Users/u/none"), nil)
        let read = recent(path, "ses_1")
        XCTAssertEqual(read.model, "claude-opus-4-1")
        XCTAssertEqual(read.texts, ["fix the bug", "fixed it"])
        XCTAssertEqual(read.isUser, [true, false])
    }

    /// A store OpenCode 2 migrated keeps the 1.x tables beside the 2.x ones:
    /// the more recently updated session is the one running, and each is
    /// read from its own layout.
    func testMixedStoreTakesTheNewerSessionAndReadsItsOwnLayout() {
        let path = store(Self.v1Tables + Self.v2Tables + Self.v2PartTable + """
            INSERT INTO session VALUES ('ses_one', NULL, '/Users/u/proj', 1000, 4000, NULL);
            INSERT INTO message VALUES ('msg_one', 'ses_one', 1000, 1000, '{"role":"assistant","modelID":"model-one"}');
            INSERT INTO part VALUES ('prt_one', 'msg_one', 'ses_one', 1000, 1000, '{"type":"text","text":"from 1.x"}');
            INSERT INTO session_v2 VALUES ('ses_two', 'prj', NULL, 'two', '/Users/u/proj', NULL, NULL, '2.4.4',
                                           '{"id":"model-two","providerID":"p"}', 1000, 6000, NULL);
            INSERT INTO session_message VALUES ('msg_two', 'ses_two', 'user', 1, 5000, 5000, '{"text":"from 2.x"}');
            INSERT INTO session VALUES ('ses_other_one', NULL, '/Users/u/other', 1000, 7000, NULL);
            INSERT INTO session_v2 VALUES ('ses_other_two', 'prj', NULL, 'o', '/Users/u/other', NULL, NULL, '2.4.4', NULL, 1000, 3000, NULL);
            """)
        XCTAssertEqual(recentSession(path), "ses_two")
        XCTAssertEqual(recentSession(path, cwd: "/Users/u/other"), "ses_other_one")

        let two = recent(path, "ses_two")
        XCTAssertEqual(two.model, "model-two")
        XCTAssertEqual(two.texts, ["from 2.x"])
        let one = recent(path, "ses_one")
        XCTAssertEqual(one.model, "model-one")
        XCTAssertEqual(one.texts, ["from 1.x"])

        let model = OpenCodeDiscovery.readModelFromOpenCodeStore(
            cwd: "/Users/u/proj", processStart: nil, dbPath: path, storeSessionId: "ses_one"
        )
        XCTAssertEqual(model, "model-one", "a card that names its row reads that row")
    }
}
