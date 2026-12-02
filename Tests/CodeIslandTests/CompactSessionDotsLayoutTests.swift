import XCTest
@testable import CodeIsland

/// The collapsed bar's session dots (Settings → "Session Dots in Compact
/// Bar"): a session that is doing or wanting something gets a filled dot in
/// its status colour, a resting one (idle, done, stopped) a grey ring, and
/// past eight sessions the rest collapse into `+N`.
@MainActor
final class CompactSessionDotsLayoutTests: XCTestCase {

    func testActiveStatusesFillAndRestingStatusesRing() {
        for status in [SessionCardStatus.needsYou, .working, .thinking, .error] {
            XCTAssertTrue(CompactSessionDotsLayout.isFilled(status), "\(status) should be a filled dot")
        }
        // A turn you stopped rests: its coral would pass for the needs-you
        // orange at 6pt.
        for status in [SessionCardStatus.idle, .done, .stopped] {
            XCTAssertFalse(CompactSessionDotsLayout.isFilled(status), "\(status) should be a ring")
        }
        // Every status is decided — a new case has to pick a side here.
        XCTAssertEqual(SessionCardStatus.allCases.count, 7)
    }

    func testDotsKeepTheListOrder() {
        let model = CompactSessionDotsLayout.model([
            (id: "a", status: .needsYou), (id: "b", status: .done), (id: "c", status: .working),
        ])
        XCTAssertEqual(model.dots.map(\.id), ["a", "b", "c"])
        XCTAssertEqual(model.dots.map(\.isFilled), [true, false, true])
        XCTAssertEqual(model.overflow, 0)
    }

    func testEightSessionsFitWithoutALabel() {
        let sessions = (0..<8).map { (id: "s\($0)", status: SessionCardStatus.working) }
        let model = CompactSessionDotsLayout.model(sessions)
        XCTAssertEqual(model.dots.count, 8)
        XCTAssertEqual(model.overflow, 0)
    }

    func testPastTheCapTheRestBecomePlusN() {
        let sessions = (0..<11).map { (id: "s\($0)", status: SessionCardStatus.idle) }
        let model = CompactSessionDotsLayout.model(sessions)
        XCTAssertEqual(model.dots.count, CompactSessionDotsLayout.maxDots)
        XCTAssertEqual(model.dots.last?.id, "s7")
        XCTAssertEqual(model.overflow, 3)
    }

    func testTheSummaryNamesEachSessionWithItsStatusWord() {
        let saved = L10n.shared.language
        L10n.shared.language = "en"
        defer { L10n.shared.language = saved }
        let summary = CompactSessionDotsLayout.summary([
            (name: "api", status: .needsYou), (name: "web", status: .stopped), (name: "docs", status: .error),
        ])
        XCTAssertEqual(summary, "api · NEEDS YOU\nweb · STOPPED\ndocs · ERROR")
    }

    func testNoSessionsDrawNothing() {
        let model = CompactSessionDotsLayout.model([])
        XCTAssertTrue(model.dots.isEmpty)
        XCTAssertEqual(model.overflow, 0)
    }
}
