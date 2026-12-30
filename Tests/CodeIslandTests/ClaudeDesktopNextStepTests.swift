import XCTest
@testable import CodeIsland
@testable import CodeIslandCore

/// Claude Desktop's Code tab ends a turn with its own tool,
/// `mcp__ccd_turn__wrap_up`; with a question in it, the turn ends on a plain
/// Stop while the session waits on the user's answer in Claude Desktop
/// (#418). End to end through AppState: what the user hears, what the card
/// does, and what ends the wait.
@MainActor
final class ClaudeDesktopNextStepTests: XCTestCase {
    private var played: [String] = []
    private var saved: [String: Any?] = [:]
    private let sid = "ccd-next-step"

    private let keys = [
        SettingsKey.soundEnabled, SettingsKey.soundTaskComplete, SettingsKey.soundTaskError,
        SettingsKey.soundApprovalNeeded, SettingsKey.soundPromptSubmit, SettingsKey.soundSessionStart,
        SettingsKey.quietHoursEnabled, SettingsKey.autoMuteWhenAway, SettingsKey.completionNotificationStyle,
        SettingsKey.smartSuppress,
    ]

    override func setUp() {
        super.setUp()
        for key in keys { saved[key] = UserDefaults.standard.object(forKey: key) }
        played = []
        SoundManager.shared.playSink = { [weak self] in self?.played.append($0) }
        for key in [SettingsKey.soundEnabled, SettingsKey.soundTaskComplete, SettingsKey.soundTaskError,
                    SettingsKey.soundApprovalNeeded] {
            UserDefaults.standard.set(true, forKey: key)
        }
        UserDefaults.standard.set(false, forKey: SettingsKey.soundPromptSubmit)
        UserDefaults.standard.set(false, forKey: SettingsKey.soundSessionStart)
        UserDefaults.standard.set(false, forKey: SettingsKey.quietHoursEnabled)
        UserDefaults.standard.set(false, forKey: SettingsKey.autoMuteWhenAway)
        UserDefaults.standard.set("expand", forKey: SettingsKey.completionNotificationStyle)
        UserDefaults.standard.set(false, forKey: SettingsKey.smartSuppress)
    }

    override func tearDown() {
        SoundManager.shared.playSink = nil
        for key in keys {
            if let value = saved[key] ?? nil {
                UserDefaults.standard.set(value, forKey: key)
            } else {
                UserDefaults.standard.removeObject(forKey: key)
            }
        }
        saved = [:]
        super.tearDown()
    }

    // MARK: - Helpers

    private func event(_ payload: [String: Any]) throws -> HookEvent {
        var json = payload
        json["session_id"] = json["session_id"] ?? sid
        // A Code-tab session's hooks run with Claude Desktop's bundle id.
        json["_term_bundle"] = "com.anthropic.claudefordesktop"
        json["cwd"] = "/Users/dev/code/web-app"
        return try XCTUnwrap(HookEvent(from: try JSONSerialization.data(withJSONObject: json)))
    }

    private static let asking: [String: Any] = [
        "recap": "Filters are in; nothing is committed yet.",
        "ask": "Commit the filters?",
        "actions": [
            ["label": "Commit", "message": "Commit the filters"],
            ["label": "Not yet", "message": "Leave them uncommitted"],
        ],
    ]

    /// A Code-tab turn that ends with wrap_up; nil input: the turn asks nothing.
    private func turn(_ appState: AppState, wrapUp input: [String: Any]? = asking) throws {
        appState.handleEvent(try event(["hook_event_name": "UserPromptSubmit", "prompt": "add filters"]))
        appState.handleEvent(try event(["hook_event_name": "PreToolUse", "tool_name": "Edit", "tool_input": ["file_path": "a.ts"]]))
        appState.handleEvent(try event(["hook_event_name": "PostToolUse", "tool_name": "Edit", "tool_input": ["file_path": "a.ts"]]))
        if let input {
            for hook in ["PreToolUse", "PostToolUse"] {
                appState.handleEvent(try event([
                    "hook_event_name": hook, "tool_name": NextStepQuestion.wrapUpToolName, "tool_input": input,
                ]))
            }
        }
        played = []
        appState.handleEvent(try event(["hook_event_name": "Stop", "last_assistant_message": "Filters are in."]))
    }

