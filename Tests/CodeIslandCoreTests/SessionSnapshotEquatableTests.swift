import XCTest
@testable import CodeIslandCore

/// The island's session cards skip redrawing while their snapshot compares
/// equal, so equality has to see every change a card shows.
final class SessionSnapshotEquatableTests: XCTestCase {
    func testAnyChangeToWhatACardShowsBreaksEquality() {
        var base = SessionSnapshot(startTime: Date(timeIntervalSinceReferenceDate: 1_000))
        base.source = "claude"
        base.addRecentMessage(ChatMessage(isUser: false, text: "Adding a filter bar."))
        let same = base
        XCTAssertEqual(base, same)

        var tool = base
        tool.currentTool = "Bash"
        XCTAssertNotEqual(base, tool)

        var reply = base
        reply.addRecentMessage(ChatMessage(isUser: false, text: "Done."))
        XCTAssertNotEqual(base, reply)

        var status = base
        status.status = .waitingApproval
        XCTAssertNotEqual(base, status)
    }

    func testAMessageIsEqualOnlyToItself() {
        // Messages are never edited in place: a new text is a new message,
        // with its own id. Equal text under another id still counts as a
        // change (the card redraws once), never the other way round.
        let message = ChatMessage(isUser: false, text: "Same words")
        let copy = message
        XCTAssertEqual(message, copy)
        XCTAssertNotEqual(message, ChatMessage(isUser: false, text: "Same words"))
        XCTAssertNotEqual(message, ChatMessage(isUser: false, text: "Other words"))
    }
}
