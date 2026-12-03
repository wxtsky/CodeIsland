import XCTest
@testable import CodeIsland
import CodeIslandCore

/// A Buddy button press sends back the sourceId on screen, and the island
/// focuses a session of that agent. "Of that agent" has to mean what the
/// frame meant: the slot a session's source folds onto, Claude's for a
/// source without one. Matching the slot's own source name only missed every
/// session shown on a family slot (`traecli` on Trae's, `qoder-cli` on
/// Qoder's) and every session shown as Claude without being Claude Code.
final class ESP32FocusCoordinatorTests: XCTestCase {

    func testAPressFindsTheSessionsTheFrameShowedOnThatSlot() {
        XCTAssertTrue(ESP32FocusCoordinator.showsSession(of: "traecli", as: .trae))
        XCTAssertTrue(ESP32FocusCoordinator.showsSession(of: "qoder-cli", as: .qoder))
        XCTAssertTrue(ESP32FocusCoordinator.showsSession(of: "cursor-cli", as: .cursor))
        XCTAssertTrue(ESP32FocusCoordinator.showsSession(of: "google-antigravity", as: .antigravity))
        XCTAssertFalse(ESP32FocusCoordinator.showsSession(of: "google-antigravity", as: .gemini))
        XCTAssertTrue(ESP32FocusCoordinator.showsSession(of: "aiwork-cli", as: .aiwork))
        XCTAssertTrue(ESP32FocusCoordinator.showsSession(of: "mimo", as: .mimo))
        XCTAssertFalse(ESP32FocusCoordinator.showsSession(of: "mimo", as: .opencode))
    }

    /// A source with no slot of its own is drawn as Claude, so Claude's slot
    /// answers for it too; a source with a slot never does.
    func testClaudesSlotAlsoAnswersForSourcesWithoutOne() {
        XCTAssertTrue(ESP32FocusCoordinator.showsSession(of: "claude", as: .claude))
        XCTAssertTrue(ESP32FocusCoordinator.showsSession(of: "dsh", as: .claude))
        XCTAssertTrue(ESP32FocusCoordinator.showsSession(of: "zcode", as: .claude))
        XCTAssertFalse(ESP32FocusCoordinator.showsSession(of: "grok", as: .claude))
        XCTAssertFalse(ESP32FocusCoordinator.showsSession(of: "codex", as: .claude))
    }

    /// Every id the uplink can carry back decodes to the slot it was sent as.
    func testEverySlotRoundTripsThroughTheButton() {
        for mascot in MascotID.allCases {
            XCTAssertEqual(BuddyUplinkEvent(payload: Data([mascot.rawValue])), .focus(mascot))
            XCTAssertTrue(ESP32FocusCoordinator.showsSession(of: mascot.sourceName, as: mascot), mascot.sourceName)
        }
    }
}
