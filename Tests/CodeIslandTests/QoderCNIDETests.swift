import XCTest
@testable import CodeIsland
import CodeIslandCore

/// Qoder CN IDE is its own install: `Qoder CN IDE.app`, main binary
/// `Qoder CN`, bundle id `com.aliyun.lingma.ide`, data folder `~/.qoder-cn`
/// (1.42.2 Info.plist and product.json). Its hooks are the ~/.qoder-cn ones,
/// which report `qoder-cli`, so like the Qoder CN desktop app (#403) it is a
/// `qoder-cli` session under its own bundle — which nothing mapped.
final class QoderCNIDETests: XCTestCase {
    private let ideMain = "/Applications/Qoder CN IDE.app/Contents/MacOS/Qoder CN"
    private let ideHelper = "/Applications/Qoder CN IDE.app/Contents/Frameworks/Qoder CN Helper (Plugin).app/Contents/MacOS/Qoder CN Helper (Plugin)"

    func testAHookFromTheCNIDEIsANativeQoderCNIDESession() throws {
        let payload: [String: Any] = [
            "hook_event_name": "SessionStart",
            "session_id": "qoder-cn-ide",
            "_source": "qoder-cn",
            "_term_bundle": "com.aliyun.lingma.ide",
            "cwd": "/Users/u/project",
        ]
        let event = try XCTUnwrap(HookEvent(from: JSONSerialization.data(withJSONObject: payload)))
        var sessions: [String: SessionSnapshot] = [:]
        _ = reduceEvent(sessions: &sessions, event: event, maxHistory: 20)

        let session = try XCTUnwrap(sessions["qoder-cn-ide"])
        XCTAssertEqual(session.source, "qoder-cli")
        XCTAssertTrue(session.isNativeAppMode)
        XCTAssertFalse(session.isIDETerminal)
        XCTAssertEqual(session.terminalName, "Qoder CN IDE")
        XCTAssertEqual(session.sourceLabel, "Qoder CN IDE")
        XCTAssertEqual(SessionSnapshot.sourceForAppBundleId("com.aliyun.lingma.ide"), "qoder-cli")
    }

    /// The CN desktop app (#403) is named for what it is, not "Qoder CLI".
    func testEachQoderCNAppIsNamedForItself() {
        var desktop = SessionSnapshot()
        desktop.source = "qoder-cli"
        desktop.termBundleId = "com.qodercn.app"
        XCTAssertEqual(desktop.sourceLabel, "Qoder CN")

        var cli = SessionSnapshot()
        cli.source = "qoder-cli"
        cli.termBundleId = "com.apple.Terminal"
        XCTAssertEqual(cli.sourceLabel, "Qoder CLI")
        XCTAssertFalse(cli.isNativeAppMode)
    }

    /// Claude Code in the CN IDE's terminal is a terminal session there.
    func testAnotherAgentInTheCNIDEsTerminalIsNotQoders() {
        var session = SessionSnapshot()
        session.source = "claude"
        session.termBundleId = "com.aliyun.lingma.ide"
        XCTAssertFalse(session.isNativeAppMode)
        XCTAssertTrue(session.isIDETerminal)
        XCTAssertEqual(session.terminalName, "Qoder CN IDE")
    }

    func testTheCNAppsAreNeverOrphansButNotAncestryMatches() {
        let paths: [pid_t: String] = [
            1: ideMain,
            2: ideHelper,
            3: "/Applications/Qoder CN.app/Contents/MacOS/Qoder CN",
            4: "/Users/u/.qoder-cn/bin/qoderclicn/qoderclicn-1.1.5",
            5: "/Applications/Qoder IDE.app/Contents/MacOS/Qoder",
        ]
        for pid: pid_t in [1, 2, 3] {
            XCTAssertTrue(AgentProcessFinder.isNativeAppProcess(pid, source: "qoder-cli", executablePath: { paths[$0] }), paths[pid]!)
        }
        // The CLI itself may be cleaned up when orphaned, and the international
        // IDE is Qoder's, not the CLI's.
        XCTAssertFalse(AgentProcessFinder.isNativeAppProcess(4, source: "qoder-cli", executablePath: { paths[$0] }))
        XCTAssertFalse(AgentProcessFinder.isNativeAppProcess(5, source: "qoder-cli", executablePath: { paths[$0] }))
        // A CLI started in the IDE's terminal must not be taken for Qoder CLI (#220).
        XCTAssertNil(CLIProcessResolver.inferSource(ancestry: [(pid: 2, executablePath: ideHelper)]))
    }

    /// The China build's npm package is `@qodercn-ai/qoderclicn`; discovery
    /// looked for an `@qoder-ai/qoderclicn` that was never published.
    func testDiscoveryFindsTheChinaNpmPackage() {
        let paths: [pid_t: String] = [
            1: "/opt/homebrew/bin/node",
            2: "/opt/homebrew/lib/node_modules/@qodercn-ai/qoderclicn/bin/qoderclicn",
            3: "/opt/homebrew/bin/node",
        ]
        let argv: [pid_t: [String]] = [
            1: ["node", "/opt/homebrew/lib/node_modules/@qodercn-ai/qoderclicn/bin/cli.js"],
            2: ["qoderclicn"],
            3: ["node", "/Users/u/project/server.js"],
        ]
        let found = AgentProcessFinder.findQoderCliPids(
            candidatePids: [1, 2, 3],
            executablePath: { paths[$0] },
            arguments: { argv[$0] }
        )
        XCTAssertEqual(Set(found), [1, 2])
    }

