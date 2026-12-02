import XCTest
@testable import CodeIslandCore

final class CLIProcessResolverTests: XCTestCase {

    // MARK: - resolvedSessionPID

    /// #148 core repro: Cursor IDE spawns N sub-agent processes, each runs
    /// its own hook subprocess with a different immediate ppid. All those
    /// sub-agents share the same root Cursor binary in their ancestry, so
    /// `resolvedSessionPID` must collapse them onto the same PID.
    func testParallelSubAgentsCollapseToRootSourcePID() {
        // Sub-agent #1 ancestry: hook → sub-agent A (12345) → cursor-agent main (5000)
        let subA: [(pid: Int32, executablePath: String?)] = [
            (12345, "/Users/u/.cursor/agent/sub-agent"),
            (5000, "/Users/u/.local/share/cursor-agent/versions/1.0/cursor-agent"),
        ]
        // Sub-agent #2 ancestry: hook → sub-agent B (67890) → cursor-agent main (5000)
        let subB: [(pid: Int32, executablePath: String?)] = [
            (67890, "/Users/u/.cursor/agent/sub-agent"),
            (5000, "/Users/u/.local/share/cursor-agent/versions/1.0/cursor-agent"),
        ]

        let pidA = CLIProcessResolver.resolvedSessionPID(
            immediateParentPID: 12345, source: "cursor-cli", ancestry: subA
        )
        let pidB = CLIProcessResolver.resolvedSessionPID(
            immediateParentPID: 67890, source: "cursor-cli", ancestry: subB
        )

        XCTAssertEqual(pidA, 5000)
        XCTAssertEqual(pidB, 5000, "Different sub-agent ppids must resolve to the same root cursor-agent PID for session grouping (#148)")
    }

    /// When multiple binaries of the same source appear in the ancestry,
    /// pick the *root-most* (last) one. Distinguishes resolvedSessionPID
    /// from resolvedTrackedPID, which picks the nearest (first).
    func testResolvedSessionPIDPicksRootMostMatch() {
        let ancestry: [(pid: Int32, executablePath: String?)] = [
            (1001, "/Users/u/.local/share/cursor-agent/versions/1.0/cursor-agent"),  // nearest
            (2002, "/Users/u/.local/share/cursor-agent/versions/1.0/cursor-agent"),  // intermediate
            (3003, "/Users/u/.local/share/cursor-agent/versions/1.0/cursor-agent"),  // root-most
        ]
        let session = CLIProcessResolver.resolvedSessionPID(
            immediateParentPID: 1001, source: "cursor-cli", ancestry: ancestry
        )
        let tracked = CLIProcessResolver.resolvedTrackedPID(
            immediateParentPID: 1001, source: "cursor-cli", ancestry: ancestry
        )
        XCTAssertEqual(session, 3003, "session pid is the root-most matching binary")
        XCTAssertEqual(tracked, 1001, "tracked pid stays the nearest matching binary")
    }

    /// No binary in the ancestry matches the declared source — fall back
    /// to the immediate ppid (preserves prior behavior for everything but
    /// sub-agent CLIs).
    func testResolvedSessionPIDFallsBackToImmediateParentWhenNoMatch() {
        let ancestry: [(pid: Int32, executablePath: String?)] = [
            (12345, "/bin/sh"),
            (5000, "/usr/bin/login"),
        ]
        let pid = CLIProcessResolver.resolvedSessionPID(
            immediateParentPID: 12345, source: "cursor-cli", ancestry: ancestry
        )
        XCTAssertEqual(pid, 12345)
    }

    /// Empty ancestry (e.g. proc lookup failed) — fall back to immediate ppid.
    func testResolvedSessionPIDFallsBackOnEmptyAncestry() {
        let pid = CLIProcessResolver.resolvedSessionPID(
            immediateParentPID: 12345, source: "cursor-cli", ancestry: []
        )
        XCTAssertEqual(pid, 12345)
    }

    /// nil source — nothing to match against, so return immediate ppid.
    func testResolvedSessionPIDFallsBackOnNilSource() {
        let ancestry: [(pid: Int32, executablePath: String?)] = [
            (12345, "/Users/u/.local/share/cursor-agent/versions/1.0/cursor-agent"),
        ]
        let pid = CLIProcessResolver.resolvedSessionPID(
            immediateParentPID: 12345, source: nil, ancestry: ancestry
        )
        XCTAssertEqual(pid, 12345)
    }

    // MARK: - codexDesktopTermBundle

