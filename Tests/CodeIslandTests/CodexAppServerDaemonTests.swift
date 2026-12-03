import XCTest
@testable import CodeIsland
@testable import CodeIslandCore

/// Codex CLI's TUI runs its threads in a shared background server by default
/// since 0.157 (`daemon_auto_start`, a stable feature on unless turned off):
/// the app-server daemon. The first TUI starts it as its own detached child
/// (`setsid`, no second fork) from the package under
/// ~/.codex/packages/app-server-daemon, as `codex app-server --listen unix://
/// … --managed-daemon` (codex-rs/app-server-daemon, rust-v0.173.0), and every
/// TUI connects to it. The daemon runs every terminal's threads, fires their
/// hooks with its own environment, and outlives the TUI that started it.
/// Tracked as their process, it went to launchd once that TUI quit, and the
/// orphan sweep SIGTERMed it, with every other terminal's thread in it.
final class CodexAppServerDaemonTests: XCTestCase {
    private let daemon = "/Users/u/.codex/packages/app-server-daemon/current/bin/codex"
    private let cli = "/Users/u/.codex/packages/standalone/current/codex"
    private var daemonArgv: [String] {
        [daemon, "app-server", "--listen", "unix://", "--analytics-default-enabled",
         "-c", "features.fast_mode=true", "--managed-daemon"]
    }
    private let stdin: [String: Any] = [
        "hook_event_name": "PreToolUse", "session_id": "codex-thread", "cwd": "/work/project",
    ]

    /// The daemon's own launch, as the app-server daemon crate spawns it, and
    /// any app-server a user puts on a socket serve whoever connects. An
    /// app-server on stdio has the one client that started it.
    func testOnlyAnAppServerOnASocketIsTheDaemon() {
        let daemons: [[String]] = [
            daemonArgv,
            // A pinned managed binary older than `--managed-daemon`.
            [daemon, "app-server", "--listen", "unix://", "--analytics-default-enabled"],
            [daemon, "app-server", "--remote-control", "--listen", "unix://", "--analytics-default-enabled"],
            ["codex", "app-server", "--listen=unix:///tmp/codex.sock"],
            ["codex", "-c", "model=\"o3\"", "app-server", "--listen", "ws://127.0.0.1:4500"],
        ]
        for argv in daemons {
            XCTAssertTrue(CLIProcessResolver.isCodexAppServerDaemon(arguments: argv), argv.joined(separator: " "))
        }
        let notDaemons: [[String]] = [
            // Codex Desktop's (ChatGPT 26.1120), an IDE's, Claude Code's Codex plugin's.
            ["codex", "-c", "features.code_mode_host=true", "app-server", "--analytics-default-enabled"],
            ["codex", "app-server"],
            ["codex", "app-server", "--listen", "stdio://"],
            ["codex", "app-server", "--stdio"],
            // The daemon's updater, and tooling that only talks to the daemon.
            [daemon, "app-server", "daemon", "pid-update-loop"],
            ["codex", "app-server", "proxy", "--sock", "/tmp/codex.sock"],
            // TUIs, whatever their prompt says.
            [cli],
            [cli, "restart the app-server --listen unix:// daemon"],
            [cli, "exec", "app-server", "--listen", "unix://"],
        ]
        for argv in notDaemons {
            XCTAssertFalse(CLIProcessResolver.isCodexAppServerDaemon(arguments: argv), argv.joined(separator: " "))
        }
    }

