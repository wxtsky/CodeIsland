import XCTest
import SQLite3
@testable import CodeIsland
import CodeIslandCore

/// Cline v4: its SDK (the `cline` CLI, the desktop app and, from v4, the VS
/// Code extension) keeps sessions in `~/.cline/data`, runs two hooks more,
/// and has processes of its own. Temp dirs only.
final class ClineV4Tests: XCTestCase {
    private let fm = FileManager.default
    private var root = ""
    private let now = Date(timeIntervalSince1970: 1_796_000_000)

    override func setUpWithError() throws {
        root = fm.temporaryDirectory.appendingPathComponent("codeisland-cline-\(UUID().uuidString)").path
        try fm.createDirectory(atPath: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? fm.removeItem(atPath: root)
    }

    private func iso(_ date: Date) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter.string(from: date)
    }

    // MARK: - Hooks

    private func clineCLI() throws -> CLIConfig {
        var cli = try XCTUnwrap(ConfigInstaller.allCLIs.first { $0.source == "cline" })
        let root = self.root
        cli.rootOverride = { root }
        return cli
    }

    /// The SDK runs a TaskError and a SessionShutdown file too; an install
    /// from before them reads as incomplete, so the next pass adds them.
    func testTheSDKsTwoMoreHooksAreInstalled() throws {
        let cli = try clineCLI()
        XCTAssertTrue(cli.events.contains { $0.0 == "TaskError" })
        XCTAssertTrue(cli.events.contains { $0.0 == "SessionShutdown" })
        XCTAssertEqual(cli.fullPath, root + "/Documents/Cline/Hooks", "one place: the SDK also reads ~/.cline/hooks")

        try fm.createDirectory(atPath: root + "/.cline", withIntermediateDirectories: true)
        XCTAssertTrue(ConfigInstaller.installExternalHooks(cli: cli, fm: fm))
        XCTAssertTrue(ConfigInstaller.isHooksInstalled(for: cli, fm: fm))
        XCTAssertFalse(fm.fileExists(atPath: root + "/.cline/hooks"))

        try fm.removeItem(atPath: cli.fullPath + "/SessionShutdown")
        XCTAssertFalse(ConfigInstaller.isHooksInstalled(for: cli, fm: fm))
        XCTAssertTrue(ConfigInstaller.installExternalHooks(cli: cli, fm: fm))
        let script = try String(contentsOfFile: cli.fullPath + "/SessionShutdown", encoding: .utf8)
        XCTAssertTrue(script.contains("codeisland-bridge --source cline"))
    }

    func testClineIsDetectedByItsHomeOrItsDesktopApp() throws {
        XCTAssertFalse(ConfigInstaller.clinePresenceDetected(home: root, fm: fm, desktopAppInstalled: { false }))
        XCTAssertTrue(ConfigInstaller.clinePresenceDetected(home: root, fm: fm, desktopAppInstalled: { true }))
        try fm.createDirectory(atPath: root + "/.cline", withIntermediateDirectories: true)
        XCTAssertTrue(ConfigInstaller.clinePresenceDetected(home: root, fm: fm, desktopAppInstalled: { false }))
        XCTAssertEqual(ConfigInstaller.clineDesktopBundleId, "bot.cline.app")
    }

    // MARK: - Processes

    func testTheCLIAndTheDesktopAppAreClinesButTheHubIsNot() {
        let processes: [pid_t: (path: String, args: [String]?)] = [
            1: ("/opt/homebrew/Cellar/node/25.2.0/bin/node", ["node", "/opt/homebrew/lib/node_modules/cline/bin/cline"]),
            2: ("/opt/homebrew/lib/node_modules/cline/bin/.cline", ["/opt/homebrew/lib/node_modules/cline/bin/.cline"]),
            3: ("/Users/u/.npm-global/lib/node_modules/@cline/cli-darwin-arm64/bin/cline", ["cline", "-c"]),
            4: ("/Applications/Cline.app/Contents/MacOS/Cline", ["/Applications/Cline.app/Contents/MacOS/Cline"]),
            // The Hub daemon: the same binary, every session's host.
            5: ("/opt/homebrew/lib/node_modules/cline/bin/.cline", ["/opt/homebrew/lib/node_modules/cline/bin/.cline", "--cline-hub-daemon", "--cwd", "/Users/u/project"]),
            6: ("/opt/homebrew/bin/bun", ["bun", "/Users/u/src/cline/sdk/packages/core/src/hub/daemon/entry.ts", "--cwd", "/Users/u/project"]),
            // The extension runs in VS Code.
            7: ("/Applications/Visual Studio Code.app/Contents/MacOS/Electron", ["Electron"]),
            // Arguments that can't be read: it might be the Hub.
            8: ("/opt/homebrew/lib/node_modules/cline/bin/.cline", nil),
        ]
        let pids = AgentProcessFinder.findClinePids(
            candidatePids: processes.keys.sorted(),
            executablePath: { processes[$0]?.path },
            arguments: { processes[$0]?.args }
        )
        XCTAssertEqual(pids, [1, 2, 3, 4])
    }