    /// The bundled Codex binary lives inside ChatGPT.app, so its own outermost
    /// bundle is com.openai.codex whoever started it.
    private func bundledCodex(_ arguments: [String]) -> ProcessAncestor {
        ProcessAncestor(
            pid: 900,
            executablePath: "/Applications/ChatGPT.app/Contents/Resources/codex-cli/CodexCLI.app/Contents/MacOS/codex",
            arguments: arguments,
            bundleIdentifier: "com.openai.codex"
        )
    }

    private let desktopArguments = ["codex", "-c", "features.code_mode_host=true", "app-server", "--analytics-default-enabled"]
    private let chatGPT = ProcessAncestor(
        pid: 800,
        executablePath: "/Applications/ChatGPT.app/Contents/MacOS/ChatGPT",
        bundleIdentifier: "com.openai.codex"
    )
    private let zsh = ProcessAncestor(pid: 850, executablePath: "/bin/zsh", arguments: ["-zsh"])
    private let terminal = ProcessAncestor(
        pid: 700,
        executablePath: "/System/Applications/Utilities/Terminal.app/Contents/MacOS/Terminal",
        bundleIdentifier: "com.apple.Terminal"
    )

    /// ChatGPT starts Codex Desktop's app-server without __CFBundleIdentifier;
    /// its hooks, run directly or through `sh -c`, still belong to Desktop.
    func testDesktopAppServerHookGetsCodexDesktopBundle() {
        let hookShell = ProcessAncestor(pid: 950, executablePath: "/bin/sh", arguments: ["sh", "-c", "codeisland-bridge --source codex"])
        for ancestry in [
            [bundledCodex(desktopArguments), chatGPT],
            [hookShell, bundledCodex(desktopArguments), chatGPT],
            [bundledCodex(["codex", "app-server"]), chatGPT],
        ] {
            XCTAssertEqual(CLIProcessResolver.codexDesktopTermBundle(ancestry: ancestry), "com.openai.codex")
        }
    }

    private func chatGPTHelper(_ arguments: [String], executable: String = "/Applications/ChatGPT.app/Contents/Frameworks/Codex Framework.framework/Versions/158.0.8127.37/Helpers/Codex (Aperitif).app/Contents/MacOS/Codex (Aperitif)") -> ProcessAncestor {
        ProcessAncestor(pid: 820, executablePath: executable, arguments: [executable] + arguments, bundleIdentifier: "com.openai.codex")
    }
    private let nodeServiceArguments = ["--type=utility", "--utility-sub-type=node.mojom.NodeService", "--lang=en-US"]

    /// ChatGPT 26.1117 starts the app-server from an Electron Node-service
    /// utility helper, not the main executable; it is still Desktop's.
    func testAppServerStartedByChatGPTNodeServiceHelperIsDesktop() {
        let chain = [bundledCodex(desktopArguments), chatGPTHelper(nodeServiceArguments), chatGPT]
        XCTAssertEqual(CLIProcessResolver.codexDesktopTermBundle(ancestry: chain), "com.openai.codex")
        XCTAssertEqual(
            CLIProcessResolver.codexDesktopTermBundle(ancestry: [bundledCodex(desktopArguments), chatGPTHelper(nodeServiceArguments)]),
            "com.openai.codex"
        )
        XCTAssertEqual(CLIProcessResolver.codexBundledProcessRole(ancestry: chain), .desktopHost)
    }

    /// The helper's name follows the engine, not ChatGPT: Chromium's
    /// AperitifHelpers feature picks `Codex (Aperitif).app` or the pre-157
    /// names, and an Electron build keeps `<Name> Helper.app` directly in
    /// Contents/Frameworks. The Node-service arguments mark the host in each.
    func testNodeServiceHelperIsDesktopWhateverItIsCalled() {
        let helpers = [
            "/Applications/ChatGPT.app/Contents/Frameworks/Codex Framework.framework/Versions/158.0.8127.89/Helpers/Codex (Aperitif).app/Contents/MacOS/Codex (Aperitif)",
            "/Applications/ChatGPT.app/Contents/Frameworks/Codex Framework.framework/Versions/158.0.8127.89/Helpers/Codex (Service).app/Contents/MacOS/Codex (Service)",
            "/Applications/ChatGPT.app/Contents/Frameworks/ChatGPT Framework.framework/Versions/A/Helpers/ChatGPT Helper.app/Contents/MacOS/ChatGPT Helper",
            "/Applications/ChatGPT.app/Contents/Frameworks/ChatGPT Helper.app/Contents/MacOS/ChatGPT Helper",
        ]
        for helper in helpers {
            let chain = [bundledCodex(desktopArguments), chatGPTHelper(nodeServiceArguments, executable: helper), chatGPT]
            XCTAssertEqual(CLIProcessResolver.codexDesktopTermBundle(ancestry: chain), "com.openai.codex", helper)
        }

        let electronCodex = ProcessAncestor(
            pid: 900,
            executablePath: "/Applications/Codex.app/Contents/Resources/codex",
            arguments: desktopArguments,
            bundleIdentifier: "com.openai.codex"
        )
        let electronHelper = chatGPTHelper(
            nodeServiceArguments,
            executable: "/Applications/Codex.app/Contents/Frameworks/Codex Helper.app/Contents/MacOS/Codex Helper"
        )
        XCTAssertEqual(CLIProcessResolver.codexDesktopTermBundle(ancestry: [electronCodex, electronHelper]), "com.openai.codex")
    }

