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

    // MARK: - What reaches the tern command line

    /// TERN_PANE and TERN_WINDOW_KEY come from the hook. Only a block id (digits)
    /// and a plain window key go on `tern focus`'s command line; the first
    /// window's empty key is left out.
    func testFocusArgumentsTakeOnlyABlockIdAndAPlainWindowKey() {
        XCTAssertEqual(TernCLI.focusArguments(paneId: "8589934611", windowKey: nil), ["focus", "8589934611"])
        XCTAssertEqual(TernCLI.focusArguments(paneId: "8589934611", windowKey: ""), ["focus", "8589934611"])
        XCTAssertEqual(
            TernCLI.focusArguments(paneId: "8589934611", windowKey: "w2"),
            ["focus", "--window", "w2", "8589934611"]
        )

        for bad in [nil, "", "-1", "--help", "12 34", "12;rm", "１２", "0x1F", String(repeating: "9", count: 21)] {
            XCTAssertNil(TernCLI.focusArguments(paneId: bad, windowKey: nil), "block id \(bad ?? "nil")")
        }
        // A window key that is not a plain token is dropped, not passed on.
        for bad in ["--window", "-w", "a b", "a/b", "a\nb", "ключ", String(repeating: "k", count: 129)] {
            XCTAssertEqual(TernCLI.focusArguments(paneId: "42", windowKey: bad), ["focus", "42"], bad)
        }
    }

    func testListArgumentsAskTheBlocksOwnWindow() {
        XCTAssertEqual(TernCLI.listArguments(windowKey: nil), ["ls", "--json"])
        XCTAssertEqual(TernCLI.listArguments(windowKey: "w2"), ["ls", "--json", "--window", "w2"])
        XCTAssertEqual(TernCLI.listArguments(windowKey: "-x"), ["ls", "--json"])
    }

    // MARK: - Which block is on screen

    /// `tern ls --json` as Tern writes it: a focused block in every tab, and
    /// `shown` on the session and the tab the window shows.
    private let listing = Data("""
    {"sessions": [
      {"id": 1, "name": "Default", "shown": true, "tabs": [
        {"id": 11, "number": 1, "shown": true, "blocks": [
          {"id": 101, "focused": true, "live": true},
          {"id": 102, "focused": false, "live": true}]},
        {"id": 12, "number": 2, "shown": false, "blocks": [
          {"id": 103, "focused": true, "live": true}]}]},
      {"id": 2, "name": "Work", "shown": false, "tabs": [
        {"id": 21, "number": 1, "shown": true, "blocks": [
          {"id": 8589934611, "focused": true, "live": true}]}]}
    ], "detached": []}
    """.utf8)

    func testOnlyTheFocusedBlockOfTheShownTabOfTheShownSessionIsOnScreen() {
        XCTAssertTrue(TernCLI.isBlockShown("101", inListing: listing))
        XCTAssertFalse(TernCLI.isBlockShown("102", inListing: listing), "not the focused block")
        XCTAssertFalse(TernCLI.isBlockShown("103", inListing: listing), "focused, but in a hidden tab")
        XCTAssertFalse(TernCLI.isBlockShown("8589934611", inListing: listing), "focused, but in a hidden session")
        XCTAssertFalse(TernCLI.isBlockShown("999", inListing: listing), "not listed")
    }

    /// A listing without `shown` (another Tern version) tells nothing: the
    /// session counts as not visible, so its notification still goes out.
    func testAListingWithoutShownFlagsShowsNothing() {
        let bare = Data(#"{"sessions":[{"tabs":[{"blocks":[{"id":101,"focused":true}]}]}]}"#.utf8)
        XCTAssertFalse(TernCLI.isBlockShown("101", inListing: bare))
        XCTAssertFalse(TernCLI.isBlockShown("101", inListing: Data("not json".utf8)))
    }
}
