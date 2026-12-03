import XCTest
@testable import CodeIslandCore

/// Kimi Code CLI sends UserPromptSubmit.prompt as a content-part array, not a
/// string, and reports its approval prompts, interrupts and failed turns with
/// hooks of its own (MoonshotAI/kimi-code agent-core-v2 externalHooks).
final class KimiHookPayloadTests: XCTestCase {
    private func apply(_ payload: [String: Any], to sessions: inout [String: SessionSnapshot]) throws -> [SideEffect] {
        let data = try JSONSerialization.data(withJSONObject: payload)
        let event = try XCTUnwrap(HookEvent(from: data))
        return reduceEvent(sessions: &sessions, event: event, maxHistory: 20)
    }

    func testKimiUserPromptSubmitContentPartArrayBecomesChatText() throws {
        let sessionId = "session_kimi_prompt_array"
        var sessions: [String: SessionSnapshot] = [:]

        _ = try apply([
            "hook_event_name": "UserPromptSubmit",
            "session_id": sessionId,
            "_source": "kimi",
            "cwd": "/Users/dev/Code",
            "prompt": [
                ["type": "text", "text": "Optimize the node parameter menu"],
            ],
        ], to: &sessions)

        let session = try XCTUnwrap(sessions[sessionId])
        XCTAssertEqual(session.status, .processing)
        XCTAssertEqual(session.lastUserPrompt, "Optimize the node parameter menu")
        XCTAssertEqual(session.recentMessages.last?.isUser, true)
        XCTAssertEqual(session.recentMessages.last?.text, "Optimize the node parameter menu")
    }

    func testKimiUserPromptSubmitJoinsMultipleTextParts() throws {
        let sessionId = "session_kimi_prompt_multi"
        var sessions: [String: SessionSnapshot] = [:]

        _ = try apply([
            "hook_event_name": "UserPromptSubmit",
            "session_id": sessionId,
            "_source": "kimi",
            "prompt": [
                ["type": "text", "text": "Hello "],
                ["type": "text", "text": "world"],
                ["type": "image", "url": "https://example.com/a.png"],
            ],
        ], to: &sessions)

        let session = try XCTUnwrap(sessions[sessionId])
        XCTAssertEqual(session.lastUserPrompt, "Hello world")
    }

    // MARK: - Kimi Code's own hooks

    private func kimiPrompt(_ event: String, _ sessionId: String, call: String, command: String, extra: [String: Any] = [:]) -> [String: Any] {
        var payload: [String: Any] = [
            "hook_event_name": event,
            "session_id": sessionId,
            "cwd": "/Users/dev/app",
            "session_title": "Clean up",
            "id": "approval_\(call)",
            "agent_id": "main",
            "turn_id": 3,
            "tool_call_id": call,
            "tool_name": "Shell",
            "action": "Run a shell command",
            "display": ["kind": "command", "command": command],
            "tool_input": ["command": command],
            "_source": "kimi",
        ]
        payload.merge(extra) { _, new in new }
        return payload
    }

    private func sounds(_ effects: [SideEffect]) -> [String] {
        effects.compactMap { if case .playSound(let name) = $0 { return name } else { return nil } }
    }

    /// Kimi Code reports the approval prompt it shows in its terminal
    /// (PermissionRequest) and its answer (PermissionResult); neither waits
    /// for the island. The card waits on the prompt, display-only, and runs
    /// the call once it was allowed.
    func testKimiPromptWaitsUntilItsAnswer() throws {
        let sessionId = "kimi-prompt"
        var sessions: [String: SessionSnapshot] = [:]
        _ = try apply(["hook_event_name": "UserPromptSubmit", "session_id": sessionId, "_source": "kimi", "prompt": "clean"], to: &sessions)

        let asked = try apply(kimiPrompt("PermissionRequest", sessionId, call: "call_1", command: "rm -rf build"), to: &sessions)
        var session = try XCTUnwrap(sessions[sessionId])
        XCTAssertEqual(session.status, .waitingApproval)
        XCTAssertEqual(session.currentTool, "Shell")
        XCTAssertEqual(session.toolDescription, "rm -rf build")
        XCTAssertEqual(session.reportedApprovals.map(\.id), ["call_1"])
        XCTAssertTrue(session.subagents.isEmpty, "the agent_id \"main\" is the conversation itself")
        XCTAssertEqual(sounds(asked), [], "the wait rings as it begins (AppState), not with the hook")

        let answered = try apply(kimiPrompt("PermissionResult", sessionId, call: "call_1", command: "rm -rf build", extra: ["decision": "approved"]), to: &sessions)
        session = try XCTUnwrap(sessions[sessionId])
        XCTAssertEqual(session.status, .running)
        XCTAssertEqual(session.currentTool, "Shell")
        XCTAssertEqual(session.toolDescription, "rm -rf build")
        XCTAssertTrue(session.reportedApprovals.isEmpty)
        XCTAssertFalse(sounds(answered).contains("PermissionRequest"), "nor does its answer ring the approval cue")
    }

