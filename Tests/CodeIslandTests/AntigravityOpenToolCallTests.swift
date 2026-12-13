import SQLite3
import XCTest
@testable import CodeIsland
@testable import CodeIslandCore

/// Google Antigravity's hooks say nothing while its own permission prompt is
/// up, and nothing when the call is declined or cancelled there: no
/// `PostToolUse`, no `Stop`. The card read "running" through the wait and for
/// as long afterwards as the CLI or Antigravity.app stayed open. The cleanup
/// tick now asks Antigravity's conversation store about a quiet card's open
/// calls (`AntigravityToolCallStore`).
@MainActor
final class AntigravityOpenToolCallTests: XCTestCase {
    private let sessionId = "d05be0b6-dfba-4362-84ba-49708f6d498e"
    private var dir: URL!

    override func setUpWithError() throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("agy-steps-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: dir)
    }

    // MARK: - The card

    func testObserverDistinguishesAnAntigravityQuestionFromApproval() throws {
        let defaults = UserDefaults.standard
        let saved = defaults.object(forKey: SettingsKey.observerOnlyMode)
        defaults.set(true, forKey: SettingsKey.observerOnlyMode)
        defer { defaults.set(saved, forKey: SettingsKey.observerOnlyMode) }

        let state = appStateReadingNothing()
        state.handleEvent(try agyEvent("PreToolUse", step: 1))
        state.handleEvent(try agyEvent("PreToolUse", step: 2, tool: "ask_question", args: [:]))
        XCTAssertNil(state.displayOnlyWaitKind(forSession: sessionId))
        state.applyAntigravityToolCallState(.waitingForUser(step: 1), sessionId: sessionId)
        XCTAssertEqual(state.displayOnlyWaitKind(forSession: sessionId), .approval)
        state.applyAntigravityToolCallState(.waitingForUser(step: 2), sessionId: sessionId)
        XCTAssertEqual(state.displayOnlyWaitKind(forSession: sessionId), .question)
        XCTAssertTrue(state.questionQueue.isEmpty, "Answer in Antigravity")
        state.handleEvent(try agyEvent("PostToolUse", step: 1))
        XCTAssertEqual(state.displayOnlyWaitKind(forSession: sessionId), .question)
        state.applyAntigravityToolCallState(.running, sessionId: sessionId)
        XCTAssertNil(state.displayOnlyWaitKind(forSession: sessionId))
        XCTAssertNil(state.antigravityPromptSteps[sessionId])
    }

    func testACallAtAntigravitysPermissionPromptWaitsDisplayOnly() async throws {
        let appState = appStateReadingNothing()
        let probe = StepReadProbe()
        appState.storeReaders.antigravitySteps = { path, steps in
            probe.record(path: path, steps: steps)
            return .init(statuses: [6: 9], lastStepIndex: 6)
        }
        try openQuietToolCall(in: appState, step: 6)
        XCTAssertEqual(appState.sessions[sessionId]?.status, .running)

        appState.checkAntigravityOpenToolCalls()
        XCTAssertEqual(appState.sessions[sessionId]?.status, .running, "the tick did not wait for the read")
        await waitUntil("the prompt never showed on the card") {
            appState.sessions[self.sessionId]?.status == .waitingApproval
        }
        XCTAssertTrue(appState.permissionQueue.isEmpty, "nothing to answer on the island: the hook cannot approve")
        XCTAssertEqual(appState.displayOnlyWaitKind(forSession: sessionId), .approval)
        XCTAssertEqual(appState.sessions[sessionId]?.currentTool, "run_command")
        XCTAssertEqual(appState.sessions[sessionId]?.toolDescription, "touch /tmp/outside.txt")
        XCTAssertEqual(probe.steps, [6])
        XCTAssertEqual(probe.path, dir.path + "/antigravity-cli/conversations/\(sessionId).db")
        XCTAssertFalse(probe.ranOnMainThread)
    }

