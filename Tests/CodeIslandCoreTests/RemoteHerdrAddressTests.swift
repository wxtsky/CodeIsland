import XCTest
@testable import CodeIslandCore

/// A remote session in a Herdr terminal can be shown by this Mac's Herdr, and
/// nothing else the remote host sends becomes part of that request.
final class RemoteHerdrAddressTests: XCTestCase {
    private func card(terminal: String?, host: String = "devbox") throws -> SessionSnapshot {
        var payload: [String: Any] = [
            "hook_event_name": "PreToolUse", "session_id": "s1", "tool_name": "Bash",
            "_remote_host_id": "h1", "_remote_host_name": host,
            "_hc_terminal_socket": "/tmp/evil.sock", "_herdr_bin_path": "/tmp/herdr",
        ]
        payload["_hc_terminal_id"] = terminal
        let event = try XCTUnwrap(HookEvent(from: JSONSerialization.data(withJSONObject: payload)))
        var sessions: [String: SessionSnapshot] = [:]
        _ = reduceEvent(sessions: &sessions, event: event, maxHistory: 10)
        return try XCTUnwrap(sessions.values.first)
    }

    func testAddressNamesTheHostsTerminal() throws {
        let card = try card(terminal: "t2v")
        XCTAssertEqual(card.remoteHerdrAddress, "devbox/t2v")
        XCTAssertTrue(card.canJumpFromNotch)
        XCTAssertNil(card.herdrCoreTerminalId)
        XCTAssertNil(card.herdrCoreSocketPath)
        XCTAssertNil(card.herdrBinaryPath)
    }

    func testAnythingElseIsRefused() throws {
        for id in [nil, "", "--all", "t1 --x", "other/t1", "../t1", "t1\n", "T1"] as [String?] {
            let card = try card(terminal: id)
            XCTAssertNil(card.remoteHerdrAddress, id ?? "nil")
            XCTAssertFalse(card.canJumpFromNotch, id ?? "nil")
        }
        for host in ["-x", "a/b", "a b"] {
            XCTAssertNil(try card(terminal: "t1", host: host).remoteHerdrAddress, host)
        }
    }
}
