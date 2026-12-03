import XCTest
@testable import CodeIsland
import CodeIslandCore

/// TRAE CLI 1.0 installs `~/.local/share/trae-cli/trae-cli` and links
/// `traecli` / `coco` to it (trae.cn/trae-cli/install.sh); TRAE CLI 2.0 runs
/// `traex` from `~/.local/share/traecli/releases/<version>/` behind the same
/// links (install_v2.sh). A process carries the linked file's own name, so
/// matching only `coco` and `traecli` recognised neither: the bridge tracked
/// the hook's throwaway shell, and discovery never found the CLI.
final class TraeCLIProcessMatchingTests: XCTestCase {
    private let v2 = "/Users/u/.local/share/traecli/releases/0.217.0/traex"
    private let v2DaemonLayout = "/Users/u/.local/share/traecli/releases/0.217.0/bin/traex"
    private let v1 = "/Users/u/.local/share/trae-cli/trae-cli"
    private let homebrewV1 = "/opt/homebrew/Cellar/trae-cli/0.98.0/bin/trae-cli"
    /// 2.0 keeps ripgrep and its code-mode host next to `traex`; neither is
    /// the CLI, and a short-lived `rg` must not claim a session.
    private let notTraeCLI = [
        "/Users/u/.local/share/traecli/releases/0.217.0/traecli-resources/rg",
        "/Users/u/.local/share/traecli/releases/0.217.0/traex-code-mode-host",
        "/Applications/Trae.app/Contents/MacOS/Electron",
        "/Users/u/.local/bin/traexyz",
        "/bin/zsh",
    ]

    func testTheBridgeRecognisesBothGenerations() {
        for path in [v2, v2DaemonLayout, v1, homebrewV1, "/opt/homebrew/bin/traecli", "/Users/u/.local/bin/coco"] {
            XCTAssertTrue(CLIProcessResolver.sourceMatchesExecutablePath(path, source: "traecli"), path)
        }
        for path in notTraeCLI {
            XCTAssertFalse(CLIProcessResolver.sourceMatchesExecutablePath(path, source: "traecli"), path)
        }
    }

    /// Hooks run through a shell that exits as soon as the hook returns; the
    /// card has to follow the CLI process instead.
    func testTheBridgeTracksTheCLIInsteadOfTheHookShell() {
        for cli in [v2, v1] {
            let ancestry: [(pid: Int32, executablePath: String?)] = [
                (pid: 100, executablePath: "/bin/zsh"),
                (pid: 200, executablePath: cli),
                (pid: 300, executablePath: "/Applications/Ghostty.app/Contents/MacOS/ghostty"),
            ]
            XCTAssertEqual(
                CLIProcessResolver.resolvedTrackedPID(immediateParentPID: 100, source: "traecli", ancestry: ancestry),
                200,
                cli
            )
            XCTAssertEqual(CLIProcessResolver.inferSource(ancestry: ancestry), "traecli", cli)
        }
    }

    func testDiscoveryFindsBothGenerations() {
        var paths: [pid_t: String] = [:]
        var argv: [pid_t: [String]] = [:]
        var expected: Set<pid_t> = []
        var next: pid_t = 100
        for path in notTraeCLI {
            paths[next] = path
            argv[next] = [(path as NSString).lastPathComponent]
            next += 1
        }
        for path in [v2, v2DaemonLayout, v1, homebrewV1] {
            paths[next] = path
            // Started through a link: argv[0] is the link's name.
            argv[next] = ["traecli"]
            expected.insert(next)
            next += 1
        }

        let found = AgentProcessFinder.findTraeCliPids(
            candidatePids: paths.keys.sorted(),
            executablePath: { paths[$0] },
            arguments: { argv[$0] }
        )
        XCTAssertEqual(Set(found), expected)
    }

    /// The product is spelled TRAE now (docs.trae.ai, trae.cn); the source
    /// keys stay as they were.
    func testTRAEIsSpelledTheWayTheProductIs() {
        var ide = SessionSnapshot()
        ide.source = "trae"
        XCTAssertEqual(ide.sourceLabel, "TRAE")
        ide.termBundleId = "com.trae.app"
        XCTAssertEqual(ide.terminalName, "TRAE")

        var cn = SessionSnapshot()
        cn.source = "traecn"
        XCTAssertEqual(cn.sourceLabel, "TRAE CN")

        var cli = SessionSnapshot()
        cli.source = "traecli"
        XCTAssertEqual(cli.sourceLabel, "TRAE CLI")
        // Claude Code in TRAE's integrated terminal names the IDE.
        cli.source = "claude"
        cli.termBundleId = "com.trae.app"
        XCTAssertEqual(cli.terminalName, "TRAE")

        let rows = Dictionary(uniqueKeysWithValues: ConfigInstaller.allCLIs.map { ($0.source, $0.name) })
        XCTAssertEqual(rows["trae"], "TRAE")
        XCTAssertEqual(rows["traecn"], "TRAE CN")
        XCTAssertEqual(rows["traecli"], "TRAE CLI")
        XCTAssertEqual(rows["traecli-next"], "TRAE CLI 2.0")
    }

    // MARK: TRAE CLI 2.0's shared app-server

