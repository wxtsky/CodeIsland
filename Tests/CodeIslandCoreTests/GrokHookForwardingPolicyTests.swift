import XCTest
@testable import CodeIslandCore

final class GrokHookForwardingPolicyTests: XCTestCase {
    func testGrokRuntimeAcceptsEitherSignalAndRejectsBlankValues() {
        XCTAssertTrue(GrokHookForwardingPolicy.isGrokRuntime(environment: [
            "GROK_SESSION_ID": "session-123",
        ]))
        XCTAssertFalse(GrokHookForwardingPolicy.shouldForward(
            source: "cursor",
            environment: ["GROK_SESSION_ID": "session-123"]
        ))
        XCTAssertTrue(GrokHookForwardingPolicy.isGrokRuntime(environment: [
            "GROK_HOOK_EVENT": "SessionStart",
        ]))
        XCTAssertFalse(GrokHookForwardingPolicy.shouldForward(
            source: nil,
            environment: ["GROK_HOOK_EVENT": "SessionStart"]
        ))
        XCTAssertTrue(GrokHookForwardingPolicy.isGrokRuntime(environment: [
            "GROK_SESSION_ID": " \n\t ",
            "GROK_HOOK_EVENT": "Stop",
        ]))

        XCTAssertFalse(GrokHookForwardingPolicy.isGrokRuntime(environment: [:]))
        XCTAssertFalse(GrokHookForwardingPolicy.isGrokRuntime(environment: [
            "GROK_SESSION_ID": " \n\t ",
            "GROK_HOOK_EVENT": "  ",
        ]))
    }

    func testImportedHooksDeliverEachManagedGrokEventExactlyOnce() {
        let invocations: [(label: String, source: String?)] = [
            ("managed-grok", "grok"),
            ("imported-claude-untagged", nil),
            ("imported-claude-tagged", "claude"),
            ("imported-cursor", "cursor"),
        ]

        for event in GrokHookForwardingPolicy.managedHookEvents {
            let environment = [
                "GROK_SESSION_ID": "session-123",
                "GROK_HOOK_EVENT": event,
            ]
            let forwarded = invocations.filter {
                GrokHookForwardingPolicy.shouldForward(
                    source: $0.source,
                    environment: environment
                )
            }

            XCTAssertEqual(
                forwarded.map { $0.label },
                ["managed-grok"],
                "\(event) must be forwarded exactly once"
            )
        }
    }

    func testNonGrokRuntimeDoesNotSuppressExistingSources() {
        let sources: [String?] = [nil, "claude", "cursor"]
        let environments = [
            [String: String](),
            [
                "GROK_SESSION_ID": " \n\t ",
                "GROK_HOOK_EVENT": "  ",
            ],
        ]

        for environment in environments {
            for source in sources {
                XCTAssertTrue(
                    GrokHookForwardingPolicy.shouldForward(
                        source: source,
                        environment: environment
                    ),
                    "Non-Grok source \(source ?? "nil") must not be suppressed"
                )
            }
        }
    }

    // MARK: - Without CodeIsland's own Grok hook

    private let grokEnvironment = [
        "GROK_SESSION_ID": "019ad6a4-0000-7000-8000-000000000001",
        "GROK_HOOK_EVENT": "Stop",
    ]

    /// A Cursor or Claude Code user who runs Grok Build 2.0's unified runtime
    /// (`cursor-agent update --channel grok`) without CodeIsland's Grok hook
    /// gets Grok's events through the hooks Grok imports.
    func testImportedHooksAreForwardedWhenTheManagedHookIsMissing() {
        for source in [nil, "claude", "cursor"] as [String?] {
            XCTAssertTrue(
                GrokHookForwardingPolicy.shouldForward(
                    source: source,
                    environment: grokEnvironment,
                    managedHookInstalled: { false }
                ),
                "\(source ?? "nil") must be forwarded without the managed hook"
            )
            XCTAssertFalse(
                GrokHookForwardingPolicy.shouldForward(
                    source: source,
                    environment: grokEnvironment,
                    managedHookInstalled: { true }
                ),
                "\(source ?? "nil") stays a duplicate while the managed hook is installed"
            )
        }
        XCTAssertTrue(GrokHookForwardingPolicy.shouldForward(
            source: "grok", environment: grokEnvironment, managedHookInstalled: { false }
        ))
    }

