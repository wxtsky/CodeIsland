import XCTest
@testable import CodeIsland
import CodeIslandCore

/// Observer Only Mode against a real HookServer on a throwaway socket: an
/// approval is answered at once with no decision, ahead of every auto-approve
/// rule, and never reaches the session's state; a question is still the
/// user's to answer on the island. Switching the mode on hands the approvals
/// the island already holds back to their agents.
@MainActor
final class ObserverOnlyModeTests: XCTestCase {
    private var servers: [HookServer] = []
    private var appState: AppState!
    private var exchanges: [HookExchange] = []
    private var savedObserverOnly: Any?

    override func setUp() {
        super.setUp()
        appState = AppState()
        savedObserverOnly = UserDefaults.standard.object(forKey: SettingsKey.observerOnlyMode)
    }

    override func tearDown() {
        // Nothing stays held: every request still queued goes undecided.
        for sid in Set(appState.permissionQueue.map { $0.event.sessionId ?? "default" }
            + appState.questionQueue.map { $0.event.sessionId ?? "default" }) {
            appState.handlePeerDisconnect(sessionId: sid)
        }
        pump(until: { exchanges.allSatisfy(\.isDone) }, "a hook was left waiting")
        for server in servers {
            server.stop()
            unlink(server.socketPath)
        }
        servers = []
        exchanges = []
        appState = nil
        if let savedObserverOnly {
            UserDefaults.standard.set(savedObserverOnly, forKey: SettingsKey.observerOnlyMode)
        } else {
            UserDefaults.standard.removeObject(forKey: SettingsKey.observerOnlyMode)
        }
        super.tearDown()
    }

    // MARK: - Approvals

    /// The island approves none, denies none and holds none: an approval —
    /// one an auto-approve rule covers included — gets no decision at once,
    /// and its agent asks in its own prompt. Nothing of it reaches the
    /// session's state.
    func testAnApprovalIsAnsweredAtOnceWithNoDecisionAheadOfAutoApprove() throws {
        let path = try startServer(observerOnly: true)
        for tool in ["TodoWrite", "Bash", "mcp__github__create_issue"] {
            let exchange = send(path, [
                "hook_event_name": "PermissionRequest", "session_id": "observed",
                "cwd": "/tmp/proj", "tool_name": tool, "tool_input": ["command": "make"],
            ])
            pump(until: { exchange.isDone }, "\(tool): the hook was kept waiting")
            XCTAssertEqual(exchange.answer, AppState.noDecisionAnswer, tool)
        }
        XCTAssertTrue(appState.permissionQueue.isEmpty)
        XCTAssertNil(appState.sessions["observed"], "an approval is watched, not applied to the session")
    }

