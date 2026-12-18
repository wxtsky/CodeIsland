import XCTest
@testable import CodeIslandCore

/// The hooks MiniMax Code's desktop app (Dec 2026) sends a Claude-format
/// plugin for a background task: its start and end under the parent's
/// session id, everything between under the child's own.
final class MinimaxTaskSubsessionTests: XCTestCase {
    private var sessions: [String: SessionSnapshot] = [:]

    private func send(_ name: String, _ session: String, _ fields: [String: Any] = [:]) {
        var raw: [String: Any] = ["hook_event_name": name, "session_id": session, "_source": "minimax", "cwd": "/p"]
        raw.merge(fields) { $1 }
        let context = StubSubsessionContext(cards: sessions)
        if let link = SubsessionRouter.link(in: raw, context: context) {
            _ = SubsessionRouter.route(&raw, link: link, mode: .separate, cards: sessions, isBlockingRequest: { false })
        }
        _ = reduceEvent(sessions: &sessions, event: HookEvent(json: raw)!, maxHistory: 10)
    }

    private func startTask() {
        send("SessionStart", "parent", ["source": "startup"])
        send("UserPromptSubmit", "parent", ["prompt": "go"])
        send("SubagentStart", "parent", ["agent_id": "child", "agent_type": "worker"])
        send("PreToolUse", "child", ["agent_id": "child", "agent_type": "worker", "tool_name": "Bash", "tool_use_id": "1"])
    }

    private func endTask() {
        send("SubagentStop", "parent", ["agent_id": "child", "agent_type": "worker", "last_assistant_message": "done"])
        send("Stop", "parent", ["last_assistant_message": "done"])
    }

    func testTaskStaysOnItsParentsCardAndEndsThere() {
        startTask()
        XCTAssertEqual(Set(sessions.keys), ["parent"])
        XCTAssertEqual(sessions["parent"]?.subagents["child"]?.status, .running)
        endTask()
        XCTAssertEqual(sessions["parent"]?.status, .idle)
        XCTAssertEqual(sessions["parent"]?.subagents.isEmpty, true)
    }

    func testParentStaysActiveWhileABackgroundTaskRuns() {
        startTask()
        send("Stop", "parent")
        XCTAssertEqual(sessions["parent"]?.status, .running)
        endTask()
        XCTAssertEqual(sessions["parent"]?.status, .idle)
    }

    /// A prompt steered into a task and a compaction inside it name no agent.
    func testPromptAndCompactionInsideATaskStayOnItsRow() {
        startTask()
        send("UserPromptSubmit", "child", ["prompt": "one more thing"])
        send("PreCompact", "child", ["trigger": "auto"])
        send("PostCompact", "child", ["trigger": "auto"])
        send("SessionStart", "child", ["source": "compact"])
        XCTAssertEqual(Set(sessions.keys), ["parent"])
        XCTAssertEqual(sessions["parent"]?.lastUserPrompt, "go")
        endTask()
        XCTAssertEqual(sessions["parent"]?.status, .idle)
    }

    func testTaskOutlivesItsParentsCompaction() {
        startTask()
        send("SessionStart", "parent", ["source": "compact"])
        send("PreToolUse", "child", ["agent_id": "child", "tool_name": "Read", "tool_use_id": "2"])
        XCTAssertEqual(Set(sessions.keys), ["parent"])
        endTask()
        XCTAssertEqual(sessions["parent"]?.status, .idle)
    }

    /// A finished task given another turn: plain prompt and Stop, no SubagentStart.
    func testLaterTurnOfAFinishedTaskEnds() {
        startTask()
        endTask()
        send("UserPromptSubmit", "child", ["prompt": "again"])
        XCTAssertEqual(Set(sessions.keys), ["parent"])
        XCTAssertEqual(sessions["parent"]?.status, .running)
        send("Stop", "child")
        XCTAssertEqual(sessions["parent"]?.subagents.isEmpty, true)
    }

    /// A task spawned by a task is filed under that task's session id.
    func testNestedTaskJoinsTheSameCard() {
        startTask()
        send("SubagentStart", "child", ["agent_id": "grandchild", "agent_type": "worker"])
        send("PreToolUse", "grandchild", ["agent_id": "grandchild", "tool_name": "Bash", "tool_use_id": "3"])
        XCTAssertEqual(Set(sessions.keys), ["parent"])
        send("SubagentStop", "child", ["agent_id": "grandchild"])
        endTask()
        XCTAssertEqual(sessions["parent"]?.status, .idle)
    }

    /// CodeIsland started mid-task: no card names the child.
    func testTaskWithoutAKnownParentIsItsOwnCard() {
        send("PreToolUse", "child", ["agent_id": "child", "tool_name": "Bash", "tool_use_id": "1"])
        XCTAssertEqual(sessions["child"]?.subagents.isEmpty, true)
        XCTAssertEqual(sessions["child"]?.status, .running)
        send("Stop", "child")
        XCTAssertEqual(sessions["child"]?.status, .idle)
    }

    func testOtherAgentsAreUntouched() {
        sessions["parent"] = subsessionCard(source: "claude")
        sessions["parent"]?.subagents["child"] = SubagentState(agentId: "child", agentType: "x")
        let raw: [String: Any] = ["hook_event_name": "PreToolUse", "session_id": "child", "agent_id": "child", "_source": "claude"]
        XCTAssertNil(MinimaxTaskSubsession.link(in: raw, context: StubSubsessionContext(cards: sessions)))
        XCTAssertEqual(HookEvent(json: raw)?.agentId, "child")
    }
}
