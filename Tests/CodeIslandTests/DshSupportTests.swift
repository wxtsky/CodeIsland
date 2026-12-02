import XCTest
@testable import CodeIsland
@testable import CodeIslandCore

/// DeepSeek Harness desktop (`com.deepseek.dsh`) is a single-window Electron
/// app with no terminal of its own. Clicking its card used to fall through to
/// `detectRunningTerminal()` — a desktop session has no TTY — so the click
/// raised an unrelated terminal, or nothing at all.
///
/// The app is registered as a native app like Codex/Claude Desktop but is
/// deliberately absent from `sourceToNativeAppBundleId`: a `dsh` session that
/// names a terminal must keep its terminal jump. The desktop case is a `dsh`
/// session that names the app's bundle, or no terminal at all — what the
/// dsh-island plugin sends, since it writes to the socket without the bridge.
final class DshSupportTests: XCTestCase {
    private let dshBundle = "com.deepseek.dsh"

    func testDeepSeekHarnessDesktopIsRegisteredAsTheDshNativeApp() {
        XCTAssertEqual(TerminalActivator.deepSeekHarnessBundleId, dshBundle)
        XCTAssertEqual(SessionSnapshot.sourceForAppBundleId(dshBundle), "dsh")
        XCTAssertEqual(TerminalActivator.desktopAppBundleId(forSource: "dsh"), dshBundle)
        // Not a source fallback: a running DeepSeek Harness must never steal a
        // dsh CLI's terminal jump.
        XCTAssertNil(TerminalActivator.sourceToNativeAppBundleId["dsh"])
    }

    func testSessionWithTheDesktopBundleIsNativeAppMode() {
        var session = SessionSnapshot()
        session.source = "dsh"
        session.termBundleId = dshBundle
        session.termApp = "DeepSeek Harness"

        XCTAssertTrue(session.isNativeAppMode)
        XCTAssertFalse(session.isIDETerminal)
        XCTAssertEqual(session.terminalName, "DeepSeek Harness")
        XCTAssertEqual(session.terminalBadgeLabel, "DeepSeek Harness")
        XCTAssertEqual(session.mascotSource, "dsh")
    }

    func testDesktopSessionWithoutTerminalMetadataStillRoutesToTheApp() {
        var session = SessionSnapshot()
        session.source = "dsh"
        XCTAssertTrue(TerminalActivator.isDeepSeekHarnessDesktopSession(session))

        session.termBundleId = dshBundle
        XCTAssertTrue(TerminalActivator.isDeepSeekHarnessDesktopSession(session))
    }

    /// A plugin that forwards a terminal profile's TERM_PROGRAM or tty, but no
    /// bundle id, still names a terminal: that session keeps the terminal jump.
    func testDshSessionNamingATerminalWithoutABundleKeepsItsTerminalJump() {
        var byTermApp = SessionSnapshot()
        byTermApp.source = "dsh"
        byTermApp.termApp = "ghostty"
        XCTAssertFalse(TerminalActivator.isDeepSeekHarnessDesktopSession(byTermApp))

        var byTty = SessionSnapshot()
        byTty.source = "dsh"
        byTty.ttyPath = "/dev/ttys004"
        XCTAssertFalse(TerminalActivator.isDeepSeekHarnessDesktopSession(byTty))

        var byTmux = SessionSnapshot()
        byTmux.source = "dsh"
        byTmux.tmuxPane = "%3"
        XCTAssertFalse(TerminalActivator.isDeepSeekHarnessDesktopSession(byTmux))

        // An empty TERM_PROGRAM names nothing.
        var empty = SessionSnapshot()
        empty.source = "dsh"
        empty.termApp = ""
        XCTAssertTrue(TerminalActivator.isDeepSeekHarnessDesktopSession(empty))
    }

    /// Only DSH's own sessions: another agent's card never takes the DSH branch.
    func testOtherSourcesAreNeverTheDeepSeekHarnessDesktop() {
        var claude = SessionSnapshot()
        claude.source = "claude"
        XCTAssertFalse(TerminalActivator.isDeepSeekHarnessDesktopSession(claude))
        claude.termBundleId = dshBundle
        XCTAssertFalse(TerminalActivator.isDeepSeekHarnessDesktopSession(claude))
    }

    /// The event the dsh-island plugin actually writes: no terminal fields.
    func testThePluginsBareEventIsTheDesktopSession() throws {
        let payload: [String: Any] = [
            "hook_event_name": "SessionStart",
            "session_id": "dsh-plugin-session",
            "_source": "dsh",
            "cwd": "/Users/u/project",
        ]
        let event = try XCTUnwrap(HookEvent(from: JSONSerialization.data(withJSONObject: payload)))
        var sessions: [String: SessionSnapshot] = [:]
        _ = reduceEvent(sessions: &sessions, event: event, maxHistory: 20)

        let session = try XCTUnwrap(sessions["dsh-plugin-session"])
        XCTAssertTrue(TerminalActivator.isDeepSeekHarnessDesktopSession(session))
    }

    func testDshCliInATerminalKeepsItsTerminalJump() {
        var session = SessionSnapshot()
        session.source = "dsh"
        session.termBundleId = "com.mitchellh.ghostty"
        session.termApp = "Ghostty"

        XCTAssertFalse(TerminalActivator.isDeepSeekHarnessDesktopSession(session))
        XCTAssertFalse(session.isNativeAppMode)
        XCTAssertEqual(session.terminalName, "Ghostty")
    }

    /// The dsh-island bridge reports the app's bundle id with every event; the
    /// hook pipeline must keep it and mark the session as the native app.
    func testHookWithTheDshBundleCreatesANativeAppSession() throws {
        let payload: [String: Any] = [
            "hook_event_name": "SessionStart",
            "session_id": "dsh-desktop-session",
            "_source": "dsh",
            "_term_app": "DeepSeek Harness",
            "_term_bundle": dshBundle,
            "cwd": "/Users/u/project",
        ]
        let event = try XCTUnwrap(HookEvent(from: JSONSerialization.data(withJSONObject: payload)))
        var sessions: [String: SessionSnapshot] = [:]
        _ = reduceEvent(sessions: &sessions, event: event, maxHistory: 20)

        let session = try XCTUnwrap(sessions["dsh-desktop-session"])
        XCTAssertTrue(session.isNativeAppMode)
        XCTAssertEqual(session.terminalName, "DeepSeek Harness")
        XCTAssertEqual(session.mascotSource, "dsh")
    }
}