    /// A thread the daemon runs fires its hooks from the daemon, whose parent
    /// is the TUI that started it while that TUI lives. The card tracks no
    /// process: not the daemon, and not that TUI, which is another terminal's.
    func testTheBridgeNeverTracksTheDaemon() throws {
        let argv = daemonArgv
        let cli = cli
        let shell = HookIntake.Ancestor(pid: 100, executablePath: "/bin/sh",
                                        arguments: { ["/bin/sh", "-c", "codeisland-bridge --source codex"] })
        let fromDaemon = try XCTUnwrap(HookIntake(stdin: stdin, facts: HookIntake.Facts(
            sourceTag: "codex",
            parentPID: 100,
            ancestry: [
                shell,
                HookIntake.Ancestor(pid: 200, executablePath: daemon, arguments: { argv }),
                HookIntake.Ancestor(pid: 300, executablePath: cli, arguments: { [cli] }),
            ]
        )))
        XCTAssertNil(SubsessionRouter.positivePpid(in: fromDaemon.payload))
        XCTAssertNil(fromDaemon.payload["_hook_ppid"])
        XCTAssertEqual(fromDaemon.payload[SessionSnapshot.appServerDaemonKey] as? Bool, true)

        // A TUI that runs its own threads (`--no-daemon`, or Codex before
        // 0.157) is still tracked, and so is an app-server on stdio, which
        // runs its one client's.
        let own: [(pid: Int32, argv: [String])] = [(300, [cli]), (400, [cli, "app-server"])]
        for process in own {
            let payload = try XCTUnwrap(HookIntake(stdin: stdin, facts: HookIntake.Facts(
                sourceTag: "codex",
                parentPID: 100,
                ancestry: [shell, HookIntake.Ancestor(pid: process.pid, executablePath: cli, arguments: { process.argv })]
            ))).payload
            XCTAssertEqual(SubsessionRouter.positivePpid(in: payload), Int(process.pid))
            XCTAssertNil(payload[SessionSnapshot.appServerDaemonKey])
        }
    }

    /// The card records that its hooks come from the daemon, and forgets it
    /// once they come from a process of its own again (a `--no-daemon` resume).
    func testTheCardKnowsItsHooksComeFromTheDaemon() throws {
        func hook(_ fields: [String: Any]) throws -> HookEvent {
            var payload: [String: Any] = [
                "hook_event_name": "PreToolUse", "session_id": "codex-thread", "cwd": "/work/project",
                "_source": "codex", "tool_name": "Bash",
            ]
            payload.merge(fields) { _, new in new }
            return try XCTUnwrap(HookEvent(from: JSONSerialization.data(withJSONObject: payload)))
        }
        var sessions: [String: SessionSnapshot] = [:]
        _ = reduceEvent(sessions: &sessions, event: try hook(["_ppid": 0, SessionSnapshot.appServerDaemonKey: true]), maxHistory: 10)
        XCTAssertEqual(sessions["codex-thread"]?.hooksFromAppServerDaemon, true)
        XCTAssertNil(sessions["codex-thread"]?.cliPid)

        _ = reduceEvent(sessions: &sessions, event: try hook(["_ppid": 4242]), maxHistory: 10)
        XCTAssertEqual(sessions["codex-thread"]?.hooksFromAppServerDaemon, false)
        XCTAssertEqual(sessions["codex-thread"]?.cliPid, 4242)
    }

    /// The hook's tmux pane is the daemon's, inherited from the terminal that
    /// started it, so it places no card the daemon's hooks feed. With no
    /// process of its own to look under, such a card is placed by its title
    /// in its directory, or not at all: never by that pane.
    func testADaemonCardIsPlacedByItsTitleNotTheInheritedPane() {
        var session = SessionSnapshot()
        session.source = "codex"
        session.hooksFromAppServerDaemon = true
        session.tmuxPane = "%7"
        session.sessionTitle = "Investigate routing"
        session.cwd = "/work/project"
        let starter = CodexTmuxRouting.Pane(id: "%7", pid: 70, title: "Other thread | project",
                                            cwd: "/work/project", command: "codex")
        let own = CodexTmuxRouting.Pane(id: "%14", pid: 140, title: "⠼ Investigate routing | project",
                                        cwd: "/work/project", command: "codex")
        let noParent: (pid_t) -> pid_t? = { _ in nil }
        let noProcess: (pid_t) -> Date? = { _ in nil }
        XCTAssertEqual(CodexTmuxRouting.resolve(session: session, panes: [starter, own],
            parentOf: noParent, startTime: noProcess).pane?.id, "%14")
        XCTAssertEqual(CodexTmuxRouting.resolve(session: session, panes: [starter],
            parentOf: noParent, startTime: noProcess), .ambiguous)
        var untitled = session
        untitled.sessionTitle = nil
        XCTAssertEqual(CodexTmuxRouting.resolve(session: untitled, panes: [starter, own],
            parentOf: noParent, startTime: noProcess), .ambiguous)

        // The TUI the island found by its working directory is looked under.
        let started = Date(timeIntervalSince1970: 1000)
        var found = untitled
        found.cliPid = 1400
        found.cliStartTime = started
        XCTAssertEqual(CodexTmuxRouting.resolve(session: found, panes: [starter, own],
            parentOf: { [1400: 140][$0] }, startTime: { _ in started }).pane?.id, "%14")
        // A card whose hooks name its own process keeps the hook's pane when
        // there is nothing to check it against, as before.
        var ownProcess = untitled
        ownProcess.hooksFromAppServerDaemon = false
        XCTAssertEqual(CodexTmuxRouting.resolve(session: ownProcess, panes: [starter, own],
            parentOf: noParent, startTime: noProcess), .unverified)
    }

