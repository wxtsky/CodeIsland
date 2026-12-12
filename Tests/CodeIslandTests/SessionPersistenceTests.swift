import XCTest
@testable import CodeIsland
import CodeIslandCore

final class SessionPersistenceTests: XCTestCase {
    @MainActor
    func testWorkingDirectoryExclusionAppliesToDiscoveryAndRestore() {
        let settings = SettingsManager.shared
        let previous = settings.excludedHookCwdSubstrings
        settings.excludedHookCwdSubstrings = " , /workers/ , "
        defer {
            settings.excludedHookCwdSubstrings = previous
            SessionPersistence.clear()
        }

        let excluded = "/tmp/example/workers/task"
        let allowed = "/tmp/example"
        func discovered(_ id: String, cwd: String) -> DiscoveredSession {
            DiscoveredSession(sessionId: id, cwd: cwd, tty: nil, model: nil,
                              pid: nil, modifiedAt: Date(), recentMessages: [], source: "grok")
        }
        let discovery = AppState()
        discovery.integrateDiscovered([
            discovered("hidden", cwd: excluded),
            discovered("visible", cwd: allowed),
            discovered("empty-cwd", cwd: ""),
        ])
        XCTAssertNil(discovery.sessions["hidden"])
        XCTAssertNotNil(discovery.sessions["visible"])
        XCTAssertNotNil(discovery.sessions["empty-cwd"], "an empty cwd must not match exclusion patterns")

        var worker = SessionSnapshot()
        worker.source = "grok"
        worker.cwd = excluded
        worker.lastUserPrompt = "Example prompt"
        var project = worker
        project.cwd = allowed
        var noCwd = worker
        noCwd.cwd = nil
        var emptyCwd = worker
        emptyCwd.cwd = ""
        SessionPersistence.save([
            "hidden": worker,
            "visible": project,
            "no-cwd": noCwd,
            "empty-cwd": emptyCwd,
        ])

        let restoration = AppState()
        restoration.restoreSessions()
        XCTAssertNil(restoration.sessions["hidden"])
        XCTAssertNotNil(restoration.sessions["visible"])
        XCTAssertNotNil(restoration.sessions["no-cwd"])
        XCTAssertNotNil(restoration.sessions["empty-cwd"])
    }

    /// A Gemini Desktop card has no process and no prompt, which restore
    /// otherwise takes for a finished card with nothing to show.
    @MainActor
    func testRestoresGeminiConversationCards() {
        defer { SessionPersistence.clear() }
        var card = SessionSnapshot()
        card.source = "gemini"
        card.termBundleId = GeminiDesktop.bundleID
        card.sessionTitle = "Research"
        card.lastAssistantMessage = "Latest answer"

        let id = GeminiDesktop.conversationSessionPrefix + "restored"
        SessionPersistence.save([id: card])

        let state = AppState()
        state.restoreSessions()
        XCTAssertEqual(state.sessions[id]?.lastAssistantMessage, "Latest answer")
        XCTAssertEqual(state.geminiConversationIDsByTitle, ["Research": id])
        state.sessions[GeminiDesktop.conversationSessionPrefix + "another"] = card
        XCTAssertNil(state.geminiConversationIDsByTitle["Research"])
    }

    func testPersistedSessionDecodesWithoutCliStartTimeForBackwardCompatibility() throws {
        let json = """
        {
          "sessionId": "session-1",
          "cwd": "/tmp/demo",
          "source": "claude",
          "model": "claude-sonnet-4",
          "sessionTitle": null,
          "sessionTitleSource": null,
          "providerSessionId": null,
          "lastUserPrompt": "hi",
          "lastAssistantMessage": "hello",
          "termApp": null,
          "itermSessionId": null,
          "ttyPath": null,
          "kittyWindowId": null,
          "tmuxPane": null,
          "tmuxClientTty": null,
          "tmuxEnv": null,
          "termBundleId": null,
          "cliPid": 123,
          "startTime": "2026-04-09T10:00:00Z",
          "lastActivity": "2026-04-09T10:01:00Z"
        }
        """

        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let session = try decoder.decode(PersistedSession.self, from: Data(json.utf8))

        XCTAssertEqual(session.sessionId, "session-1")
        XCTAssertEqual(session.cliPid, 123)
        XCTAssertNil(session.cliStartTime)
        XCTAssertNil(session.kittyListenOn)
    }

