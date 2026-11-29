import XCTest
@testable import CodeIsland
@testable import CodeIslandCore

/// Tern (so.stencil.tern) support. Tern is a multiplexing terminal: it sets
/// TERM_PROGRAM=tern and exports TERN_PANE for the block a hook runs in, but it
/// leaves __CFBundleIdentifier empty. Before this branch, a Tern session matched
/// no known terminal, so click-to-jump fell through to the generic fallback and
/// — when no known terminal was running — launched Terminal.app instead.
final class TernSupportTests: XCTestCase {

    private func makeSession(termApp: String?, termBundleId: String? = nil, ternPaneId: String? = nil) -> SessionSnapshot {
        var session = SessionSnapshot()
        session.source = "claude"
        session.termApp = termApp
        session.termBundleId = termBundleId
        session.ternPaneId = ternPaneId
        return session
    }

    /// Tern must be a recognized terminal, otherwise a session without a pane id
    /// (e.g. one whose hook lost the env) falls back to detectRunningTerminal() and
    /// can jump to the wrong app.
    func testTernIsRecognizedTerminal() {
        XCTAssertTrue(
            TerminalActivator.knownTerminals.contains { $0.bundleId == "so.stencil.tern" },
            "Tern must be in knownTerminals so click-to-jump routes to it deterministically"
        )
    }

    /// The badge must say Tern, not the TERM value Tern hands out (xterm-kitty) and
    /// not the Terminal.app fallback.
    func testTernSessionLabel() {
        let session = makeSession(termApp: "tern")
        XCTAssertEqual(session.terminalName, "Tern")
        XCTAssertFalse(session.isIDETerminal)
        XCTAssertFalse(session.isNativeAppMode)
    }

    func testTernBundleIdLabel() {
        let session = makeSession(termApp: nil, termBundleId: "so.stencil.tern")
        XCTAssertEqual(session.terminalName, "Tern")
    }

    /// A session reporting Tern but no block id is still Tern: app-level activation
    /// is correct, and nothing may route it to Terminal.app.
    func testTernWithoutPaneIdStillRoutesToTern() {
        let session = makeSession(termApp: "tern")
        XCTAssertNil(session.ternPaneId)
        XCTAssertEqual(session.terminalName, "Tern")
    }
}
