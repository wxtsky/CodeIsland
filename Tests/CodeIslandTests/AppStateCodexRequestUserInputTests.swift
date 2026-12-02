import XCTest
@testable import CodeIsland
@testable import CodeIslandCore

/// Issue #209 — Codex plan-mode `item/tool/requestUserInput` requests must reach
/// the popup (they used to be dropped because only `.notification` was handled).
@MainActor
final class AppStateCodexRequestUserInputTests: XCTestCase {

    private func makeRequest(threadId: String, questions: [[String: Any]], id: Any = "req-1") -> CodexJSONRPCMessage {
        let body: [String: Any] = [
            "jsonrpc": "2.0",
            "id": id,
            "method": "item/tool/requestUserInput",
            "params": [
                "threadId": threadId,
                "turnId": "turn-1",
                "itemId": "item-1",
                "questions": questions,
            ],
        ]
        let data = try! JSONSerialization.data(withJSONObject: body)
        return CodexAppServerClient.parseMessage(data)!
    }

    func testRequestUserInputEnqueuesQuestionWithOptionsAndAnswerKey() {
        let appState = AppState()
        let message = makeRequest(threadId: "t-209", questions: [[
            "id": "q1",
            "header": "Plan",
            "question": "Which approach should I take?",
            "isOther": false,
            "isSecret": false,
            "options": [
                ["label": "Refactor", "description": "Clean up first"],
                ["label": "Patch", "description": "Minimal change"],
            ],
        ]])

        appState.handleCodexAppServerMessage(message)

        XCTAssertEqual(appState.questionQueue.count, 1)
        let pending = appState.pendingQuestion
        XCTAssertEqual(pending?.event.sessionId, "codexapp:t-209")
        XCTAssertTrue(pending?.isCodexAppServer == true)
        XCTAssertEqual(pending?.question.question, "Which approach should I take?")
        XCTAssertEqual(pending?.question.header, "Plan")
        XCTAssertEqual(pending?.question.options, ["Refactor", "Patch"])
        XCTAssertEqual(pending?.askUserQuestionState?.items.first?.answerKey, "q1")
    }

    func testRequestUserInputDroppedNotificationPathDoesNotEnqueue() {
        // Regression guard for the original bug: a request (has an id) must NOT be
        // misrouted as a notification and silently dropped.
        let appState = AppState()
        let message = makeRequest(threadId: "t-dup", questions: [[
            "id": "q1", "question": "Pick one", "options": [["label": "A", "description": ""]],
        ]])
        appState.handleCodexAppServerMessage(message)
        XCTAssertEqual(appState.questionQueue.count, 1)
    }

    func testAnsweringCodexQuestionDequeuesWithoutCrashWhenNoClient() {
        // No live client in tests — the reply closure guards on `client == nil`,
        // so answering must still dequeue cleanly through the wizard path.
        let appState = AppState()
        let message = makeRequest(threadId: "t-answer", questions: [[
            "id": "q1", "question": "Pick", "options": [["label": "A", "description": ""]],
        ]])
        appState.handleCodexAppServerMessage(message)
        XCTAssertEqual(appState.questionQueue.count, 1)

        appState.answerQuestionMulti([(question: "Pick", answer: "A")])
        XCTAssertEqual(appState.questionQueue.count, 0)
    }

