import XCTest
@testable import CodeIsland
import CodeIslandCore

/// AppState asks `AttentionPolicy` about every moment, whatever source it
/// comes from, so one rule holds everywhere at once. These pin that wiring;
/// the rules themselves are AttentionPolicyTests' rows.
@MainActor
final class AttentionWiringTests: XCTestCase {
    private var played: [String] = []
    private var savedDefaults: [String: Any?] = [:]

    private let watchedKeys = [
        SettingsKey.soundEnabled,
        SettingsKey.soundSessionStart,
        SettingsKey.soundPromptSubmit,
        SettingsKey.soundTaskComplete,
        SettingsKey.soundApprovalNeeded,
        SettingsKey.quietHoursEnabled,
        SettingsKey.autoMuteWhenAway,
        SettingsKey.completionNotificationStyle,
    ]

    override func setUp() {
        super.setUp()
        played = []
        for key in watchedKeys {
            savedDefaults[key] = UserDefaults.standard.object(forKey: key)
        }
        SoundManager.shared.playSink = { [weak self] name in self?.played.append(name) }
        for key in [
            SettingsKey.soundEnabled, SettingsKey.soundSessionStart, SettingsKey.soundPromptSubmit,
            SettingsKey.soundTaskComplete, SettingsKey.soundApprovalNeeded,
        ] {
            UserDefaults.standard.set(true, forKey: key)
        }
        UserDefaults.standard.set(false, forKey: SettingsKey.quietHoursEnabled)
        // Whatever the test machine's lock screen is doing must not matter.
        UserDefaults.standard.set(false, forKey: SettingsKey.autoMuteWhenAway)
        UserDefaults.standard.set("expand", forKey: SettingsKey.completionNotificationStyle)
    }

    override func tearDown() {
        SoundManager.shared.playSink = nil
        for key in watchedKeys {
            if let value = savedDefaults[key] ?? nil {
                UserDefaults.standard.set(value, forKey: key)
            } else {
                UserDefaults.standard.removeObject(forKey: key)
            }
        }
        savedDefaults = [:]
        super.tearDown()
    }

    /// A child is a child whichever source drives its card: the same rule
    /// that keeps a pi-subagents child quiet (#378) keeps an AiWork stream
    /// stamped with a parent quiet too, while its question still chimes.
    func testAChildIsQuietWhicheverSourceDrivesItsCard() throws {
        let appState = AppState()
        // Hydrate falls back to daemon discovery: keep it off any real daemon.
        appState.aiworkStateDirOverride = "/nonexistent/codeisland-tests/agentix"
        let sessionId = AppState.aiworkSessionPrefix + "acp:coder:kid"
        var child = SessionSnapshot()
        child.source = "aiwork"
        child.providerSessionId = "acp:coder:kid"
        child.parentSessionId = "parent"
        appState.sessions[sessionId] = child

        func stream(_ name: String) throws {
            let frame = try XCTUnwrap(AiWorkWatchClient.parseFrame(Data("""
            {"kind":"event","category":"session","operation":"sessions.watch","event":{"name":"\(name)"},"data":{"session":{"session_id":"acp:coder:kid","cwd":"/tmp/proj"}},"meta":{"session_id":"acp:coder:kid"}}
            """.utf8)))
            appState.handleAiWorkStreamEvent(name: name, frame: frame, agentId: "coder")
        }

        try stream("stream.started")
        try stream("stream.completed")
        XCTAssertEqual(appState.sessions[sessionId]?.parentSessionId, "parent")
        XCTAssertEqual(appState.sessions[sessionId]?.status, .idle)
        XCTAssertEqual(played, [], "a child's turn neither starts nor ends audibly")
        XCTAssertNil(appState.justCompletedSessionId, "and pops no completion card")

        try stream("stream.started")
        try stream("stream.question_required")
        XCTAssertEqual(played, ["8bit_approval"], "the user still has to answer a child's question")
    }

    /// The same card without the stamp is an ordinary session.
    func testTheSameCardWithoutAParentRingsAndCompletes() throws {
        let appState = AppState()
        appState.aiworkStateDirOverride = "/nonexistent/codeisland-tests/agentix"
        let sessionId = AppState.aiworkSessionPrefix + "acp:coder:own"
        var own = SessionSnapshot()
        own.source = "aiwork"
        own.providerSessionId = "acp:coder:own"
        appState.sessions[sessionId] = own

        func stream(_ name: String) throws {
            let frame = try XCTUnwrap(AiWorkWatchClient.parseFrame(Data("""
            {"kind":"event","category":"session","operation":"sessions.watch","event":{"name":"\(name)"},"data":{"session":{"session_id":"acp:coder:own","cwd":"/tmp/proj"}},"meta":{"session_id":"acp:coder:own"}}
            """.utf8)))
            appState.handleAiWorkStreamEvent(name: name, frame: frame, agentId: "coder")
        }

        try stream("stream.started")
        try stream("stream.completed")
        XCTAssertEqual(played, ["8bit_submit", "8bit_complete"])
        XCTAssertEqual(appState.justCompletedSessionId, sessionId)
    }