    func testAllowingTheCallInAntigravityPutsTheCardBackOnItsTool() async throws {
        let appState = appStateReadingNothing()
        let status = StepStatusBox(9)
        appState.storeReaders.antigravitySteps = { _, _ in .init(statuses: [6: status.value], lastStepIndex: 6) }
        try openQuietToolCall(in: appState, step: 6)
        appState.checkAntigravityOpenToolCalls()
        await waitUntil("the prompt never showed on the card") {
            appState.sessions[self.sessionId]?.status == .waitingApproval
        }

        // Allowed: a long command runs on, and its PostToolUse is minutes away.
        status.value = 2
        await waitUntil("the read never landed") { !appState.antigravityStepReadsInFlight.contains(self.sessionId) }
        appState.checkAntigravityOpenToolCalls()
        await waitUntil("the card stayed on the prompt") { appState.sessions[self.sessionId]?.status == .running }
        XCTAssertNil(appState.displayOnlyWaitKind(forSession: sessionId))
        XCTAssertEqual(appState.sessions[sessionId]?.currentTool, "run_command")
    }

    func testACallDeclinedAtThePromptSettlesTheCardIdle() async throws {
        let appState = appStateReadingNothing()
        let status = StepStatusBox(9)
        appState.storeReaders.antigravitySteps = { _, _ in .init(statuses: [6: status.value], lastStepIndex: 6) }
        try openQuietToolCall(in: appState, step: 6)
        appState.checkAntigravityOpenToolCalls()
        await waitUntil("the prompt never showed on the card") {
            appState.sessions[self.sessionId]?.status == .waitingApproval
        }

        // "No, cancel": no PostToolUse, no Stop — only the step's status.
        status.value = 7
        await waitUntil("the read never landed") { !appState.antigravityStepReadsInFlight.contains(self.sessionId) }
        appState.checkAntigravityOpenToolCalls()
        await waitUntil("the declined call left its card waiting") { appState.sessions[self.sessionId]?.status == .idle }
        XCTAssertNil(appState.sessions[sessionId]?.currentTool)
        XCTAssertNil(appState.sessions[sessionId]?.toolDescription)
        XCTAssertNil(appState.antigravityOpenToolCalls[sessionId])
    }

    func testARunningCallCancelledWithEscSettlesTheCardIdle() async throws {
        let appState = appStateReadingNothing()
        appState.storeReaders.antigravitySteps = { _, _ in .init(statuses: [17: 6], lastStepIndex: 17) }
        try openQuietToolCall(in: appState, step: 17)

        appState.checkAntigravityOpenToolCalls()
        await waitUntil("the cancelled call left its card running") { appState.sessions[self.sessionId]?.status == .idle }
        XCTAssertNil(appState.sessions[sessionId]?.currentTool)
    }

    func testACutTurnReadsStoppedRatherThanDone() async throws {
        let appState = appStateReadingNothing()
        appState.storeReaders.antigravitySteps = { _, _ in .init(statuses: [17: 6], lastStepIndex: 17) }
        try openQuietToolCall(in: appState, step: 17)

        appState.checkAntigravityOpenToolCalls()
        await waitUntil("the cancelled call left its card running") { appState.sessions[self.sessionId]?.status == .idle }
        let session = try XCTUnwrap(appState.sessions[sessionId])
        XCTAssertTrue(session.interrupted)
        XCTAssertEqual(SessionCardStatus(session), .stopped)

        // The next turn ends on its own terms.
        appState.handleEvent(try agyEvent("PreToolUse", step: 20))
        appState.handleEvent(try agyEvent("PostToolUse", step: 20))
        appState.handleEvent(try agyEvent("Stop", step: nil, extra: ["fullyIdle": true]))
        XCTAssertEqual(appState.sessions[sessionId]?.status, .idle)
        XCTAssertEqual(appState.sessions[sessionId]?.interrupted, false)
    }

    func testACallStillAtWorkLeavesItsCardRunning() async throws {
        let appState = appStateReadingNothing()
        let probe = StepReadProbe()
        appState.storeReaders.antigravitySteps = { path, steps in
            probe.record(path: path, steps: steps)
            return .init(statuses: [6: 2], lastStepIndex: 6)
        }
        try openQuietToolCall(in: appState, step: 6)

        appState.checkAntigravityOpenToolCalls()
        XCTAssertTrue(appState.antigravityStepReadsInFlight.contains(sessionId), "the store was asked")
        await waitUntil("the read never landed") { !appState.antigravityStepReadsInFlight.contains(self.sessionId) }
        XCTAssertEqual(probe.calls, 1)
        XCTAssertEqual(appState.sessions[sessionId]?.status, .running)
        XCTAssertEqual(appState.sessions[sessionId]?.currentTool, "run_command")
    }

    // MARK: - Which calls are open