    // MARK: A Qoder CLI in the CN IDE's terminal

    /// `qoderclicn` run in the CN IDE's integrated terminal fires the same
    /// ~/.qoder-cn hooks (`--source qoder-cli`) and inherits the IDE's bundle
    /// id. It is the CLI, in the IDE's terminal, not the IDE's own agent: as
    /// a native card it read idle after 30 s without a tool event.
    func testAQoderCLIInTheCNIDEsTerminalIsACLICard() throws {
        let launches: [(path: String, argv: [String])] = [
            // The native install, started through its `qoderclicn` link.
            ("/Users/u/.qoder-cn/bin/qoderclicn/qoderclicn-1.1.5", ["qoderclicn"]),
            // The npm package (@qodercn-ai/qoderclicn 1.1.104) through its
            // `qoderclicn` command, and through `qodercn`, whose dispatcher
            // (bundle/qodercn-npm-dispatcher.cjs) starts bundle/qoderclicn.js
            // with Node.
            ("/opt/homebrew/bin/node", ["node", "/opt/homebrew/bin/qoderclicn"]),
            ("/opt/homebrew/bin/node", ["/opt/homebrew/bin/node", "/opt/homebrew/lib/node_modules/@qodercn-ai/qoderclicn/bundle/qoderclicn.js"]),
        ]
        for launch in launches {
            let session = try hookSession(ancestry: [
                shell,
                HookIntake.Ancestor(pid: 200, executablePath: launch.path, arguments: { launch.argv }),
                HookIntake.Ancestor(pid: 300, executablePath: "/bin/zsh", arguments: { ["-zsh"] }),
                HookIntake.Ancestor(pid: 400, executablePath: ideHelper, arguments: { [self.ideHelper] }),
            ])
            XCTAssertTrue(session.cliInAppTerminal, launch.path)
            XCTAssertFalse(session.isNativeAppMode, launch.path)
            XCTAssertTrue(session.isIDETerminal, launch.path)
            XCTAssertEqual(session.sourceLabel, "Qoder CLI", launch.path)
            XCTAssertEqual(session.terminalName, "Qoder CN IDE", launch.path)
        }
    }

    /// The IDE's own agent reaches the IDE's processes first: still the IDE.
    func testTheCNIDEsOwnAgentIsStillTheIDE() throws {
        let session = try hookSession(ancestry: [
            shell,
            HookIntake.Ancestor(pid: 200, executablePath: ideHelper, arguments: { [self.ideHelper, "--type=utility"] }),
            HookIntake.Ancestor(pid: 300, executablePath: ideMain, arguments: { [self.ideMain] }),
        ])
        XCTAssertFalse(session.cliInAppTerminal)
        XCTAssertTrue(session.isNativeAppMode)
        XCTAssertEqual(session.sourceLabel, "Qoder CN IDE")
    }

    /// Relaunching CodeIsland keeps a CLI card in the IDE's terminal a CLI card.
    @MainActor
    func testARestoredCLICardInTheCNIDEsTerminalStaysACLICard() {
        defer { SessionPersistence.clear() }
        var cli = SessionSnapshot()
        cli.source = "qoder-cli"
        cli.termBundleId = "com.aliyun.lingma.ide"
        cli.cliPid = getpid()  // alive, so the card is restored
        cli.lastUserPrompt = "fix the build"
        cli.cliInAppTerminal = true
        var ide = cli
        ide.cliInAppTerminal = false
        SessionPersistence.save(["qoder-cn-cli": cli, "qoder-cn-ide": ide])

        let appState = AppState()
        appState.restoreSessions()

        XCTAssertEqual(appState.sessions["qoder-cn-cli"]?.isNativeAppMode, false)
        XCTAssertEqual(appState.sessions["qoder-cn-ide"]?.isNativeAppMode, true)
    }

    private let shell = HookIntake.Ancestor(
        pid: 100, executablePath: "/bin/sh", arguments: { ["/bin/sh", "-c", "codeisland-bridge --source qoder-cli"] }
    )

    private func hookSession(ancestry: [HookIntake.Ancestor]) throws -> SessionSnapshot {
        let facts = HookIntake.Facts(
            sourceTag: "qoder-cli",
            environment: ["__CFBundleIdentifier": "com.aliyun.lingma.ide", "TERM_PROGRAM": "vscode"],
            parentPID: 100,
            ancestry: ancestry
        )
        var intake = try XCTUnwrap(HookIntake(stdin: [
            "hook_event_name": "SessionStart", "session_id": "qoder-cn-terminal", "cwd": "/Users/u/project",
        ], facts: facts))
        intake.addTerminalContext()
        let event = try XCTUnwrap(HookEvent(from: JSONSerialization.data(withJSONObject: intake.payload)))
        var sessions: [String: SessionSnapshot] = [:]
        _ = reduceEvent(sessions: &sessions, event: event, maxHistory: 20)
        return try XCTUnwrap(sessions["qoder-cn-terminal"])
    }
}
