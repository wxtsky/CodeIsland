import XCTest
@testable import CodeIslandCore

/// Grok Build 2.0 runs every session's agent and hooks in one background
/// service: node under the Grok home's runtime folder, and the hook service
/// it starts (`grok host-server`). No process above such a hook is the
/// session's, so the hook names none and Grok's discovery binds the TUI.
final class GrokBackgroundServiceTests: XCTestCase {
    private let environment = [
        "GROK_SESSION_ID": "019ad6a4-0000-7000-8000-000000000001",
        "GROK_HOOK_EVENT": "PreToolUse",
    ]
    private let stdin: [String: Any] = [
        "hookEventName": "pre_tool_use", "hook_event_name": "PreToolUse",
        "sessionId": "019ad6a4-0000-7000-8000-000000000001", "cwd": "/Users/u/app",
        "toolName": "run_terminal_cmd", "toolInput": ["command": "npm test"],
    ]
    private let node = "/Users/u/.grok/runtime/2.0.9-macos-aarch64/node/bin/node"
    private let script = "/Users/u/.grok/runtime/2.0.9-macos-aarch64/host-dist/bin/xai-grok-agent-host.cjs"
    private let binary = "/Users/u/.grok/downloads/agent-host-2.0.9-macos-aarch64"

    private func ancestor(_ pid: Int32, _ path: String, _ argv: [String]) -> HookIntake.Ancestor {
        HookIntake.Ancestor(pid: pid, executablePath: path, arguments: { argv })
    }

    private func intake(
        parent: Int32,
        ancestry: [HookIntake.Ancestor],
        source: String? = "grok",
        file: StaticString = #filePath, line: UInt = #line
    ) throws -> [String: Any] {
        try XCTUnwrap(HookIntake(stdin: stdin, facts: HookIntake.Facts(
            sourceTag: source, environment: environment, parentPID: parent, ancestry: ancestry
        )), file: file, line: line).payload
    }

    private func trackedPID(_ payload: [String: Any]) -> Int32? {
        (payload["_ppid"] as? NSNumber)?.int32Value
    }

    /// The hook runs straight under the service's node process (`sh -c`
    /// execs the bridge), launchd's once the TUI that started it quit.
    func testAHookInTheServicesNodeProcessNamesNoProcess() throws {
        let payload = try intake(parent: 700, ancestry: [
            ancestor(700, node, [node, script]),
            ancestor(1, "/sbin/launchd", ["/sbin/launchd"]),
        ])
        XCTAssertEqual(trackedPID(payload), 0)
        XCTAssertNil(payload["_hook_ppid"])
    }

    /// While the TUI that started the service runs, it is the service's
    /// parent; it is still not the session of every hook the service runs.
    func testTheTUIThatStartedTheServiceIsNotNamedEither() throws {
        let payload = try intake(parent: 700, ancestry: [
            ancestor(700, node, [node, script]),
            ancestor(600, binary, ["grok"]),
            ancestor(500, "/bin/zsh", ["-zsh"]),
        ])
        XCTAssertEqual(trackedPID(payload), 0)
    }

    /// The hook service the service starts as a child is the Grok binary
    /// run as `grok host-server`.
    func testTheHookServiceChildNamesNoProcess() throws {
        for argv in [[binary, "host-server"], ["grok", "host", "stdio"]] {
            let payload = try intake(parent: 800, ancestry: [
                ancestor(800, binary, argv),
                ancestor(700, node, [node, script]),
            ])
            XCTAssertEqual(trackedPID(payload), 0, "\(argv)")
        }
    }

    /// A runtime unpacked elsewhere is still the service, by its script.
    func testTheServiceIsKnownByItsScriptToo() throws {
        let payload = try intake(parent: 700, ancestry: [
            ancestor(700, "/opt/grok-runtime/node/bin/node", ["node", "/opt/grok-runtime/host-dist/bin/xai-grok-agent-host.cjs"]),
            ancestor(600, binary, ["grok"]),
        ])
        XCTAssertEqual(trackedPID(payload), 0)
    }

