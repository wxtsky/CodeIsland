import XCTest
@testable import CodeIslandCore

/// Cline's hooks in both shapes (`ClineHookPayload`): the VS Code
/// extension's, and the SDK's that the `cline` CLI and the desktop app send
/// (cline/cline sdk/packages/core/src/hooks/hook-file-hooks.ts). The SDK's
/// were dropped: their event names (`agent_start`, `tool_call`, …) meant
/// nothing to the island, and the `agent_id` on every one of them filed the
/// session's own steps under a subagent.
final class ClineHookPayloadTests: XCTestCase {
    private let session = "1764756000000_a1b2c"

    /// An SDK hook's stdin as the CLI writes it for the session's own agent.
    private func sdk(_ hookName: String, _ extra: [String: Any] = [:]) -> [String: Any] {
        var payload: [String: Any] = [
            "clineVersion": "3.0.76",
            "hookName": hookName,
            "timestamp": "2026-12-03T10:00:00.000Z",
            "taskId": "conv_1764756000000_k3j2h1x",
            "sessionContext": ["rootSessionId": session],
            "workspaceRoots": ["/Users/u/project"],
            "userId": "u",
            "agent_id": "agent_lead",
            "parent_agent_id": NSNull(),
        ]
        payload.merge(extra) { _, new in new }
        return payload
    }

    private func intake(_ stdin: [String: Any], file: StaticString = #filePath, line: UInt = #line) throws -> [String: Any] {
        try XCTUnwrap(HookIntake(stdin: stdin, facts: HookIntake.Facts(sourceTag: "cline", parentPID: 4321)), file: file, line: line).payload
    }

    private func hookEvent(_ payload: [String: Any], file: StaticString = #filePath, line: UInt = #line) throws -> HookEvent {
        let data = try JSONSerialization.data(withJSONObject: payload)
        return try XCTUnwrap(HookEvent(from: data), file: file, line: line)
    }

    @discardableResult
    private func reduce(_ payload: [String: Any], _ sessions: inout [String: SessionSnapshot]) throws -> HookEventReduction {
        reduceHookEvent(sessions: &sessions, event: try hookEvent(payload), maxHistory: 20)
    }

    // MARK: - Intake

    func testSDKEventsGoByTheirHookFilesNames() throws {
        let expected = [
            "agent_start": "TaskStart",
            "agent_resume": "TaskResume",
            "prompt_submit": "UserPromptSubmit",
            "tool_call": "PreToolUse",
            "tool_result": "PostToolUse",
            "agent_end": "TaskComplete",
            "agent_abort": "TaskCancel",
            "agent_error": "TaskError",
            "session_shutdown": "SessionShutdown",
        ]
        for (hookName, event) in expected {
            let payload = try intake(sdk(hookName))
            XCTAssertEqual(payload["hook_event_name"] as? String, event, hookName)
            XCTAssertEqual(payload["session_id"] as? String, session, hookName)
            XCTAssertEqual(payload["_source"] as? String, "cline", hookName)
            XCTAssertNil(payload[DeclaredSubsession.parentKey], hookName)
            XCTAssertEqual(payload["_ppid"] as? Int, 0, hookName)
        }
    }

    func testSDKToolPromptAndReplyReachTheCard() throws {
        let call = try intake(sdk("tool_call", [
            "iteration": 1,
            "tool_call": ["id": "toolu_1", "name": "run_commands", "input": ["commands": ["ls -la"]]],
            "preToolUse": ["toolName": "run_commands", "parameters": ["commands": "[\"ls -la\"]"]],
        ]))
        XCTAssertEqual(call["tool_name"] as? String, "run_commands")
        XCTAssertEqual(call["tool_input"] as? [String: String], ["commands": "[\"ls -la\"]"])

        let prompt = try intake(sdk("prompt_submit", [
            "userPromptSubmit": ["prompt": "<user_input mode=\"act\">fix the login bug</user_input>", "attachments": []],
        ]))
        XCTAssertEqual(prompt["prompt"] as? String, "fix the login bug")

        let end = try intake(sdk("agent_end", [
            "iteration": 3,
            "turn": ["outputText": "Fixed the login bug.", "status": "completed"],
            "taskComplete": ["taskMetadata": [:]],
        ]))
        XCTAssertEqual(end["last_assistant_message"] as? String, "Fixed the login bug.")
    }

    /// A subagent's run ending is not the session's: as the session's own
    /// event it would idle the card while the session still works. It gets
    /// its own conversation's card, filed under the session's.
    func testASubagentsEventsGoToItsOwnCardUnderTheSession() throws {
        let payload = try intake(sdk("agent_end", [
            "taskId": "conv_child",
            "agent_id": "agent_child",
            "parent_agent_id": "agent_lead",
        ]))
        XCTAssertEqual(payload["session_id"] as? String, "conv_child")
        XCTAssertEqual(payload[DeclaredSubsession.parentKey] as? String, session)
    }

    /// The extension names only the task, in its own event names: as before.
    func testTheExtensionsShapeIsReadAsBefore() throws {
        let payload = try intake([
            "clineVersion": "4.1.28",
            "hookName": "UserPromptSubmit",
            "timestamp": "1764756000000",
            "taskId": "conv_1764756000000_ext",
            "workspaceRoots": ["/Users/u/project"],
            "userId": "u",
            "userPromptSubmit": ["prompt": "add a test", "attachments": []],
        ])
        XCTAssertEqual(payload["hook_event_name"] as? String, "UserPromptSubmit")
        XCTAssertEqual(payload["session_id"] as? String, "conv_1764756000000_ext")
        XCTAssertEqual(payload["prompt"] as? String, "add a test")
        XCTAssertNil(payload[DeclaredSubsession.parentKey])
    }

