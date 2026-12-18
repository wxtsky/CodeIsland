import XCTest
@testable import CodeIsland
import CodeIslandCore

@MainActor
final class CodexAutoReviewRoutingTests: XCTestCase {
    private var savedCodexHome: String?
    private var root: URL!

    override func setUpWithError() throws {
        savedCodexHome = ProcessInfo.processInfo.environment["CODEX_HOME"]
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("codex-review-routing-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        setenv("CODEX_HOME", root.path, 1)
        try writeConfig(reviewer: "user")
    }

    override func tearDownWithError() throws {
        if let savedCodexHome {
            setenv("CODEX_HOME", savedCodexHome, 1)
        } else {
            unsetenv("CODEX_HOME")
        }
        try FileManager.default.removeItem(at: root)
    }

    func testDesktopAutoReviewDefersWithoutAnEventOrConfigReviewer() throws {
        // Desktop chooses the reviewer per turn; config.toml has no such key.
        try "model = \"example\"\n".write(to: root.appendingPathComponent("config.toml"), atomically: true, encoding: .utf8)
        for reviewer in ["auto_review", "guardian_subagent"] {
            let event = try makeEvent(contexts: [context("current", reviewer)])
            XCTAssertTrue(HookServer.shouldDeferPermissionRequestToProvider(event), reviewer)
        }
    }

    func testHumanTurnOverridesAutoReviewConfig() throws {
        try writeConfig(reviewer: "auto_review")
        let event = try makeEvent(contexts: [context("current", "user")])
        XCTAssertFalse(HookServer.shouldDeferPermissionRequestToProvider(event))
    }

    func testAutoReviewTurnOverridesHumanConfig() throws {
        let event = try makeEvent(contexts: [context("current", "auto_review")])
        XCTAssertTrue(HookServer.shouldDeferPermissionRequestToProvider(event))
    }

    func testExplicitHookReviewerTakesPrecedenceOverTranscript() throws {
        let human = try makeEvent(contexts: [context("current", "auto_review")], fields: ["approvals_reviewer": "user"])
        XCTAssertFalse(HookServer.shouldDeferPermissionRequestToProvider(human))
        let automatic = try makeEvent(contexts: [context("current", "user")], fields: ["approvalsReviewer": "auto_review"])
        XCTAssertTrue(HookServer.shouldDeferPermissionRequestToProvider(automatic))
    }

    func testDifferentTurnsCannotLendTheirReviewerToTheRequest() throws {
        let event = try makeEvent(contexts: [context("previous", "auto_review"), context("later", "auto_review")])
        XCTAssertNil(CodexPermissionRules.transcriptReviewerValue(event.rawJSON))
        XCTAssertFalse(HookServer.shouldDeferPermissionRequestToProvider(event))
    }

    func testLatestMatchingTurnContextWins() throws {
        let event = try makeEvent(contexts: [context("current", "auto_review"), context("current", "user")])
        XCTAssertFalse(HookServer.shouldDeferPermissionRequestToProvider(event))
    }

    func testMissingReviewerInLatestContextDoesNotReuseOlderContext() throws {
        let event = try makeEvent(contexts: [context("current", "auto_review"), context("current", nil)])
        XCTAssertNil(CodexPermissionRules.transcriptReviewerValue(event.rawJSON))
        XCTAssertFalse(HookServer.shouldDeferPermissionRequestToProvider(event))
    }

    func testMissingTurnIdRetainsConfigFallback() throws {
        var raw = try makeEvent(contexts: [context("current", "auto_review")]).rawJSON
        raw.removeValue(forKey: "turn_id")
        XCTAssertNil(CodexPermissionRules.transcriptReviewerValue(raw))
        try writeConfig(reviewer: "auto_review")
        let event = try XCTUnwrap(HookEvent(from: JSONSerialization.data(withJSONObject: raw)))
        XCTAssertTrue(HookServer.shouldDeferPermissionRequestToProvider(event))
    }

    func testMissingTranscriptRetainsConfigFallback() throws {
        let event = try makeEvent(contexts: [])
        try FileManager.default.removeItem(atPath: event.rawJSON["transcript_path"] as! String)
        XCTAssertNil(CodexPermissionRules.transcriptReviewerValue(event.rawJSON))
        try writeConfig(reviewer: "auto_review")
        XCTAssertTrue(HookServer.shouldDeferPermissionRequestToProvider(event))
    }

    func testMalformedAndIncompleteLinesDoNotHideAValidContext() throws {
        let event = try makeEvent(contexts: [context("current", "auto_review")])
        let url = URL(fileURLWithPath: event.rawJSON["transcript_path"] as! String)
        let contents = try String(contentsOf: url, encoding: .utf8)
        try ("not json\n" + contents + "{\"type\":\"turn_context\",\"payload\":")
            .write(to: url, atomically: true, encoding: .utf8)
        XCTAssertTrue(HookServer.shouldDeferPermissionRequestToProvider(event))
    }

    func testBoundedTailDropsTruncatedUtf8LineAndFindsCurrentContext() throws {
        let event = try makeEvent(contexts: [context("current", "auto_review")])
        let url = URL(fileURLWithPath: event.rawJSON["transcript_path"] as! String)
        let contents = try String(contentsOf: url, encoding: .utf8)
        try (String(repeating: "界", count: 1000) + "\n" + contents)
            .write(to: url, atomically: true, encoding: .utf8)
        XCTAssertEqual(CodexPermissionRules.transcriptReviewerValue(event.rawJSON, maxBytes: 256), "auto_review")
        XCTAssertNil(CodexPermissionRules.transcriptReviewerValue(event.rawJSON, maxBytes: 8))
    }

    func testOnlyTheNewestContextCanDescribeTheActiveTurn() throws {
        // Codex runs one turn at a time, so a newer context of another turn means
        // this turn's context is stale or missing — never fall through to it.
        let event = try makeEvent(contexts: [context("current", "auto_review"), context("later", "user")])
        XCTAssertNil(CodexPermissionRules.transcriptReviewerValue(event.rawJSON))
    }

    func testMarkerSplitAcrossChunkBoundariesIsStillFound() throws {
        let event = try makeEvent(contexts: [context("current", "auto_review")])
        let url = URL(fileURLWithPath: event.rawJSON["transcript_path"] as! String)
        let contents = try String(contentsOf: url, encoding: .utf8)
        let filler = #"{"type":"response_item","payload":{"text":"filler"}}"# + "\n"
        try (filler + contents + filler + filler).write(to: url, atomically: true, encoding: .utf8)
        for chunkBytes in 1...64 {
            XCTAssertEqual(
                CodexPermissionRules.transcriptReviewerValue(event.rawJSON, chunkBytes: chunkBytes),
                "auto_review",
                "chunkBytes \(chunkBytes)"
            )
        }
    }

    func testLongTurnStillFindsItsContextPastFourMiB() throws {
        let event = try makeEvent(contexts: [context("current", "auto_review")])
        let url = URL(fileURLWithPath: event.rawJSON["transcript_path"] as! String)
        let handle = try FileHandle(forWritingTo: url)
        try handle.seekToEnd()
        // Tool output quoting the marker is JSON-escaped and must not match.
        let output = try JSONSerialization.data(withJSONObject: [
            "type": "response_item",
            "payload": ["output": String(repeating: "x", count: 512 * 1024) + #" "turn_context" "#],
        ])
        for _ in 0..<10 {
            try handle.write(contentsOf: output + Data([0x0A]))
        }
        try handle.close()
        XCTAssertGreaterThan(try FileManager.default.attributesOfItem(atPath: url.path)[.size] as! Int, 5 * 1024 * 1024)
        XCTAssertTrue(HookServer.shouldDeferPermissionRequestToProvider(event))
    }

    func testOversizedLineHoldingTheMarkerIsSkipped() throws {
        let event = try makeEvent(contexts: [context("current", "auto_review")])
        let url = URL(fileURLWithPath: event.rawJSON["transcript_path"] as! String)
        let contents = try String(contentsOf: url, encoding: .utf8)
        // An unescaped marker in a line too long to be a context is passed over.
        let oversized = #"{"type":"event_msg","payload":{"kind":"turn_context","pad":""#
            + String(repeating: "y", count: 200 * 1024) + "\"}}\n"
        try (contents + oversized).write(to: url, atomically: true, encoding: .utf8)
        XCTAssertEqual(CodexPermissionRules.transcriptReviewerValue(event.rawJSON), "auto_review")
    }

    /// Hiding a Codex subagent never answers its request for the user
    /// (#165): it reaches the island like any request, where Codex's auto
    /// reviewer still gets it back undecided, and anything else surfaces on
    /// the child's own card (linked to its parent) for the user to decide.
    /// The router used to answer it `allow` when the reviewer was the user.
    func testHiddenSubagentPermissionIsLeftToAutoReviewOrTheUserNeverAllowed() throws {
        let previousMode = UserDefaults.standard.object(forKey: SettingsKey.pluginSessionMode)
        UserDefaults.standard.set("hide", forKey: SettingsKey.pluginSessionMode)
        defer {
            if let previousMode {
                UserDefaults.standard.set(previousMode, forKey: SettingsKey.pluginSessionMode)
            } else {
                UserDefaults.standard.removeObject(forKey: SettingsKey.pluginSessionMode)
            }
        }

        let url = root.appendingPathComponent("child.jsonl")
        let meta = #"{"type":"session_meta","payload":{"id":"child","source":{"subagent":{"thread_spawn":{"parent_thread_id":"parent","depth":1}}}}}"#
        for (reviewer, defersToCodex) in [("auto_review", true), ("user", false)] {
            var data = Data((meta + "\n").utf8)
            data.append(try JSONSerialization.data(withJSONObject: context("current", reviewer)))
            data.append(0x0A)
            try data.write(to: url)
            let payload: [String: Any] = [
                "_source": "codex", "hook_event_name": "PermissionRequest",
                "session_id": "child", "turn_id": "current",
                "transcript_path": url.path, "tool_name": "Bash",
                "tool_input": ["command": "echo test"],
            ]
            let routed = HookServer(appState: AppState())
                .routeSubsessionPayloadIfNeededForTesting(data: try JSONSerialization.data(withJSONObject: payload))
            XCTAssertNil(routed.responseData, "\(reviewer): hide must not answer a permission request")
            let event = try XCTUnwrap(HookEvent(from: routed.processedData), reviewer)
            XCTAssertEqual(event.sessionId, "child", "\(reviewer): on a card of the child's own")
            XCTAssertEqual(event.rawJSON[SubsessionRouter.linkedParentKey] as? String, "parent", reviewer)
            XCTAssertEqual(HookServer.shouldDeferPermissionRequestToProvider(event), defersToCodex, reviewer)
        }
    }

    /// A remote Codex runs under its own host's config. This Mac's config
    /// saying auto_review handed every remote request back to Codex — where
    /// it waited in a terminal on the other machine, with no card here.
    func testRemoteRequestIsNeverDeferredOnThisMacsConfig() throws {
        try writeConfig(reviewer: "auto_review")
        let event = try makeEvent(contexts: [context("current", "auto_review")], fields: ["_remote_host_id": "devbox"])
        XCTAssertFalse(HookServer.shouldDeferPermissionRequestToProvider(event), "the user decides on the card")

        let local = try makeEvent(contexts: [])
        XCTAssertTrue(HookServer.shouldDeferPermissionRequestToProvider(local), "a local one still follows the config")
    }

    /// What the remote request says about itself is its own host's word.
    func testRemoteRequestStillFollowsTheReviewerItCarries() throws {
        let automatic = try makeEvent(contexts: [], fields: [
            "_remote_host_id": "devbox", "approvals_reviewer": "auto_review",
        ])
        XCTAssertTrue(HookServer.shouldDeferPermissionRequestToProvider(automatic))

        try writeConfig(reviewer: "auto_review")
        let human = try makeEvent(contexts: [], fields: ["_remote_host_id": "devbox", "approvals_reviewer": "user"])
        XCTAssertFalse(HookServer.shouldDeferPermissionRequestToProvider(human))
    }

    func testRemoteTranscriptPathIsNeverReadFromTheLocalMachine() throws {
        let event = try makeEvent(contexts: [context("current", "auto_review")], fields: ["_remote_host_id": "remote"])
        XCTAssertNil(CodexPermissionRules.transcriptReviewerValue(event.rawJSON))
    }

    func testAskUserQuestionStillUsesIslandInteraction() throws {
        let event = try makeEvent(contexts: [context("current", "auto_review")], fields: ["tool_name": "AskUserQuestion"])
        XCTAssertFalse(HookServer.shouldDeferPermissionRequestToProvider(event))
    }

    func testOtherProvidersAreUnchanged() throws {
        let event = try makeEvent(contexts: [context("current", "auto_review")], fields: ["_source": "claude"])
        XCTAssertFalse(HookServer.shouldDeferPermissionRequestToProvider(event))
    }

    func testT3FullAccessDefersBothToolNamespacesToTheHost() throws {
        let merge = "mcp__t3_code__pull_request_merge"
        let delegate = "mcp__t3_code_direct__delegate_task"
        func routes(_ tool: String, sandbox: String = "danger-full-access",
                    policy: Any = ["granular": ["mcp_elicitations": true, "rules": false, "sandbox_approval": false]],
                    fields: [String: Any] = [:]) throws -> Bool {
            let payload: [String: Any] = [
                "turn_id": "current", "approvals_reviewer": "user",
                "sandbox_policy": ["type": sandbox], "approval_policy": policy
            ]
            let event = try makeEvent(contexts: [["type": "turn_context", "payload": payload]],
                                      fields: fields.merging(["tool_name": tool]) { _, name in name })
            return HookServer.shouldDeferPermissionRequestToProvider(event)
        }
        for tool in [
            merge, delegate, "mcp__t3_code__t3_thread_read", "mcp__t3_code__t3_thread_send",
            "mcp__t3_code_direct__t3_thread_wait", "mcp__t3_code__pull_request_create",
            "mcp__t3_code__future_tool", "mcp__t3_code_direct__future_tool"
        ] {
            XCTAssertTrue(try routes(tool))
            XCTAssertFalse(try routes(tool, sandbox: "workspace-write"))
            XCTAssertFalse(try routes(tool, policy: "on-request"))
            XCTAssertFalse(try routes(tool, fields: ["turn_id": "stale"]))
            XCTAssertFalse(try routes(tool, fields: ["_remote_host_id": "remote"]))
            XCTAssertFalse(try routes(tool, fields: ["_source": "claude"]))
        }
        XCTAssertFalse(try routes("mcp__t3_code__request_secret"))
        XCTAssertFalse(try routes("mcp__other__pull_request_merge"))
        XCTAssertFalse(try routes("mcp__t3_code_direct__request_secret"))
        XCTAssertFalse(try routes("mcp__t3_code_extra__t3_thread_read"))
        XCTAssertFalse(try routes("mcp__t3_code__"))
        XCTAssertFalse(try routes("Bash"))
        XCTAssertFalse(try routes("AskUserQuestion"))
        XCTAssertFalse(try routes(merge, fields: ["hook_event_name": "PreToolUse"]))
    }

    private func writeConfig(reviewer: String) throws {
        try "approvals_reviewer = \"\(reviewer)\"\n"
            .write(to: root.appendingPathComponent("config.toml"), atomically: true, encoding: .utf8)
    }

    private func context(_ turnId: String, _ reviewer: String?) -> [String: Any] {
        var payload: [String: Any] = ["turn_id": turnId]
        if let reviewer { payload["approvals_reviewer"] = reviewer }
        return ["type": "turn_context", "payload": payload]
    }

    private func makeEvent(contexts: [[String: Any]], fields: [String: Any] = [:]) throws -> HookEvent {
        let url = root.appendingPathComponent("rollout.jsonl")
        var data = Data()
        for context in contexts {
            data.append(try JSONSerialization.data(withJSONObject: context))
            data.append(0x0A)
        }
        try data.write(to: url)
        var raw: [String: Any] = [
            "_source": "codex", "hook_event_name": "PermissionRequest",
            "session_id": "session", "turn_id": "current",
            "transcript_path": url.path, "tool_name": "Bash",
            "tool_input": ["command": "echo test"],
        ]
        raw.merge(fields) { _, new in new }
        return try XCTUnwrap(HookEvent(from: JSONSerialization.data(withJSONObject: raw)))
    }
}