    func testACallItsPostToolUseClosedIsNotAskedAbout() async throws {
        let appState = appStateReadingNothing()
        let probe = StepReadProbe()
        appState.storeReaders.antigravitySteps = { path, steps in
            probe.record(path: path, steps: steps)
            return .init(statuses: [6: 7], lastStepIndex: 6)
        }
        try openQuietToolCall(in: appState, step: 6)
        appState.handleEvent(try agyEvent("PostToolUse", step: 6))
        appState.sessions[sessionId]?.lastActivity = Date().addingTimeInterval(-10)

        appState.checkAntigravityOpenToolCalls()
        XCTAssertFalse(appState.antigravityStepReadsInFlight.contains(sessionId), "no read was started")
        XCTAssertEqual(probe.calls, 0)
        XCTAssertEqual(appState.sessions[sessionId]?.status, .processing)
    }

    func testOnlyTheCallsStillOpenAreAskedAbout() async throws {
        let appState = appStateReadingNothing()
        let probe = StepReadProbe()
        appState.storeReaders.antigravitySteps = { path, steps in
            probe.record(path: path, steps: steps)
            return .init(statuses: [3: 9], lastStepIndex: 4)
        }
        // Antigravity runs a planner step's tool calls side by side.
        appState.handleEvent(try agyEvent("PreToolUse", step: 2, tool: "read_file", args: ["AbsolutePath": "/tmp/a"]))
        appState.handleEvent(try agyEvent("PreToolUse", step: 3))
        appState.handleEvent(try agyEvent("PreToolUse", step: 4, tool: "read_file", args: ["AbsolutePath": "/tmp/b"]))
        appState.handleEvent(try agyEvent("PostToolUse", step: 2, tool: "read_file"))
        appState.sessions[sessionId]?.lastActivity = Date().addingTimeInterval(-10)

        appState.checkAntigravityOpenToolCalls()
        await waitUntil("the prompt never showed on the card") {
            appState.sessions[self.sessionId]?.status == .waitingApproval
        }
        XCTAssertEqual(probe.steps, [3, 4])
        XCTAssertEqual(appState.sessions[sessionId]?.currentTool, "run_command", "the card names the call being asked about")
        XCTAssertEqual(appState.sessions[sessionId]?.toolDescription, "touch /tmp/outside.txt")
    }

    func testAHookForAnotherCallLeavesThePromptUp() async throws {
        let appState = appStateReadingNothing()
        let probe = StepReadProbe()
        appState.storeReaders.antigravitySteps = { path, steps in
            probe.record(path: path, steps: steps)
            return .init(statuses: [3: 9, 4: 2], lastStepIndex: 4)
        }
        appState.handleEvent(try agyEvent("PreToolUse", step: 3))
        appState.handleEvent(try agyEvent("PreToolUse", step: 4, tool: "read_file", args: ["AbsolutePath": "/tmp/b"]))
        appState.sessions[sessionId]?.lastActivity = Date().addingTimeInterval(-10)
        appState.checkAntigravityOpenToolCalls()
        await waitUntil("the prompt never showed on the card") {
            appState.sessions[self.sessionId]?.status == .waitingApproval
        }

        // The other call finishes while the prompt is still up.
        appState.handleEvent(try agyEvent("PostToolUse", step: 4, tool: "read_file"))
        XCTAssertEqual(appState.sessions[sessionId]?.status, .waitingApproval)
        XCTAssertEqual(appState.displayOnlyWaitKind(forSession: sessionId), .approval)
        XCTAssertEqual(appState.sessions[sessionId]?.toolDescription, "touch /tmp/outside.txt")

        // Allowed, and done: the prompt's own PostToolUse moves the card on.
        appState.handleEvent(try agyEvent("PostToolUse", step: 3))
        XCTAssertEqual(appState.sessions[sessionId]?.status, .processing)
        XCTAssertNil(appState.displayOnlyWaitKind(forSession: sessionId))
        XCTAssertNil(appState.antigravityPromptSteps[sessionId])
    }