    // MARK: - Discovery

    private var dataRoot: String { root + "/.cline/data" }

    private func makeStore(_ rows: [(id: String, source: String, pid: Int32, status: String, subagent: Bool, updated: Date)]) throws {
        try fm.createDirectory(atPath: dataRoot + "/db", withIntermediateDirectories: true)
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open(dataRoot + "/db/sessions.db", &db), SQLITE_OK)
        defer { sqlite3_close(db) }
        var sql = """
            CREATE TABLE sessions (
                session_id TEXT PRIMARY KEY, source TEXT NOT NULL, pid INTEGER NOT NULL,
                started_at TEXT NOT NULL, ended_at TEXT, exit_code INTEGER, status TEXT NOT NULL,
                status_lock INTEGER NOT NULL DEFAULT 0, interactive INTEGER NOT NULL,
                provider TEXT NOT NULL, model TEXT NOT NULL, cwd TEXT NOT NULL,
                workspace_root TEXT NOT NULL, team_name TEXT, enable_tools INTEGER NOT NULL,
                enable_spawn INTEGER NOT NULL, enable_teams INTEGER NOT NULL,
                parent_session_id TEXT, parent_agent_id TEXT, agent_id TEXT, conversation_id TEXT,
                is_subagent INTEGER NOT NULL DEFAULT 0, prompt TEXT, metadata_json TEXT,
                transcript_path TEXT NOT NULL DEFAULT '', hook_path TEXT NOT NULL,
                messages_path TEXT, updated_at TEXT NOT NULL);
            """
        for row in rows {
            let messages = "\(dataRoot)/sessions/\(row.id)/\(row.id).messages.json"
            sql += """
                INSERT INTO sessions (session_id, source, pid, started_at, status, interactive, provider,
                    model, cwd, workspace_root, enable_tools, enable_spawn, enable_teams,
                    parent_session_id, is_subagent, hook_path, messages_path, updated_at)
                VALUES ('\(row.id)', '\(row.source)', \(row.pid), '\(iso(row.updated))', '\(row.status)', 1,
                    'anthropic', 'claude-sonnet-4-6', '/Users/u/\(row.id)', '/Users/u/\(row.id)', 1, 1, 0,
                    \(row.subagent ? "'root'" : "NULL"), \(row.subagent ? 1 : 0), '', '\(messages)', '\(iso(row.updated))');
                """
        }
        XCTAssertEqual(sqlite3_exec(db, sql, nil, nil, nil), SQLITE_OK)
    }

    private func writeMessages(_ id: String, _ messages: [[String: Any]]) throws {
        let dir = "\(dataRoot)/sessions/\(id)"
        try fm.createDirectory(atPath: dir, withIntermediateDirectories: true)
        let file: [String: Any] = ["version": 1, "updated_at": iso(now), "agent": "lead", "sessionId": id, "messages": messages]
        try JSONSerialization.data(withJSONObject: file).write(to: URL(fileURLWithPath: "\(dir)/\(id).messages.json"))
    }

    func testDiscoveryReadsTheSDKsUnfinishedSessions() throws {
        let fresh = now.addingTimeInterval(-60)
        try makeStore([
            ("cli-running", "cli", 101, "running", false, fresh),
            ("cli-idle", "cli", 101, "idle", false, fresh),
            ("desktop", "desktop", 102, "pending", false, fresh),
            // The extension's hooks name only the conversation: its card is theirs.
            ("vscode", "vscode", 103, "running", false, fresh),
            ("child", "cli", 101, "running", true, fresh),
            ("done", "cli", 101, "completed", false, fresh),
            ("host-gone", "cli", 999, "running", false, fresh),
            ("stale", "cli", 101, "idle", false, now.addingTimeInterval(-3600)),
        ])
        try writeMessages("cli-running", [
            ["role": "user", "content": [["type": "text", "text": "<user_input mode=\"act\">fix the login bug</user_input>"]]],
            ["role": "user", "content": [["type": "text", "text": "<hook_context>…</hook_context>"]], "metadata": ["displayRole": "system"]],
            ["role": "assistant", "content": [["type": "text", "text": "Looking at auth.swift."], ["type": "tool_use", "id": "t1", "name": "read_files", "input": [:]]]],
            ["role": "user", "content": [["type": "tool_result", "tool_use_id": "t1", "content": "…"]]],
        ])

        let found = ClineDiscovery.findActiveSDKSessions(
            dataRoot: dataRoot, now: now, isLive: { $0 != 999 }, desktopAppIsRunning: { true }, fm: fm
        ).sorted { $0.sessionId < $1.sessionId }
        XCTAssertEqual(found.map(\.sessionId), ["cli-idle", "cli-running", "desktop"])
        XCTAssertEqual(found.map(\.status), [.idle, .processing, .processing])
        XCTAssertTrue(found.allSatisfy { $0.source == "cline" && $0.pid == nil })
        // Only the record says a session is the desktop app's.
        XCTAssertEqual(found.map(\.termBundleId), [nil, nil, "bot.cline.app"])
        let running = try XCTUnwrap(found.first { $0.sessionId == "cli-running" })
        XCTAssertEqual(running.cwd, "/Users/u/cli-running")
        XCTAssertEqual(running.model, "claude-sonnet-4-6")
        XCTAssertEqual(running.recentMessages.map(\.text), ["fix the login bug", "Looking at auth.swift."])
        XCTAssertEqual(running.recentMessages.map(\.isUser), [true, false])
    }

    /// The desktop app's sessions go when it quits, as any app's do: found
    /// again, they would only be let go again. Whether it runs is asked
    /// once a scan, and only when it has a session.
    func testTheDesktopAppsSessionsAreFoundOnlyWhileItRuns() throws {
        let fresh = now.addingTimeInterval(-60)
        try makeStore([
            ("cli", "cli", 101, "running", false, fresh),
            ("desktop-1", "desktop", 102, "running", false, fresh),
            ("desktop-2", "desktop", 102, "idle", false, fresh),
        ])
        var asked = 0
        let found = ClineDiscovery.findActiveSDKSessions(
            dataRoot: dataRoot, now: now, isLive: { _ in true },
            desktopAppIsRunning: { asked += 1; return false }, fm: fm
        )
        XCTAssertEqual(found.map(\.sessionId), ["cli"])
        XCTAssertNil(found.first?.termBundleId)
        XCTAssertEqual(asked, 1)

        try fm.removeItem(atPath: dataRoot)
        try makeStore([("cli", "cli", 101, "running", false, fresh)])
        asked = 0
        _ = ClineDiscovery.findActiveSDKSessions(
            dataRoot: dataRoot, now: now, isLive: { _ in true },
            desktopAppIsRunning: { asked += 1; return true }, fm: fm
        )
        XCTAssertEqual(asked, 0)
    }

    /// Whether the app runs is asked only for a session that would be shown:
    /// a desktop session too old to count asks nothing.
    func testAStaleDesktopSessionDoesNotAskWhetherTheAppRuns() throws {
        try makeStore([("desktop", "desktop", 102, "running", false, now.addingTimeInterval(-3600))])
        var asked = 0
        let found = ClineDiscovery.findActiveSDKSessions(
            dataRoot: dataRoot, now: now, isLive: { _ in true },
            desktopAppIsRunning: { asked += 1; return true }, fm: fm
        )
        XCTAssertTrue(found.isEmpty)
        XCTAssertEqual(asked, 0)
    }

    /// A session whose row hasn't moved still counts while its messages do.
    func testAMessagesFileWrittenLatelyKeepsASessionCurrent() throws {
        try makeStore([("long-turn", "cli", 101, "running", false, now.addingTimeInterval(-3600))])
        try writeMessages("long-turn", [["role": "user", "content": "go"]])
        let messages = "\(dataRoot)/sessions/long-turn/long-turn.messages.json"
        try fm.setAttributes([.modificationDate: now.addingTimeInterval(-30)], ofItemAtPath: messages)
        let found = ClineDiscovery.findActiveSDKSessions(dataRoot: dataRoot, now: now, isLive: { _ in true }, fm: fm)
        XCTAssertEqual(found.map(\.sessionId), ["long-turn"])
        XCTAssertEqual(found.first?.modifiedAt, now.addingTimeInterval(-30))
    }

    /// Where the SDK can't open SQLite it keeps the same rows in an index file.
    func testDiscoveryReadsTheFileStoresIndexWithoutADatabase() throws {
        try fm.createDirectory(atPath: dataRoot + "/sessions", withIntermediateDirectories: true)
        let index: [String: Any] = ["version": 1, "sessions": [
            "a": ["sessionId": "a", "source": "cli", "pid": 101, "status": "running", "cwd": "/Users/u/a",
                  "model": "gpt-5", "isSubagent": false, "updatedAt": iso(now.addingTimeInterval(-5))],
            "b": ["sessionId": "b", "source": "cli", "pid": 101, "status": "running", "cwd": "/Users/u/b",
                  "isSubagent": true, "parentSessionId": "a", "updatedAt": iso(now)],
        ]]
        try JSONSerialization.data(withJSONObject: index)
            .write(to: URL(fileURLWithPath: dataRoot + "/sessions/sessions.index.json"))
        let found = ClineDiscovery.findActiveSDKSessions(dataRoot: dataRoot, now: now, isLive: { _ in true }, fm: fm)
        XCTAssertEqual(found.map(\.sessionId), ["a"])
        XCTAssertEqual(found.first?.cwd, "/Users/u/a")
        XCTAssertEqual(found.first?.model, "gpt-5")
    }

    /// The messages file holds the whole conversation: it is read again only
    /// once it changed, and not at all past the size limit.
    func testAMessagesFileIsReadAgainOnlyOnceItChanged() throws {
        func text(_ value: String) -> [[String: Any]] { [["type": "text", "text": value]] }
        try writeMessages("s", [["role": "user", "content": text("first")]])
        let path = "\(dataRoot)/sessions/s/s.messages.json"
        let written = Date(timeIntervalSince1970: 1_800_000_000)
        try fm.setAttributes([.modificationDate: written], ofItemAtPath: path)
        XCTAssertEqual(ClineDiscovery.readRecentSDKMessages(path: path, fm: fm).map(\.text), ["first"])

        // The same file, size and time: what was read stands.
        let edited = try String(contentsOfFile: path, encoding: .utf8).replacingOccurrences(of: "first", with: "FIRST")
        let handle = try XCTUnwrap(FileHandle(forWritingAtPath: path))
        try handle.truncate(atOffset: 0)
        try handle.write(contentsOf: Data(edited.utf8))
        try handle.close()
        try fm.setAttributes([.modificationDate: written], ofItemAtPath: path)
        XCTAssertEqual(ClineDiscovery.readRecentSDKMessages(path: path, fm: fm).map(\.text), ["first"])

        // Written again: read again.
        try writeMessages("s", [["role": "user", "content": text("first")], ["role": "assistant", "content": text("second")]])
        XCTAssertEqual(ClineDiscovery.readRecentSDKMessages(path: path, fm: fm).map(\.text), ["first", "second"])

        // Too big to read.
        try writeMessages("big", [["role": "user", "content": text(String(repeating: "x", count: 4096))]])
        XCTAssertTrue(ClineDiscovery.readRecentSDKMessages(path: "\(dataRoot)/sessions/big/big.messages.json", fm: fm, maxFileSize: 1024).isEmpty)
        XCTAssertTrue(ClineDiscovery.readRecentSDKMessages(path: "\(dataRoot)/sessions/missing.messages.json", fm: fm).isEmpty)
    }

    func testNoStoreFindsNothing() {
        XCTAssertTrue(ClineDiscovery.findActiveSDKSessions(dataRoot: dataRoot, now: now, fm: fm).isEmpty)
        XCTAssertEqual(ClineDiscovery.clineDataRoot(home: "/Users/u"), "/Users/u/.cline/data")
    }
}