    func testKimiPromptTurnedDownLeavesTheTurnGoing() throws {
        let sessionId = "kimi-rejected"
        var sessions: [String: SessionSnapshot] = [:]
        _ = try apply(kimiPrompt("PermissionRequest", sessionId, call: "call_1", command: "rm -rf build"), to: &sessions)
        _ = try apply(kimiPrompt("PermissionResult", sessionId, call: "call_1", command: "rm -rf build", extra: ["decision": "rejected"]), to: &sessions)
        let session = try XCTUnwrap(sessions[sessionId])
        XCTAssertEqual(session.status, .processing)
        XCTAssertNil(session.currentTool)
        XCTAssertNil(session.toolDescription)
    }

    /// Two calls of one step can each ask; the first answer leaves the
    /// second prompt up.
    func testKimiSecondPromptKeepsTheWait() throws {
        let sessionId = "kimi-two-prompts"
        var sessions: [String: SessionSnapshot] = [:]
        _ = try apply(kimiPrompt("PermissionRequest", sessionId, call: "call_1", command: "rm -rf build"), to: &sessions)
        _ = try apply(kimiPrompt("PermissionRequest", sessionId, call: "call_2", command: "git push"), to: &sessions)
        _ = try apply(kimiPrompt("PermissionResult", sessionId, call: "call_1", command: "rm -rf build", extra: ["decision": "approved"]), to: &sessions)
        var session = try XCTUnwrap(sessions[sessionId])
        XCTAssertEqual(session.status, .waitingApproval)
        XCTAssertEqual(session.toolDescription, "git push")
        XCTAssertEqual(session.reportedApprovals.map(\.id), ["call_2"])

        _ = try apply(kimiPrompt("PermissionResult", sessionId, call: "call_2", command: "git push", extra: ["decision": "approved"]), to: &sessions)
        session = try XCTUnwrap(sessions[sessionId])
        XCTAssertEqual(session.status, .running)
        XCTAssertEqual(session.toolDescription, "git push")
    }

    /// A prompt goes with its turn: one never heard answered (its
    /// PermissionResult hook failed) does not outlive the Stop.
    func testKimiPromptEndsWithItsTurn() throws {
        let sessionId = "kimi-prompt-stop"
        var sessions: [String: SessionSnapshot] = [:]
        _ = try apply(kimiPrompt("PermissionRequest", sessionId, call: "call_1", command: "rm -rf build"), to: &sessions)
        _ = try apply(["hook_event_name": "Stop", "session_id": sessionId, "_source": "kimi"], to: &sessions)
        XCTAssertEqual(sessions[sessionId]?.reportedApprovals, [])
    }

    /// Every other agent's PermissionRequest is queued by the app, which the
    /// reducer never sees; nor does it read another agent's PermissionResult.
    func testOnlyKimiPromptsAreReduced() throws {
        var sessions: [String: SessionSnapshot] = [:]
        _ = try apply(["hook_event_name": "UserPromptSubmit", "session_id": "claude-1", "_source": "claude", "prompt": "go"], to: &sessions)
        _ = try apply(["hook_event_name": "PermissionRequest", "session_id": "claude-1", "_source": "claude", "tool_name": "Bash"], to: &sessions)
        XCTAssertEqual(sessions["claude-1"]?.status, .processing)
        XCTAssertEqual(sessions["claude-1"]?.reportedApprovals, [])

        let claude = try XCTUnwrap(HookEvent(from: JSONSerialization.data(withJSONObject: [
            "hook_event_name": "PermissionRequest", "session_id": "c", "_source": "claude", "agent_id": "a1",
        ])))
        XCTAssertFalse(DisplayOnlyWait.reportsPrompt(claude))
        XCTAssertEqual(claude.agentId, "a1", "Claude Code's agent_id still names a subagent")
        let kimi = try XCTUnwrap(HookEvent(from: JSONSerialization.data(withJSONObject: kimiPrompt("PermissionRequest", "k", call: "c1", command: "ls"))))
        XCTAssertTrue(DisplayOnlyWait.reportsPrompt(kimi))
        XCTAssertNil(kimi.agentId)
        XCTAssertTrue(HookEventFacts(event: kimi).askedElsewhere)
        XCTAssertFalse(HookEventFacts(event: claude).askedElsewhere)
    }