    /// The same request with the mode off is held for the user (or, for an
    /// auto-approved tool, allowed): what the mode changes.
    func testWithTheModeOffTheIslandStillDecides() throws {
        let path = try startServer(observerOnly: false)
        let allowed = send(path, [
            "hook_event_name": "PermissionRequest", "session_id": "decided",
            "cwd": "/tmp/proj", "tool_name": "TodoWrite", "tool_input": [:],
        ])
        pump(until: { allowed.isDone }, "the auto-approved tool was kept waiting")
        XCTAssertTrue(String(decoding: allowed.answer ?? Data(), as: UTF8.self).contains(#""behavior":"allow""#))

        let held = send(path, [
            "hook_event_name": "PermissionRequest", "session_id": "decided",
            "cwd": "/tmp/proj", "tool_name": "Bash", "tool_input": ["command": "make"],
        ])
        pump(until: { appState.permissionQueue.count == 1 }, "the approval never reached the island")
        XCTAssertFalse(held.isDone)
    }

    // MARK: - Questions

    /// AskUserQuestion is a question, not an approval: the user still
    /// answers it on the island, and nothing answers it for them.
    func testAQuestionIsStillTheUsersToAnswer() throws {
        let path = try startServer(observerOnly: true)
        let question = send(path, askUserQuestion(session: "asking"))
        pump(until: { appState.questionQueue.count == 1 }, "the question never reached the island")
        pump(for: 0.2)
        XCTAssertFalse(question.isDone, "nobody answered it yet")
        XCTAssertEqual(appState.sessions["asking"]?.status, .waitingQuestion)
    }

    /// Auto-approve rules are paused, not applied: an auto-approve list that
    /// names AskUserQuestion (which, with the mode off, allows it unasked)
    /// leaves the question to the user.
    func testAnAutoApproveListNamingAskUserQuestionLeavesTheQuestionToTheUser() throws {
        let tools: Set<String> = ["TodoWrite", "AskUserQuestion"]
        let deciding = try startServer(observerOnly: false, autoApproveTools: tools)
        let allowed = send(deciding, askUserQuestion(session: "listed-off"))
        pump(until: { allowed.isDone }, "with the mode off, the list allows it")
        XCTAssertTrue(String(decoding: allowed.answer ?? Data(), as: UTF8.self).contains(#""behavior":"allow""#))

        let observing = try startServer(observerOnly: true, autoApproveTools: tools)
        let question = send(observing, askUserQuestion(session: "listed-on"))
        pump(until: { appState.questionQueue.count == 1 }, "the question never reached the island")
        pump(for: 0.2)
        XCTAssertFalse(question.isDone, "nothing answered it for the user")
        XCTAssertEqual(appState.questionQueue.first?.event.sessionId, "listed-on")
    }

    /// Codex Desktop's request_user_input is a question queued on the island
    /// (the app-server channel, no hook): an approval of the same Codex
    /// session and the mode being switched on both leave it to the user.
    func testACodexRequestUserInputStaysTheUsersToAnswer() throws {
        UserDefaults.standard.set(true, forKey: SettingsKey.observerOnlyMode)
        let path = try startServer(observerOnly: true)
        let body: [String: Any] = [
            "jsonrpc": "2.0", "id": "req-obs", "method": "item/tool/requestUserInput",
            "params": [
                "threadId": "t-obs", "turnId": "turn-1", "itemId": "item-1",
                "questions": [["id": "q1", "question": "Which approach?", "options": [["label": "A", "description": ""]]]],
            ] as [String: Any],
        ]
        let message = try XCTUnwrap(CodexAppServerClient.parseMessage(JSONSerialization.data(withJSONObject: body)))
        appState.handleCodexAppServerMessage(message)
        XCTAssertEqual(appState.questionQueue.count, 1)
        XCTAssertEqual(appState.questionQueue.first?.event.sessionId, "codexapp:t-obs")

        let approval = send(path, [
            "hook_event_name": "PermissionRequest", "session_id": "t-obs",
            "_source": "codex", "_term_bundle": "com.openai.codex",
            "cwd": "/tmp/proj", "tool_name": "Bash", "tool_input": ["command": "make"],
        ])
        pump(until: { approval.isDone }, "the approval was kept waiting")
        XCTAssertEqual(approval.answer, AppState.noDecisionAnswer)
        appState.observerOnlyModeChanged()
        XCTAssertEqual(appState.questionQueue.count, 1)
        XCTAssertEqual(appState.questionQueue.first?.codexRequestId, CodexRequestID.string("req-obs"))
    }

    /// An approval watched in the same session leaves a question already
    /// waiting there as it was: still queued, still the session's wait.
    func testAnApprovalLeavesAWaitingQuestionAsItWas() throws {
        let path = try startServer(observerOnly: true)
        let question = send(path, askUserQuestion(session: "both"))
        pump(until: { appState.questionQueue.count == 1 }, "the question never reached the island")

        let approval = send(path, [
            "hook_event_name": "PermissionRequest", "session_id": "both",
            "cwd": "/tmp/proj", "tool_name": "Bash", "tool_input": ["command": "make"],
        ])
        pump(until: { approval.isDone }, "the approval was kept waiting")
        XCTAssertEqual(approval.answer, AppState.noDecisionAnswer)
        pump(for: 0.2)
        XCTAssertEqual(appState.questionQueue.count, 1)
        XCTAssertFalse(question.isDone)
        XCTAssertEqual(appState.sessions["both"]?.status, .waitingQuestion)
    }

    // MARK: - Switching the mode on

    /// Approvals the island already holds go back to their agents with no
    /// decision; their sessions keep waiting, now only shown, and no approval
    /// card stays up. A held question stays the user's.
    func testSwitchingTheModeOnReleasesHeldApprovalsAndKeepsQuestions() throws {
        let path = try startServer(observerOnly: false)
        let approval = send(path, [
            "hook_event_name": "PermissionRequest", "session_id": "held",
            "cwd": "/tmp/proj", "tool_name": "Bash", "tool_input": ["command": "make deploy"],
        ])
        let question = send(path, askUserQuestion(session: "asking"))
        pump(until: { appState.permissionQueue.count == 1 && appState.questionQueue.count == 1 },
             "the requests never reached the island")

        UserDefaults.standard.set(true, forKey: SettingsKey.observerOnlyMode)
        appState.observerOnlyModeChanged()

        pump(until: { approval.isDone }, "the held approval was not released")
        XCTAssertEqual(approval.answer, AppState.noDecisionAnswer)
        XCTAssertTrue(appState.permissionQueue.isEmpty)
        XCTAssertEqual(appState.sessions["held"]?.status, .waitingApproval, "its agent now asks in its own prompt")
        XCTAssertEqual(appState.displayOnlyWaitKind(forSession: "held"), .approval)
        XCTAssertNil(appState.surface.approvalSessionId)
        pump(for: 0.2)
        XCTAssertEqual(appState.questionQueue.count, 1)
        XCTAssertFalse(question.isDone)
    }

    // MARK: - Webhook

    func testTheWebhookCarriesOnlyFinishedTurnsAndQuestions() throws {
        var child = SessionSnapshot()
        child.parentSessionId = "parent"
        var antigravity = SessionSnapshot()
        antigravity.source = "google-antigravity"
        var parent = SessionSnapshot()
        parent.source = "cursor"
        parent.subagents["child"] = SubagentState(agentId: "child", agentType: "task")
        let cards: [(String, SessionSnapshot?, [String: Any], Bool)] = [
            ("a parent still waiting for a child", parent, ["hook_event_name": "Stop"], false),
            ("an IDE response with work pending", parent, ["hook_event_name": "afterAgentResponse"], false),
            ("a child session's turn", child, ["hook_event_name": "Stop"], false),
            ("an Antigravity Stop waiting on background work", antigravity,
             ["hook_event_name": "Stop", "fullyIdle": false], false),
            ("an Antigravity turn fully done", antigravity, ["hook_event_name": "Stop", "fullyIdle": true], true),
            ("an Antigravity Stop before its card", nil,
             ["hook_event_name": "Stop", "_source": "google-antigravity", "fullyIdle": false], false),
        ]
        for (rule, session, fields, forwards) in cards {
            let payload = fields.merging(["session_id": "s"]) { current, _ in current }
            let event = try XCTUnwrap(HookEvent(from: JSONSerialization.data(withJSONObject: payload)), rule)
            XCTAssertEqual(HookServer.webhookForwardsInObserverOnlyMode(event, session: session), forwards, rule)
        }

        let rows: [(String, [String: Any], Bool)] = [
            ("the user's own turn finishing", ["hook_event_name": "Stop"], true),
            ("the user's own turn dying", ["hook_event_name": "StopFailure"], true),
            ("an IDE's final response", ["hook_event_name": "afterAgentResponse", "_source": "cursor"], true),
            ("an intermediate response", ["hook_event_name": "afterAgentResponse", "_source": "claude"], false),
            ("session teardown", ["hook_event_name": "SessionEnd"], false),
            ("a subagent's turn", ["hook_event_name": "SubagentStop", "agent_id": "a1"], false),
            ("a subagent's Stop", ["hook_event_name": "Stop", "agent_id": "a1"], false),
            ("a session starting", ["hook_event_name": "SessionStart"], false),
            ("a prompt", ["hook_event_name": "UserPromptSubmit", "prompt": "go"], false),
            ("a tool step", ["hook_event_name": "PreToolUse", "tool_name": "Bash"], false),
            ("an approval", ["hook_event_name": "PermissionRequest", "tool_name": "Bash"], false),
            ("an MCP approval", ["hook_event_name": "PermissionRequest", "tool_name": "mcp__x__y"], false),
            ("an AskUserQuestion", ["hook_event_name": "PermissionRequest", "tool_name": "AskUserQuestion"], true),
            ("an idle notice", ["hook_event_name": "Notification", "notification_type": "idle_prompt"], false),
            ("a permission prompt notice", ["hook_event_name": "Notification", "notification_type": "permission_prompt"], false),
            ("a notification question", ["hook_event_name": "Notification", "question": "Which one?"], true),
        ]
        for (rule, fields, forwards) in rows {
            let payload = fields.merging(["session_id": "s"]) { current, _ in current }
            let event = try XCTUnwrap(HookEvent(from: JSONSerialization.data(withJSONObject: payload)), rule)
            XCTAssertEqual(HookServer.webhookForwardsInObserverOnlyMode(event, session: nil), forwards, rule)
        }
    }

    // MARK: - Helpers

    private func startServer(observerOnly: Bool, autoApproveTools: Set<String> = ["TodoWrite"]) throws -> String {
        let path = "/tmp/ci-oo-\(UUID().uuidString.prefix(8)).sock"
        let server = HookServer(
            appState: appState,
            socketPath: path,
            hostCwdFilter: { _ in nil },
            autoApproveTools: autoApproveTools,
            observerOnly: observerOnly
        )
        servers.append(server)
        return try XCTUnwrap(server.start() ? path : nil, "HookServer did not listen on \(path)")
    }

    private func send(_ path: String, _ payload: [String: Any]) -> HookExchange {
        let data = (try? JSONSerialization.data(withJSONObject: payload)) ?? Data()
        let exchange = HookExchange.send(data, to: path)
        exchanges.append(exchange)
        return exchange
    }

    private func askUserQuestion(session: String) -> [String: Any] {
        [
            "hook_event_name": "PermissionRequest", "session_id": session, "cwd": "/tmp/proj",
            "tool_name": "AskUserQuestion",
            "tool_input": ["questions": [["question": "Which folder?", "options": [["label": "src"], ["label": "docs"]]]]],
        ]
    }

    private func pump(until condition: () -> Bool, timeout: TimeInterval = 5, _ message: String,
                      file: StaticString = #filePath, line: UInt = #line) {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition() {
            guard Date() < deadline else { return XCTFail(message, file: file, line: line) }
            RunLoop.current.run(until: Date().addingTimeInterval(0.01))
        }
    }

    private func pump(for seconds: TimeInterval) {
        let until = Date().addingTimeInterval(seconds)
        while Date() < until {
            RunLoop.current.run(until: Date().addingTimeInterval(0.01))
        }
    }
}