    /// However a card came to watch it (restored from an older build, fed by
    /// a bridge not yet updated), the daemon is never SIGTERMed as an orphan
    /// once the TUI that started it quits.
    func testTheOrphanSweepNeverSignalsTheDaemon() {
        var session = SessionSnapshot()
        session.source = "codex"
        let paths: [pid_t: String] = [1: daemon, 2: cli, 3: daemon]
        // 3: its arguments can't be read, so it could be the daemon.
        let argv: [pid_t: [String]] = [1: daemonArgv, 2: [cli]]
        for pid: pid_t in [1, 3] {
            for card in [session, nil] {
                XCTAssertFalse(AppState.shouldTerminateOrphanedProcess(
                    session: card, pid: pid, executablePath: { paths[$0] }, arguments: { argv[$0] }
                ), "pid \(pid)")
            }
        }
        // A TUI its terminal left behind is still cleaned up.
        XCTAssertTrue(AppState.shouldTerminateOrphanedProcess(
            session: session, pid: 2, executablePath: { paths[$0] }, arguments: { argv[$0] }
        ))
    }

    /// A card lets its process go as the daemon only once the process's
    /// arguments say it is one: a Codex process whose arguments can't be read
    /// may be the card's own TUI. The orphan sweep still never signals it.
    func testACardLetsGoOnlyOfAProcessKnownToBeTheDaemon() {
        let paths: [pid_t: String] = [1: daemon, 2: cli, 3: daemon, 4: cli]
        // 3 and 4: their arguments can't be read.
        let argv: [pid_t: [String]] = [1: daemonArgv, 2: [cli]]
        func unbinds(_ pid: pid_t, watching watched: pid_t? = nil) -> Bool {
            AppState.shouldUnbindCodexAppServerDaemon(
                pid: pid, watchedPid: watched, executablePath: { paths[$0] }, arguments: { argv[$0] }
            )
        }
        XCTAssertTrue(unbinds(1))
        XCTAssertTrue(unbinds(1, watching: 2))
        // Watched already: checked before the watch began.
        XCTAssertFalse(unbinds(1, watching: 1))
        for pid: pid_t in [2, 3, 4, 5] {
            XCTAssertFalse(unbinds(pid), "pid \(pid)")
        }
        var session = SessionSnapshot()
        session.source = "codex"
        for pid: pid_t in [3, 4] {
            XCTAssertFalse(AppState.shouldTerminateOrphanedProcess(
                session: session, pid: pid, executablePath: { paths[$0] }, arguments: { argv[$0] }
            ), "pid \(pid)")
        }
    }

    /// ChatGPT's bundled binary run as a daemon is not one session's process
    /// to discovery either; that binary's TUI, and another app's app-server
    /// on stdio, still are.
    func testDiscoveryNeverTakesTheDaemonForASession() {
        let bundled = "/Applications/ChatGPT.app/Contents/Resources/codex-cli/CodexCLI.app/Contents/MacOS/codex"
        let zsh = ProcessAncestor(pid: 850, executablePath: "/bin/zsh", arguments: ["-zsh"])
        func role(_ argv: [String]) -> CodexProcessRole? {
            CLIProcessResolver.codexBundledProcessRole(ancestry: [
                ProcessAncestor(pid: 900, executablePath: bundled, arguments: argv, bundleIdentifier: "com.openai.codex"),
                zsh,
            ])
        }
        XCTAssertNil(role(["codex", "app-server", "--listen", "ws://127.0.0.1:4500"]))
        XCTAssertEqual(role(["codex"]), .session)
        XCTAssertEqual(role(["codex", "app-server"]), .session)
    }