    func testAnAnsweredPromptHandsTheCardToTheNextOne() async throws {
        let appState = appStateReadingNothing()
        let first = StepStatusBox(9)
        appState.storeReaders.antigravitySteps = { _, _ in
            .init(statuses: [3: first.value, 4: 9], lastStepIndex: 4)
        }
        appState.handleEvent(try agyEvent("PreToolUse", step: 3))
        appState.handleEvent(try agyEvent("PreToolUse", step: 4, args: ["CommandLine": "rm /tmp/other.txt"]))
        appState.sessions[sessionId]?.lastActivity = Date().addingTimeInterval(-10)
        appState.checkAntigravityOpenToolCalls()
        await waitUntil("the first prompt never showed on the card") {
            appState.sessions[self.sessionId]?.toolDescription == "touch /tmp/outside.txt"
                && appState.sessions[self.sessionId]?.status == .waitingApproval
        }

        first.value = 2
        await waitUntil("the read never landed") { !appState.antigravityStepReadsInFlight.contains(self.sessionId) }
        appState.checkAntigravityOpenToolCalls()
        await waitUntil("the card kept naming the answered prompt") {
            appState.sessions[self.sessionId]?.toolDescription == "rm /tmp/other.txt"
        }
        XCTAssertEqual(appState.sessions[sessionId]?.status, .waitingApproval)
        XCTAssertEqual(appState.antigravityPromptSteps[sessionId], 4)
    }

    func testABackgroundCommandStopKeepsCallsOpenAndResumesToolLabel() async throws {
        let appState = appStateReadingNothing()
        let probe = StepReadProbe()
        appState.storeReaders.antigravitySteps = { path, steps in
            probe.record(path: path, steps: steps)
            return .init(statuses: [9: 2], lastStepIndex: 11)
        }
        // A command sent to the background: the turn pauses while it runs.
        try openQuietToolCall(in: appState, step: 9)
        appState.handleEvent(try agyEvent("Stop", step: nil, extra: [
            "fullyIdle": false,
            "terminationReason": "NO_TOOL_CALL",
            "error": "",
        ]))
        XCTAssertNotNil(appState.antigravityOpenToolCalls[sessionId]?[9])
        XCTAssertEqual(appState.sessions[sessionId]?.status, .running)
        XCTAssertEqual(appState.sessions[sessionId]?.currentTool, "run_command")

        // An unrelated tool check runs and completes while the command keeps running.
        appState.handleEvent(try agyEvent("PreToolUse", step: 10, tool: "manage_task", args: [:]))
        appState.handleEvent(try agyEvent("PostToolUse", step: 10, tool: "manage_task", args: [:]))
        appState.handleEvent(try agyEvent("Stop", step: nil, extra: [
            "fullyIdle": false,
            "terminationReason": "NO_TOOL_CALL",
            "error": "",
        ]))
        XCTAssertEqual(appState.sessions[sessionId]?.status, .running)
        XCTAssertEqual(appState.sessions[sessionId]?.currentTool, "run_command")
        XCTAssertEqual(appState.sessions[sessionId]?.toolDescription, "touch /tmp/outside.txt")

        // The background command stays monitored through cleanup ticks while running.
        appState.sessions[sessionId]?.lastActivity = Date().addingTimeInterval(-10)
        appState.checkAntigravityOpenToolCalls()
        await waitUntil("the background command store read never landed") {
            probe.calls == 1 && !appState.antigravityStepReadsInFlight.contains(self.sessionId)
        }
        XCTAssertEqual(appState.sessions[sessionId]?.status, .running)

        // The command finishes: its PostToolUse, the model's word on it, final Stop.
        appState.handleEvent(try agyEvent("PostToolUse", step: 9))
        appState.handleEvent(try agyEvent("Stop", step: nil, extra: [
            "fullyIdle": true,
            "terminationReason": "NO_TOOL_CALL",
            "error": "",
        ]))
        XCTAssertNil(appState.antigravityOpenToolCalls[sessionId])
        XCTAssertEqual(appState.sessions[sessionId]?.status, .idle)
    }

    func testACanceledStopClosesOpenCalls() throws {
        let appState = appStateReadingNothing()
        try openQuietToolCall(in: appState, step: 9)
        appState.handleEvent(try agyEvent("Stop", step: nil, extra: [
            "fullyIdle": false,
            "terminationReason": "USER_CANCELED",
            "error": "",
        ]))
        XCTAssertNil(appState.antigravityOpenToolCalls[sessionId])
        XCTAssertEqual(appState.sessions[sessionId]?.status, .idle)
        XCTAssertTrue(appState.sessions[sessionId]?.interrupted == true)
    }