    /// Only the Node-service helper hosts the app-server: other helpers, or a
    /// helper-like path outside Contents/Frameworks, are not Desktop.
    func testOtherChatGPTHelpersAreNotDesktopHost() {
        let cases: [(String, ProcessAncestor)] = [
            ("renderer helper", chatGPTHelper(["--type=renderer"])),
            ("GPU helper", chatGPTHelper(["--type=gpu-process"])),
            ("network utility", chatGPTHelper(["--type=utility", "--utility-sub-type=network.mojom.NetworkService"])),
            ("helper outside Frameworks", chatGPTHelper(
                nodeServiceArguments,
                executable: "/Applications/ChatGPT.app/Contents/Resources/Helpers/Fake.app/Contents/MacOS/Fake"
            )),
            ("framework executable outside a helper app", chatGPTHelper(
                nodeServiceArguments,
                executable: "/Applications/ChatGPT.app/Contents/Frameworks/Codex Framework.framework/Versions/158.0.8127.89/Helpers/app_mode_loader"
            )),
            // Nothing but the arguments marks the host, so a helper whose
            // arguments could not be read is not taken for it.
            ("helper's arguments unreadable", ProcessAncestor(
                pid: 820,
                executablePath: "/Applications/ChatGPT.app/Contents/Frameworks/Codex Framework.framework/Versions/158.0.8127.89/Helpers/Codex (Aperitif).app/Contents/MacOS/Codex (Aperitif)",
                bundleIdentifier: "com.openai.codex"
            )),
        ]
        for (name, parent) in cases {
            XCTAssertNil(CLIProcessResolver.codexDesktopTermBundle(ancestry: [bundledCodex(desktopArguments), parent, chatGPT]), name)
        }
    }

    func testAppServerLaunchedByBundledToolIsNotDesktopHost() {
        let broker = ProcessAncestor(
            pid: 850,
            executablePath: "/Applications/ChatGPT.app/Contents/Resources/cua_node/bin/node_repl",
            arguments: ["node_repl"],
            bundleIdentifier: "com.openai.codex"
        )
        let chain = [bundledCodex(["codex", "app-server", "--listen", "stdio://"]), broker, chatGPT]
        XCTAssertNil(CLIProcessResolver.codexDesktopTermBundle(ancestry: chain))
        XCTAssertEqual(CLIProcessResolver.codexBundledProcessRole(ancestry: chain), .session)
    }

    /// The process ChatGPT 26.1117 starts its app-server from, as `ps` shows
    /// it: the Node-service utility, run from `Codex (Aperitif).app`.
    private var aperitif: ProcessAncestor { chatGPTHelper(nodeServiceArguments) }

    func testAperitifAppServerIsDesktopHost() {
        let chain = [bundledCodex(desktopArguments), aperitif]
        XCTAssertEqual(CLIProcessResolver.codexBundledProcessRole(ancestry: chain), .desktopHost)

        // As with the main executable, the parent decides, not where the
        // Codex binary it started lives.
        let anotherApp = ProcessAncestor(
            pid: 901, executablePath: "/Applications/Codex.app/Contents/Resources/codex",
            arguments: desktopArguments, bundleIdentifier: "com.openai.codex"
        )
        XCTAssertEqual(CLIProcessResolver.codexBundledProcessRole(ancestry: [anotherApp, aperitif]), .desktopHost)
        XCTAssertEqual(CLIProcessResolver.codexBundledProcessRole(ancestry: [anotherApp, chatGPT]), .desktopHost)
        XCTAssertEqual(CLIProcessResolver.codexBundledProcessRole(ancestry: [bundledCodex(["codex", "exec"]), aperitif]), .session)
    }