    /// The file is only read for a hook Grok imported.
    func testManagedHookIsOnlyCheckedForImportedHooksInsideGrok() {
        var checks = 0
        let check: () -> Bool = { checks += 1; return true }
        _ = GrokHookForwardingPolicy.shouldForward(source: "cursor", environment: [:], managedHookInstalled: check)
        _ = GrokHookForwardingPolicy.shouldForward(source: "grok", environment: grokEnvironment, managedHookInstalled: check)
        XCTAssertEqual(checks, 0)
        _ = GrokHookForwardingPolicy.shouldForward(source: "cursor", environment: grokEnvironment, managedHookInstalled: check)
        XCTAssertEqual(checks, 1)
    }

    func testManagedHookPathFollowsGrokHome() {
        let home = "/Users/test"
        func path(_ grokHome: String?) -> String {
            var environment = grokEnvironment
            environment["GROK_HOME"] = grokHome
            return GrokHookForwardingPolicy.managedHookPath(environment: environment, homeDirectory: home)
        }
        XCTAssertEqual(path(nil), "/Users/test/.grok/hooks/codeisland.json")
        XCTAssertEqual(path("  "), "/Users/test/.grok/hooks/codeisland.json")
        XCTAssertEqual(path("~"), "/Users/test/hooks/codeisland.json")
        XCTAssertEqual(path("~/.grok-work"), "/Users/test/.grok-work/hooks/codeisland.json")
        XCTAssertEqual(path("/opt/grok"), "/opt/grok/hooks/codeisland.json")
    }

