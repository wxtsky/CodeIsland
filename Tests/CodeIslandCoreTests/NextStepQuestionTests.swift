import XCTest
@testable import CodeIslandCore

/// Claude Desktop's next-step box (#418): a Code-tab turn that ends on a
/// question in it waits on the user's answer there instead of being done.
final class NextStepQuestionTests: XCTestCase {
    private let sid = "desktop-1"

    // MARK: - What the box shows

    func testAQuestionWithReplyButtonsIsShown() {
        let asked = NextStepQuestion(wrapUpInput: [
            "recap": "Filters are in; nothing committed yet.",
            "ask": "  Commit the filters?  ",
            "actions": [
                ["label": "Yes, commit", "message": "Commit the filters"],
                ["label": " Not  now ", "message": "Leave it uncommitted for now"],
                ["label": "Third", "message": "dropped by the box"],
            ],
        ])
        XCTAssertEqual(asked, NextStepQuestion(text: "Commit the filters?", options: ["Yes, commit", "Not now"]))
    }

    func testABlockedQuestionIsShownWithoutButtons() {
        XCTAssertEqual(
            NextStepQuestion(wrapUpInput: ["recap": "r", "ask": "Which region?", "blocked": true]),
            NextStepQuestion(text: "Which region?")
        )
        // The earlier field names, still read by the app.
        XCTAssertEqual(
            NextStepQuestion(wrapUpInput: ["outcome": "r", "next_ask": "Which region?", "needs_user": "Pick a region"]),
            NextStepQuestion(text: "Which region?")
        )
    }

    func testAppActionsShowTheirNames() {
        XCTAssertEqual(
            NextStepQuestion(wrapUpInput: [
                "recap": "r", "ask": "Open a PR?",
                "actions": [["action": "create_pr"], ["action": "new_session"], ["label": "Not yet"]],
            ]),
            // new_session takes the second place and draws nothing.
            NextStepQuestion(text: "Open a PR?", options: ["Create PR"])
        )
        XCTAssertEqual(
            NextStepQuestion(wrapUpInput: ["recap": "r", "ask": "Ship it?", "actions": [["action": "deploy_preview"]]])?.options,
            ["deploy preview"]
        )
    }

    /// The box draws no question for these: it ends up in the turn's closing
    /// reply, and the turn ends as usual.
    func testNoQuestionWhenTheBoxShowsNone() {
        let none: [[String: Any]] = [
            ["recap": "All done."],
            ["recap": "r", "ask": "   ", "actions": [["label": "Yes"]]],
            ["recap": "r", "ask": NSNull(), "blocked": true],
            // A question with nothing to answer it and nothing waiting on it.
            ["recap": "r", "ask": "Anything else?"],
            ["recap": "r", "ask": "Anything else?", "actions": []],
            ["recap": "r", "ask": "Anything else?", "blocked": false],
            // Buttons the app refuses to send: a file mention, a command.
            ["recap": "r", "ask": "Read it?", "actions": [["label": "Read @notes.md"]]],
            ["recap": "r", "ask": "Run it?", "actions": [["label": "Run", "message": "/compact now"]]],
            ["recap": "r", "ask": "Retry?", "actions": [["label": "!retry"]]],
            ["recap": "r", "ask": "Go?", "actions": [["label": "Go\u{200D}"]]],
            ["recap": "r", "ask": "Go?", "actions": [["label": "  "]]],
            ["recap": "r", "ask": "New task?", "actions": [["action": "new_session"]]],
        ]
        for input in none {
            XCTAssertNil(NextStepQuestion(wrapUpInput: input), "\(input)")
        }
    }

    func testARefusedButtonStillShowsABlockedQuestion() {
        XCTAssertEqual(
            NextStepQuestion(wrapUpInput: [
                "recap": "r", "ask": "Read it?", "blocked": "true",
                "actions": [["label": "Read @notes.md"], ["label": "Skip"]],
            ])?.text,
            "Read it?"
        )
    }

    // MARK: - The turn

    private func hook(_ payload: [String: Any]) -> HookEvent {
        var json = payload
        json["session_id"] = json["session_id"] ?? sid
        return HookEvent(json: json)!
    }

    private func wrapUp(_ event: String, _ input: [String: Any]) -> HookEvent {
        hook(["hook_event_name": event, "tool_name": NextStepQuestion.wrapUpToolName, "tool_input": input])
    }