    func testAperitifHooksUseTheDesktopCardKey() throws {
        let ancestry = [bundledCodex(desktopArguments), aperitif].map { process in
            HookIntake.Ancestor(
                pid: process.pid, executablePath: process.executablePath,
                arguments: { process.arguments }, bundleIdentifier: { process.bundleIdentifier }
            )
        }
        for environment in [[:], ["__CFBundleIdentifier": "com.openai.codex.helper"]] {
            var intake = try XCTUnwrap(HookIntake(
                stdin: ["session_id": "desktop-thread", "hook_event_name": "UserPromptSubmit"],
                facts: .init(sourceTag: "codex", environment: environment, parentPID: 900, ancestry: ancestry)
            ))
            intake.addTerminalContext()
            XCTAssertEqual(HookEvent(json: intake.payload)?.sessionId, "codexapp:desktop-thread")
        }
    }

    /// The same binary also runs Codex CLI from a terminal (ChatGPT's
    /// `codex-cli/bin/codex` launcher), from ChatGPT's own terminal, where
    /// `exec codex` leaves ChatGPT as the direct parent, and as the app-server
    /// Claude Code's Codex plugin starts (#368).
    func testSameBinaryOutsideTheDesktopAppServerIsNotDesktop() {
        let pluginBroker = ProcessAncestor(
            pid: 850,
            executablePath: "/opt/homebrew/bin/node",
            arguments: ["node", "app-server-broker.mjs", "serve"]
        )
        let cases: [(String, [ProcessAncestor])] = [
            ("terminal", [bundledCodex(["codex"]), zsh, terminal]),
            ("ChatGPT's terminal", [bundledCodex(["codex"]), zsh, chatGPT]),
            ("exec in ChatGPT's terminal", [bundledCodex(["codex"]), chatGPT]),
            ("Claude Code's Codex plugin", [bundledCodex(["codex", "app-server"]), pluginBroker]),
            ("parent unreadable", [bundledCodex(desktopArguments)]),
        ]
        for (name, ancestry) in cases {
            XCTAssertNil(CLIProcessResolver.codexDesktopTermBundle(ancestry: ancestry), name)
        }
    }

    /// Under ChatGPT (`exec codex …` in its own terminal), `app-server` only
    /// counts as the subcommand, after nothing but `-c key=value` overrides.
    func testAppServerAnywhereElseInTheArgumentsIsNotDesktop() {
        for arguments in [
            ["codex", "exec", "app-server"],
            ["codex", "--", "app-server"],
            ["codex", "-m", "app-server"],
            ["codex", "-c", "model=app-server"],
            [],
        ] {
            XCTAssertNil(
                CLIProcessResolver.codexDesktopTermBundle(ancestry: [bundledCodex(arguments), chatGPT]),
                arguments.joined(separator: " ")
            )
        }
    }

    /// `exec -a '' codex exec app-server` gives Codex an empty argv[0], which
    /// ProcArgsParser skips with the exec-path padding; the shifted arguments
    /// must not read as Desktop's `app-server`.
    func testEmptyArgvZeroDoesNotShiftIntoAppServer() {
        var buffer: [UInt8] = []
        withUnsafeBytes(of: Int32(3).littleEndian) { buffer.append(contentsOf: $0) }
        func cString(_ s: String) { buffer.append(contentsOf: Array(s.utf8)); buffer.append(0) }
        cString("/Applications/ChatGPT.app/Contents/Resources/codex-cli/CodexCLI.app/Contents/MacOS/codex")
        buffer.append(contentsOf: [0, 0, 0])                // exec-path padding
        cString(""); cString("exec"); cString("app-server")

        let arguments = ProcArgsParser.parse(buffer)?.arguments ?? []
        XCTAssertNil(CLIProcessResolver.codexDesktopTermBundle(ancestry: [bundledCodex(arguments), chatGPT]))
    }

    func testNoCodexProcessInAncestryIsNotDesktop() {
        XCTAssertNil(CLIProcessResolver.codexDesktopTermBundle(ancestry: [zsh, chatGPT]))
    }

    // MARK: - codexBundledProcessRole