    // MARK: - The turn's end

    func testATurnEndingOnAQuestionRingsTheQuestionSoundAndWaits() throws {
        let appState = AppState()
        try turn(appState)

        XCTAssertEqual(played, ["8bit_approval"], "the question sound, not the completion chime")
        let session = try XCTUnwrap(appState.sessions[sid])
        XCTAssertEqual(session.status, .waitingQuestion)
        XCTAssertEqual(session.nextStepQuestion, NextStepQuestion(text: "Commit the filters?", options: ["Commit", "Not yet"]))
        XCTAssertFalse(session.lastTurnFailed)
        XCTAssertEqual(appState.displayOnlyWaitKind(forSession: sid), .question)
        XCTAssertEqual(appState.surface, .collapsed, "no completion card for a turn that waits on the user")
        XCTAssertNil(appState.justCompletedSessionId)
        XCTAssertEqual(appState.status, .waitingQuestion)
    }

    func testATurnThatAsksNothingEndsAsBefore() throws {
        let appState = AppState()
        try turn(appState, wrapUp: ["recap": "Filters are in and committed."])

        XCTAssertEqual(played, ["8bit_complete"])
        XCTAssertEqual(appState.sessions[sid]?.status, .idle)
        XCTAssertNil(appState.sessions[sid]?.nextStepQuestion)
        XCTAssertEqual(appState.surface, .completionCard(sessionId: sid))
    }

    // MARK: - What ends the wait

    func testTheAnswerEndsTheWait() throws {
        let appState = AppState()
        try turn(appState)
        // A button sends its message as the next prompt.
        appState.handleEvent(try event(["hook_event_name": "UserPromptSubmit", "prompt": "Commit the filters"]))

        XCTAssertEqual(appState.sessions[sid]?.status, .processing)
        XCTAssertNil(appState.sessions[sid]?.nextStepQuestion)
        XCTAssertNil(appState.displayOnlyWaitKind(forSession: sid))
    }

    func testWorkResumingEndsTheWait() throws {
        let appState = AppState()
        try turn(appState)
        appState.handleEvent(try event(["hook_event_name": "PreToolUse", "tool_name": "Bash", "tool_input": ["command": "git status"]]))

        XCTAssertNotEqual(appState.sessions[sid]?.status, .waitingQuestion)
        XCTAssertNil(appState.sessions[sid]?.nextStepQuestion)
        XCTAssertNil(appState.displayOnlyWaitKind(forSession: sid))
        played = []
        appState.handleEvent(try event(["hook_event_name": "Stop"]))
        XCTAssertEqual(played, ["8bit_complete"], "the question went with the work that followed it")
    }

    func testTheSessionEndingTakesTheWaitAlong() throws {
        let appState = AppState()
        try turn(appState)
        appState.handleEvent(try event(["hook_event_name": "SessionEnd"]))
        XCTAssertNil(appState.sessions[sid])
        XCTAssertNil(appState.displayOnlyWaitKind(forSession: sid))
    }

    /// A background subagent still at work when the turn ended is not the
    /// main thread moving on, nor its answer.
    func testASubagentsStepKeepsTheWait() throws {
        let appState = AppState()
        try turn(appState)
        appState.handleEvent(try event([
            "hook_event_name": "PostToolUse", "agent_id": "bg-1", "agent_type": "Explore", "tool_name": "Read",
        ]))
        appState.handleEvent(try event(["hook_event_name": "SubagentStop", "agent_id": "bg-1"]))

        XCTAssertEqual(appState.sessions[sid]?.status, .waitingQuestion)
        XCTAssertNotNil(appState.sessions[sid]?.nextStepQuestion)
    }