    /// Grok 2.0.9 can run the service on another interpreter
    /// (GROK_AGENT_HOST_DENO, GROK_AGENT_HOST_BACKEND) and from outside its
    /// runtime folder: it is still the service, by its script, and the TUI
    /// that started it is still not the session of every hook it runs.
    func testTheServiceOnAnotherInterpreterIsKnownByItsScript() throws {
        for interpreter in ["/opt/homebrew/Cellar/deno/2.5.6/bin/deno", "/Users/u/.bun/bin/bun"] {
            let payload = try intake(parent: 700, ancestry: [
                ancestor(700, interpreter, [interpreter, "run", "-A", "/opt/grok-host/host-dist/bin/xai-grok-agent-host.cjs"]),
                ancestor(600, binary, ["grok"]),
                ancestor(500, "/bin/zsh", ["-zsh"]),
            ])
            XCTAssertEqual(trackedPID(payload), 0, interpreter)
            XCTAssertNil(payload["_hook_ppid"], interpreter)
        }
    }

    /// Grok before 2.0 runs its hooks from the TUI itself: that is still the
    /// session's process, also for a hook Grok imported from Claude Code.
    func testATUIThatRunsItsHooksIsTheSessionsProcess() throws {
        let tui = "/Users/u/.grok/downloads/grok-1.0.13-macos-aarch64"
        for source in ["grok", "claude"] as [String?] {
            let payload = try intake(parent: 901, ancestry: [
                ancestor(901, "/bin/sh", ["sh", "-c", "codeisland-bridge"]),
                ancestor(900, tui, ["grok"]),
                ancestor(500, "/bin/zsh", ["-zsh"]),
            ], source: source)
            XCTAssertEqual(trackedPID(payload), 900, source ?? "nil")
            XCTAssertEqual((payload["_hook_ppid"] as? NSNumber)?.int32Value, 901, source ?? "nil")
        }
    }

    /// Nothing of Grok's above the hook: nothing to name.
    func testNoGrokProcessAboveNamesNone() throws {
        let payload = try intake(parent: 901, ancestry: [
            ancestor(901, "/bin/sh", ["sh"]),
            ancestor(1, "/sbin/launchd", ["/sbin/launchd"]),
        ])
        XCTAssertEqual(trackedPID(payload), 0)
    }

    func testBackgroundRoles() {
        for argv in [
            [binary, "agent-host", "run", "--bundle", "/x"], [binary, "agent-host", "warm"], ["agent-host", "warm"],
            [binary, "run"], [binary, "warm"], ["grok", "host-server"], ["grok", "host", "stdio"],
            ["grok", "leader", "worker", "start"], ["grok", "agent", "leader", "--no-exit-on-disconnect"],
            ["grok", "workspace", "start"], ["grok", "worker", "start"], ["grok", "cursor-worker", "start"],
            [binary, "agent-host"],
        ] {
            XCTAssertTrue(CLIProcessResolver.isGrokBackgroundInvocation(argv), "\(argv)")
        }
        for argv in [
            ["grok"], [binary], ["grok", "warm"], ["grok", "run"], ["grok", "-s", "019ad6a4"],
            ["cursor-agent", "--resume"], ["agent", "fix the leader election"], ["grok", "agent"], [],
        ] {
            XCTAssertFalse(CLIProcessResolver.isGrokBackgroundInvocation(argv), "\(argv)")
        }
    }

    func testRuntimeFolder() {
        XCTAssertTrue(CLIProcessResolver.isGrokRuntimePath(node))
        XCTAssertTrue(CLIProcessResolver.isGrokRuntimePath("/Users/u/.grok-work/runtime/x/node/bin/node"))
        XCTAssertFalse(CLIProcessResolver.isGrokRuntimePath("/opt/homebrew/bin/node"))
        XCTAssertFalse(CLIProcessResolver.isGrokRuntimePath("/Users/u/project/runtime/node"))
        XCTAssertFalse(CLIProcessResolver.isGrokRuntimePath(binary))
    }
}