    // MARK: - Terminal permission prompts

    private func hook(_ payload: [String: Any]) throws -> HookEvent {
        try XCTUnwrap(HookEvent(from: JSONSerialization.data(withJSONObject: payload)))
    }

    private func permissionPrompt(_ sessionId: String, source: String) throws -> HookEvent {
        try hook([
            "hookEventName": "Notification",
            "sessionId": sessionId,
            "notificationType": "permission_prompt",
            "message": "Grok needs your permission to run a command",
            "_source": source,
        ])
    }

    /// Grok CLI has no PermissionRequest hook: its terminal prompt reaches the
    /// island only as `Notification(permission_prompt)`, and nothing else
    /// rings for it. It rings the approval sound, once per prompt.
    func testAGrokPermissionPromptRingsTheApprovalSound() throws {
        let appState = AppState()
        appState.handleEvent(try hook([
            "hookEventName": "PreToolUse", "sessionId": "grok-1", "toolName": "run_terminal_command",
            "toolInput": ["command": "rm -rf build"], "_source": "grok",
        ]))
        played = []

        appState.handleEvent(try permissionPrompt("grok-1", source: "grok"))
        XCTAssertEqual(appState.sessions["grok-1"]?.status, .waitingApproval)
        XCTAssertEqual(played, ["8bit_approval"])

        appState.handleEvent(try permissionPrompt("grok-1", source: "grok"))
        XCTAssertEqual(played, ["8bit_approval"], "a prompt still up does not ring again")
    }

    /// Claude Code's prompt also sends its PermissionRequest, which rings when
    /// it is queued; its Notification stays quiet so the user hears it once.
    func testAClaudePermissionPromptStaysQuiet() throws {
        let appState = AppState()
        appState.handleEvent(try permissionPrompt("claude-1", source: "claude"))
        XCTAssertEqual(appState.sessions["claude-1"]?.status, .waitingApproval)
        XCTAssertEqual(played, [])
    }

    /// Copilot CLI's hooks have no permissionRequest either: its terminal
    /// prompt rings once, and the turn's end lets the card go. From 1.0.111
    /// the prompt's notification is only sent for a prompt someone sees.
    func testACopilotPermissionPromptRingsTheApprovalSound() throws {
        let appState = AppState()
        appState.copilotSessionVersion = { _ in "1.0.111" }
        appState.handleEvent(try hook([
            "hookEventName": "PreToolUse", "sessionId": "copilot-1", "toolName": "bash",
            "toolInput": ["command": "rm -rf build"], "_source": "copilot",
        ]))
        played = []

        appState.handleEvent(try permissionPrompt("copilot-1", source: "copilot"))
        XCTAssertEqual(appState.sessions["copilot-1"]?.status, .waitingApproval)
        XCTAssertEqual(played, ["8bit_approval"])

        // Approved in the terminal: the tool ran.
        appState.handleEvent(try hook([
            "hookEventName": "PostToolUse", "sessionId": "copilot-1", "toolName": "bash", "_source": "copilot",
        ]))
        XCTAssertEqual(appState.sessions["copilot-1"]?.status, .processing)

        appState.handleEvent(try permissionPrompt("copilot-1", source: "copilot"))
        appState.handleEvent(try hook(["hookEventName": "agentStop", "sessionId": "copilot-1", "_source": "copilot"]))
        XCTAssertEqual(appState.sessions["copilot-1"]?.status, .idle)
    }

    /// Copilot delivers the notification asynchronously (1.0.18): one that
    /// lands after the turn ended is no prompt left to answer.
    func testACopilotPromptAfterTheTurnEndedIsIgnored() throws {
        let appState = AppState()
        appState.copilotSessionVersion = { _ in "1.0.119" }
        for name in ["userPromptSubmitted", "PreToolUse", "PostToolUse", "agentStop"] {
            appState.handleEvent(try hook([
                "hookEventName": name, "sessionId": "copilot-2", "toolName": "bash", "_source": "copilot",
            ]))
        }
        XCTAssertEqual(appState.sessions["copilot-2"]?.status, .idle)
        played = []

        appState.handleEvent(try permissionPrompt("copilot-2", source: "copilot"))
        XCTAssertEqual(appState.sessions["copilot-2"]?.status, .idle)
        XCTAssertNil(appState.displayOnlyWaitKind(forSession: "copilot-2"))
        XCTAssertEqual(played, [])

        // Nor does one for a session the island never saw in a turn.
        appState.handleEvent(try permissionPrompt("copilot-unseen", source: "copilot"))
        XCTAssertNil(appState.sessions["copilot-unseen"])
        XCTAssertEqual(played, [])
    }