    func testDisplayPromptUnwrapsWhatTheSDKAddsForTheModel() {
        XCTAssertEqual(ClineHookPayload.displayPrompt("plain text"), "plain text")
        XCTAssertEqual(ClineHookPayload.displayPrompt("<user_input mode=\"plan\">\n  plan it\n</user_input>"), "plan it")
        XCTAssertEqual(
            ClineHookPayload.displayPrompt("<mode_notice>The user switched from plan mode to act mode before sending this message.</mode_notice><user_input mode=\"act\">go</user_input>"),
            "go"
        )
        XCTAssertEqual(ClineHookPayload.displayPrompt("<user_command slash=\"review\">the diff</user_command>"), "/review the diff")
        XCTAssertEqual(ClineHookPayload.displayPrompt("<user_command slash=\"compact\"></user_command>"), "/compact")
    }

    // MARK: - Reducer

    /// TaskStart runs before every run, a follow-up's too. As a SessionStart
    /// it rebuilt the card each turn and dropped what it showed.
    func testTaskStartIsANewTurnNotANewSession() throws {
        var sessions: [String: SessionSnapshot] = [:]
        try reduce(["hook_event_name": "TaskStart", "session_id": "s", "_source": "cline"], &sessions)
        try reduce(["hook_event_name": "UserPromptSubmit", "session_id": "s", "_source": "cline", "prompt": "first"], &sessions)
        try reduce(["hook_event_name": "TaskComplete", "session_id": "s", "_source": "cline", "last_assistant_message": "done"], &sessions)
        XCTAssertEqual(sessions["s"]?.status, .idle)
        XCTAssertEqual(sessions["s"]?.taskRoundEnded, true)

        let next = try reduce(["hook_event_name": "TaskStart", "session_id": "s", "_source": "cline"], &sessions)
        XCTAssertTrue(next.facts.appliedToSession)
        XCTAssertEqual(sessions["s"]?.status, .processing)
        XCTAssertEqual(sessions["s"]?.taskRoundEnded, false)
        XCTAssertEqual(sessions["s"]?.recentMessages.map(\.text), ["first", "done"])
    }

    /// Every SDK hook names the agent that ran it, the session's own agent
    /// included: none of them is a subagent's.
    func testTheSessionsOwnAgentIdFilesNothingUnderASubagent() throws {
        var sessions: [String: SessionSnapshot] = [:]
        try reduce(["hook_event_name": "TaskStart", "session_id": "s", "_source": "cline", "agent_id": "agent_lead"], &sessions)
        let tool = try reduce([
            "hook_event_name": "PreToolUse", "session_id": "s", "_source": "cline", "agent_id": "agent_lead",
            "tool_name": "read_files", "tool_input": ["files": "a.swift"],
        ], &sessions)
        XCTAssertTrue(tool.facts.appliedToSession)
        XCTAssertEqual(sessions["s"]?.status, .running)
        XCTAssertNotNil(sessions["s"]?.currentTool)
        XCTAssertTrue(sessions["s"]?.subagents.isEmpty ?? false)
    }

    func testTaskErrorEndsTheRoundAsAFailedTurn() throws {
        var sessions: [String: SessionSnapshot] = [:]
        try reduce(["hook_event_name": "TaskStart", "session_id": "s", "_source": "cline"], &sessions)
        let error = try reduce([
            "hook_event_name": "TaskError", "session_id": "s", "_source": "cline",
            "error": ["name": "APIError", "message": "429 rate limit", "stack": "at …"],
        ], &sessions)
        XCTAssertTrue(error.facts.endedTurn)
        XCTAssertEqual(error.facts.turnError, PushSessionError(type: "APIError", detail: "429 rate limit"))
        XCTAssertEqual(
            EventSoundRouting.soundEvent(rawEventName: "TaskError", normalizedEventName: error.facts.eventName),
            EventSoundRouting.turnFailed
        )
        XCTAssertEqual(sessions["s"]?.status, .idle)
        XCTAssertEqual(sessions["s"]?.interrupted, false)
        XCTAssertEqual(sessions["s"]?.taskRoundEnded, true)
    }

    /// The CLI runs SessionShutdown right after TaskCancel when the user stops
    /// a run, in either order on arrival: one stopped round either way.
    func testSessionShutdownEndsTheRoundAsStopped() throws {
        for order in [["SessionShutdown", "TaskCancel"], ["TaskCancel", "SessionShutdown"]] {
            var sessions: [String: SessionSnapshot] = [:]
            try reduce(["hook_event_name": "TaskStart", "session_id": "s", "_source": "cline"], &sessions)
            let first = try reduce(["hook_event_name": order[0], "session_id": "s", "_source": "cline", "reason": "aborted"], &sessions)
            XCTAssertTrue(first.facts.endedTurn, order[0])
            let second = try reduce(["hook_event_name": order[1], "session_id": "s", "_source": "cline", "reason": "aborted"], &sessions)
            XCTAssertFalse(second.facts.appliedToSession, order[1])
            XCTAssertFalse(second.facts.endedTurn, order[1])
            XCTAssertEqual(sessions["s"]?.status, .idle)
            XCTAssertEqual(sessions["s"]?.interrupted, true)
        }
    }
}
