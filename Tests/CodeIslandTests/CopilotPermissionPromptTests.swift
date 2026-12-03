import XCTest
@testable import CodeIsland

/// Which Copilot CLI's `permission_prompt` the island believes, and where
/// it reads a session's version.
final class CopilotPermissionPromptTests: XCTestCase {
    private var home: URL!

    override func setUpWithError() throws {
        home = FileManager.default.temporaryDirectory.appendingPathComponent("copilot-prompt-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: home)
    }

    func testVersionsFrom1_0_111AreBelieved() {
        for version in ["1.0.111", "1.0.119", "1.0.112-1", "1.1.0", "2.0.0", "v1.0.111", " 1.0.115 ", "1.0.111+build.7"] {
            XCTAssertTrue(CopilotPermissionPrompt.isReliable(version: version), version)
        }
        for version in ["1.0.110", "1.0.26", "1.0.18", "0.0.400", "1.0.111-0", "1.0", "", "latest", "1..111", "1.0.x"] {
            XCTAssertFalse(CopilotPermissionPrompt.isReliable(version: version), version)
        }
    }

    private func writeEvents(_ sessionId: String, _ lines: [String]) throws {
        let folder = home.appendingPathComponent(".copilot/session-state/\(sessionId)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data((lines.joined(separator: "\n") + "\n").utf8).write(to: folder.appendingPathComponent("events.jsonl"))
    }

    /// The shape Copilot writes (keys of a real 1.0.18 session's first
    /// event; the rest of the file is the conversation).
    func testTheVersionIsTheOneTheSessionStartedOn() throws {
        try writeEvents("0c3e7d2a-1111-4222-8333-944455556666", [
            #"{"type":"session.start","data":{"sessionId":"0c3e7d2a-1111-4222-8333-944455556666","version":1,"producer":"copilot-agent","copilotVersion":"1.0.111","startTime":"2026-12-01T09:00:00.000Z","context":{"cwd":"/Users/u/app","gitRoot":"/Users/u/app","branch":"main","headCommit":"abc"},"alreadyInUse":false,"remoteSteerable":false},"id":"e-1","timestamp":"2026-12-01T09:00:00.000Z","parentId":null}"#,
            #"{"type":"session.resume","data":{"resumeTime":"2026-12-02T09:00:00.000Z","eventCount":1},"id":"e-2","timestamp":"2026-12-02T09:00:00.000Z","parentId":"e-1"}"#,
        ])
        XCTAssertEqual(
            CopilotPermissionPrompt.sessionVersion(sessionId: "0c3e7d2a-1111-4222-8333-944455556666", home: home.path),
            "1.0.111"
        )
    }

    func testNoVersionWithoutASessionStartFirst() throws {
        XCTAssertNil(CopilotPermissionPrompt.sessionVersion(sessionId: "missing", home: home.path))
        try writeEvents("resumed-only", [
            #"{"type":"session.resume","data":{"resumeTime":"2026-12-02T09:00:00.000Z","eventCount":1},"id":"e-2","timestamp":"2026-12-02T09:00:00.000Z","parentId":null}"#,
            #"{"type":"session.start","data":{"copilotVersion":"1.0.119"},"id":"e-1","timestamp":"2026-12-02T09:00:00.000Z","parentId":null}"#,
        ])
        XCTAssertNil(CopilotPermissionPrompt.sessionVersion(sessionId: "resumed-only", home: home.path))
        try writeEvents("no-version", [#"{"type":"session.start","data":{"producer":"copilot-agent"}}"#])
        XCTAssertNil(CopilotPermissionPrompt.sessionVersion(sessionId: "no-version", home: home.path))
        try writeEvents("not-json", ["copilot"])
        XCTAssertNil(CopilotPermissionPrompt.sessionVersion(sessionId: "not-json", home: home.path))
    }

    /// The id comes from the hook's payload: never a path out of the folder.
    func testAnIdThatIsNoFolderNameReadsNothing() throws {
        let outside = home.appendingPathComponent(".copilot/elsewhere")
        try FileManager.default.createDirectory(at: outside, withIntermediateDirectories: true)
        try Data(#"{"type":"session.start","data":{"copilotVersion":"1.0.119"}}"#.utf8).write(to: outside.appendingPathComponent("events.jsonl"))
        for id in ["../elsewhere", "a/../../elsewhere", ".", "..", ""] {
            XCTAssertNil(CopilotPermissionPrompt.sessionVersion(sessionId: id, home: home.path), id)
        }
    }
}