    /// kitty's socket is kept with the card, so a card restored after a
    /// relaunch can still switch to its tab.
    func testKittySocketSurvivesASaveAndLoad() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("persist-kitty-\(UUID().uuidString)").path
        defer { try? FileManager.default.removeItem(atPath: directory) }
        var session = SessionSnapshot()
        session.source = "claude"
        session.kittyWindowId = "4"
        session.kittyListenOn = "unix:/tmp/kitty-9001"

        SessionPersistence.save(["s-kitty": session], directory: directory)
        let loaded = SessionPersistence.load(directory: directory)

        XCTAssertEqual(loaded.count, 1)
        XCTAssertEqual(loaded.first?.kittyWindowId, "4")
        XCTAssertEqual(loaded.first?.kittyListenOn, "unix:/tmp/kitty-9001")
    }

    func testPersistedSessionRoundTripPreservesCliStartTime() throws {
        let startTime = ISO8601DateFormatter().date(from: "2026-04-09T10:00:00Z")!
        let cliStartTime = ISO8601DateFormatter().date(from: "2026-04-09T10:00:05Z")!
        let session = PersistedSession(
            sessionId: "session-2",
            cwd: "/tmp/demo",
            source: "codex",
            model: "gpt-5",
            sessionTitle: "Demo",
            sessionTitleSource: nil,
            providerSessionId: "provider-2",
            lastUserPrompt: "ping",
            lastAssistantMessage: "pong",
            termApp: "iTerm.app",
            itermSessionId: "abc",
            ttyPath: "/dev/ttys001",
            kittyWindowId: nil,
            tmuxPane: nil,
            tmuxClientTty: nil,
            tmuxEnv: nil,
            termBundleId: nil,
            cmuxSurfaceId: nil,
            cmuxWorkspaceId: nil,
            zellijPaneId: nil,
            zellijSessionName: nil,
            weztermPaneId: nil,
            herdrPaneId: nil,
            herdrSocketPath: nil,
            herdrBinaryPath: nil,
            cliPid: 456,
            cliStartTime: cliStartTime,
            startTime: startTime,
            lastActivity: startTime.addingTimeInterval(30),
            transcriptPath: nil,
            closedSubagentIds: nil
        )

        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601

        let data = try encoder.encode(session)
        let decoded = try decoder.decode(PersistedSession.self, from: data)

        XCTAssertEqual(decoded.cliPid, 456)
        XCTAssertEqual(decoded.cliStartTime, cliStartTime)
    }

    func testPersistedSessionRoundTripPreservesClosedSubagentIds() throws {
        let startTime = ISO8601DateFormatter().date(from: "2026-04-09T10:00:00Z")!
        let session = PersistedSession(
            sessionId: "session-3",
            cwd: "/tmp/demo",
            source: "cursor",
            model: nil,
            sessionTitle: nil,
            sessionTitleSource: nil,
            providerSessionId: "parent-1",
            lastUserPrompt: nil,
            lastAssistantMessage: nil,
            termApp: nil,
            itermSessionId: nil,
            ttyPath: nil,
            kittyWindowId: nil,
            tmuxPane: nil,
            tmuxClientTty: nil,
            tmuxEnv: nil,
            termBundleId: nil,
            cmuxSurfaceId: nil,
            cmuxWorkspaceId: nil,
            zellijPaneId: nil,
            zellijSessionName: nil,
            weztermPaneId: nil,
            herdrPaneId: nil,
            herdrSocketPath: nil,
            herdrBinaryPath: nil,
            cliPid: nil,
            cliStartTime: nil,
            startTime: startTime,
            lastActivity: startTime,
            transcriptPath: nil,
            closedSubagentIds: ["2528cb91-6379-48f2-aff8-40f4b804dafa"]
        )

        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let decoded = try decoder.decode(PersistedSession.self, from: try encoder.encode(session))

        XCTAssertEqual(decoded.closedSubagentIds, ["2528cb91-6379-48f2-aff8-40f4b804dafa"])
    }

    func testPersistedSessionDecodesWithoutClosedSubagentIdsForBackwardCompatibility() throws {
        let json = """
        {
          "sessionId": "session-4",
          "cwd": "/tmp/demo",
          "source": "cursor",
          "model": null,
          "sessionTitle": null,
          "sessionTitleSource": null,
          "providerSessionId": null,
          "lastUserPrompt": "hi",
          "lastAssistantMessage": null,
          "termApp": null,
          "itermSessionId": null,
          "ttyPath": null,
          "kittyWindowId": null,
          "tmuxPane": null,
          "tmuxClientTty": null,
          "tmuxEnv": null,
          "termBundleId": null,
          "cliPid": null,
          "startTime": "2026-04-09T10:00:00Z",
          "lastActivity": "2026-04-09T10:01:00Z"
        }
        """

        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let session = try decoder.decode(PersistedSession.self, from: Data(json.utf8))
        XCTAssertNil(session.closedSubagentIds)
    }

    func testPersistedSessionRoundTripPreservesTranscriptPath() throws {
        let startTime = ISO8601DateFormatter().date(from: "2026-04-09T10:00:00Z")!
        let path = "/Users/u/.cursor/projects/x/agent-transcripts/e1247fd5-d9a0-48ef-8457-0304606b1833/e1247fd5-d9a0-48ef-8457-0304606b1833.jsonl"
        let session = PersistedSession(
            sessionId: "session-5",
            cwd: "/tmp/demo",
            source: "cursor",
            model: nil,
            sessionTitle: nil,
            sessionTitleSource: nil,
            providerSessionId: "e1247fd5-d9a0-48ef-8457-0304606b1833",
            lastUserPrompt: nil,
            lastAssistantMessage: nil,
            termApp: nil,
            itermSessionId: nil,
            ttyPath: nil,
            kittyWindowId: nil,
            tmuxPane: nil,
            tmuxClientTty: nil,
            tmuxEnv: nil,
            termBundleId: nil,
            cmuxSurfaceId: nil,
            cmuxWorkspaceId: nil,
            zellijPaneId: nil,
            zellijSessionName: nil,
            weztermPaneId: nil,
            herdrPaneId: nil,
            herdrSocketPath: nil,
            herdrBinaryPath: nil,
            cliPid: nil,
            cliStartTime: nil,
            startTime: startTime,
            lastActivity: startTime,
            transcriptPath: path,
            closedSubagentIds: nil
        )

        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let decoded = try decoder.decode(PersistedSession.self, from: try encoder.encode(session))
        XCTAssertEqual(decoded.transcriptPath, path)
    }

    func testPersistedSessionDecodesWithoutTranscriptPathForBackwardCompatibility() throws {
        let json = """
        {
          "sessionId": "session-6",
          "cwd": "/tmp/demo",
          "source": "cursor",
          "model": null,
          "sessionTitle": null,
          "sessionTitleSource": null,
          "providerSessionId": null,
          "lastUserPrompt": "hi",
          "lastAssistantMessage": null,
          "termApp": null,
          "itermSessionId": null,
          "ttyPath": null,
          "kittyWindowId": null,
          "tmuxPane": null,
          "tmuxClientTty": null,
          "tmuxEnv": null,
          "termBundleId": null,
          "cliPid": null,
          "startTime": "2026-04-09T10:00:00Z",
          "lastActivity": "2026-04-09T10:01:00Z"
        }
        """

        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let session = try decoder.decode(PersistedSession.self, from: Data(json.utf8))
        XCTAssertNil(session.transcriptPath)
    }
    func testPersistedSessionRoundTripPreservesHerdrRouting() throws {
        let startTime = ISO8601DateFormatter().date(from: "2026-04-09T10:00:00Z")!
        let session = PersistedSession(
            sessionId: "session-herdr",
            cwd: "/tmp/demo",
            source: "omp",
            model: nil,
            sessionTitle: nil,
            sessionTitleSource: nil,
            providerSessionId: nil,
            lastUserPrompt: nil,
            lastAssistantMessage: nil,
            termApp: "ghostty",
            itermSessionId: nil,
            ttyPath: "/dev/ttys001",
            kittyWindowId: nil,
            tmuxPane: nil,
            tmuxClientTty: nil,
            tmuxEnv: nil,
            termBundleId: "com.mitchellh.ghostty",
            cmuxSurfaceId: nil,
            cmuxWorkspaceId: nil,
            zellijPaneId: nil,
            zellijSessionName: nil,
            weztermPaneId: nil,
            herdrPaneId: "w1:p2",
            herdrSocketPath: "/tmp/herdr.sock",
            herdrBinaryPath: "/opt/homebrew/bin/herdr",
            herdrCoreTerminalId: "t4n",
            herdrCoreSocketPath: "/Users/me/.local/state/herdr-core/default/default.sock",
            cliPid: nil,
            cliStartTime: nil,
            startTime: startTime,
            lastActivity: startTime,
            transcriptPath: nil,
            closedSubagentIds: nil
        )

        let data = try JSONEncoder().encode(session)
        let decoded = try JSONDecoder().decode(PersistedSession.self, from: data)

        XCTAssertEqual(decoded.herdrPaneId, "w1:p2")
        XCTAssertEqual(decoded.herdrSocketPath, "/tmp/herdr.sock")
        XCTAssertEqual(decoded.herdrBinaryPath, "/opt/homebrew/bin/herdr")
        XCTAssertEqual(decoded.herdrCoreTerminalId, "t4n")
        XCTAssertEqual(decoded.herdrCoreSocketPath, "/Users/me/.local/state/herdr-core/default/default.sock")
    }

    /// A file written by a newer version, read back after a downgrade: one
    /// entry this build cannot decode must not take every session with it.
    func testDecodeDropsOnlyTheEntryThatCannotBeRead() {
        let json = """
        [
          {"sessionId":"good","source":"claude","startTime":"2026-04-09T10:00:00Z","lastActivity":"2026-04-09T10:01:00Z"},
          {"sessionId":"broken","source":"claude","startTime":"not a date","lastActivity":"2026-04-09T10:01:00Z"},
          {"sessionId":"future-status","source":"codex","startTime":"2026-04-09T10:00:00Z","lastActivity":"2026-04-09T10:01:00Z",
           "agentTasks":{"items":[
             {"id":"step:0","title":"Read","status":"completed"},
             {"id":"step:1","title":"Patch","status":"blocked_on_review"}
           ]}}
        ]
        """

        let sessions = SessionPersistence.decode(Data(json.utf8))

        XCTAssertEqual(sessions.map(\.sessionId), ["good", "future-status"])
        XCTAssertEqual(
            sessions.last?.agentTasks?.items.map(\.status),
            [.completed, .pending],
            "a status this build does not know reads as pending"
        )
    }

    /// A Code-tab card whose title came from the Claude app is written so
    /// CodeIsland 1.0.41 and older can still read it after a downgrade. Their
    /// title sources stop at claudeAiTitle, and the one entry an older build
    /// cannot decode costs that card (testDecodeDropsOnlyTheEntryThatCannotBeRead).
    /// The title itself is kept, and restore looks its source up again.
    func testACodeTabTitleFromTheClaudeAppStaysReadableByOlderBuilds() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("persist-title-\(UUID().uuidString)").path
        defer { try? FileManager.default.removeItem(atPath: directory) }
        var codeTab = SessionSnapshot()
        codeTab.source = "claude"
        codeTab.claudeDesktopSessionId = "local_abc-123"
        codeTab.sessionTitle = "Fix the build"
        codeTab.sessionTitleSource = .claudeDesktopTitle
        var terminal = SessionSnapshot()
        terminal.source = "claude"
        terminal.sessionTitle = "Refactor"
        terminal.sessionTitleSource = .claudeAiTitle

        SessionPersistence.save(["code-tab": codeTab, "terminal": terminal], directory: directory)

        let data = try Data(contentsOf: URL(fileURLWithPath: directory + "/sessions.json"))
        let entries = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [[String: Any]])
        // The title sources CodeIsland 1.0.41 can decode.
        let readableBefore: Set<String> = ["codexThreadName", "claudeCustomTitle", "claudeAiTitle"]
        for entry in entries {
            guard let source = entry["sessionTitleSource"] as? String else { continue }
            XCTAssertTrue(readableBefore.contains(source),
                          "\(source): 1.0.41 cannot decode it and drops the whole card")
        }
        let loaded = Dictionary(uniqueKeysWithValues: SessionPersistence.load(directory: directory).map { ($0.sessionId, $0) })
        XCTAssertEqual(loaded["code-tab"]?.sessionTitle, "Fix the build")
        XCTAssertEqual(loaded["code-tab"]?.claudeDesktopSessionId, "local_abc-123")
        XCTAssertEqual(loaded["terminal"]?.sessionTitleSource, .claudeAiTitle, "older sources are written as they are")
    }

    func testDecodeOfAFileThatIsNotAListYieldsNothing() {
        XCTAssertTrue(SessionPersistence.decode(Data("{}".utf8)).isEmpty)
        XCTAssertTrue(SessionPersistence.decode(Data("garbage".utf8)).isEmpty)
    }

    /// A pasted log as the prompt: the file keeps the start of it, not all of
    /// it re-encoded on every save.
    func testSavedPromptAndReplyKeepOnlyTheirStart() throws {
        let dir = NSTemporaryDirectory() + "ci-persist-\(UUID().uuidString.prefix(8))"
        defer { try? FileManager.default.removeItem(atPath: dir) }
        let limit = SessionPersistence.maxPersistedTextLength
        var long = SessionSnapshot()
        long.cwd = "/tmp/project"
        long.lastUserPrompt = String(repeating: "log line\n", count: 300_000)
        long.lastAssistantMessage = String(repeating: "回复", count: 200_000)
        var short = long
        short.lastUserPrompt = "fix the build"
        short.lastAssistantMessage = "Done."
        SessionPersistence.save(["long": long, "short": short], directory: dir)

        let restored = Dictionary(uniqueKeysWithValues: SessionPersistence.load(directory: dir).map { ($0.sessionId, $0) })
        let prompt = try XCTUnwrap(restored["long"]?.lastUserPrompt)
        XCTAssertEqual(prompt.count, limit)
        XCTAssertTrue(long.lastUserPrompt?.hasPrefix(prompt) == true)
        XCTAssertEqual(restored["long"]?.lastAssistantMessage?.count, limit)
        XCTAssertEqual(restored["short"]?.lastUserPrompt, "fix the build")
        XCTAssertEqual(restored["short"]?.lastAssistantMessage, "Done.")
    }

    @MainActor
    func testRestorePreservesIdleSinceAcrossRelaunch() throws {
        defer { SessionPersistence.clear() }
        let wentIdle = Date(timeIntervalSince1970: floor(Date().addingTimeInterval(-8 * 60).timeIntervalSince1970))
        let activity = Date(timeIntervalSince1970: floor(Date().addingTimeInterval(-2 * 60).timeIntervalSince1970))

        var saved = SessionSnapshot(startTime: wentIdle.addingTimeInterval(-600))
        saved.source = "claude"
        saved.cwd = "/tmp/project"
        saved.lastUserPrompt = "check"
        saved.lastActivity = activity
        saved.idleSince = wentIdle
        SessionPersistence.save(["restored-idle": saved])

        let state = AppState()
        state.restoreSessions()
        let restored = try XCTUnwrap(state.sessions["restored-idle"])
        XCTAssertEqual(restored.idleSince, wentIdle)

        // A subsequent idle_prompt must not postpone the restored idle clock.
        let idlePrompt = try XCTUnwrap(HookEvent(json: [
            "hook_event_name": "Notification",
            "notification_type": "idle_prompt",
            "session_id": "restored-idle",
            "_source": "claude",
        ]))
        state.handleEvent(idlePrompt)
        XCTAssertEqual(state.sessions["restored-idle"]?.idleSince, wentIdle)
    }
}