    /// What a card the daemon's hooks feed watches: its thread's terminal
    /// side, run as `codex` from any install. Not an app-server of any kind,
    /// a command that runs no thread, or a helper Codex runs its own binary
    /// as for a tool call.
    func testATUIIsItsThreadsClientButNoServerOrToolCallIs() {
        let brew = "/opt/homebrew/Caskroom/codex/0.173.0/bin/codex"
        let npm = "/opt/homebrew/lib/node_modules/@openai/codex/node_modules/@openai/codex-darwin-arm64/vendor/aarch64-apple-darwin/bin/codex"
        let clients: [(String, [String])] = [
            (brew, ["codex"]),
            (brew, ["codex", "fix the failing tests"]),
            (brew, ["codex", "-m", "gpt-5.5", "resume", "--last"]),
            (brew, ["codex", "-c", "model=\"o3\"", "fork"]),
            (brew, ["codex", "agents"]),
            (brew, ["codex", "e", "run the tests"]),
            (cli, [cli, "review"]),
            // npm on a Node with process.execve, and an older Node's child.
            (npm, [npm, "--yolo"]),
            // A server's name in a prompt, or as a folder.
            (brew, ["codex", "fix the app-server crash"]),
            (brew, ["codex", "--", "app-server"]),
            (brew, ["codex", "-C", "app-server"]),
            (brew, ["codex", "--cd", "mcp-server", "-m", "o3"]),
        ]
        for (path, argv) in clients {
            XCTAssertTrue(CLIProcessResolver.isCodexThreadClient(executablePath: path, arguments: argv),
                          argv.joined(separator: " "))
        }
        let notClients: [(String, [String])] = [
            (daemon, daemonArgv),
            (brew, ["codex", "app-server"]),
            (brew, ["codex", "app-server", "--listen", "stdio://"]),
            (brew, ["codex", "login"]),
            (brew, ["codex", "doctor"]),
            (brew, ["codex", "git-credential", "get"]),
            (brew, ["codex", "queue", "--session", "abc", "and then this"]),
            (brew, ["codex", "remote-control", "start"]),
            (brew, ["codex", "mcp-server"]),
            // A server behind options other than `-c` pairs.
            (brew, ["codex", "--profile", "work", "app-server", "--listen", "ws://127.0.0.1:4500"]),
            (brew, ["codex", "-m", "o3", "mcp-server"]),
            (brew, ["codex", "--config=model=\"o3\"", "exec-server"]),
            (brew, ["codex", "-C", "/work/project", "--strict-config", "app-server"]),
            (brew, ["codex", "update"]),
            (brew, ["apply_patch", "*** Begin Patch"]),
            (brew, [brew, "--codex-run-as-apply-patch", "*** Begin Patch"]),
            (brew, [brew, "--codex-run-as-arg0-exec-helper", "/bin/zsh"]),
            (brew, [brew, "--codex-run-as-fs-helper"]),
            ("/opt/homebrew/bin/node", ["node", "/opt/homebrew/bin/codex"]),
            (brew, []),
        ]
        for (path, argv) in notClients {
            XCTAssertFalse(CLIProcessResolver.isCodexThreadClient(executablePath: path, arguments: argv),
                           argv.joined(separator: " "))
        }
    }

    /// Codex never changes its own folder: a TUI's thread runs where it was
    /// launched, or where `-C` points, resolved as Codex resolves it. One
    /// started with `--worktree` runs in a worktree no argument names.
    func testATUIsThreadRunsInItsLaunchFolderOrWhereItsCdPoints() {
        let launch = "/Users/u/repo"
        func folder(_ argv: [String]) -> String? {
            CLIProcessResolver.codexThreadFolder(arguments: argv, launchFolder: launch)
        }
        XCTAssertEqual(folder(["codex"]), launch)
        XCTAssertEqual(folder(["codex", "fix the failing tests"]), launch)
        XCTAssertEqual(folder(["codex", "-C", "/Users/u/other"]), "/Users/u/other")
        XCTAssertEqual(folder(["codex", "--cd", "sub/dir/"]), "/Users/u/repo/sub/dir")
        XCTAssertEqual(folder(["codex", "--cd=../other/./x"]), "/Users/u/other/x")
        XCTAssertEqual(folder(["codex", "-C../other"]), "/Users/u/other")
        XCTAssertEqual(folder(["codex", "-C=/tmp//work/.."]), "/tmp")
        XCTAssertEqual(folder(["codex", "-c", "model=\"o3\"", "-C", "../../.."]), "/")
        XCTAssertEqual(folder(["codex", "resume", "--last", "-C", "/Users/u/other"]), "/Users/u/other")
        XCTAssertEqual(folder(["codex", "exec", "run the tests", "--cd", "/Users/u/other"]), "/Users/u/other")
        // After `--`, it is the prompt.
        XCTAssertEqual(folder(["codex", "--", "-C", "/Users/u/other"]), launch)
        XCTAssertNil(folder(["codex", "--worktree"]))
        XCTAssertNil(folder(["codex", "-C", "/Users/u/other", "--worktree", "start on the bug"]))
        XCTAssertNil(folder(["codex", "fork", "--worktree", "019a-thread"]))
    }