    private static let asking: [String: Any] = [
        "recap": "Filters are in.", "ask": "Commit the filters?",
        "actions": [["label": "Commit", "message": "Commit them"], ["label": "Not yet", "message": "Not yet"]],
    ]

    @discardableResult
    private func reduce(_ event: HookEvent, _ sessions: inout [String: SessionSnapshot]) -> HookEventReduction {
        reduceHookEvent(sessions: &sessions, event: event, maxHistory: 20)
    }

    private func askingTurn(_ sessions: inout [String: SessionSnapshot]) {
        reduce(hook(["hook_event_name": "UserPromptSubmit", "prompt": "add filters"]), &sessions)
        reduce(wrapUp("PreToolUse", Self.asking), &sessions)
        reduce(wrapUp("PostToolUse", Self.asking), &sessions)
    }

    func testATurnEndingOnTheQuestionWaitsOnIt() {
        var sessions: [String: SessionSnapshot] = [:]
        askingTurn(&sessions)
        XCTAssertEqual(sessions[sid]?.status, .processing, "the question waits for the turn's end")
        XCTAssertFalse(sessions[sid]?.waitsOnNextStepQuestion ?? true)

        let stop = reduce(hook(["hook_event_name": "Stop", "last_assistant_message": "Filters are in."]), &sessions)
        XCTAssertEqual(sessions[sid]?.status, .waitingQuestion)
        XCTAssertEqual(sessions[sid]?.nextStepQuestion?.text, "Commit the filters?")
        XCTAssertEqual(sessions[sid]?.nextStepQuestion?.options, ["Commit", "Not yet"])
        XCTAssertTrue(sessions[sid]?.waitsOnNextStepQuestion ?? false)
        XCTAssertTrue(stop.facts.endedTurn)
        XCTAssertTrue(stop.facts.endedTurnAsking)
        XCTAssertEqual(
            DisplayOnlyWait.kind(status: sessions[sid]!.status, islandHoldsRequest: false),
            .question
        )
    }

    func testTheQuestionRingsTheRequestCueAndCompletesNothing() {
        var sessions: [String: SessionSnapshot] = [:]
        askingTurn(&sessions)
        let effects = reduceEvent(sessions: &sessions, event: hook(["hook_event_name": "Stop"]), maxHistory: 20)
        XCTAssertTrue(effects.contains(.playSound(SoundCue.request)))
        XCTAssertFalse(effects.contains(.playSound(SoundCue.turnEnd)))
        XCTAssertFalse(effects.contains(.enqueueCompletion(sessionId: sid)))
    }

    func testTheNextPromptEndsTheWait() {
        var sessions: [String: SessionSnapshot] = [:]
        askingTurn(&sessions)
        reduce(hook(["hook_event_name": "Stop"]), &sessions)
        // A button sends its message as the next prompt.
        reduce(hook(["hook_event_name": "UserPromptSubmit", "prompt": "Commit them"]), &sessions)
        XCTAssertEqual(sessions[sid]?.status, .processing)
        XCTAssertNil(sessions[sid]?.nextStepQuestion)

        let next = reduce(hook(["hook_event_name": "Stop"]), &sessions)
        XCTAssertEqual(sessions[sid]?.status, .idle, "the next turn ends as usual")
        XCTAssertFalse(next.facts.endedTurnAsking)
    }

    func testTheTurnsLatestWrapUpDecides() {
        var sessions: [String: SessionSnapshot] = [:]
        askingTurn(&sessions)
        // Claude Desktop's own plan update after it changes nothing.
        reduce(hook(["hook_event_name": "PreToolUse", "tool_name": "mcp__ccd_turn__update_plan", "tool_input": ["advance": true]]), &sessions)
        reduce(hook(["hook_event_name": "PostToolUse", "tool_name": "mcp__ccd_turn__update_plan"]), &sessions)
        XCTAssertNotNil(sessions[sid]?.nextStepQuestion)

        // A later call with the recap alone: nothing is asked any more.
        reduce(wrapUp("PreToolUse", ["recap": "Done."]), &sessions)
        let stop = reduce(hook(["hook_event_name": "Stop"]), &sessions)
        XCTAssertEqual(sessions[sid]?.status, .idle)
        XCTAssertFalse(stop.facts.endedTurnAsking)
    }

