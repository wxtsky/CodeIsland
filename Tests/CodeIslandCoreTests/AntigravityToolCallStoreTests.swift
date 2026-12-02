import XCTest
@testable import CodeIslandCore

/// What Antigravity's conversation store says about tool calls its hooks left
/// open. Step statuses as `agy` 1.5.18 writes them: 3 done, 6 cancelled,
/// 7 failed, 9 waiting for the user; 2 while a tool runs.
final class AntigravityToolCallStoreTests: XCTestCase {
    private typealias Store = AntigravityToolCallStore

    // MARK: - Where the conversation database is

    func testDatabaseSitsBesideTheBrainDirectoryOfTheSameDataDirectory() {
        XCTAssertEqual(
            Store.databasePath(
                transcriptPath: "/Users/u/.gemini/antigravity-cli/brain/d05be0b6-dfba/.system_generated/logs/transcript.jsonl",
                conversationId: "d05be0b6-dfba"
            ),
            "/Users/u/.gemini/antigravity-cli/conversations/d05be0b6-dfba.db"
        )
        XCTAssertEqual(
            Store.databasePath(
                transcriptPath: "/Users/u/.gemini/antigravity/brain/92c061b3/.system_generated/logs/transcript_full.jsonl",
                conversationId: "92c061b3"
            ),
            "/Users/u/.gemini/antigravity/conversations/92c061b3.db"
        )
    }

    func testATranscriptThatIsNotAntigravitysHasNoDatabase() {
        XCTAssertNil(Store.databasePath(transcriptPath: nil, conversationId: "s"))
        XCTAssertNil(Store.databasePath(transcriptPath: "", conversationId: "s"))
        XCTAssertNil(Store.databasePath(transcriptPath: "/Users/u/.claude/projects/p/s.jsonl", conversationId: "s"))
        XCTAssertNil(Store.databasePath(transcriptPath: "/Users/u/.gemini/antigravity-cli/brain", conversationId: "brain"))
        XCTAssertNil(Store.databasePath(transcriptPath: "/tmp/project/brain/cache/log.jsonl", conversationId: "cache"))
    }

    func testAnotherConversationsTranscriptHasNoDatabaseForThisOne() {
        // Its steps are another trajectory's: this card's `stepIdx` means nothing there.
        let transcript = "/Users/u/.gemini/antigravity-cli/brain/aaaa-1111/.system_generated/logs/transcript.jsonl"
        XCTAssertNil(Store.databasePath(transcriptPath: transcript, conversationId: "bbbb-2222"))
        XCTAssertNil(Store.databasePath(transcriptPath: transcript, conversationId: ""))
        XCTAssertEqual(
            Store.databasePath(transcriptPath: transcript, conversationId: "aaaa-1111"),
            "/Users/u/.gemini/antigravity-cli/conversations/aaaa-1111.db"
        )
    }

    // MARK: - Reading the open calls

    func testAnOpenCallAtThePermissionPromptIsWaitingForTheUser() {
        let steps = Store.Steps(statuses: [6: 9], lastStepIndex: 6)
        XCTAssertEqual(Store.state(openSteps: [6], steps: steps), .waitingForUser(step: 6))
    }

    func testOfSeveralOpenCallsTheOneAtThePromptIsNamed() {
        let steps = Store.Steps(statuses: [2: 3, 3: 9, 4: 2], lastStepIndex: 4)
        XCTAssertEqual(Store.state(openSteps: [2, 3, 4], steps: steps), .waitingForUser(step: 3))
    }

    func testADeclinedCallTheTrajectoryStopsAtCutsTheTurn() {
        // "No, cancel" on the prompt: the step fails and nothing follows.
        let steps = Store.Steps(statuses: [6: 7], lastStepIndex: 6)
        XCTAssertEqual(Store.state(openSteps: [6], steps: steps), .turnCut)
    }

    func testACancelledCallTheTrajectoryStopsAtCutsTheTurn() {
        // Esc on the prompt, or on the running tool.
        let steps = Store.Steps(statuses: [17: 6], lastStepIndex: 17)
        XCTAssertEqual(Store.state(openSteps: [17], steps: steps), .turnCut)
    }

    func testAFailedCallTheModelMovedOnFromIsNotACutTurn() {
        // The model's next step is already there; the PostToolUse is on its way.
        let steps = Store.Steps(statuses: [6: 7], lastStepIndex: 7)
        XCTAssertEqual(Store.state(openSteps: [6], steps: steps), .unknown)
    }

    func testACallStillAtWorkIsRunning() {
        let steps = Store.Steps(statuses: [9: 2], lastStepIndex: 9)
        XCTAssertEqual(Store.state(openSteps: [9], steps: steps), .running)
    }

    func testOneCallStillAtWorkKeepsACancelledSiblingFromCuttingTheTurn() {
        let steps = Store.Steps(statuses: [4: 6, 5: 2], lastStepIndex: 5)
        XCTAssertEqual(Store.state(openSteps: [4, 5], steps: steps), .running)
    }

    func testCallsThatAllFinishedOnlyOweTheirPostToolUse() {
        let steps = Store.Steps(statuses: [4: 3], lastStepIndex: 4)
        XCTAssertEqual(Store.state(openSteps: [4], steps: steps), .unknown)
    }

    func testAStepTheStoreDoesNotHaveYetSettlesNothing() {
        let steps = Store.Steps(statuses: [:], lastStepIndex: 5)
        XCTAssertEqual(Store.state(openSteps: [6], steps: steps), .unknown)
        XCTAssertEqual(Store.state(openSteps: [], steps: steps), .unknown)
    }
}