    /// In a card's folder, the finder sees a native TUI, and an older Node's
    /// launcher's `codex` child in place of the launcher. It passes over the
    /// daemon, an IDE's app-server, `login`, and every `codex` the daemon
    /// runs: a tool call's `codex exec` and the helpers.
    func testTheTUIFinderSkipsServersAndWhatTheDaemonRuns() {
        let brew = "/opt/homebrew/Caskroom/codex/0.173.0/bin/codex"
        let npm = "/opt/homebrew/lib/node_modules/@openai/codex/node_modules/@openai/codex-darwin-arm64/vendor/aarch64-apple-darwin/bin/codex"
        let ide = "/Users/u/.vscode/extensions/openai.chatgpt-26.1120.0-darwin-arm64/bin/macos-aarch64/codex"
        let project = "/work/project"
        struct Running { let path: String; let argv: [String]; let cwd: String; let parent: pid_t }
        let table: [pid_t: Running] = [
            9: Running(path: "/bin/zsh", argv: ["-zsh"], cwd: project, parent: 8),
            10: Running(path: brew, argv: ["codex"], cwd: project, parent: 9),
            20: Running(path: daemon, argv: daemonArgv, cwd: "/", parent: 10),
            21: Running(path: "/bin/zsh", argv: ["/bin/zsh", "-lc", "codex exec review"], cwd: project, parent: 20),
            22: Running(path: brew, argv: ["codex", "exec", "review"], cwd: project, parent: 21),
            23: Running(path: brew, argv: ["apply_patch", "*** Begin Patch"], cwd: project, parent: 20),
            24: Running(path: brew, argv: [brew, "--codex-run-as-apply-patch", "*** Begin Patch"], cwd: project, parent: 20),
            30: Running(path: ide, argv: [ide, "app-server", "--analytics-default-enabled"], cwd: project, parent: 29),
            40: Running(path: "/opt/homebrew/bin/node",
                        argv: ["node", "/opt/homebrew/lib/node_modules/@openai/codex/bin/codex.js"], cwd: project, parent: 9),
            41: Running(path: npm, argv: [npm], cwd: project, parent: 40),
            50: Running(path: brew, argv: ["codex", "resume", "--last"], cwd: "/work/other", parent: 9),
            60: Running(path: brew, argv: ["codex", "login"], cwd: project, parent: 9),
            // Started elsewhere and pointed here; started here, but pointed
            // elsewhere or at a new worktree.
            70: Running(path: brew, argv: ["codex", "-C", project], cwd: "/Users/u", parent: 9),
            71: Running(path: brew, argv: ["codex", "--cd", "/work/other"], cwd: project, parent: 9),
            72: Running(path: brew, argv: ["codex", "--worktree"], cwd: project, parent: 9),
            // An app-server an IDE started with a profile.
            73: Running(path: brew, argv: ["codex", "--profile", "work", "app-server"], cwd: project, parent: 9),
        ]
        let found = AgentProcessFinder.findCodexThreadClientPids(
            inCwd: project,
            candidatePids: table.keys.sorted(),
            executablePath: { table[$0]?.path },
            arguments: { table[$0]?.argv },
            workingDirectory: { table[$0]?.cwd },
            parentPid: { table[$0]?.parent }
        )
        XCTAssertEqual(found, [10, 41, 70])
    }

