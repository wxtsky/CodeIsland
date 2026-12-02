import XCTest
@testable import CodeIsland

final class GeminiDesktopTests: XCTestCase {
    typealias Chat = GeminiDesktop.Chat

    func testDiscoversAnActiveTurnAtLaunchAndCompletesItOnce() {
        var tracker = GeminiDesktop.Tracker()
        let running = Chat(generating: true, window: 1, turn: "question")
        let finished = Chat(window: 1, turn: "question", reply: "the actual answer")
        let start = tracker.update(["Chat": running])
        XCTAssertEqual(start.map(\.event), ["UserPromptSubmit"])
        XCTAssertTrue(tracker.update(["Chat": running]).isEmpty)
        let stop = tracker.update(["Chat": finished])
        XCTAssertEqual(stop.map(\.event), ["Stop"])
        XCTAssertEqual(stop.first?.sessionID, start.first?.sessionID)
        XCTAssertEqual(stop.first?.payload["last_assistant_message"], "the actual answer")
        XCTAssertTrue(tracker.update(["Chat": finished]).isEmpty)
    }

    func testGeneratedTitleKeepsTheOriginalCard() {
        var tracker = GeminiDesktop.Tracker()
        let start = tracker.update(["Temporary": Chat(generating: true, window: 4, turn: "prompt")])
        let stop = tracker.update(["Generated title": Chat(window: 4, turn: "prompt", reply: "answer")])
        XCTAssertEqual(stop.map(\.event), ["Stop"])
        XCTAssertEqual(stop.first?.sessionID, start.first?.sessionID)
        XCTAssertEqual(stop.first?.title, "Generated title")
    }

    func testBackgroundCompletionNeverBorrowsTheOpenChatsReply() {
        var tracker = GeminiDesktop.Tracker()
        _ = tracker.update(["A": Chat(badge: .working), "B": Chat(generating: true, window: 2, turn: "B1")])
        let changes = tracker.update(["A": Chat(badge: .ready),
                                      "B": Chat(window: 2, turn: "B1", reply: "only for B")])
        XCTAssertEqual(changes.count, 2)
        XCTAssertNil(changes.first { $0.title == "A" }?.reply)
        XCTAssertEqual(changes.first { $0.title == "B" }?.reply, "only for B")
    }

    func testHistoricalRepliesAndDisappearingOrBlockedChatsNeverChime() {
        var tracker = GeminiDesktop.Tracker()
        let now = Date()
        XCTAssertTrue(tracker.update(["Past": Chat(badge: .ready, window: 2, turn: "old", reply: "old answer")]).isEmpty)
        _ = tracker.update(["A": Chat(badge: .working)], now: now)
        XCTAssertTrue(tracker.update([:], now: now.addingTimeInterval(1)).isEmpty)
        XCTAssertEqual(tracker.update([:], now: now.addingTimeInterval(65)).map(\.event), ["SessionEnd"])
        _ = tracker.update(["B": Chat(generating: true, turn: "new")])
        XCTAssertEqual(tracker.update(["B": Chat(badge: .attention)]).map(\.event), ["SessionEnd"])
        XCTAssertTrue(tracker.reset().isEmpty)
    }

    func testRapidTurnInSameChatHasItsOwnAnswer() {
        var tracker = GeminiDesktop.Tracker()
        _ = tracker.update(["A": Chat(window: 1, turn: "first", turnNumber: 1, reply: "previous reply")])
        let changes = tracker.update(["A": Chat(window: 1, turn: "second", turnNumber: 2, reply: "new reply")])
        XCTAssertEqual(changes.map(\.reply), ["new reply"])
    }

    func testRevisitingAnOlderTurnDoesNotReportACompletion() {
        var tracker = GeminiDesktop.Tracker()
        _ = tracker.update(["A": Chat(window: 1, turn: "second", turnNumber: 2, reply: "two")])
        XCTAssertTrue(tracker.update(["A": Chat(window: 1, turn: "first", turnNumber: 1, reply: "one")]).isEmpty)
    }

    func testRepeatedWorkingAndReadyForTheSameTurnProduceOneStop() {
        var tracker = GeminiDesktop.Tracker()
        let working = Chat(badge: .working, generating: true, window: 1, turn: "prompt", turnNumber: 1)
        let ready = Chat(badge: .ready, window: 1, turn: "prompt", turnNumber: 1, reply: "answer")
        let phases = [working, ready, working, ready, working, ready, working, ready]
        let events = phases.flatMap { tracker.update(["A": $0]) }
        XCTAssertEqual(events.map(\.event), ["UserPromptSubmit", "Stop"])
        let next = Chat(generating: true, window: 1, turn: "prompt", turnNumber: 2)
        XCTAssertEqual(tracker.update(["A": next]).map(\.event), ["UserPromptSubmit"])
    }