    /// Before 1.0.111 Copilot also sent the notification for requests that
    /// nobody was asked about (Assisted Permissions approving one; before
    /// 1.0.26 any permission check). The island can't tell those from a
    /// prompt, so it neither shows nor rings for one, and no reminder or
    /// push follows; nor when the session's version can't be read.
    func testAnOlderCopilotsPromptDoesNotRing() throws {
        for version in ["1.0.110", "1.0.26", "1.0.18", "1.0.111-0", "0.0.400", nil] as [String?] {
            let appState = AppState()
            appState.copilotSessionVersion = { _ in version }
            appState.handleEvent(try hook([
                "hookEventName": "PreToolUse", "sessionId": "copilot-3", "toolName": "bash",
                "toolInput": ["command": "ls"], "_source": "copilot",
            ]))
            let before = appState.sessions["copilot-3"]?.status
            played = []

            appState.handleEvent(try permissionPrompt("copilot-3", source: "copilot"))
            let label = version ?? "unknown"
            XCTAssertEqual(appState.sessions["copilot-3"]?.status, before, label)
            XCTAssertNotEqual(appState.sessions["copilot-3"]?.status, .waitingApproval, label)
            XCTAssertNil(appState.displayOnlyWaitKind(forSession: "copilot-3"), label)
            XCTAssertNil(appState.displayOnlyWaitPushContent(forSession: "copilot-3"), label)
            XCTAssertEqual(played, [], label)
        }
    }

    func testCodexCompactionContinuesTheSessionWithoutAnotherStartChime() throws {
        let appState = AppState()
        let id = "codex-compact"
        func send(_ name: String, _ fields: [String: String] = [:]) throws {
            var payload = fields
            payload["hook_event_name"] = name
            payload["session_id"] = id
            payload["_source"] = "codex"
            payload["cwd"] = "/tmp/proj"
            appState.handleEvent(try hook(payload))
        }

        try send("SessionStart", ["source": "startup"])
        try send("UserPromptSubmit", ["prompt": "Keep going"])
        try send("PreCompact", ["trigger": "auto"])
        XCTAssertEqual(appState.sessions[id]?.currentTool, "Compacting")
        try send("PostCompact", ["trigger": "auto"])
        try send("SessionStart", ["source": "compact", "model": "after-compact"])
        XCTAssertEqual(appState.sessions[id]?.model, "after-compact")
        XCTAssertEqual(played, ["8bit_start", "8bit_submit"])
        XCTAssertNil(appState.justCompletedSessionId)

        try send("Stop")
        XCTAssertEqual(played, ["8bit_start", "8bit_submit", "8bit_complete"])
    }

    /// Cline runs TaskStart and then UserPromptSubmit before every run: the
    /// turn chimes once, for the prompt.
    func testAClineTurnChimesOnce() throws {
        let appState = AppState()
        for turn in 1...2 {
            played = []
            for name in ["TaskStart", "UserPromptSubmit"] {
                appState.handleEvent(try hook([
                    "hook_event_name": name, "session_id": "cline-1", "_source": "cline", "cwd": "/tmp/proj",
                    "prompt": "Fix the build",
                ]))
            }
            XCTAssertEqual(played.filter { $0 == "8bit_submit" }.count, 1, "turn \(turn): \(played)")
            XCTAssertEqual(appState.sessions["cline-1"]?.status, .processing)
            appState.handleEvent(try hook(["hook_event_name": "TaskComplete", "session_id": "cline-1", "_source": "cline"]))
        }
    }

    func testOnlyGroksAndCopilotsPromptIsTheirOnlySignal() {
        XCTAssertTrue(AppState.permissionPromptIsTheOnlySignal(source: "grok"))
        XCTAssertTrue(AppState.permissionPromptIsTheOnlySignal(source: "grok-cli"))
        XCTAssertTrue(AppState.permissionPromptIsTheOnlySignal(source: "copilot"))
        for source in [nil, "claude", "codebuddy", "qoder", "cursor", "codex"] {
            XCTAssertFalse(AppState.permissionPromptIsTheOnlySignal(source: source), source ?? "nil")
        }
    }
}