    func testARefusedWrapUpAsksNothing() {
        var sessions: [String: SessionSnapshot] = [:]
        reduce(hook(["hook_event_name": "UserPromptSubmit", "prompt": "go"]), &sessions)
        reduce(wrapUp("PreToolUse", Self.asking), &sessions)
        reduce(wrapUp("PostToolUseFailure", Self.asking), &sessions)
        reduce(hook(["hook_event_name": "Stop"]), &sessions)
        XCTAssertEqual(sessions[sid]?.status, .idle)
        XCTAssertNil(sessions[sid]?.nextStepQuestion)
    }

    func testAStoppedOrFailedTurnEndsAsSuch() {
        var stopped: [String: SessionSnapshot] = [:]
        askingTurn(&stopped)
        let esc = reduce(hook(["hook_event_name": "Stop", "stop_reason": "interrupted"]), &stopped)
        XCTAssertEqual(stopped[sid]?.status, .idle)
        XCTAssertEqual(stopped[sid]?.interrupted, true)
        XCTAssertNil(stopped[sid]?.nextStepQuestion)
        XCTAssertFalse(esc.facts.endedTurnAsking)

        var failed: [String: SessionSnapshot] = [:]
        askingTurn(&failed)
        let failure = reduce(hook(["hook_event_name": "StopFailure", "error": "overloaded"]), &failed)
        XCTAssertEqual(failed[sid]?.status, .idle)
        XCTAssertNil(failed[sid]?.nextStepQuestion)
        XCTAssertFalse(failure.facts.endedTurnAsking)
        XCTAssertNotNil(failure.facts.turnError)
    }

    func testASubagentsWrapUpIsNotTheSessionsQuestion() {
        var sessions: [String: SessionSnapshot] = [:]
        reduce(hook(["hook_event_name": "UserPromptSubmit", "prompt": "go"]), &sessions)
        reduce(hook(["hook_event_name": "SubagentStart", "agent_id": "a1", "agent_type": "Explore"]), &sessions)
        var call = Self.asking
        call["blocked"] = true
        reduce(hook([
            "hook_event_name": "PreToolUse", "agent_id": "a1",
            "tool_name": NextStepQuestion.wrapUpToolName, "tool_input": call,
        ]), &sessions)
        XCTAssertNil(sessions[sid]?.nextStepQuestion)
    }

    func testTheIdleNotificationKeepsTheWait() {
        var sessions: [String: SessionSnapshot] = [:]
        askingTurn(&sessions)
        reduce(hook(["hook_event_name": "Stop"]), &sessions)
        reduce(hook([
            "hook_event_name": "Notification", "notification_type": "idle_prompt",
            "message": "Claude is waiting for your input",
        ]), &sessions)
        XCTAssertTrue(sessions[sid]?.waitsOnNextStepQuestion ?? false)
    }

    /// Claude Code compacts a finished session in the background about an
    /// hour on. A turn waiting on its next-step question is finished: the
    /// compaction must not read as work and end the wait.
    func testABackgroundCompactionLeavesTheWaitAlone() {
        var sessions: [String: SessionSnapshot] = [:]
        askingTurn(&sessions)
        reduce(hook(["hook_event_name": "Stop"]), &sessions)
        let compaction = hook(["hook_event_name": "PreCompact", "trigger": "auto"])
        XCTAssertTrue(isIdleBackgroundCompaction(compaction, session: sessions[sid]))
        reduce(compaction, &sessions)
        XCTAssertTrue(sessions[sid]?.waitsOnNextStepQuestion ?? false)

        var filter = BackgroundCompactionFilter()
        let now = Date()
        XCTAssertTrue(filter.absorbs(compaction, session: sessions[sid], now: now))
        XCTAssertTrue(filter.absorbs(
            hook(["hook_event_name": "SessionStart", "source": "compact"]),
            session: sessions[sid],
            now: now.addingTimeInterval(30)
        ))
    }

    func testTheWaitsPushNamesTheQuestionAndItsButtons() {
        var sessions: [String: SessionSnapshot] = [:]
        askingTurn(&sessions)
        reduce(hook(["hook_event_name": "Stop"]), &sessions)
        XCTAssertEqual(
            DisplayOnlyWait.fallbackContent(kind: .question, session: sessions[sid]),
            .question(items: [PushQuestionItem(question: "Commit the filters?", options: ["Commit", "Not yet"])], isSecret: false)
        )
    }
}