    func testCanceledBackgroundCommandSettlesEvenWhenLaterStepsExist() async throws {
        let appState = appStateReadingNothing()
        let probe = StepReadProbe()
        appState.storeReaders.antigravitySteps = { path, steps in
            probe.record(path: path, steps: steps)
            // Step 9 was cancelled (6) after later steps (10, 11) had already run.
            return .init(statuses: [9: 6], lastStepIndex: 11)
        }
        try openQuietToolCall(in: appState, step: 9)
        appState.handleEvent(try agyEvent("Stop", step: nil, extra: [
            "fullyIdle": false,
            "terminationReason": "NO_TOOL_CALL",
            "error": "",
        ]))
        appState.sessions[sessionId]?.lastActivity = Date().addingTimeInterval(-10)
        appState.checkAntigravityOpenToolCalls()
        await waitUntil("canceled background command never settled") {
            probe.calls == 1 && !appState.antigravityStepReadsInFlight.contains(self.sessionId)
        }
        XCTAssertEqual(appState.sessions[sessionId]?.status, .idle)
        XCTAssertTrue(appState.sessions[sessionId]?.interrupted == true)
        XCTAssertNil(appState.antigravityOpenToolCalls[sessionId])
    }

    func testBackgroundWaitWithoutOpenToolCallsEventuallyTimesOut() throws {
        let appState = appStateReadingNothing()
        defer { appState.removeSession(sessionId) }
        // Start with the current PID so processMonitor watches the session,
        // exercising Section 2a's watched-process safety net directly.
        appState.handleEvent(try agyEvent("SessionStart", step: nil, extra: [
            "_ppid": Int(getpid()),
        ]))
        appState.handleEvent(try agyEvent("Stop", step: nil, extra: [
            "fullyIdle": false,
            "terminationReason": "NO_TOOL_CALL",
            "error": "",
        ]))

        XCTAssertEqual(appState.sessions[sessionId]?.status, .running)
        XCTAssertEqual(appState.sessions[sessionId]?.currentTool, AntigravityHookContract.backgroundTaskLabel)

        appState.sessions[sessionId]?.lastActivity = Date().addingTimeInterval(-300)
        appState.cleanupIdleSessions()
        XCTAssertEqual(appState.sessions[sessionId]?.status, .running, "within the 600s background wait ceiling")

        appState.sessions[sessionId]?.lastActivity = Date().addingTimeInterval(-601)
        appState.cleanupIdleSessions()
        XCTAssertEqual(appState.sessions[sessionId]?.status, .idle)
        XCTAssertNil(appState.sessions[sessionId]?.currentTool)
    }

    func testNonAntigravityUnwatchedToolStillTimesOutAt180Seconds() throws {
        let appState = appStateReadingNothing()
        var claude = SessionSnapshot(startTime: Date().addingTimeInterval(-300))
        claude.source = "claude"
        claude.status = .running
        claude.currentTool = "Bash"
        claude.lastActivity = Date().addingTimeInterval(-200)
        appState.sessions["claude-stuck"] = claude

        appState.cleanupIdleSessions()
        XCTAssertEqual(appState.sessions["claude-stuck"]?.status, .idle)
    }

    func testAHookThatLandsWhileTheStoreIsReadWins() async throws {
        let appState = appStateReadingNothing()
        let probe = StepReadProbe()
        let release = DispatchSemaphore(value: 0)
        defer { release.signal() }
        appState.storeReaders.antigravitySteps = { path, steps in
            probe.record(path: path, steps: steps)
            _ = release.wait(timeout: .now() + asyncTestTimeout)
            return .init(statuses: [6: 7], lastStepIndex: 6)
        }
        try openQuietToolCall(in: appState, step: 6)

        appState.checkAntigravityOpenToolCalls()
        await waitUntil("the read never started") { probe.calls == 1 }
        appState.handleEvent(try agyEvent("PostToolUse", step: 6))
        release.signal()
        await waitUntil("the read never landed") { !appState.antigravityStepReadsInFlight.contains(self.sessionId) }
        XCTAssertEqual(appState.sessions[sessionId]?.status, .processing, "the card follows the hook, not the stale read")
    }