    /// The Codex branches used to be reachable only at the head of the queue.
    /// Session-addressed answers can land on any index, so a Codex request
    /// queued behind another session's question must still reply over the
    /// JSON-RPC path rather than the hook path. (#308)
    func testCodexQuestionIsAnsweredWhileQueuedBehindAnotherSession() async throws {
        let appState = AppState()

        let hookPayload: [String: Any] = [
            "hook_event_name": "Notification",
            "session_id": "s-hook",
            "question": "First?",
            "options": ["A", "B"],
        ]
        let hookEvent = try XCTUnwrap(
            HookEvent(from: try JSONSerialization.data(withJSONObject: hookPayload))
        )
        _ = await startHookRequest { appState.handleQuestion(hookEvent, continuation: $0) }

        // Enqueued with a capturing reply closure rather than through the live
        // client: dequeuing is not the half that was at risk. A head-anchored
        // Codex check sends the answer down the hook path while the indexed
        // remove still dequeues it — the queue looks identical and the Codex
        // server waits forever. Only invoking this closure proves which path ran.
        var repliedAnswers: [String: [String]]?
        var replyCalled = false
        let codexEvent = try XCTUnwrap(
            HookEvent(from: try JSONSerialization.data(withJSONObject: [
                "hook_event_name": "Notification",
                "session_id": "codexapp:t-behind",
            ]))
        )
        let payload = QuestionPayload(question: "Pick", options: ["A"], header: "Plan")
        appState.questionQueue.append(QuestionRequest(
            event: codexEvent,
            question: payload,
            resolution: .codexAppServer { answers in
                replyCalled = true
                repliedAnswers = answers
            },
            askUserQuestionState: AskUserQuestionState(
                items: [AskUserQuestionItem(payload: payload, answerKey: "q1", multiSelect: false)],
                answers: [:]
            )
        ))
        XCTAssertEqual(appState.questionQueue.count, 2)
        XCTAssertTrue(appState.questionQueue[1].isCodexAppServer)

        appState.answerQuestionMulti(
            [(question: "Pick", answer: "A")],
            expectedSessionId: "codexapp:t-behind"
        )

        XCTAssertEqual(
            appState.questionQueue.map { $0.event.sessionId },
            ["s-hook"],
            "the Codex request must be the one dequeued, and the hook question must stay queued"
        )
        XCTAssertTrue(replyCalled, "the reply must go out over the Codex JSON-RPC path, not the hook path")
        XCTAssertEqual(repliedAnswers?["q1"], ["A"])
    }

    func testServerRequestResolvedDropsQueuedQuestion() {
        let appState = AppState()
        let message = makeRequest(threadId: "t-resolve", questions: [[
            "id": "q1", "question": "Pick", "options": [["label": "A", "description": ""]],
        ]])
        appState.handleCodexAppServerMessage(message)
        XCTAssertEqual(appState.questionQueue.count, 1)

        let resolved = CodexAppServerClient.parseMessage(Data(
            #"{"jsonrpc":"2.0","method":"serverRequest/resolved","params":{"threadId":"t-resolve","requestId":"req-1"}}"#.utf8
        ))!
        appState.handleCodexAppServerMessage(resolved)
        XCTAssertEqual(appState.questionQueue.count, 0)
    }

    func testResolvedRequestOnlyRemovesMatchingNumericIdAndDuplicateDeliveryIsIgnored() throws {
        let appState = AppState()
        let questions: [[String: Any]] = [["id": "q1", "question": "Pick", "options": [["label": "A"]]]]
        let first = makeRequest(threadId: "t-concurrent", questions: questions, id: 0)
        appState.handleCodexAppServerMessage(first)
        appState.handleCodexAppServerMessage(first)
        appState.handleCodexAppServerMessage(makeRequest(threadId: "t-concurrent", questions: questions, id: 1))
        appState.handleCodexAppServerMessage(makeRequest(threadId: "t-other", questions: questions, id: 0))
        XCTAssertEqual(appState.questionQueue.count, 3)

        let resolved = try XCTUnwrap(CodexAppServerClient.parseMessage(Data(
            #"{"method":"serverRequest/resolved","params":{"threadId":"t-concurrent","requestId":0}}"#.utf8
        )))
        appState.handleCodexAppServerMessage(resolved)
        XCTAssertEqual(appState.questionQueue.map(\.codexRequestId), [.int(1), .int(0)])
        XCTAssertEqual(appState.sessions["codexapp:t-concurrent"]?.status, .waitingQuestion)
        XCTAssertEqual(appState.sessions["codexapp:t-other"]?.status, .waitingQuestion)
    }

