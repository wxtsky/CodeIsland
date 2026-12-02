import XCTest
@testable import CodeIslandCore

final class KeepAwakePolicyTests: XCTestCase {
    private func session(_ status: AgentStatus) -> SessionSnapshot {
        var value = SessionSnapshot()
        value.status = status
        return value
    }

    func testOnlyThinkingAndToolUseCountAsWork() {
        XCTAssertTrue(KeepAwakePolicy.isWorking(.running))
        XCTAssertTrue(KeepAwakePolicy.isWorking(.processing))
        for status in [AgentStatus.idle, .waitingApproval, .waitingQuestion] {
            XCTAssertFalse(KeepAwakePolicy.isWorking(status), "\(status)")
        }
    }

    func testWaitingForUserDoesNotKeepAwake() {
        let sessions = [
            "question": session(.waitingQuestion),
            "approval": session(.waitingApproval),
        ]
        XCTAssertFalse(KeepAwakePolicy.isAgentWorking(sessions: sessions))
    }

    func testThinkingOrRunningSessionKeepsAwake() {
        XCTAssertTrue(KeepAwakePolicy.isAgentWorking(sessions: ["a": session(.processing)]))
        XCTAssertTrue(KeepAwakePolicy.isAgentWorking(sessions: ["a": session(.running)]))
    }

    func testActiveSubagentKeepsAwakeWhenParentIsIdle() {
        var parent = session(.idle)
        var child = SubagentState(agentId: "worker", agentType: "test")
        child.status = .running
        parent.subagents[child.agentId] = child
        XCTAssertTrue(KeepAwakePolicy.isAgentWorking(sessions: ["parent": parent]))

        child.status = .waitingQuestion
        parent.subagents[child.agentId] = child
        XCTAssertFalse(KeepAwakePolicy.isAgentWorking(sessions: ["parent": parent]))
    }

    /// A remote session's agent runs on its own host, and its card is never
    /// settled here by a timeout: one whose agent died without a Stop — or a
    /// host that sent a prompt and nothing after it — read "working" for as
    /// long as the tunnel lived, and held this Mac awake all that time.
    func testARemoteSessionNeverKeepsThisMacAwake() {
        var remote = session(.processing)
        remote.remoteHostId = "devbox"
        XCTAssertFalse(KeepAwakePolicy.isAgentWorking(sessions: ["remote:devbox:a": remote]))

        var child = SubagentState(agentId: "worker", agentType: "test")
        child.status = .running
        var remoteParent = session(.idle)
        remoteParent.remoteHostId = "devbox"
        remoteParent.subagents[child.agentId] = child
        XCTAssertFalse(KeepAwakePolicy.isAgentWorking(sessions: ["remote:devbox:b": remoteParent]))

        // An agent on this Mac working beside it still does.
        XCTAssertTrue(KeepAwakePolicy.isAgentWorking(sessions: [
            "remote:devbox:a": remote,
            "local": session(.running),
        ]))
    }

    func testModeChoosesWhichIdleSleepToPrevent() {
        XCTAssertEqual(KeepAwakePolicy.activity(isWorking: false, mode: .systemAndDisplay), .none)
        XCTAssertEqual(KeepAwakePolicy.activity(isWorking: true, mode: .off), .none)
        XCTAssertEqual(
            KeepAwakePolicy.activity(isWorking: true, mode: .system),
            KeepAwakeActivity(keepsSystemAwake: true, keepsDisplayAwake: false)
        )
        XCTAssertEqual(
            KeepAwakePolicy.activity(isWorking: true, mode: .systemAndDisplay),
            KeepAwakeActivity(keepsSystemAwake: true, keepsDisplayAwake: true)
        )
    }
}