    func testACardThatJustHeardFromItsHooksIsLeftAlone() async throws {
        let appState = appStateReadingNothing()
        let probe = StepReadProbe()
        appState.storeReaders.antigravitySteps = { path, steps in
            probe.record(path: path, steps: steps)
            return .init(statuses: [6: 7], lastStepIndex: 6)
        }
        appState.handleEvent(try agyEvent("PreToolUse", step: 6))

        appState.checkAntigravityOpenToolCalls()
        XCTAssertFalse(appState.antigravityStepReadsInFlight.contains(sessionId),
                       "its PostToolUse may be a moment behind")
        XCTAssertEqual(probe.calls, 0)
        XCTAssertEqual(appState.sessions[sessionId]?.status, .running)
    }

    func testACardWhoseTranscriptIsAnotherConversationsIsNotAskedAbout() async throws {
        let appState = appStateReadingNothing()
        let probe = StepReadProbe()
        appState.storeReaders.antigravitySteps = { path, steps in
            probe.record(path: path, steps: steps)
            return .init(statuses: [6: 7], lastStepIndex: 6)
        }
        // Another conversation's step 6 says nothing about this card's.
        appState.handleEvent(try agyEvent("PreToolUse", step: 6, extra: [
            "transcript_path": dir.path
                + "/antigravity-cli/brain/0b1e2c3d-other/.system_generated/logs/transcript.jsonl",
        ]))
        appState.sessions[sessionId]?.lastActivity = Date().addingTimeInterval(-10)

        appState.checkAntigravityOpenToolCalls()
        XCTAssertFalse(appState.antigravityStepReadsInFlight.contains(sessionId), "no read was started")
        XCTAssertEqual(probe.calls, 0)
        XCTAssertEqual(appState.sessions[sessionId]?.status, .running)
    }

    func testAnotherAgentsToolCallsAreNotTracked() throws {
        let appState = appStateReadingNothing()
        appState.handleEvent(try agyEvent("PreToolUse", step: 6, source: "claude"))
        XCTAssertTrue(appState.antigravityOpenToolCalls.isEmpty)
    }

    // MARK: - Reading the store again

    func testAStoreNothingWasWrittenToIsNotReadAgain() async throws {
        let appState = appStateReadingNothing()
        let probe = StepReadProbe()
        let writes = StepStatusBox(1)
        appState.storeReaders.antigravityStoreStamp = { _ in Self.stamp(writes.value) }
        appState.storeReaders.antigravitySteps = { path, steps in
            probe.record(path: path, steps: steps)
            return .init(statuses: [6: 9], lastStepIndex: 6)
        }
        try openQuietToolCall(in: appState, step: 6)
        appState.checkAntigravityOpenToolCalls()
        await waitUntil("the prompt never showed on the card") {
            appState.sessions[self.sessionId]?.status == .waitingApproval
        }
        await waitUntil("the read never landed") { !appState.antigravityStepReadsInFlight.contains(self.sessionId) }

        // The prompt stays up and Antigravity writes nothing: a tick only
        // takes the stamp.
        for _ in 0..<3 {
            appState.checkAntigravityOpenToolCalls()
            await waitUntil("the tick never finished") { !appState.antigravityStepReadsInFlight.contains(self.sessionId) }
        }
        XCTAssertEqual(probe.calls, 1, "a store nothing was written to was read again")
        XCTAssertEqual(appState.sessions[sessionId]?.status, .waitingApproval)
        XCTAssertEqual(appState.displayOnlyWaitKind(forSession: sessionId), .approval)

        // The user answers in Antigravity, which writes the step's status.
        writes.value = 2
        appState.checkAntigravityOpenToolCalls()
        await waitUntil("the store was not read after a write") { probe.calls == 2 }
    }

    func testAHookSinceTheLastReadHasTheStoreReadAgain() async throws {
        let appState = appStateReadingNothing()
        let probe = StepReadProbe()
        appState.storeReaders.antigravityStoreStamp = { _ in Self.stamp(1) }
        appState.storeReaders.antigravitySteps = { path, steps in
            probe.record(path: path, steps: steps)
            return .init(statuses: [3: 2, 4: 2], lastStepIndex: 4)
        }
        appState.handleEvent(try agyEvent("PreToolUse", step: 3))
        appState.handleEvent(try agyEvent("PreToolUse", step: 4, tool: "read_file", args: ["AbsolutePath": "/tmp/b"]))
        appState.sessions[sessionId]?.lastActivity = Date().addingTimeInterval(-10)
        appState.checkAntigravityOpenToolCalls()
        await waitUntil("the read never landed") {
            probe.calls == 1 && !appState.antigravityStepReadsInFlight.contains(self.sessionId)
        }

        // Another call ends; the stamp is the same, the card is not.
        appState.handleEvent(try agyEvent("PostToolUse", step: 4, tool: "read_file"))
        appState.sessions[sessionId]?.lastActivity = Date().addingTimeInterval(-10)
        appState.checkAntigravityOpenToolCalls()
        await waitUntil("the card was not asked about after its hook") { probe.calls == 2 }
        XCTAssertEqual(probe.steps, [3])
    }