    /// Uninstalling leaves the file without CodeIsland's hook: only the hook counts.
    func testManagedHookCountsOnlyWhenTheFileHoldsIt() {
        let expected = "/Users/test/.grok/hooks/codeisland.json"
        let installed = #"{"hooks":{"Stop":[{"hooks":[{"type":"command","command":"\"/Users/test/.codeisland/codeisland-bridge\" --source grok","timeout":5}]}]}}"#
        var asked: [String] = []
        XCTAssertTrue(GrokHookForwardingPolicy.isManagedHookInstalled(
            environment: grokEnvironment, homeDirectory: "/Users/test",
            contentsOfFile: { asked.append($0); return installed }
        ))
        XCTAssertEqual(asked, [expected])
        XCTAssertFalse(GrokHookForwardingPolicy.isManagedHookInstalled(
            environment: grokEnvironment, homeDirectory: "/Users/test",
            contentsOfFile: { _ in #"{"hooks":{}}"# }
        ))
        XCTAssertFalse(GrokHookForwardingPolicy.isManagedHookInstalled(
            environment: grokEnvironment, homeDirectory: "/Users/test",
            contentsOfFile: { _ in nil }
        ))
    }

    /// An imported copy that gets through is Grok's event, not Claude's or
    /// Cursor's, and carries its event's digest so the island keeps one copy
    /// when Grok ran the step from both configs.
    func testForwardedImportedHookIsGrokEventWithDigest() throws {
        let stdin: [String: Any] = [
            "hookEventName": "Stop",
            "sessionId": "019ad6a4-0000-7000-8000-000000000001",
            "workspaceRoot": "/tmp/project",
        ]
        for source in [nil, "claude", "cursor"] as [String?] {
            let intake = try XCTUnwrap(HookIntake(
                stdin: stdin,
                facts: HookIntake.Facts(sourceTag: source, environment: grokEnvironment, stdinDigest: { "digest-1" })
            ))
            XCTAssertEqual(intake.source, "grok", source ?? "nil")
            XCTAssertEqual(intake.payload["_source"] as? String, "grok")
            XCTAssertNil(intake.payload["_via_plugin"])
            XCTAssertEqual(
                intake.payload[CursorHookPayload.digestKey] as? String,
                GrokHookForwardingPolicy.importedCopyDigest(of: stdin)
            )
        }

        let managed = try XCTUnwrap(HookIntake(
            stdin: stdin,
            facts: HookIntake.Facts(sourceTag: "grok", environment: grokEnvironment, stdinDigest: { "digest-1" })
        ))
        XCTAssertEqual(managed.source, "grok")
        XCTAssertNil(managed.payload[CursorHookPayload.digestKey], "the managed hook runs once per step")

        // Outside Grok nothing changes: a Cursor hook stays Cursor's.
        let cursor = try XCTUnwrap(HookIntake(
            stdin: ["hook_event_name": "stop", "session_id": "c1"],
            facts: HookIntake.Facts(sourceTag: "cursor", stdinDigest: { "digest-2" })
        ))
        XCTAssertEqual(cursor.source, "cursor")
        XCTAssertNil(cursor.payload[CursorHookPayload.digestKey])
    }

    /// The island lets one of the two copies through.
    func testTwoImportedCopiesOfOneStepReachTheIslandOnce() {
        var filter = CursorHookDeliveryFilter()
        let now = Date()
        XCTAssertFalse(filter.isRepeat(digest: "digest-1", now: now))
        XCTAssertTrue(filter.isRepeat(digest: "digest-1", now: now.addingTimeInterval(0.2)))
    }

    /// An imported copy on this Mac carries the mark the island drops it by
    /// while Grok is switched off; CodeIsland's own Grok hook, a remote
    /// host's copy and a hook outside Grok don't.
    func testImportedCopiesOnThisMacAreMarked() throws {
        let stdin: [String: Any] = ["hookEventName": "Stop", "sessionId": "019ad6a4-0000-7000-8000-000000000001", "cwd": "/tmp/project"]
        func mark(_ facts: HookIntake.Facts) throws -> Bool? {
            try XCTUnwrap(HookIntake(stdin: stdin, facts: facts)).payload[GrokHookForwardingPolicy.importedHookKey] as? Bool
        }
        for source in [nil, "claude", "cursor"] as [String?] {
            XCTAssertEqual(try mark(HookIntake.Facts(sourceTag: source, environment: grokEnvironment)), true, source ?? "nil")
            XCTAssertNil(try mark(HookIntake.Facts(
                sourceTag: source, environment: grokEnvironment,
                remoteHost: HookIntake.EdgeHost(id: "host-1", name: "build box")
            )), source ?? "nil")
        }
        XCTAssertNil(try mark(HookIntake.Facts(sourceTag: "grok", environment: grokEnvironment)))
        XCTAssertNil(try mark(HookIntake.Facts(sourceTag: "cursor")))
    }

    /// Grok stamps a `timestamp` on every event, and may on each hook run:
    /// the copies of one step still share a digest, written out in any key
    /// order, while another step's `toolUseId` or `promptId` tells it apart.
    func testCopiesOfOneStepShareADigestWhateverTheirTime() throws {
        func digest(_ stdin: String, source: String?) throws -> String? {
            let object = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(stdin.utf8)) as? [String: Any])
            let intake = try XCTUnwrap(HookIntake(
                stdin: object,
                facts: HookIntake.Facts(sourceTag: source, environment: grokEnvironment, stdinDigest: { "raw-\(stdin.count)" })
            ))
            return intake.payload[CursorHookPayload.digestKey] as? String
        }
        let claudeCopy = #"{"hookEventName":"post_tool_use","hook_event_name":"PostToolUse","sessionId":"s-1","cwd":"/p","workspaceRoot":"/p","permissionMode":"default","toolName":"run_terminal_cmd","toolInput":{"command":"npm test"},"toolUseId":"call-1","timestamp":"2026-12-03T05:00:00.120Z"}"#
        let cursorCopy = #"{"timestamp":"2026-12-03T05:00:01.004Z","toolUseId":"call-1","toolInput":{"command":"npm test"},"toolName":"run_terminal_cmd","permissionMode":"default","workspaceRoot":"/p","cwd":"/p","sessionId":"s-1","hook_event_name":"PostToolUse","hookEventName":"post_tool_use"}"#
        let nextCall = claudeCopy.replacingOccurrences(of: "call-1", with: "call-2")

        let first = try XCTUnwrap(try digest(claudeCopy, source: nil))
        XCTAssertEqual(try digest(cursorCopy, source: "cursor"), first)
        XCTAssertNotEqual(try digest(nextCall, source: nil), first)

        var filter = CursorHookDeliveryFilter()
        let now = Date()
        XCTAssertFalse(filter.isRepeat(digest: first, now: now))
        XCTAssertTrue(filter.isRepeat(digest: try XCTUnwrap(try digest(cursorCopy, source: "cursor")), now: now.addingTimeInterval(0.9)))
    }
}