    /// TRAE CLI 2.0 also runs `traex` as a per-user server (install_v2.sh
    /// drives `traex app-server daemon …`; its records live under
    /// ~/.trae/cli/app-server-daemon). It can run conversations from several
    /// terminals and outlives the TUI that started it.
    private var daemonArgv: [String] { [v2DaemonLayout, "app-server", "daemon", "pid-update-loop"] }

    func testDiscoveryNeverTakesTheSharedAppServerForASession() {
        let paths: [pid_t: String] = [1: v2DaemonLayout, 2: v2DaemonLayout, 3: v2, 4: v2]
        let argv: [pid_t: [String]] = [
            1: daemonArgv,
            2: ["traecli"],
            // The server another app starts over stdio.
            3: [v2, "app-server", "--listen", "stdio://"],
            // 4: its arguments can't be read, so it could be the server.
        ]
        let found = AgentProcessFinder.findTraeCliPids(
            candidatePids: [1, 2, 3, 4],
            executablePath: { paths[$0] },
            arguments: { argv[$0] }
        )
        XCTAssertEqual(found, [2])
    }

    /// `app-server` is the subcommand's one spelling: Codex's CLI, which traex
    /// derives from, gives it no alias, and its daemon starts the server as
    /// `app-server --listen unix://`. Any other word is a prompt, so
    /// `traex app_server` is a TUI, and its session's process.
    func testOnlyTheAppServerSubcommandMarksTheServer() {
        let servers = [
            daemonArgv,
            [v2DaemonLayout, "app-server", "--listen", "unix://"],
            [v2, "app-server", "--listen", "stdio://"],
        ]
        for server in servers {
            XCTAssertTrue(CLIProcessResolver.isTraeCliAppServer(arguments: server), server.joined(separator: " "))
        }
        for prompt in ["app_server", "appserver", "App-Server", "fix the app-server tests"] {
            XCTAssertFalse(CLIProcessResolver.isTraeCliAppServer(arguments: [v2, prompt]), prompt)
        }
    }

    /// A conversation the shared server runs fires its hooks from the server.
    /// Its card then tracks no process (the island looks for the TUI by
    /// working directory), not the server, and never the TUI that started
    /// the server, which is another session's.
    func testTheBridgeNeverTracksTheSharedAppServer() throws {
        let daemon = daemonArgv
        let shared = HookIntake.Facts(
            sourceTag: "traecli",
            parentPID: 100,
            ancestry: [
                HookIntake.Ancestor(pid: 100, executablePath: "/bin/sh", arguments: { ["/bin/sh", "-c", "codeisland-bridge --source traecli"] }),
                HookIntake.Ancestor(pid: 200, executablePath: v2DaemonLayout, arguments: { daemon }),
                HookIntake.Ancestor(pid: 300, executablePath: v2DaemonLayout, arguments: { ["traecli"] }),
            ]
        )
        let stdin: [String: Any] = ["hook_event_name": "PreToolUse", "session_id": "trae-shared", "cwd": "/Users/u/project"]
        let fromServer = try XCTUnwrap(HookIntake(stdin: stdin, facts: shared))
        XCTAssertNil(SubsessionRouter.positivePpid(in: fromServer.payload))
        XCTAssertNil(fromServer.payload["_hook_ppid"])

        // A TUI that runs its own conversation is still tracked.
        let own = HookIntake.Facts(
            sourceTag: "traecli",
            parentPID: 100,
            ancestry: [
                HookIntake.Ancestor(pid: 100, executablePath: "/bin/sh", arguments: { ["/bin/sh", "-c", "codeisland-bridge --source traecli"] }),
                HookIntake.Ancestor(pid: 300, executablePath: v2DaemonLayout, arguments: { ["traecli"] }),
            ]
        )
        let fromTUI = try XCTUnwrap(HookIntake(stdin: stdin, facts: own))
        XCTAssertEqual(SubsessionRouter.positivePpid(in: fromTUI.payload), 300)
        XCTAssertEqual((fromTUI.payload["_hook_ppid"] as? NSNumber)?.intValue, 100)
    }

    /// However a card came to watch it, the shared server is never SIGTERMed
    /// as an orphan when the TUI that started it quits.
    func testTheOrphanSweepNeverSignalsTheSharedAppServer() {
        var session = SessionSnapshot()
        session.source = "traecli"
        let paths: [pid_t: String] = [1: v2DaemonLayout, 2: v2DaemonLayout]
        let argv: [pid_t: [String]] = [1: daemonArgv, 2: ["traecli"]]
        XCTAssertFalse(AppState.shouldTerminateOrphanedProcess(
            session: session, pid: 1, executablePath: { paths[$0] }, arguments: { argv[$0] }
        ))
        XCTAssertFalse(AppState.shouldTerminateOrphanedProcess(
            session: nil, pid: 1, executablePath: { paths[$0] }, arguments: { argv[$0] }
        ))
        // A TUI its terminal left behind is still cleaned up.
        XCTAssertTrue(AppState.shouldTerminateOrphanedProcess(
            session: session, pid: 2, executablePath: { paths[$0] }, arguments: { argv[$0] }
        ))
    }
}