    /// The bridge neither holds Kimi's prompt nor prints an answer for it.
    func testBridgeDoesNotHoldAKimiPrompt() throws {
        var intake = try XCTUnwrap(HookIntake(
            stdin: kimiPrompt("PermissionRequest", "k", call: "c1", command: "ls"),
            facts: HookIntake.Facts(sourceTag: "kimi", parentPID: 1234)
        ))
        intake.addTerminalContext()
        XCTAssertTrue(intake.isPermission)
        XCTAssertFalse(intake.waitsForAnswer)
        XCTAssertNil(intake.stdout(forAnswer: Data("{}".utf8)))

        let claude = try XCTUnwrap(HookIntake(
            stdin: ["hook_event_name": "PermissionRequest", "session_id": "c", "tool_name": "Bash"],
            facts: HookIntake.Facts(sourceTag: "claude", parentPID: 1234)
        ))
        XCTAssertTrue(claude.waitsForAnswer)
    }

    /// Esc ends a Kimi Code turn with Interrupt in place of Stop: over, no
    /// chime, its card still pops.
    func testKimiInterruptEndsTheTurnWithoutAChime() throws {
        let sessionId = "kimi-interrupt"
        var sessions: [String: SessionSnapshot] = [:]
        _ = try apply(["hook_event_name": "UserPromptSubmit", "session_id": sessionId, "_source": "kimi", "prompt": "go"], to: &sessions)
        let effects = try apply([
            "hook_event_name": "Interrupt", "session_id": sessionId, "_source": "kimi", "turn_id": 3, "reason": "cancelled",
        ], to: &sessions)
        let session = try XCTUnwrap(sessions[sessionId])
        XCTAssertEqual(session.status, .idle)
        XCTAssertTrue(session.interrupted)
        XCTAssertEqual(sounds(effects), [])
        XCTAssertTrue(effects.contains(.enqueueCompletion(sessionId: sessionId)))
    }

    /// A Kimi Code turn that died on an error: the error sound, and the
    /// error's own type and message for the push.
    func testKimiStopFailureIsAFailedTurn() throws {
        let sessionId = "kimi-failed"
        var sessions: [String: SessionSnapshot] = [:]
        _ = try apply(["hook_event_name": "UserPromptSubmit", "session_id": sessionId, "_source": "kimi", "prompt": "go"], to: &sessions)
        let payload: [String: Any] = [
            "hook_event_name": "StopFailure", "session_id": sessionId, "_source": "kimi",
            "error_type": "APIStatusError", "error_message": "429 Too Many Requests",
        ]
        let effects = try apply(payload, to: &sessions)
        XCTAssertEqual(sessions[sessionId]?.status, .idle)
        XCTAssertEqual(sounds(effects), [EventSoundRouting.turnFailed])
        let event = try XCTUnwrap(HookEvent(from: JSONSerialization.data(withJSONObject: payload)))
        XCTAssertEqual(
            HookEventFacts(event: event).turnError,
            PushSessionError(type: "APIStatusError", detail: "429 Too Many Requests")
        )
    }

    func testPlainStringPromptStillWorks() throws {
        let sessionId = "session_plain_prompt"
        var sessions: [String: SessionSnapshot] = [:]

        _ = try apply([
            "hook_event_name": "UserPromptSubmit",
            "session_id": sessionId,
            "_source": "claude",
            "prompt": "Keep string prompts working",
        ], to: &sessions)

        XCTAssertEqual(sessions[sessionId]?.lastUserPrompt, "Keep string prompts working")
    }
}
