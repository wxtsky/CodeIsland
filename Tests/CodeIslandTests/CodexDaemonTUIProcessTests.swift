import XCTest
import Darwin
@testable import CodeIsland
@testable import CodeIslandCore

/// A card whose hooks come from Codex's app-server daemon (`_ppid` 0) finds
/// its TUI by its folder. These run stand-ins for Codex's processes: the
/// package's golden stub, copied to where an install puts `codex`, runs
/// `sleep` as its child and leaves its terminal.
final class CodexDaemonTUIProcessTests: XCTestCase {
    private var stub: URL!
    private var root: URL!
    private var started: [Process] = []

    override func setUpWithError() throws {
        try super.setUpWithError()
        stub = Bundle(for: Self.self).bundleURL.deletingLastPathComponent()
            .appendingPathComponent("codeisland-golden-stub")
        guard FileManager.default.isExecutableFile(atPath: stub.path) else {
            throw XCTSkip("codeisland-golden-stub is not built next to the tests (swift build --build-tests)")
        }
        let temp = FileManager.default.temporaryDirectory.appendingPathComponent("codex-tui-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: temp, withIntermediateDirectories: true)
        // The process table reports folders resolved: /private/var, not /var.
        guard let resolved = realpath(temp.path, nil) else { throw XCTSkip("no real path for \(temp.path)") }
        root = URL(fileURLWithPath: String(cString: resolved))
        free(resolved)
    }

    /// Only ever the processes the test started, and their `sleep`.
    override func tearDown() {
        for process in started where process.isRunning {
            let pid = process.processIdentifier
            for child in ProcessTable.allProcessIds() where ProcessTable.parentPid(of: child) == pid {
                kill(child, SIGKILL)
            }
            kill(pid, SIGKILL)
        }
        started = []
        if let root { try? FileManager.default.removeItem(at: root) }
        super.tearDown()
    }

    private func folder(_ name: String) throws -> String {
        let url = root.appendingPathComponent(name)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url.path
    }

    /// The stub run as `codex` from `relativePath` under the test's root,
    /// with `arguments` ahead of its `--`, in `folder`. Returns once the
    /// process table shows its arguments and folder.
    private func startCodex(at relativePath: String, arguments: [String] = [], in folder: String) async throws -> pid_t {
        let executable = root.appendingPathComponent(relativePath)
        try FileManager.default.createDirectory(at: executable.deletingLastPathComponent(),
                                                withIntermediateDirectories: true)
        if !FileManager.default.fileExists(atPath: executable.path) {
            try FileManager.default.copyItem(at: stub, to: executable)
        }
        let process = Process()
        process.executableURL = executable
        process.arguments = arguments + ["--", "/bin/sleep", "60"]
        process.currentDirectoryURL = URL(fileURLWithPath: folder)
        try process.run()
        started.append(process)
        let pid = process.processIdentifier
        let shown = await waitUntil("\(relativePath) never showed in the process table") {
            ProcessTable.getProcessArgs(pid)?.first.map { ($0 as NSString).lastPathComponent } == "codex"
                && ProcessTable.getCwd(for: pid) == folder
        }
        if !shown { throw XCTSkip("the stand-in did not start") }
        return pid
    }

    private func daemonHook(session: String, cwd: String) throws -> HookEvent {
        let payload: [String: Any] = [
            "hook_event_name": "UserPromptSubmit", "session_id": session, "cwd": cwd, "prompt": "<prompt>",
            "_source": "codex", "_ppid": 0, SessionSnapshot.appServerDaemonKey: true,
        ]
        return try XCTUnwrap(HookEvent(from: JSONSerialization.data(withJSONObject: payload)))
    }

    /// Homebrew's cask runs the native binary, which discovery doesn't
    /// match. The finder for daemon-fed cards sees it in its own folder,
    /// and not the daemon or an IDE's app-server on stdio next to it.
    func testANativeTUIIsFoundInItsFolderAndOnlyThere() async throws {
        let project = try folder("project")
        let tui = try await startCodex(at: "Caskroom/codex/0.173.0/bin/codex", in: project)
        let daemon = try await startCodex(
            at: "home/.codex/packages/app-server-daemon/current/bin/codex",
            arguments: ["app-server", "--listen", "unix://", "--analytics-default-enabled", "--managed-daemon"],
            in: project
        )
        let ide = try await startCodex(
            at: "home/.vscode/extensions/openai.chatgpt-26.1120.0-darwin-arm64/bin/macos-aarch64/codex",
            arguments: ["app-server", "--analytics-default-enabled"],
            in: project
        )
        let tuiPath = try XCTUnwrap(ProcessTable.executablePath(for: tui))
        XCTAssertTrue(CLIProcessResolver.sourceMatchesExecutablePath(tuiPath, source: "codex"))
        XCTAssertFalse(AgentProcessFinder.isCodexAppServerDaemon(tui))
        XCTAssertTrue(AgentProcessFinder.isCodexAppServerDaemon(daemon))

        XCTAssertEqual(AgentProcessFinder.findCodexThreadClientPids(inCwd: project), [tui])
        XCTAssertEqual(AgentProcessFinder.findCodexThreadClientPids(inCwd: try folder("elsewhere")), [])
        // Discovery is as it was: none of these is a session to it.
        let discovered = Set(AgentProcessFinder.findCodexProcesses().map(\.pid))
        XCTAssertTrue(discovered.isDisjoint(with: [tui, daemon, ide]))
    }

    /// Codex never changes its own folder: a TUI started with `-C` is found
    /// where its thread runs, not where it was started, and one started with
    /// `--worktree` in neither.
    func testATUIIsFoundWhereItsThreadRunsNotWhereItWasStarted() async throws {
        let launch = try folder("launch")
        let project = try folder("project")
        let other = try folder("other")
        let pointed = try await startCodex(at: "Caskroom/codex/0.173.0/bin/codex",
                                           arguments: ["-C", project], in: launch)
        let relative = try await startCodex(at: "Caskroom/codex/0.173.0/bin/codex",
                                            arguments: ["--cd=../other"], in: launch)
        _ = try await startCodex(at: "Caskroom/codex/0.173.0/bin/codex", arguments: ["--worktree"], in: launch)
        _ = try await startCodex(at: "Caskroom/codex/0.173.0/bin/codex",
                                 arguments: ["-C", project, "--worktree"], in: launch)
        XCTAssertEqual(AgentProcessFinder.findCodexThreadClientPids(inCwd: project), [pointed])
        XCTAssertEqual(AgentProcessFinder.findCodexThreadClientPids(inCwd: other), [relative])
        XCTAssertEqual(AgentProcessFinder.findCodexThreadClientPids(inCwd: launch), [])
    }

    /// Two `codex --worktree` and a plain `codex` started in one repo: the
    /// worktree TUIs don't make the plain card's folder ambiguous.
    @MainActor
    func testWorktreeTUIsLeaveTheFolderTheyStartedInToItsOwnTUI() async throws {
        let repo = try folder("repo")
        _ = try await startCodex(at: "Caskroom/codex/0.173.0/bin/codex", arguments: ["--worktree"], in: repo)
        _ = try await startCodex(at: "Caskroom/codex/0.173.0/bin/codex", arguments: ["--worktree"], in: repo)
        let plain = try await startCodex(at: "Caskroom/codex/0.173.0/bin/codex", in: repo)
        let appState = AppState()
        appState.handleEvent(try daemonHook(session: "codex-repo-thread", cwd: repo))
        await waitUntil("the card never watched its TUI") {
            appState.sessions["codex-repo-thread"]?.cliPid == plain
        }
    }

    /// 1.0.42 bound the card of every thread the daemon runs to the daemon,
    /// and saved it so. Restored, such a card lets the daemon go, knows its
    /// hooks come from it, and finds its TUI.
    @MainActor
    func testACardRestoredBoundToTheDaemonLooksForItsTUI() async throws {
        defer { SessionPersistence.clear() }
        let project = try folder("project")
        let daemon = try await startCodex(
            at: "home/.codex/packages/app-server-daemon/current/bin/codex",
            arguments: ["app-server", "--listen", "unix://", "--analytics-default-enabled", "--managed-daemon"],
            in: project
        )
        let tui = try await startCodex(at: "Caskroom/codex/0.173.0/bin/codex", in: project)
        var saved = SessionSnapshot()
        saved.source = "codex"
        saved.cwd = project
        saved.lastUserPrompt = "<prompt>"
        saved.cliPid = daemon
        saved.cliStartTime = ProcessTable.getProcessStartTime(daemon)
        SessionPersistence.save(["codex-daemon-thread": saved])

        let appState = AppState()
        appState.restoreSessions()
        XCTAssertNil(appState.sessions["codex-daemon-thread"]?.cliPid)
        XCTAssertEqual(appState.sessions["codex-daemon-thread"]?.hooksFromAppServerDaemon, true)
        await waitUntil("the restored card never watched its TUI") {
            appState.sessions["codex-daemon-thread"]?.cliPid == tui
        }
    }

    /// Two TUIs in one folder: a card takes neither until one is known to be
    /// another thread's, then the other.
    @MainActor
    func testACardNeverGuessesBetweenTwoTUIsInItsFolder() async throws {
        let project = try folder("project")
        let first = try await startCodex(at: "Caskroom/codex/0.173.0/bin/codex", in: project)
        let second = try await startCodex(at: "Caskroom/codex/0.173.0/bin/codex", in: project)
        let appState = AppState()
        appState.handleEvent(try daemonHook(session: "codex-second-thread", cwd: project))
        try await Task.sleep(nanoseconds: 300_000_000)
        XCTAssertNil(appState.sessions["codex-second-thread"]?.cliPid)

        var firstCard = SessionSnapshot()
        firstCard.source = "codex"
        firstCard.cwd = project
        firstCard.hooksFromAppServerDaemon = true
        firstCard.cliPid = first
        firstCard.cliStartTime = ProcessTable.getProcessStartTime(first)
        appState.sessions["codex-first-thread"] = firstCard
        appState.handleEvent(try daemonHook(session: "codex-second-thread", cwd: project))
        await waitUntil("the card never took the TUI no other thread has") {
            appState.sessions["codex-second-thread"]?.cliPid == second
        }
    }

    /// A card whose TUI just quit is ending: a hook in its last seconds (the
    /// daemon interrupting the turn) does not hand it the other TUI there.
    @MainActor
    func testACardWhoseTUIQuitTakesNoOtherTUI() async throws {
        let project = try folder("project")
        let tui = try await startCodex(at: "Caskroom/codex/0.173.0/bin/codex", in: project)
        let appState = AppState()
        appState.handleEvent(try daemonHook(session: "codex-daemon-thread", cwd: project))
        await waitUntil("the card never watched its TUI") {
            appState.sessions["codex-daemon-thread"]?.cliPid == tui
        }
        let other = try await startCodex(at: "Caskroom/codex/0.173.0/bin/codex", in: project)
        for child in ProcessTable.allProcessIds() where ProcessTable.parentPid(of: child) == tui {
            kill(child, SIGKILL)
        }
        kill(tui, SIGKILL)
        await waitUntil("the card never saw its TUI quit") {
            appState.sessions["codex-daemon-thread"]?.status == .idle
        }
        appState.handleEvent(try daemonHook(session: "codex-daemon-thread", cwd: project))
        try await Task.sleep(nanoseconds: 300_000_000)
        XCTAssertNotEqual(appState.sessions["codex-daemon-thread"]?.cliPid, other)
    }

    /// The card watches the TUI, so it lives and ends with it.
    @MainActor
    func testACardTheDaemonFeedsWatchesItsTUI() async throws {
        let project = try folder("project")
        let tui = try await startCodex(at: "Caskroom/codex/0.173.0/bin/codex", in: project)
        let appState = AppState()
        appState.handleEvent(try daemonHook(session: "codex-daemon-thread", cwd: project))
        XCTAssertEqual(appState.sessions["codex-daemon-thread"]?.hooksFromAppServerDaemon, true)
        await waitUntil("the card never watched its TUI") {
            appState.sessions["codex-daemon-thread"]?.cliPid == tui
        }
        XCTAssertEqual(appState.sessions["codex-daemon-thread"]?.cliStartTime, ProcessTable.getProcessStartTime(tui))
    }
}
