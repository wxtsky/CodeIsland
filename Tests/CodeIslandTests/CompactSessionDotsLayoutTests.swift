import XCTest
@testable import CodeIsland
import CodeIslandCore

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

    /// "Only list Claude Desktop sessions" shortens the expanded list, not
    /// the notch: the dots, like the count they replace, stand for every
    /// session, a terminal one the list leaves out included.
    func testDotsCountTheSessionsTheListLeavesOut() {
        let saved = UserDefaults.standard.volatileDomain(forName: UserDefaults.argumentDomain)
        defer { UserDefaults.standard.setVolatileDomain(saved, forName: UserDefaults.argumentDomain) }
        UserDefaults.standard.setVolatileDomain(
            saved.merging([SettingsKey.listOnlyClaudeDesktopSessions: true]) { _, pinned in pinned },
            forName: UserDefaults.argumentDomain
        )
        let state = AppState()
        var desktop = SessionSnapshot()
        desktop.source = "claude"
        desktop.claudeDesktopSessionId = "local_0123"
        var terminal = SessionSnapshot()
        terminal.source = "claude"
        terminal.status = .running
        state.sessions = ["desktop": desktop, "terminal": terminal]
        state.refreshDerivedState()

        XCTAssertEqual(state.sessionListOrder(), ["desktop"], "the list leaves the terminal session out")
        let dots = CompactSessionDotsLayout.sessionIds(in: state)
        XCTAssertEqual(dots, ["terminal", "desktop"], "the working one first, as the list would order them")
        XCTAssertEqual(dots.count, state.totalSessionCount, "as many dots as the count they replace")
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
