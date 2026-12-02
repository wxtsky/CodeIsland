import XCTest
@testable import CodeIsland
@testable import CodeIslandCore

/// DeepSeek Harness asks for approval through its `approval/request` seam;
/// the dsh-island plugin answers it by sending the island a PermissionRequest
/// and waiting for the decision. These follow the events that plugin writes,
/// field for field (dsh-island 0.6, src/index.ts).
@MainActor
final class DshApprovalTests: XCTestCase {
    private func event(_ payload: [String: Any]) throws -> HookEvent {
        try XCTUnwrap(HookEvent(from: JSONSerialization.data(withJSONObject: payload)))
    }

    /// A tool step: the agent's id as both session and agent, the call id,
    /// the arguments.
    private func toolStep(agent: String, call: String, command: String) throws -> HookEvent {
        try event([
            "hook_event_name": "PreToolUse",
            "session_id": agent,
            "agent_id": agent,
            "tool_name": "bash",
            "tool_use_id": call,
            "tool_input": ["command": command],
            "cwd": "/Users/u/project",
            "_source": "dsh",
        ])
    }

    /// The approval DSH asks next for that call: a name, a call id and a
    /// reason, but no arguments — DSH's approval request carries none.
    private func approvalRequest(agent: String, call: String, input: [String: Any]? = nil) throws -> HookEvent {
        var payload: [String: Any] = [
            "hook_event_name": "PermissionRequest",
            "session_id": agent,
            "agent_id": agent,
            "tool_name": "bash",
            "tool_use_id": call,
            "question": "bash needs approval",
            "cwd": "/Users/u/project",
            "_source": "dsh",
        ]
        payload["tool_input"] = input
        return try event(payload)
    }

    /// How the plugin reads the island's answer (parseDecision): the
    /// `behavior` under `hookSpecificOutput.decision` or `decision`.
    private func pluginDecision(_ data: Data) -> String? {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        let output = json["hookSpecificOutput"] as? [String: Any]
        let decision = (output?["decision"] ?? json["decision"]) as? [String: Any]
        switch (decision?["behavior"] as? String)?.lowercased() {
        case "allow", "always": return "allow"
        case "deny": return "deny"
        default: return nil
        }
    }

    /// The plugin names the agent itself in `agent_id`: that is the card's own
    /// conversation, not a subagent under it.
    func testTheAgentsOwnIdIsNotASubagent() throws {
        let step = try toolStep(agent: "agent-1", call: "call-1", command: "make test")
        XCTAssertNil(step.agentId)

        var sessions: [String: SessionSnapshot] = [:]
        _ = reduceEvent(sessions: &sessions, event: step, maxHistory: 20)
        let session = try XCTUnwrap(sessions["agent-1"])
        XCTAssertTrue(session.subagents.isEmpty)
        XCTAssertNotNil(session.currentTool)
    }
}