    /// Discovery sees the bundled binary with its parent only. Desktop's
    /// app-server hosts the Desktop threads; ChatGPT's cloud `exec-server`
    /// (running from Resources) hosts none; the rest own their own rollouts.
    func testBundledCodexProcessRoles() {
        let pluginBroker = ProcessAncestor(
            pid: 850,
            executablePath: "/opt/homebrew/bin/node",
            arguments: ["node", "app-server-broker.mjs", "serve"]
        )
        let execServer = ["codex", "-c", #"forced_login_method="chatgpt""#, "exec-server", "--remote", "https://example.invalid"]
        let cases: [(String, [ProcessAncestor], CodexProcessRole?)] = [
            ("Desktop app-server", [bundledCodex(desktopArguments), chatGPT], .desktopHost),
            ("ChatGPT's exec-server", [bundledCodex(execServer), chatGPT], nil),
            ("login", [bundledCodex(["codex", "login"]), zsh], nil),
            ("terminal TUI", [bundledCodex(["codex"]), zsh], .session),
            ("terminal TUI with a prompt", [bundledCodex(["codex", "fix the exec-server bug"]), zsh], .session),
            ("codex exec", [bundledCodex(["codex", "exec", "summarise"]), zsh], .session),
            ("Claude Code's Codex plugin", [bundledCodex(["codex", "app-server"]), pluginBroker], .session),
            ("parent unreadable", [bundledCodex(desktopArguments)], .session),
            ("nothing", [], nil),
        ]
        for (name, ancestry, expected) in cases {
            XCTAssertEqual(CLIProcessResolver.codexBundledProcessRole(ancestry: ancestry), expected, name)
        }
    }

    // MARK: - inferSource (#220 / #95)

    /// #220: Claude Code launched inside Cursor's integrated terminal fires the
    /// source-less Claude hook. The real `claude` process is a Node binary (its
    /// path does NOT end in `/claude`), while Cursor's GUI host/helper processes
    /// carry `/cursor` in their path. inferSource must NOT greedily attribute the
    /// session to the desktop `cursor` source — it should return nil so the
    /// bridge falls back to the default "claude".
    func testInferSourceIgnoresCursorIDEHostForSourcelessClaude() {
        let ancestry: [(pid: Int32, executablePath: String?)] = [
            // `claude` is really a Node script; argv0 is node, not .../claude.
            (4321, "/opt/homebrew/bin/node"),
            (4000, "/Applications/Cursor.app/Contents/Frameworks/Cursor Helper.app/Contents/MacOS/Cursor Helper"),
            (3000, "/Applications/Cursor.app/Contents/MacOS/Cursor"),
        ]
        XCTAssertNil(
            CLIProcessResolver.inferSource(ancestry: ancestry),
            "Cursor's GUI host must not be inferred as the `cursor` source (#220)"
        )
    }

    /// #95 guard: the omo/OpenCode plugin fires the source-less Claude hook from
    /// inside OpenCode. The real `opencode` binary IS in the ancestry, so
    /// inferSource must still recover "opencode" (the original reason this
    /// inference exists). The #220 fix must not regress this.
    func testInferSourceStillRecoversOpenCodeFromAncestry() {
        let ancestry: [(pid: Int32, executablePath: String?)] = [
            (1234, "/bin/sh"),
            (5678, "/Users/u/.opencode/bin/opencode"),
        ]
        XCTAssertEqual(
            CLIProcessResolver.inferSource(ancestry: ancestry),
            "opencode",
            "Source-less Claude hooks fired from inside OpenCode must still resolve to opencode (#95)"
        )
    }

    /// Cursor's CLI agent (`cursor-agent`) is a real CLI and must still be
    /// recovered as `cursor-cli` — only the desktop IDE *host* is excluded.
    func testInferSourceStillRecoversCursorCliAgent() {
        let ancestry: [(pid: Int32, executablePath: String?)] = [
            (5000, "/Users/u/.local/share/cursor-agent/versions/1.0/cursor-agent"),
        ]
        XCTAssertEqual(
            CLIProcessResolver.inferSource(ancestry: ancestry),
            "cursor-cli"
        )
    }

    // MARK: - resolvedSessionPID

    /// Defensive: invalid (<= 0) immediate ppid is returned unchanged so
    /// callers can still encode it without contortion.
    func testResolvedSessionPIDReturnsImmediateParentWhenZeroOrNegative() {
        let ancestry: [(pid: Int32, executablePath: String?)] = [
            (5000, "/Users/u/.local/share/cursor-agent/versions/1.0/cursor-agent"),
        ]
        XCTAssertEqual(
            CLIProcessResolver.resolvedSessionPID(immediateParentPID: 0, source: "cursor-cli", ancestry: ancestry),
            0
        )
        XCTAssertEqual(
            CLIProcessResolver.resolvedSessionPID(immediateParentPID: -1, source: "cursor-cli", ancestry: ancestry),
            -1
        )
    }
}