    func testSuccessiveTurnsAndAFastCompletionReuseTheConversationCard() {
        var tracker = GeminiDesktop.Tracker()
        let now = Date()
        var events: [GeminiDesktop.Change] = []
        for number in 1...2 {
            // More time than the duplicate-completion suppression interval.
            let at = now.addingTimeInterval(Double(number) * 1000)
            let prompt = "question \(number)"
            events += tracker.update(["A": Chat(generating: true, window: 1, turn: prompt, turnNumber: number)], now: at)
            events += tracker.update(["A": Chat(window: 1, turn: prompt, turnNumber: number, reply: "answer")], now: at)
        }
        events += tracker.update(["A": Chat(window: 1, turn: "quick", turnNumber: 3, reply: "quick reply")], now: now.addingTimeInterval(3000))
        XCTAssertEqual(events.map(\.event), ["UserPromptSubmit", "Stop", "UserPromptSubmit", "Stop", "Stop"])
        XCTAssertEqual(Set(events.map(\.sessionID)).count, 1)
        XCTAssertEqual(events.last?.reply, "quick reply")
    }

    func testRenamedChatKeepsItsCardButANewChatCanReuseTheTemporaryTitle() {
        var tracker = GeminiDesktop.Tracker()
        let start = tracker.update(["Temporary": Chat(generating: true, window: 3, turn: "one")])
        _ = tracker.update(["Generated": Chat(window: 3, turn: "one", reply: "done")])
        let next = tracker.update(["Generated": Chat(generating: true, window: 3, turn: "two")])
        let other = tracker.update(["Generated": Chat(badge: .working),
                                    "Temporary": Chat(generating: true, window: 3, turn: "two")])
        XCTAssertEqual(start.first?.sessionID, next.first?.sessionID)
        XCTAssertEqual(other.count, 1)
        XCTAssertNotEqual(other.first?.sessionID, start.first?.sessionID)
    }

    func testDuplicateTitlesDoNotInheritAnAmbiguousCard() {
        var tracker = GeminiDesktop.Tracker()
        let first = tracker.update(["Shared": Chat(generating: true, window: 1, turn: "first")])
        let ambiguous = Chat(badge: .working, ambiguous: true)
        XCTAssertEqual(tracker.update(["Shared": ambiguous]).map(\.event), ["SessionEnd"])
        XCTAssertTrue(tracker.update(["Shared": ambiguous]).isEmpty)
        let second = tracker.update(["Shared": Chat(generating: true, window: 2, turn: "another")])
        XCTAssertEqual(second.count, 1)
        XCTAssertNotEqual(second.first?.sessionID, first.first?.sessionID)
    }

    func testRestoredBackgroundConversationKeepsItsCardAcrossMonitorResets() {
        let restored = GeminiDesktop.conversationSessionPrefix + UUID().uuidString
        var tracker = GeminiDesktop.Tracker(sessionIDsByTitle: ["A": restored])
        let first = tracker.update(["A": Chat(badge: .working), "B": Chat(badge: .working)])
        XCTAssertEqual(first.first { $0.title == "A" }?.sessionID, restored)
        XCTAssertEqual(Set(first.map(\.sessionID)).count, 2)
        _ = tracker.update(["A": Chat(badge: .ready), "B": Chat(badge: .ready)])
        _ = tracker.reset()
        XCTAssertEqual(tracker.update(["A": Chat(badge: .working)]).first?.sessionID, restored)
    }

    func testLocalizedBadgesPreservePunctuationInTheTitle() {
        let chinese = GeminiDesktop.BadgeLabels(format: "“%1$@”，%2$@", labels: [("进行中", .working)])
        XCTAssertEqual(chinese.parse("“A，B”，进行中")?.0, "A，B")
        XCTAssertNil(chinese.parse("进行中"))
        let reversed = GeminiDesktop.BadgeLabels(format: "%2$@: %1$@", labels: [("Ready", .ready)])
        XCTAssertEqual(reversed.parse("Ready: A: B")?.0, "A: B")
    }
}