    func testAnotherStopKeepsWaitingAndNeverRingsDone() throws {
        let appState = AppState()
        try turn(appState)
        appState.handleEvent(try event(["hook_event_name": "Stop"]))

        XCTAssertEqual(appState.sessions[sid]?.status, .waitingQuestion)
        XCTAssertFalse(played.contains("8bit_complete"))
        XCTAssertEqual(appState.surface, .collapsed)
    }

    /// About an hour after a turn, Claude Code compacts the session in the
    /// background. That is no work on the card, and no end to the wait.
    func testABackgroundCompactionLeavesTheWait() throws {
        let appState = AppState()
        try turn(appState)
        appState.handleEvent(try event(["hook_event_name": "PreCompact", "trigger": "auto"]))
        appState.handleEvent(try event(["hook_event_name": "SubagentStop", "agent_id": "compactor"]))
        appState.handleEvent(try event(["hook_event_name": "SessionStart", "source": "compact"]))

        XCTAssertEqual(appState.sessions[sid]?.status, .waitingQuestion)
        XCTAssertEqual(appState.sessions[sid]?.nextStepQuestion?.text, "Commit the filters?")
    }

    /// The island's own question flow is untouched: an AskUserQuestion during
    /// the turn is still queued and answered on the island.
    func testAnAskUserQuestionIsStillTheIslandsToAnswer() async throws {
        let appState = AppState()
        appState.handleEvent(try event(["hook_event_name": "UserPromptSubmit", "prompt": "add filters"]))
        let ask = try event([
            "hook_event_name": "PermissionRequest", "tool_name": "AskUserQuestion",
            "tool_input": ["questions": [["question": "Which library?", "header": "Lib", "multiSelect": false,
                                          "options": [["label": "Zustand"], ["label": "Redux"]]]]],
        ])
        let response = await startHookRequest { appState.handleAskUserQuestion(ask, continuation: $0) }
        XCTAssertEqual(appState.questionQueue.count, 1)
        XCTAssertNil(appState.displayOnlyWaitKind(forSession: sid), "the island holds this one")
        XCTAssertNil(appState.sessions[sid]?.nextStepQuestion)

        appState.answerQuestionMulti([(question: "Which library?", answer: "Zustand")])
        _ = try await awaitValue(of: response)
        XCTAssertTrue(appState.questionQueue.isEmpty)
    }

    /// What the question card's Sessions button does: the list, and back.
    func testAQuestionAndItsPicksSurviveALookAtTheSessionList() async throws {
        let appState = AppState()
        defer { appState.sessions.removeAll() }
        try turn(appState)
        let ask = try event(["hook_event_name": "PermissionRequest", "tool_name": "AskUserQuestion",
                             "tool_input": ["questions": [["question": "Q", "header": "H", "multiSelect": true,
                                                           "options": [["label": "A", "description": "a"]]]]]])
        let task = await startHookRequest { appState.handleAskUserQuestion(ask, continuation: $0) }
        appState.openPendingQuestionCard(sessionId: sid)
        let id = try XCTUnwrap(appState.pendingQuestion(forSession: sid)?.id)
        var draft = QuestionWizardState(requestId: id)
        draft.selectedIndices = [0]
        appState.saveQuestionDraft(draft)
        appState.leaveQuestionForSessionList(sessionId: sid)
        XCTAssertEqual(appState.surface, .sessionList)
        // A background subagent goes on working while the user reads the list.
        appState.handleEvent(try event(["hook_event_name": "PreToolUse", "tool_name": "Read", "agent_id": "background",
                                        "tool_input": ["file_path": "/tmp/a"]]))
        XCTAssertEqual(appState.surface, .sessionList, "the waiting question took the list's place")
        XCTAssertNotNil(appState.pendingQuestion(forSession: sid))
        appState.openPendingQuestionCard(sessionId: sid)
        XCTAssertEqual(appState.surface, .questionCard(sessionId: sid))
        XCTAssertEqual(appState.questionDraft(for: id)?.selectedIndices, [0])
        appState.skipQuestion(expectedSessionId: sid)
        _ = try await awaitValue(of: task)
    }
}