    /// A card the daemon feeds takes a TUI in its folder only when the folder
    /// leaves no doubt which is its own.
    func testADaemonCardTakesATUIOnlyWhenItsFolderLeavesNoDoubt() {
        func card(_ cwd: String = "/work/project", pid: pid_t? = nil, marked: Bool = true,
                  parent: String? = nil) -> SessionSnapshot {
            var session = SessionSnapshot()
            session.source = "codex"
            session.cwd = cwd
            session.cliPid = pid
            session.hooksFromAppServerDaemon = marked
            session.parentSessionId = parent
            return session
        }
        func pick(_ sessions: [String: SessionSnapshot], _ tuis: [pid_t], for id: String = "a") -> pid_t? {
            AppState.codexDaemonCardProcess(for: id, among: tuis, sessions: sessions,
                                            isLive: { [10, 20, 30].contains($0.pid) })
        }
        XCTAssertEqual(pick(["a": card()], [10]), 10)
        // Two TUIs, neither another thread's: no guess.
        XCTAssertNil(pick(["a": card()], [10, 20]))
        // One is another card's: the other one.
        XCTAssertEqual(pick(["a": card(), "b": card(pid: 20)], [10, 20]), 10)
        XCTAssertNil(pick(["a": card(), "b": card(pid: 10)], [10]))
        // Another card of the daemon's in the folder has no TUI (yet, or any
        // more): the one TUI could be its.
        XCTAssertNil(pick(["a": card(), "b": card()], [10]))
        XCTAssertNil(pick(["a": card(), "b": card(pid: 99)], [10]))
        // One in another folder, or one whose hooks name its process, could not.
        XCTAssertEqual(pick(["a": card(), "b": card("/work/other")], [10]), 10)
        XCTAssertEqual(pick(["a": card(), "b": card(marked: false)], [10]), 10)
        // A subagent's card takes its parent's TUI, whatever else is there,
        // and the parent's card is no rival to it, nor the other way round.
        XCTAssertEqual(pick(["a": card(parent: "p"), "p": card(pid: 30), "b": card()], [10, 20]), 30)
        XCTAssertEqual(pick(["p": card(), "a": card(parent: "p")], [10], for: "p"), 10)
    }

    /// Relaunching CodeIsland keeps it known, so the jump does not fall back
    /// to the daemon's pane before the card's next hook.
    @MainActor
    func testARestoredCardStillKnowsItsHooksComeFromTheDaemon() {
        defer { SessionPersistence.clear() }
        var fromDaemon = SessionSnapshot()
        fromDaemon.source = "codex"
        fromDaemon.cwd = "/work/project"
        fromDaemon.lastUserPrompt = "fix the routing tests"
        fromDaemon.tmuxPane = "%7"
        fromDaemon.hooksFromAppServerDaemon = true
        var ownProcess = fromDaemon
        ownProcess.hooksFromAppServerDaemon = false
        SessionPersistence.save(["codex-daemon-thread": fromDaemon, "codex-own-thread": ownProcess])

        let appState = AppState()
        appState.restoreSessions()

        XCTAssertEqual(appState.sessions["codex-daemon-thread"]?.hooksFromAppServerDaemon, true)
        XCTAssertEqual(appState.sessions["codex-own-thread"]?.hooksFromAppServerDaemon, false)
    }

    /// Each hook of a card still without its TUI looks for it again, and a
    /// look reads the whole process table: a burst of hooks starts one, and
    /// the next starts once that one has ended.
    @MainActor
    func testABurstOfHooksLooksForTheTUIOnce() async throws {
        let scans = HeldScans()
        defer { scans.release() }
        let appState = AppState()
        appState.codexThreadClientFinder = { _ in scans.run() }
        let hook = try XCTUnwrap(HookEvent(from: JSONSerialization.data(withJSONObject: [
            "hook_event_name": "UserPromptSubmit", "session_id": "codex-thread", "cwd": "/work/project",
            "prompt": "<prompt>", "_source": "codex", "_ppid": 0, SessionSnapshot.appServerDaemonKey: true,
        ] as [String: Any])))
        for _ in 0..<5 { appState.handleEvent(hook) }
        await waitUntil("the card never looked for its TUI") { scans.started == 1 }
        for _ in 0..<5 { appState.handleEvent(hook) }
        try await Task.sleep(nanoseconds: 100_000_000)
        XCTAssertEqual(scans.started, 1)

        scans.release()
        await waitUntil("the look never ended") { appState.processScansInFlight.isEmpty }
        appState.handleEvent(hook)
        await waitUntil("the next hook never looked again") { scans.started == 2 }
    }
}

/// Looks for TUIs that hold until the test lets them end.
private final class HeldScans: @unchecked Sendable {
    private let lock = NSLock()
    private let gate = DispatchSemaphore(value: 0)
    private var count = 0

    var started: Int {
        lock.lock()
        defer { lock.unlock() }
        return count
    }

    func run() -> [pid_t] {
        lock.lock()
        count += 1
        lock.unlock()
        gate.wait()
        gate.signal()
        return []
    }

    func release() { gate.signal() }
}