    /// Codex Desktop's shared app-server settles a request for every client
    /// once anyone replies, and a reply with no answers tells the model the
    /// user had none. So only the user's own answer or skip replies: the
    /// island dropping the card on its own (another event for the thread
    /// while it waits, the session going) leaves the question open in Codex.
    func testOnlyTheUserRepliesWhenACodexQuestionCardGoes() throws {
        let appState = AppState()
        let threadId = "t-drop"
        let sessionId = AppState.codexAppSessionPrefix + threadId
        let questions: [[String: Any]] = [["id": "q1", "question": "Pick", "options": [["label": "A"]]]]
        var replies: [[String: [String]]?] = []

        // Queued as the app-server delivers it, with the reply recorded
        // instead of written to a client.
        func ask(_ id: Int) throws {
            appState.handleCodexAppServerMessage(makeRequest(threadId: threadId, questions: questions, id: id))
            let index = try XCTUnwrap(appState.questionQueue.firstIndex { $0.codexRequestId == .int(Int64(id)) })
            let queued = appState.questionQueue[index]
            appState.questionQueue[index] = QuestionRequest(
                event: queued.event,
                question: queued.question,
                resolution: .codexAppServer { replies.append($0) },
                askUserQuestionState: queued.askUserQuestionState,
                codexRequestId: queued.codexRequestId
            )
        }

        try ask(1)
        XCTAssertEqual(appState.sessions[sessionId]?.status, .waitingQuestion)
        let hook = try XCTUnwrap(HookEvent(from: JSONSerialization.data(withJSONObject: [
            "hook_event_name": "PostToolUse",
            "session_id": threadId,
            "_source": "codex",
            "_term_bundle": AppState.codexAppBundleId,
            "cwd": "/repo",
            "tool_name": "Bash",
        ])))
        appState.handleEvent(hook)
        XCTAssertTrue(appState.questionQueue.isEmpty, "the activity sweep still takes the card")
        XCTAssertTrue(replies.isEmpty, "but sends Codex no reply")

        try ask(2)
        appState.removeSession(sessionId)
        XCTAssertTrue(appState.questionQueue.isEmpty)
        XCTAssertTrue(replies.isEmpty, "a session going is no answer either")

        try ask(3)
        appState.skipQuestion()
        XCTAssertEqual(replies.count, 1, "the user's skip does reply")
        XCTAssertNil(replies.first ?? nil, "with no answers")
    }

    func testSharedDaemonUsesOptedInCodexHome() {
        XCTAssertNil(AppState.codexDesktopDaemonSocketPath(environment: [:], codexHome: "/test/codex"))
        XCTAssertNil(AppState.codexDesktopDaemonSocketPath(
            environment: ["CODEX_APP_SERVER_USE_LOCAL_DAEMON": "0"], codexHome: "/test/codex"
        ))
        XCTAssertEqual(AppState.codexDesktopDaemonSocketPath(
            environment: ["CODEX_APP_SERVER_USE_LOCAL_DAEMON": "1"], codexHome: "/test/codex"
        ), "/test/codex/app-server-control/app-server-control.sock")
    }

    func testReplyResultEncodesAnswersByQuestionId() {
        let result = AppState.codexRequestUserInputResult(answersByKey: ["q1": ["Refactor"]])
        let answers = result["answers"] as? [String: Any]
        let q1 = answers?["q1"] as? [String: Any]
        XCTAssertEqual(q1?["answers"] as? [String], ["Refactor"])
    }

    func testReplyResultForSkipIsEmptyAnswers() {
        let result = AppState.codexRequestUserInputResult(answersByKey: nil)
        let answers = result["answers"] as? [String: Any]
        XCTAssertEqual(answers?.isEmpty, true)
    }

    func testSecretQuestionIsMarkedSecret() {
        let appState = AppState()
        let message = makeRequest(threadId: "t-secret", questions: [[
            "id": "q1", "question": "API key?", "isSecret": true, "options": NSNull(),
        ]])
        appState.handleCodexAppServerMessage(message)
        XCTAssertEqual(appState.pendingQuestion?.question.isSecret, true)
    }
}
