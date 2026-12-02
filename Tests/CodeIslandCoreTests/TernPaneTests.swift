import XCTest
@testable import CodeIslandCore

/// Tern (so.stencil.tern) support. Tern sets TERM_PROGRAM=tern but leaves
/// __CFBundleIdentifier empty, and exports TERN_PANE — the id `tern focus`
/// takes — for the block running the hook.
final class TernPaneTests: XCTestCase {

    private func hookEvent(_ payload: [String: Any], file: StaticString = #filePath, line: UInt = #line) throws -> HookEvent {
        let data = try JSONSerialization.data(withJSONObject: payload)
        return try XCTUnwrap(HookEvent(from: data), file: file, line: line)
    }

    func testTernPaneSurvivesSessionStart() throws {
        let sessionId = "tern-e2e"
        var sessions: [String: SessionSnapshot] = [:]

        _ = reduceEvent(
            sessions: &sessions,
            event: try hookEvent([
                "hook_event_name": "SessionStart",
                "session_id": sessionId,
                "_source": "claude",
                "_ppid": 4242,
                "cwd": "/Users/dev/project",
                "_term_app": "tern",
                "_tern_pane": "8589934611",
                "_tern_window_key": "window-2",
            ]),
            maxHistory: 20
        )

        let session = try XCTUnwrap(sessions[sessionId])
        XCTAssertEqual(session.termApp, "tern")
        // No __CFBundleIdentifier reaches the hook from a Tern pane.
        XCTAssertNil(session.termBundleId)
        XCTAssertEqual(session.ternPaneId, "8589934611")
        XCTAssertEqual(session.ternWindowKey, "window-2")
        XCTAssertEqual(session.terminalName, "Tern")
    }

    /// The first Tern window has an empty TERN_WINDOW_KEY; the pane id alone still
    /// has to survive, and no bogus window key may be recorded.
    func testTernFirstWindowCarriesPaneWithoutWindowKey() throws {
        let sessionId = "tern-first-window"
        var sessions: [String: SessionSnapshot] = [:]

        _ = reduceEvent(
            sessions: &sessions,
            event: try hookEvent([
                "hook_event_name": "SessionStart",
                "session_id": sessionId,
                "_source": "claude",
                "_term_app": "tern",
                "_tern_pane": "4294967298",
                "_tern_window_key": "",
            ]),
            maxHistory: 20
        )

        let session = try XCTUnwrap(sessions[sessionId])
        XCTAssertEqual(session.ternPaneId, "4294967298")
        XCTAssertNil(session.ternWindowKey)
    }

    /// Tern's `_env` sub-object (direct plugin format) is the fallback path when a
    /// source forwards its environment instead of the bridge's flattened fields.
    func testTernPaneFromDirectPluginEnv() throws {
        let sessionId = "tern-env-format"
        var sessions: [String: SessionSnapshot] = [:]

        _ = reduceEvent(
            sessions: &sessions,
            event: try hookEvent([
                "hook_event_name": "SessionStart",
                "session_id": sessionId,
                "_source": "pi",
                "_env": [
                    "TERM_PROGRAM": "tern",
                    "TERN_PANE": "8589934620",
                ],
            ]),
            maxHistory: 20
        )

        let session = try XCTUnwrap(sessions[sessionId])
        XCTAssertEqual(session.ternPaneId, "8589934620")
        XCTAssertEqual(session.terminalName, "Tern")
    }
}