    // MARK: - The store

    func testStepsAreReadFromTheConversationDatabase() throws {
        let path = try makeConversationDatabase(steps: [(5, 3), (6, 9), (7, 2)])
        XCTAssertEqual(
            AntigravityStepReader.read(databasePath: path, steps: [6, 7, 40]),
            .init(statuses: [6: 9, 7: 2], lastStepIndex: 7)
        )
    }

    func testADatabaseItsWriterClosedIsStillRead() throws {
        // `agy` back at its prompt holds no connection: WAL mode, no -wal/-shm.
        let path = try makeConversationDatabase(steps: [(16, 3), (17, 6)], closedWAL: true)
        XCTAssertEqual(
            AntigravityStepReader.read(databasePath: path, steps: [17]),
            .init(statuses: [17: 6], lastStepIndex: 17)
        )
        XCTAssertFalse(FileManager.default.fileExists(atPath: path + "-wal"), "reading created -wal")
        XCTAssertFalse(FileManager.default.fileExists(atPath: path + "-shm"), "reading created -shm")
    }

    func testAStoreThatIsMissingOrShapedDifferentlySaysNothing() throws {
        XCTAssertNil(AntigravityStepReader.read(databasePath: dir.path + "/nope.db", steps: [1]))

        let path = dir.appendingPathComponent("other.db").path
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open(path, &db), SQLITE_OK)
        XCTAssertEqual(sqlite3_exec(db, "CREATE TABLE steps (id TEXT, state TEXT);", nil, nil, nil), SQLITE_OK)
        sqlite3_close_v2(db)
        XCTAssertNil(AntigravityStepReader.read(databasePath: path, steps: [1]))

