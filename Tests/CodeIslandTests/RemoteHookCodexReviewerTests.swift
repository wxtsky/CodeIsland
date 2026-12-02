import Foundation
import XCTest

/// The remote hook's reading of a Codex request's reviewer from its own
/// host's rollout (#393): `_codex_turn_reviewer` in the shipped
/// codeisland-remote-hook.py, run with /usr/bin/python3. The same cases as
/// the island's own reading of a local rollout (CodexAutoReviewRoutingTests):
/// only the newest turn_context, only when it is the request's turn.
final class RemoteHookCodexReviewerTests: XCTestCase {
    private var folder: URL!

    private var hookPath: String {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("Sources/CodeIsland/Resources/codeisland-remote-hook.py")
            .path
    }

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("codeisland-remote-reviewer-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: folder.path)
        try? FileManager.default.removeItem(at: folder)
    }

    /// One reading per query: `_codex_turn_reviewer(path, turn)`, with the
    /// window and chunk the query names (the hook's own by default). Nil
    /// where the hook found nothing.
    private func reviewers(_ queries: [[String: Any]]) throws -> [String?] {
        let driver = """
        import importlib.util, json, sys
        spec = importlib.util.spec_from_file_location("codeisland_remote_hook", sys.argv[1])
        hook = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(hook)
        window, chunk = hook.CODEX_TURN_CONTEXT_WINDOW_BYTES, hook.CODEX_TURN_CONTEXT_CHUNK_BYTES
        answers = []
        for query in json.loads(sys.argv[2]):
            hook.CODEX_TURN_CONTEXT_WINDOW_BYTES = query.get("window", window)
            hook.CODEX_TURN_CONTEXT_CHUNK_BYTES = query.get("chunk", chunk)
            answers.append(hook._codex_turn_reviewer(query.get("path"), query.get("turn")))
        print(json.dumps(answers))
        """
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
        let arguments = String(decoding: try JSONSerialization.data(withJSONObject: queries), as: UTF8.self)
        process.arguments = ["-c", driver, hookPath, arguments]
        let output = Pipe()
        let errors = Pipe()
        process.standardOutput = output
        process.standardError = errors
        try process.run()
        let data = output.fileHandleForReading.readDataToEndOfFile()
        let errorText = String(decoding: errors.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        process.waitUntilExit()
        XCTAssertEqual(process.terminationStatus, 0, errorText)
        let answers = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [Any])
        return answers.map { $0 as? String }
    }

    private func reviewer(_ path: String?, turn: String? = "current", window: Int? = nil, chunk: Int? = nil) throws -> String? {
        var query: [String: Any] = [:]
        if let path { query["path"] = path }
        if let turn { query["turn"] = turn }
        if let window { query["window"] = window }
        if let chunk { query["chunk"] = chunk }
        return try reviewers([query])[0]
    }

    private func context(_ turnId: String?, _ reviewer: String?) throws -> String {
        var payload: [String: Any] = ["cwd": "/home/dev/app", "approval_policy": "on-request", "model": "gpt-5.6-sol"]
        if let turnId { payload["turn_id"] = turnId }
        if let reviewer { payload["approvals_reviewer"] = reviewer }
        return String(decoding: try JSONSerialization.data(withJSONObject: ["type": "turn_context", "payload": payload]), as: UTF8.self)
    }

    private func rollout(_ lines: [String], trailingNewline: Bool = true) throws -> String {
        let url = folder.appendingPathComponent("rollout-\(UUID().uuidString).jsonl")
        try (lines.joined(separator: "\n") + (trailingNewline ? "\n" : "")).write(to: url, atomically: true, encoding: .utf8)
        return url.path
    }

    func testTheRequestsOwnTurnNamesItsReviewer() throws {
        for value in ["auto_review", "guardian_subagent", "user"] {
            let path = try rollout([try context("current", value)])
            XCTAssertEqual(try reviewer(path), value)
        }
    }

    func testOtherTurnsCannotLendTheirReviewer() throws {
        let path = try rollout([try context("previous", "auto_review"), try context("later", "auto_review")])
        XCTAssertNil(try reviewer(path))
    }

    /// Codex runs one turn at a time: a newer context of another turn means
    /// this turn's is stale or missing — never fall through to it.
    func testOnlyTheNewestContextCanDescribeTheTurn() throws {
        let path = try rollout([try context("current", "auto_review"), try context("later", "user")])
        XCTAssertNil(try reviewer(path))
    }

    func testTheNewestContextOfTheTurnWins() throws {
        let path = try rollout([try context("current", "auto_review"), try context("current", "user")])
        XCTAssertEqual(try reviewer(path), "user")
    }

    func testANewestContextWithoutAReviewerDoesNotReuseAnOlderOne() throws {
        let path = try rollout([try context("current", "auto_review"), try context("current", nil)])
        XCTAssertNil(try reviewer(path))
    }

    func testNoTurnOrNoRolloutSaysNothing() throws {
        let path = try rollout([try context("current", "auto_review")])
        XCTAssertNil(try reviewer(path, turn: nil))
        XCTAssertNil(try reviewer(path, turn: ""))
        XCTAssertNil(try reviewer(nil))
        XCTAssertNil(try reviewer("   "))
        XCTAssertNil(try reviewer(folder.appendingPathComponent("missing.jsonl").path))
        XCTAssertNil(try reviewer(folder.path), "a folder")
    }

    func testAnUnreadableRolloutSaysNothing() throws {
        let path = try rollout([try context("current", "auto_review")])
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: path) }
        XCTAssertNil(try reviewer(path))
    }

    func testMalformedAndIncompleteLinesDoNotHideAValidContext() throws {
        let path = try rollout(["not json", try context("current", "auto_review"), #"{"type":"turn_context","payload":"#], trailingNewline: false)
        XCTAssertEqual(try reviewer(path), "auto_review")
    }

    func testTheWindowDropsALineItCutsIntoAndStillFindsTheContext() throws {
        let path = try rollout([String(repeating: "界", count: 1000), try context("current", "auto_review")])
        XCTAssertEqual(try reviewer(path, window: 512), "auto_review")
        XCTAssertNil(try reviewer(path, window: 8))
    }

    func testAMarkerSplitAcrossChunksIsStillFound() throws {
        let filler = #"{"type":"response_item","payload":{"text":"filler"}}"#
        let path = try rollout([filler, try context("current", "auto_review"), filler, filler])
        let answers = try reviewers((1...64).map { ["path": path, "turn": "current", "chunk": $0] })
        XCTAssertEqual(answers, Array(repeating: "auto_review", count: 64))
    }

    /// A long turn's output can lie far past its context; tool output that
    /// quotes the marker is JSON-escaped and does not count.
    func testALongTurnStillFindsItsContextPastFourMiB() throws {
        let output = String(decoding: try JSONSerialization.data(withJSONObject: [
            "type": "response_item",
            "payload": ["output": String(repeating: "x", count: 512 * 1024) + #" "turn_context" "#],
        ]), as: UTF8.self)
        let path = try rollout([try context("current", "auto_review")] + Array(repeating: output, count: 10))
        XCTAssertEqual(try reviewer(path), "auto_review")
    }

    func testAnOversizedLineHoldingTheMarkerIsPassedOver() throws {
        let oversized = #"{"type":"event_msg","payload":{"kind":"turn_context","pad":""# + String(repeating: "y", count: 200 * 1024) + #""}}"#
        let path = try rollout([try context("current", "auto_review"), oversized])
        XCTAssertEqual(try reviewer(path), "auto_review")
    }
}
