import XCTest
@testable import CodeIslandCore

/// Copilot CLI's camelCase hooks, as CodeIsland installs them (stdin shapes from
/// docs.github.com/en/copilot/reference/hooks-reference).
final class CopilotHookPayloadTests: XCTestCase {
    private var sessions: [String: SessionSnapshot] = [:]

    private func intake(_ stdin: [String: Any], event: String, file: StaticString = #filePath, line: UInt = #line) throws -> [String: Any] {
        try XCTUnwrap(
            HookIntake(stdin: stdin, facts: HookIntake.Facts(sourceTag: "copilot", eventTag: event, parentPID: 4321)),
            file: file, line: line
        ).payload
    }

    private func reduce(_ payload: [String: Any], file: StaticString = #filePath, line: UInt = #line) throws {
        let event = try XCTUnwrap(HookEvent(from: JSONSerialization.data(withJSONObject: payload)), file: file, line: line)
        _ = reduceEvent(sessions: &sessions, event: event, maxHistory: 10)
    }

    private let base: [String: Any] = ["sessionId": "c0p1", "timestamp": 1_796_000_000_000, "cwd": "/Users/u/app"]

    private func stdin(_ fields: [String: Any]) -> [String: Any] {
        base.merging(fields) { _, new in new }
    }

    func testAgentStopEndsTheTurn() throws {
        let payload = try intake(stdin([
            "transcriptPath": "/Users/u/.copilot/session-state/c0p1/events.jsonl",
            "stopReason": "end_turn", "stop_hook_active": false,
        ]), event: "agentStop")
        XCTAssertEqual(payload["hook_event_name"] as? String, "agentStop")
        XCTAssertEqual(payload["session_id"] as? String, "c0p1")
        XCTAssertEqual(EventNormalizer.normalize("agentStop"), "Stop")

        try reduce(try intake(stdin(["prompt": "Clean the build"]), event: "userPromptSubmitted"))
        XCTAssertEqual(sessions["c0p1"]?.status, .processing)
        try reduce(payload)
        XCTAssertEqual(sessions["c0p1"]?.status, .idle)
    }

    /// The notification hook names its own event, and the prompt's type rides
    /// along in snake_case even in the camelCase payload. The approval is the
    /// terminal's: the card waits display-only (AppState lets it go when the
    /// turn moves on; AttentionWiringTests).
    func testATerminalPermissionPromptWaitsDisplayOnly() throws {
        let prompt = try intake(stdin([
            "hook_event_name": "Notification", "title": "Permission needed",
            "message": "Copilot wants to run: rm -rf build", "notification_type": "permission_prompt",
        ]), event: "notification")
        XCTAssertEqual(prompt["hook_event_name"] as? String, "Notification")
        XCTAssertEqual(prompt["session_id"] as? String, "c0p1")

        try reduce(try intake(stdin(["prompt": "Clean the build"]), event: "userPromptSubmitted"))
        try reduce(try intake(stdin(["toolName": "bash", "toolArgs": #"{"command":"rm -rf build"}"#]), event: "preToolUse"))
        try reduce(prompt)
        XCTAssertEqual(sessions["c0p1"]?.status, .waitingApproval)
    }

    /// Other notifications (a background shell finishing, a subagent going
    /// idle) don't make the card wait.
    func testOtherNotificationsDontWait() throws {
        try reduce(try intake(stdin(["prompt": "Clean the build"]), event: "userPromptSubmitted"))
        try reduce(try intake(stdin([
            "hook_event_name": "Notification", "title": "Shell completed",
            "message": "npm test finished", "notification_type": "shell_completed",
        ]), event: "notification"))
        XCTAssertEqual(sessions["c0p1"]?.status, .processing)
    }
}