        // Same column names, other types: "9" would sort after "10".
        let textPath = dir.appendingPathComponent("text.db").path
        XCTAssertEqual(sqlite3_open(textPath, &db), SQLITE_OK)
        XCTAssertEqual(sqlite3_exec(db, """
            CREATE TABLE steps (idx TEXT, status TEXT);
            INSERT INTO steps VALUES ('9', 'failed'), ('10', 'done');
            """, nil, nil, nil), SQLITE_OK)
        sqlite3_close_v2(db)
        XCTAssertNil(AntigravityStepReader.read(databasePath: textPath, steps: [9]))
    }

    func testReadingTheStoreLeavesItsStampWhereItWas() throws {
        XCTAssertNil(AntigravityStepReader.stamp(databasePath: dir.path + "/nope.db"))

        // `agy` holds the conversation open: WAL mode, -wal and -shm beside it.
        let path = try makeConversationDatabase(steps: [(5, 3), (6, 2)])
        var writer: OpaquePointer?
        XCTAssertEqual(sqlite3_open(path, &writer), SQLITE_OK)
        defer { sqlite3_close_v2(writer) }
        XCTAssertEqual(sqlite3_exec(writer, """
            PRAGMA journal_mode=WAL;
            UPDATE steps SET status = 9 WHERE idx = 6;
            """, nil, nil, nil), SQLITE_OK)
        let asked = try XCTUnwrap(AntigravityStepReader.stamp(databasePath: path))
        XCTAssertNotNil(asked.writeAheadLog)

        XCTAssertEqual(AntigravityStepReader.read(databasePath: path, steps: [6])?.statuses, [6: 9])
        XCTAssertEqual(AntigravityStepReader.stamp(databasePath: path), asked,
                       "reading moved the stamp: every tick would read again")

        // Declined: Antigravity commits the step's new status.
        XCTAssertEqual(sqlite3_exec(writer, "UPDATE steps SET status = 7 WHERE idx = 6;", nil, nil, nil), SQLITE_OK)
        XCTAssertNotEqual(AntigravityStepReader.stamp(databasePath: path), asked)
        XCTAssertEqual(AntigravityStepReader.read(databasePath: path, steps: [6])?.statuses, [6: 7])
    }

    func testTheLastStepIsReadEvenWhenItIsNotAskedFor() throws {
        let path = try makeConversationDatabase(steps: [(6, 7), (7, 3), (8, 2)])
        XCTAssertEqual(
            AntigravityStepReader.read(databasePath: path, steps: [6]),
            .init(statuses: [6: 7], lastStepIndex: 8)
        )
    }

    // MARK: - Helpers

    /// Readers that find nothing, so a test only exercises the one it installs.
    private func appStateReadingNothing() -> AppState {
        let appState = AppState()
        appState.storeReaders = .inert
        return appState
    }

    private func agyEvent(
        _ name: String,
        step: Int?,
        tool: String = "run_command",
        args: [String: Any] = ["CommandLine": "touch /tmp/outside.txt"],
        source: String = "google-antigravity",
        extra: [String: Any] = [:]
    ) throws -> HookEvent {
        var payload: [String: Any] = [
            "hook_event_name": name,
            "_source": source,
            "conversationId": sessionId,
            "session_id": sessionId,
            "transcript_path": dir.path
                + "/antigravity-cli/brain/\(sessionId)/.system_generated/logs/transcript.jsonl",
        ]
        if let step {
            payload["stepIdx"] = step
            payload["toolCall"] = ["name": tool, "args": args]
        }
        payload.merge(extra) { _, new in new }
        return try XCTUnwrap(HookEvent(from: JSONSerialization.data(withJSONObject: payload)))
    }

    /// A store stamp that moves when `writes` does.
    nonisolated private static func stamp(_ writes: Int) -> AntigravityStepReader.Stamp {
        .init(database: .init(inode: 1, size: Int64(writes), modifiedNanoseconds: Int64(writes)), writeAheadLog: nil)
    }

    /// A card whose `PreToolUse` for `step` was the last it heard, a while ago.
    private func openQuietToolCall(in appState: AppState, step: Int) throws {
        appState.handleEvent(try agyEvent("PreToolUse", step: step))
        appState.sessions[sessionId]?.lastActivity = Date().addingTimeInterval(-10)
    }

    /// The columns of Antigravity's `steps` table that are read, plus one that is not.
    private func makeConversationDatabase(steps: [(idx: Int, status: Int)], closedWAL: Bool = false) throws -> String {
        let path = dir.appendingPathComponent("\(UUID().uuidString).db").path
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open(path, &db), SQLITE_OK)
        if closedWAL {
            XCTAssertEqual(sqlite3_exec(db, "PRAGMA journal_mode=WAL;", nil, nil, nil), SQLITE_OK)
        }
        let rows = steps.map { "(\($0.idx), 132, \($0.status))" }.joined(separator: ", ")
        XCTAssertEqual(sqlite3_exec(db, """
            CREATE TABLE steps (
                idx integer, step_type integer NOT NULL DEFAULT 0, status integer NOT NULL DEFAULT 0,
                PRIMARY KEY (idx)
            );
            INSERT INTO steps (idx, step_type, status) VALUES \(rows);
            """, nil, nil, nil), SQLITE_OK)
        if closedWAL {
            XCTAssertEqual(sqlite3_exec(db, "PRAGMA wal_checkpoint(TRUNCATE);", nil, nil, nil), SQLITE_OK)
        }
        sqlite3_close_v2(db)
        if closedWAL {
            for suffix in ["-wal", "-shm"] {
                try? FileManager.default.removeItem(atPath: path + suffix)
            }
        }
        return path
    }
}

private final class StepStatusBox: @unchecked Sendable {
    private let lock = NSLock()
    private var _value: Int
    init(_ value: Int) { _value = value }
    var value: Int {
        get { lock.withLock { _value } }
        set { lock.withLock { _value = newValue } }
    }
}

private final class StepReadProbe: @unchecked Sendable {
    private let lock = NSLock()
    private var _calls = 0
    private var _ranOnMainThread = false
    private var _path: String?
    private var _steps: Set<Int> = []

    func record(path: String, steps: Set<Int>) {
        lock.withLock {
            _calls += 1
            if Thread.isMainThread { _ranOnMainThread = true }
            _path = path
            _steps = steps
        }
    }

    var calls: Int { lock.withLock { _calls } }
    var ranOnMainThread: Bool { lock.withLock { _ranOnMainThread } }
    var path: String? { lock.withLock { _path } }
    var steps: Set<Int> { lock.withLock { _steps } }
}
