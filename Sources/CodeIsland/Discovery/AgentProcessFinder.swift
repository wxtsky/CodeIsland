import Foundation
import CodeIslandCore

/// Which local processes are which agent: per-source pid scans over the
/// process table (executable paths, argv) and the bundle-path rules that tell
/// an IDE or desktop host from a CLI. Whole-table scans read every process,
/// so they run off the main actor (discovery scans, `tryMonitorSession`'s
/// CWD fallback); the path rules are pure.
enum AgentProcessFinder {
    /// Both bundle names the Qoder IDE has shipped under, lowercased.
    ///
    /// Qoder IDE 1.25.1 (2026-08-19) renamed the macOS bundle from `Qoder.app`
    /// to `Qoder IDE.app` and its executable from `Electron` to `Qoder` — so
    /// matching on `/qoder.app/contents/` alone stopped recognising the IDE
    /// entirely (#327). Both names stay listed: the rename doesn't reach
    /// installs that haven't updated. `com.qoder.ide` is unchanged, so
    /// activation and badge labels were never affected — only the
    /// process-ancestry matching that runs off executable paths.
    ///
    /// Qoder App (`com.qoder.app`) also uses `Qoder.app` and the `qoder` hook
    /// source, so it shares this process-path protection. Session bundle IDs
    /// distinguish it from the IDE. Neither prefix matches QoderWork.
    static let qoderIDEBundlePrefixes = [
        "/qoder.app/contents/",
        "/qoder ide.app/contents/",
    ]

    /// Qoder CN's own apps, lowercased: the IDE (`Qoder CN IDE.app`, main
    /// binary `Qoder CN`, com.aliyun.lingma.ide, 1.42.2) and the desktop app
    /// (`Qoder CN.app`, com.qodercn.app, #403). Qoder CN's docs give
    /// `Qoder CN.app/Contents/MacOS/Electron` as the IDE's path before the rename.
    static let qoderCNAppBundlePrefixes = [
        "/qoder cn ide.app/contents/",
        "/qoder cn.app/contents/",
    ]

    /// Is `executablePath` inside a Qoder IDE bundle, under either name?
    static func isQoderIDEBundlePath(_ executablePath: String) -> Bool {
        let path = executablePath.lowercased()
        return qoderIDEBundlePrefixes.contains { path.contains($0) }
    }

    /// Is `executablePath` inside the Trae CN IDE bundle, under any name it
    /// ships as? It never matches the international `Trae.app`: the two
    /// editions are separate installs and must not keep each other's
    /// sessions alive. The markers live in CodeIslandCore so the bridge's
    /// `_ppid` resolution uses the same list.
    static func isTraeCNIDEBundlePath(_ executablePath: String) -> Bool {
        CLIProcessResolver.isTraeCNBundlePath(executablePath)
    }

    static func isNativeAppProcess(
        _ pid: pid_t,
        source: String,
        executablePath: (pid_t) -> String? = { ProcessTable.executablePath(for: $0) }
    ) -> Bool {
        guard let executable = executablePath(pid) else { return false }
        let path = executable.lowercased()
        switch source {
        // Cursor's app installs as Grok Build.app since 2026-11-30.
        case "cursor":     return cursorAppBundlePrefixes.contains { path.contains($0) }
        case "trae":       return path.contains("/trae.app/contents/")
        case "traecn":     return isTraeCNIDEBundlePath(path)
        case "qoder":      return isQoderIDEBundlePath(path)
        // Qoder CN's desktop app and IDE report the CLI's `qoder-cli` source
        // (their hooks share ~/.qoder-cn). Matched here only, never by the
        // bridge's ancestry rule: a CLI in the IDE's terminal is not Qoder's.
        case "qoder-cli":  return qoderCNAppBundlePrefixes.contains { path.contains($0) }
        // QoderWork desktop app (#249): `QoderWork.app`, main binary
        // `QoderWork`, com.qoder.work (0.9.18 Info.plist).
        case "qoderwork":  return path.contains("/qoderwork.app/contents/")
        case "droid":      return path.contains("/factory.app/contents/")
        // A `codebuddy` session can sit in CodeBuddy CN's IDE when its hook
        // arrived without the bundle id; that IDE is not an orphan either.
        case "codebuddy":  return path.contains("/codebuddy.app/contents/") || isCodeBuddyCNBundlePath(path)
        // Only CodeBuddy CN's own bundle: the international `CodeBuddy.app`
        // kept CN sessions alive and was matched as their process.
        case "codybuddycn": return isCodeBuddyCNBundlePath(path)
        // Step Code's desktop app; `StepFun.app` is the old entry's guess.
        case "stepfun":    return path.contains("/stepcode.app/contents/") || path.contains("/stepfun.app/contents/")
        case "codex":      return isCodexExecutablePath(executable)
        case "opencode":   return openCodeDesktopApps.contains { path.contains("/\($0)/contents/") }
        // Xiaomi MiMo desktop runs MiMo Code inside its own main process.
        case "mimo":       return CLIProcessResolver.isMimoDesktopBundlePath(path)
        // Google Antigravity (#215): the agent app or, since Antigravity 2.0,
        // the editor, Antigravity IDE.app.
        case "google-antigravity": return googleAntigravityAppBundlePrefixes.contains { path.contains($0) }
        // WorkBuddy and WorkBuddy AI, separate installs of one agent app.
        case "workbuddy":   return path.contains("/workbuddy.app/contents/") || path.contains("/workbuddy ai.app/contents/")
        case "hermes":      return hermesDesktopApps.contains { path.contains("/\($0)/contents/") }
        // Claude Code Desktop (#211): local Code-tab sessions live inside Claude.app.
        case "claude":      return path.contains("/claude.app/contents/")
        case "zcode":       return zcodeDesktopApps.contains { path.contains("/\($0)/contents/") }
        // Qwen Code Desktop runs its bundled Qwen Code (Resources/runtime).
        case "qwen":        return path.contains("/qwen code desktop.app/contents/")
        case "kimi":        return kimiDesktopApps.contains { path.contains("/\($0)/contents/") }
        // Cline's desktop app, and the Cline CLI it bundles beside it, which
        // runs the app's backend and, when the app started it, the Hub.
        case "cline":       return path.contains("/cline.app/contents/")
        default:           return false
        }
    }

    /// Find a CLI process PID by matching CWD, scoped to the correct source.
    /// Never guesses across sources: a missing/unknown source returns no PID instead of
    /// accidentally binding a session to the wrong process family.
    static func findPidForCwd(_ cwd: String, source: String? = nil) -> pid_t? {
        guard let normalizedSource = SessionSnapshot.normalizedSupportedSource(source) else { return nil }
        return ProcessTable.withSnapshot { snapshot in
            let pids = findPids(forSource: normalizedSource, candidatePids: snapshot.pids)
            for pid in pids {
                if snapshot.cwd(for: pid) == cwd { return pid }
            }
            return nil
        }
    }

    private static func findPids(forSource source: String, candidatePids: [pid_t]? = nil) -> [pid_t] {
        switch source {
        case "claude":     return findClaudePids(candidatePids: candidatePids)
        case "codex":      return findCodexPids(candidatePids: candidatePids)
        case "gemini":     return findGeminiPids(candidatePids: candidatePids)
        case "cursor":     return findCursorPids(candidatePids: candidatePids)
        case "cursor-cli": return findCursorCliPids(candidatePids: candidatePids)
        case "trae":       return findTraePids(candidatePids: candidatePids)
        case "traecn":     return findTraeCNPids(candidatePids: candidatePids)
        case "traecli":   return findTraeCliPids(candidatePids: candidatePids)
        case "copilot":    return findCopilotPids(candidatePids: candidatePids)
        case "qoder":      return findQoderPids(candidatePids: candidatePids)
        case "qoder-cli":  return findQoderCliPids(candidatePids: candidatePids)
        case "qoderwork":  return findQoderWorkPids(candidatePids: candidatePids)
        case "droid":      return findFactoryPids(candidatePids: candidatePids)
        case "codebuddy":  return findCodeBuddyPids(candidatePids: candidatePids)
        case "codybuddycn": return findCodyBuddyCNPids(candidatePids: candidatePids)
        case "stepfun":    return findStepFunPids(candidatePids: candidatePids)
        case "opencode":   return findOpenCodePids(candidatePids: candidatePids)
        case "mimo":       return findMimoPids(candidatePids: candidatePids)
        case "google-antigravity": return findGoogleAntigravityPids(candidatePids: candidatePids)
        case "workbuddy":  return findWorkBuddyPids(candidatePids: candidatePids)
        case "hermes":     return findHermesPids(candidatePids: candidatePids)
        case "grok":       return findGrokPids(candidatePids: candidatePids)
        case "qwen":       return findQwenPids(candidatePids: candidatePids)
        case "kimi":       return findKimiPids(candidatePids: candidatePids)
        case "pi":         return findPiPids(candidatePids: candidatePids)
        case "cline":      return findClinePids(candidatePids: candidatePids)
        case "zcode":      return findZcodePids(candidatePids: candidatePids)
        case "minimax":    return findMinimaxPids(candidatePids: candidatePids)
        default:           return []
        }
    }

    private static func findPids(
        matchingPathSubstrings pathSubstrings: [String],
        pathSuffixes: [String] = [],
        argSubstrings: [String] = [],
        candidatePids: [pid_t]? = nil,
        executablePath: ((pid_t) -> String?)? = nil,
        arguments: ((pid_t) -> [String]?)? = nil
    ) -> [pid_t] {
        let loweredPaths = pathSubstrings.map { $0.lowercased() }
        let loweredSuffixes = pathSuffixes.map { $0.lowercased() }
        let loweredArgs = argSubstrings.map { $0.lowercased() }
        guard !loweredPaths.isEmpty || !loweredSuffixes.isEmpty || !loweredArgs.isEmpty else { return [] }

        let pids = candidatePids ?? ProcessTable.allProcessIds()
        var matched: [pid_t] = []
        for pid in pids {
            let path: String
            if let executablePath {
                guard let raw = executablePath(pid) else { continue }
                path = raw.lowercased()
            } else {
                guard let cached = ProcessTable.lowercasedExecutablePath(for: pid) else { continue }
                path = cached
            }
            if loweredPaths.contains(where: { path.contains($0) })
                || loweredSuffixes.contains(where: { path.hasSuffix($0) }) {
                matched.append(pid)
                continue
            }
            guard !loweredArgs.isEmpty else { continue }
            let args: [String]
            if let arguments {
                guard let rawArgs = arguments(pid) else { continue }
                args = rawArgs.map { $0.lowercased() }
            } else {
                guard let cachedArgs = ProcessTable.lowercasedProcessArgs(pid) else { continue }
                args = cachedArgs
            }
            if args.contains(where: { arg in loweredArgs.contains(where: { arg.contains($0) }) }) {
                matched.append(pid)
            }
        }
        return matched
    }

    /// Get PIDs of running Claude Code processes
    /// Claude's binary is named by version (e.g. "2.1.91") under ~/.local/share/claude/versions/
    ///
    /// Only the processes that run it as Claude Code's CLI
    /// (`isClaudeCodeCLIInvocation`): the same file is also the grep / find /
    /// ripgrep its shell and Grep tool run, and its background machinery.
    /// Matched by cwd, one of those would claim a session's transcript, so the
    /// card would go when a grep ended — and once its shell went away first,
    /// the orphan sweep would SIGTERM it.
    static func findClaudePids(
        candidatePids: [pid_t]? = nil,
        executablePath: (pid_t) -> String? = { ProcessTable.executablePath(for: $0) },
        arguments: (pid_t) -> [String]? = { ProcessTable.getProcessArgs($0) }
    ) -> [pid_t] {
        let claudeVersionsDir = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".local/share/claude/versions").path

        var claudePids: [pid_t] = []

        for pid in candidatePids ?? ProcessTable.allProcessIds() {
            guard let path = executablePath(pid) else { continue }
            // Match processes whose executable is under claude's versions directory
            guard path.hasPrefix(claudeVersionsDir) else { continue }
            if let args = arguments(pid), !isClaudeCodeCLIInvocation(arguments: args) { continue }
            claudePids.append(pid)
        }
        return claudePids
    }

    /// argv[0] names Claude Code's native binary runs under as a tool, not as
    /// Claude Code: the binary is multicall, and the shell it gives its Bash
    /// tool defines `grep`, `find` and `rg` as `exec -a ugrep|bfs|rg <binary>`
    /// (its Grep tool starts `rg` the same way). `apply-seccomp` is its Linux
    /// sandbox helper.
    static let claudeCodeToolNames: Set<String> = ["ugrep", "bfs", "rg", "apply-seccomp"]

    /// Arguments that start the binary as Claude Code's own machinery rather
    /// than a session: the detached terminal host and the spare worker inside
    /// it (argv[0] `claude bg-pty-host`, `claude bg-spare`), daemon workers,
    /// preloading, the `gh` shim, and the MCP servers and browser native host
    /// it serves to Chrome or its own sessions. No user passes them.
    static let claudeCodeHelperFlags: Set<String> = [
        "--bg-pty-host", "--bg-spare", "--daemon-worker", "--preload", "--gh-standin",
        "--chrome-native-host", "--claude-in-chrome-mcp", "--computer-use-mcp", "--eval-mock-server",
    ]

    /// Subcommands that run no session: `claude mcp serve` is an MCP server
    /// for another client, the rest change settings or the install and exit.
    static let claudeCodeNonSessionSubcommands: Set<String> = [
        "mcp", "config", "doctor", "update", "install", "uninstall", "setup-token", "plugin", "auth",
    ]

    /// Whether argv starts Claude Code's CLI — interactive, `-p`, `--resume`,
    /// `--continue` — rather than a tool, a background helper or a settings
    /// subcommand that runs the same binary. An argv that can't be read counts
    /// as the CLI.
    static func isClaudeCodeCLIInvocation(arguments: [String]) -> Bool {
        guard let argv0 = arguments.first else { return true }
        // Background roles name themselves in argv[0]: `claude bg-pty-host`.
        if argv0.hasPrefix("claude ") { return false }
        if claudeCodeToolNames.contains((argv0 as NSString).lastPathComponent) { return false }
        let rest = arguments.dropFirst()
        if rest.contains(where: { claudeCodeHelperFlags.contains($0) }) { return false }
        if let first = rest.first, claudeCodeNonSessionSubcommands.contains(first) { return false }
        return true
    }

    /// A live process running a Claude Code executable as something other
    /// than its CLI (`isClaudeCodeCLIInvocation`).
    static func isClaudeCodeNonCLIProcess(
        _ pid: pid_t,
        executablePath: (pid_t) -> String? = { ProcessTable.executablePath(for: $0) },
        arguments: (pid_t) -> [String]? = { ProcessTable.getProcessArgs($0) }
    ) -> Bool {
        guard let path = executablePath(pid),
              CLIProcessResolver.sourceMatchesExecutablePath(path, source: "claude"),
              let args = arguments(pid) else { return false }
        return !isClaudeCodeCLIInvocation(arguments: args)
    }

    static func findGeminiPids(candidatePids: [pid_t]? = nil) -> [pid_t] {
        findPids(
            matchingPathSubstrings: [],
            argSubstrings: [
                "/gemini-cli/bundle/gemini.js",
                "/opt/homebrew/bin/gemini",
            ],
            candidatePids: candidatePids
        )
    }

    /// Both bundle names Cursor's app ships under, lowercased: it became
    /// Grok Build's app on 2026-11-30 and installs as `Grok Build.app`, with
    /// the same bundle id and (in 3.32.25) the same `Cursor` executable and
    /// `Cursor Helper` processes. Installs that update in place keep the old
    /// name, so both stay listed.
    static let cursorAppBundlePrefixes = [
        "/cursor.app/contents/",
        "/grok build.app/contents/",
    ]

    static func findCursorPids(
        candidatePids: [pid_t]? = nil,
        executablePath: ((pid_t) -> String?)? = nil,
        arguments: ((pid_t) -> [String]?)? = nil
    ) -> [pid_t] {
        findPids(
            matchingPathSubstrings: cursorAppBundlePrefixes.flatMap {
                ["\($0)macos/cursor", "\($0)frameworks/cursor helper"]
            } + [
                // Should the executable follow the bundle's new name.
                "/grok build.app/contents/macos/grok build",
                "/grok build.app/contents/frameworks/grok build helper",
                "/.local/share/cursor-agent/versions/",
            ],
            argSubstrings: ["/cursor-agent/index.js"],
            candidatePids: candidatePids,
            executablePath: executablePath,
            arguments: arguments
        )
    }

    /// Standalone Cursor CLI agent — must not match the desktop IDE/helper
    /// processes that `findCursorPids` also covers (#248).
    private static func findCursorCliPids(candidatePids: [pid_t]? = nil) -> [pid_t] {
        findPids(
            matchingPathSubstrings: [
                "/.local/share/cursor-agent/versions/",
            ],
            argSubstrings: ["/cursor-agent/index.js"],
            candidatePids: candidatePids
        )
    }

    /// The IDE's main and helper processes, under either bundle name (#327).
    /// The executable was renamed alongside the bundle (`Electron` → `Qoder`),
    /// so the main process is matched by its `MacOS/` directory rather than by
    /// a binary name that also changed.
    static func findQoderPids(candidatePids: [pid_t]? = nil) -> [pid_t] {
        findPids(
            matchingPathSubstrings: qoderIDEBundlePrefixes.flatMap {
                ["\($0)macos/", "\($0)frameworks/qoder helper"]
            } + ["/.qoder/bin/qodercli/"],
            candidatePids: candidatePids
        )
    }

    /// Standalone Qoder CLI — must not match the desktop IDE/helper (#248).
    /// Both Qoder CLI builds: the international `qodercli` under ~/.qoder and the
    /// China build `qoderclicn` under ~/.qoder-cn. Same hook contract, one source
    /// (#289) — the CN binary is a separate build, so its own paths are needed.
    /// The China build's npm package is `@qodercn-ai/qoderclicn`.
    static func findQoderCliPids(
        candidatePids: [pid_t]? = nil,
        executablePath: ((pid_t) -> String?)? = nil,
        arguments: ((pid_t) -> [String]?)? = nil
    ) -> [pid_t] {
        findPids(
            matchingPathSubstrings: [
                "/.qoder/bin/qodercli/",
                "/@qoder-ai/qodercli",
                "/.qoder-cn/bin/qoderclicn/",
                "/@qodercn-ai/qoderclicn",
            ],
            argSubstrings: [
                "/opt/homebrew/bin/qodercli",
                "/usr/local/bin/qodercli",
                "/.local/bin/qodercli",
                "/opt/homebrew/bin/qoderclicn",
                "/usr/local/bin/qoderclicn",
                "/.local/bin/qoderclicn",
                "/@qodercn-ai/qoderclicn",
            ],
            candidatePids: candidatePids,
            executablePath: executablePath,
            arguments: arguments
        )
    }

    /// QoderWork desktop app (#249): `QoderWork.app`, main binary `QoderWork`
    /// (0.9.18 Info.plist). "/qoderwork.app/" never collides with the IDE's
    /// "/qoder.app/" substrings.
    private static func findQoderWorkPids(candidatePids: [pid_t]? = nil) -> [pid_t] {
        findPids(
            matchingPathSubstrings: [
                "/qoderwork.app/contents/",
            ],
            candidatePids: candidatePids
        )
    }

    /// The Factory App (whatever its main executable is called; it was
    /// Electron) and its helpers, and the Droid CLI: the install script's
    /// ~/.local/bin/droid, or Homebrew's droid cask
    /// (…/Caskroom/droid/<version>/droid).
    static func findFactoryPids(
        candidatePids: [pid_t]? = nil,
        executablePath: ((pid_t) -> String?)? = nil,
        arguments: ((pid_t) -> [String]?)? = nil
    ) -> [pid_t] {
        findPids(
            matchingPathSubstrings: [
                "/factory.app/contents/macos/",
                "/factory.app/contents/frameworks/factory helper",
                "/.local/bin/droid",
                "/caskroom/droid/",
            ],
            candidatePids: candidatePids,
            executablePath: executablePath,
            arguments: arguments
        )
    }

    /// CodeBuddy's IDE, and CodeBuddy Code: the npm package runs any of its
    /// `bin/` launchers (`codebuddy`, `cbc`) under Node, and its `rust` build
    /// runs a native binary from `@tencent-ai/codebuddy-rust-<platform>`.
    static func findCodeBuddyPids(
        candidatePids: [pid_t]? = nil,
        executablePath: ((pid_t) -> String?)? = nil,
        arguments: ((pid_t) -> [String]?)? = nil
    ) -> [pid_t] {
        findPids(
            matchingPathSubstrings: [
                "/codebuddy.app/contents/macos/electron",
                "/codebuddy.app/contents/frameworks/codebuddy helper",
                "/@tencent-ai/codebuddy-rust",
            ],
            argSubstrings: [
                "/@tencent-ai/codebuddy-code/bin/",
                "/@tencent-ai/codebuddy-rust",
                "/opt/homebrew/bin/codebuddy",
            ],
            candidatePids: candidatePids,
            executablePath: executablePath,
            arguments: arguments
        )
    }

    /// CodeBuddy CN's IDE, as it ships (`CodeBuddy CN.app`) and under the
    /// name this code first assumed.
    static func isCodeBuddyCNBundlePath(_ executablePath: String) -> Bool {
        CLIProcessResolver.sourceMatchesExecutablePath(executablePath, source: "codybuddycn")
    }

    /// CodeBuddy CN: `CodeBuddy CN.app` (main binary `Electron`, helpers
    /// `CodeBuddy CN Helper …`, 4.12.4) and whatever runs from its
    /// `~/.codebuddycn` data folder.
    static func findCodyBuddyCNPids(
        candidatePids: [pid_t]? = nil,
        executablePath: ((pid_t) -> String?)? = nil,
        arguments: ((pid_t) -> [String]?)? = nil
    ) -> [pid_t] {
        findPids(
            matchingPathSubstrings: [
                "/codebuddy cn.app/contents/macos/electron",
                "/codebuddy cn.app/contents/frameworks/codebuddy cn helper",
                "/codebuddycn.app/contents/macos/electron",
                "/codebuddycn.app/contents/frameworks/codebuddycn helper",
                "/.codybuddycn/",
                "/.codebuddycn/",
            ],
            argSubstrings: [
                "/.codybuddycn/",
                "/.codebuddycn/",
                "/opt/homebrew/bin/codybuddycn",
                "/opt/homebrew/bin/codebuddycn",
            ],
            candidatePids: candidatePids,
            executablePath: executablePath,
            arguments: arguments
        )
    }

    /// Step Code: the CLI, one binary at `~/.stepcode/bin/step` (install.sh),
    /// and the desktop app (`StepCode.app`, main binary `StepCode`). Not the
    /// rest of ~/.stepcode: its agent/bin holds the rg and fd the agent runs.
    /// The StepFun paths are the old entry's.
    static func findStepFunPids(
        candidatePids: [pid_t]? = nil,
        executablePath: ((pid_t) -> String?)? = nil,
        arguments: ((pid_t) -> [String]?)? = nil
    ) -> [pid_t] {
        findPids(
            matchingPathSubstrings: [
                "/stepcode.app/contents/macos/stepcode",
                "/stepfun.app/contents/macos/stepfun",
                "/.stepfun/",
            ],
            pathSuffixes: ["/.stepcode/bin/step"],
            argSubstrings: [
                "/opt/homebrew/bin/stepfun",
                "/.stepfun/",
            ],
            candidatePids: candidatePids,
            executablePath: executablePath,
            arguments: arguments
        )
    }

    private static func findTraePids(candidatePids: [pid_t]? = nil) -> [pid_t] {
        findPids(
            matchingPathSubstrings: [
                "/trae.app/contents/macos/trae",
                "/trae.app/contents/frameworks/trae helper",
                "/.trae/",
            ],
            argSubstrings: [
                "/opt/homebrew/bin/trae",
                "/.trae/",
            ],
            candidatePids: candidatePids
        )
    }

    private static func findTraeCNPids(candidatePids: [pid_t]? = nil) -> [pid_t] {
        findPids(
            matchingPathSubstrings: CLIProcessResolver.traeCNBundlePathMarkers + [
                "/trae-cn.app/contents/macos/trae",
                "/.traecn/",
                "/.trae-cn/",
            ],
            argSubstrings: [
                "/opt/homebrew/bin/traecn",
                "/opt/homebrew/bin/trae-cn",
                "/.traecn/",
                "/.trae-cn/",
            ],
            candidatePids: candidatePids
        )
    }

    /// TRAE CLI: 1.0 runs `~/.local/share/trae-cli/trae-cli`, 2.0 runs
    /// `traex` from ~/.local/share/traecli/releases/<version>/, each behind
    /// `traecli` / `coco` links. A process carries the linked file's own
    /// name, so those are matched as whole names; `traex-code-mode-host` and
    /// the `rg` 2.0 keeps next to it are not TRAE CLI, and neither is 2.0's
    /// shared `traex app-server` (`isTraeCliAppServer`).
    static func findTraeCliPids(
        candidatePids: [pid_t]? = nil,
        executablePath: ((pid_t) -> String?)? = nil,
        arguments: ((pid_t) -> [String]?)? = nil
    ) -> [pid_t] {
        let resolvePath: (pid_t) -> String? = executablePath ?? { ProcessTable.executablePath(for: $0) }
        let resolveArgs: (pid_t) -> [String]? = arguments ?? { ProcessTable.getProcessArgs($0) }
        return findPids(
            matchingPathSubstrings: [
                "/opt/homebrew/bin/coco",
                "/opt/homebrew/bin/traecli",
                "/usr/local/bin/coco",
                "/usr/local/bin/traecli",
                "/.local/bin/coco",
                "/.local/bin/traecli",
            ],
            pathSuffixes: ["/traex", "/trae-cli"],
            argSubstrings: [
                "/opt/homebrew/bin/coco",
                "/opt/homebrew/bin/traecli",
                "/usr/local/bin/coco",
                "/usr/local/bin/traecli",
                "/.local/bin/coco",
                "/.local/bin/traecli",
            ],
            candidatePids: candidatePids,
            executablePath: executablePath,
            arguments: arguments
        ).filter { pid in
            // The shared app-server keeps the cwd of the TUI that started it, so
            // a cwd match could bind a card to it: the card would outlive its
            // TUI, and the orphan sweep would SIGTERM the server once that TUI
            // quit, with every conversation in it.
            !isTraeCliAppServer(pid, executablePath: resolvePath, arguments: resolveArgs)
        }
    }

    /// TRAE CLI 2.0's shared `traex app-server`
    /// (`CLIProcessResolver.isTraeCliAppServer`). A TRAE CLI process whose
    /// arguments can't be read counts as one: it could be, and a server must
    /// neither claim a card nor be signalled.
    static func isTraeCliAppServer(
        _ pid: pid_t,
        executablePath: (pid_t) -> String? = { ProcessTable.executablePath(for: $0) },
        arguments: (pid_t) -> [String]? = { ProcessTable.getProcessArgs($0) }
    ) -> Bool {
        guard let path = executablePath(pid),
              CLIProcessResolver.sourceMatchesExecutablePath(path, source: "traecli") else { return false }
        guard let args = arguments(pid) else { return true }
        return CLIProcessResolver.isTraeCliAppServer(arguments: args)
    }

    /// Google Antigravity's app bundles: the agent app, Antigravity.app
    /// (com.google.antigravity), and since Antigravity 2.0 (2026-05-19) the
    /// editor, Antigravity IDE.app (com.google.antigravity-ide). Before 2.0
    /// Antigravity.app was the editor.
    static let googleAntigravityAppBundlePrefixes = ["/antigravity.app/contents/", "/antigravity ide.app/contents/"]

    /// Google Antigravity (#215): the main process of either app — the agent
    /// app's `Antigravity`, the editor's `Electron` — and the `agy` CLI.
    /// The editor's `antigravity` launcher in ~/.antigravity, once taken for
    /// a separate Claude Code fork, is Antigravity's too.
    static func findGoogleAntigravityPids(
        candidatePids: [pid_t]? = nil,
        executablePath: ((pid_t) -> String?)? = nil,
        arguments: ((pid_t) -> [String]?)? = nil
    ) -> [pid_t] {
        findPids(
            matchingPathSubstrings: googleAntigravityAppBundlePrefixes.map { "\($0)macos/" } + [
                "/bin/agy",
                "/.antigravity/antigravity/bin/antigravity",
            ],
            argSubstrings: [
                "/google-antigravity/",
                "/antigravity-cli/",
                "/bin/agy",
                "/.antigravity/antigravity/bin/antigravity",
            ],
            candidatePids: candidatePids,
            executablePath: executablePath,
            arguments: arguments
        )
    }

    /// WorkBuddy (`WorkBuddy.app`) and WorkBuddy AI (`WorkBuddy AI.app`): Electron
    /// apps whose main binary is `Electron` (5.11 Info.plist), with data
    /// folders `~/.workbuddy` and `~/.workbuddy-ai`.
    static func findWorkBuddyPids(
        candidatePids: [pid_t]? = nil,
        executablePath: ((pid_t) -> String?)? = nil,
        arguments: ((pid_t) -> [String]?)? = nil
    ) -> [pid_t] {
        findPids(
            matchingPathSubstrings: [
                "/workbuddy.app/contents/macos/electron",
                "/workbuddy.app/contents/frameworks/workbuddy helper",
                "/workbuddy ai.app/contents/macos/electron",
                "/workbuddy ai.app/contents/frameworks/workbuddy ai helper",
                "/workbuddy.app/contents/macos/workbuddy",
                "/.workbuddy/",
                "/.workbuddy-ai/",
            ],
            argSubstrings: [
                "/opt/homebrew/bin/workbuddy",
                "/.workbuddy/",
                "/.workbuddy-ai/",
            ],
            candidatePids: candidatePids,
            executablePath: executablePath,
            arguments: arguments
        )
    }

    /// Hermes's desktop apps, as lowercased bundle names: the full app, the
    /// remote-only Hermes Light, Hermes Agent, which ships the agent inside
    /// the app, and the Canary build of each, which installs beside it
    /// (NousResearch/hermes-agent apps/desktop product-identity.cjs). Each
    /// one's executable is its display name.
    static let hermesDesktopApps = [
        "hermes.app", "hermes light.app", "hermes agent.app",
        "hermes canary.app", "hermes light canary.app", "hermes agent canary.app",
    ]

    static func findHermesPids(
        candidatePids: [pid_t]? = nil,
        executablePath: ((pid_t) -> String?)? = nil,
        arguments: ((pid_t) -> [String]?)? = nil
    ) -> [pid_t] {
        findPids(
            matchingPathSubstrings: [
                "/.local/bin/hermes",
                "/hermes.app/contents/macos/hermes",
                "/hermes light.app/contents/macos/hermes light",
                "/hermes agent.app/contents/macos/hermes agent",
                "/hermes canary.app/contents/macos/hermes canary",
                "/hermes light canary.app/contents/macos/hermes light canary",
                "/hermes agent canary.app/contents/macos/hermes agent canary",
                // Hermes Agent's own copy of the agent (its `agent-payload`
                // resource), when it runs from inside the app.
                "/hermes agent.app/contents/resources/agent-payload/",
                "/hermes agent canary.app/contents/resources/agent-payload/",
                "/.hermes/hermes-agent/",
            ],
            argSubstrings: [
                "/.local/bin/hermes",
                "/.hermes/",
            ],
            candidatePids: candidatePids,
            executablePath: executablePath,
            arguments: arguments
        )
    }

    /// ZCode and the Preview build that installs beside it (zai-org/ZCode
    /// packages/desktop/scripts/desktop-product-identity.mjs).
    static let zcodeDesktopApps = ["zcode.app", "zcode preview.app"]

    /// ZCode's Electron app runs its agent in-process. ZCode.app's executable
    /// is Contents/MacOS/ZCode (3.1.0); its helpers live in the same bundle,
    /// and the Preview build's in its own.
    static func findZcodePids(
        candidatePids: [pid_t]? = nil,
        executablePath: ((pid_t) -> String?)? = nil,
        arguments: ((pid_t) -> [String]?)? = nil
    ) -> [pid_t] {
        findPids(
            matchingPathSubstrings: zcodeDesktopApps.map { "/\($0)/contents/" },
            candidatePids: candidatePids,
            executablePath: executablePath,
            arguments: arguments
        )
    }

    /// Qwen Code: npm's `@qwen-code/qwen-code`, the standalone installer's
    /// ~/.local/lib/qwen-code (its own Node runs it; ~/.local/bin/qwen is
    /// the launcher), and the copy Qwen Code Desktop bundles in
    /// Contents/Resources/runtime/qwen-code (packages/desktop/src-tauri).
    static func findQwenPids(
        candidatePids: [pid_t]? = nil,
        executablePath: ((pid_t) -> String?)? = nil,
        arguments: ((pid_t) -> [String]?)? = nil
    ) -> [pid_t] {
        findPids(
            matchingPathSubstrings: [
                "/.local/bin/qwen",
                "/.bun/bin/qwen",
                CLIProcessResolver.qwenStandaloneInstallMarker,
                CLIProcessResolver.qwenDesktopRuntimeMarker,
            ],
            argSubstrings: [
                "/@qwen-code/qwen-code/",
                "/.qwen/",
                CLIProcessResolver.qwenStandaloneInstallMarker,
                CLIProcessResolver.qwenDesktopRuntimeMarker,
            ],
            candidatePids: candidatePids,
            executablePath: executablePath,
            arguments: arguments
        )
    }

    /// Kimi Code's desktop app and its Preview and Canary channels
    /// (MoonshotAI/kimi-code apps/desktop/electron-builder.config.cjs), which
    /// run the agent inside the app.
    static let kimiDesktopApps = ["kimi code.app", "kimi code preview.app", "kimi code canary.app"]

    /// Kimi Code: the native installer's ~/.kimi-code/bin/kimi and npm's
    /// `@moonshot-ai/kimi-code` (a Node script); the older kimi-cli from uv
    /// (~/.local/bin/kimi, its uv tool directory).
    static func findKimiPids(
        candidatePids: [pid_t]? = nil,
        executablePath: ((pid_t) -> String?)? = nil,
        arguments: ((pid_t) -> [String]?)? = nil
    ) -> [pid_t] {
        findPids(
            matchingPathSubstrings: [
                "/.kimi-code/bin/kimi",
                "/.local/bin/kimi",
                "/.local/share/uv/tools/kimi-cli/",
                "/@moonshot-ai/kimi-code/",
            ],
            argSubstrings: [
                "/kimi-cli/",
                "kimi_cli",
                "/.kimi-code/",
                "/@moonshot-ai/kimi-code/",
            ],
            candidatePids: candidatePids,
            executablePath: executablePath,
            arguments: arguments
        )
    }

    static func findGrokPids(
        candidatePids: [pid_t]? = nil,
        executablePath: (pid_t) -> String? = { ProcessTable.executablePath(for: $0) },
        arguments: (pid_t) -> [String]? = { ProcessTable.getProcessArgs($0) }
    ) -> [pid_t] {
        (candidatePids ?? ProcessTable.allProcessIds()).filter { pid in
            guard let path = executablePath(pid),
                  CLIProcessResolver.sourceMatchesExecutablePath(path, source: "grok") else { return false }
            // Grok Build 2.0's background roles (`agent-host run`, the hook
            // service `host-server`, the leader, `agent-host warm`) share the
            // session binary but run no session; the service inherits the
            // cwd of the TUI that started it, so matched by cwd one would
            // claim a card.
            if let args = arguments(pid), CLIProcessResolver.isGrokBackgroundInvocation(args) {
                return false
            }
            return true
        }
    }

    /// Grok Build 2.0's background service, which runs every Grok session's
    /// agent and hooks: node under the Grok home's runtime folder or running
    /// the service's script, or a Grok binary in a background role
    /// (`CLIProcessResolver.isGrokBackgroundInvocation`). No session's
    /// process, and never one to signal.
    static func isGrokBackgroundProcess(
        _ pid: pid_t,
        executablePath: (pid_t) -> String? = { ProcessTable.executablePath(for: $0) },
        arguments: (pid_t) -> [String]? = { ProcessTable.getProcessArgs($0) }
    ) -> Bool {
        guard let path = executablePath(pid) else { return false }
        if CLIProcessResolver.isGrokRuntimePath(path) { return true }
        let args = arguments(pid) ?? []
        if CLIProcessResolver.isGrokServiceArguments(args) { return true }
        return CLIProcessResolver.sourceMatchesExecutablePath(path, source: "grok")
            && CLIProcessResolver.isGrokBackgroundInvocation(args)
    }

    private static func findMinimaxPids(candidatePids: [pid_t]? = nil) -> [pid_t] {
        // mcode is a Node script, so proc_pidpath is the node binary; the
        // Node runtime renames its process title to `minimax-code`, which is
        // what argv carries. Match whole arguments, not substrings: helpers
        // mcode spawns in the session's cwd live under the same package
        // (bundled ripgrep in .../@minimax-ai/code/node_modules/, the
        // `mcode-tools` bin), and binding the card to one of those would end
        // it when the helper exits.
        (candidatePids ?? ProcessTable.allProcessIds()).filter { pid in
            ProcessTable.getProcessArgs(pid).map(isMinimaxProcessArgs) ?? false
        }
    }

    static func isMinimaxProcessArgs(_ args: [String]) -> Bool {
        args.contains { arg in
            let lowered = arg.lowercased()
            return lowered == "minimax-code"
                || lowered.hasSuffix("/bin/mcode")
                || lowered.hasSuffix("/@minimax-ai/code/cli.js")
        }
    }

    /// pi and Oh My Pi. A `bin` entry is the program's whole name: as a
    /// substring, `/bin/pi` also took pinentry (which gpg starts to sign a
    /// commit), pigz, pico and any other program whose name starts with "pi".
    static func findPiPids(
        candidatePids: [pid_t]? = nil,
        executablePath: ((pid_t) -> String?)? = nil,
        arguments: ((pid_t) -> [String]?)? = nil
    ) -> [pid_t] {
        findPids(
            matchingPathSubstrings: ["/pi-coding-agent/"],
            pathSuffixes: ["/bin/pi", "/bin/omp"],
            argSubstrings: [
                "pi-coding-agent",
                "/.local/bin/omp",
            ],
            candidatePids: candidatePids,
            executablePath: executablePath,
            arguments: arguments
        )
    }

    /// GitHub Copilot CLI: npm's loader (`node …/@github/copilot/npm-loader.js`,
    /// or the link npm puts on PATH, such as `/opt/homebrew/bin/copilot`) and
    /// the native binary it starts (`…/@github/copilot-darwin-<arch>/copilot`);
    /// Homebrew's cask (`…/Caskroom/copilot-cli/<version>/copilot`); the
    /// install script's `~/.local/bin/copilot`, or `/usr/local/bin/copilot`
    /// when it ran as root (gh.io/copilot-install).
    ///
    /// AWS's Copilot CLI is a `copilot` too, and its manual install puts it in
    /// `/usr/local/bin` (aws.github.io/copilot-cli/docs/getting-started/install):
    /// a binary in the install script's folders counts only signed by GitHub
    /// (`CopilotBinary`), and a name on the command line only for node
    /// running npm's package, which AWS's Go binary never is.
    static func findCopilotPids(
        candidatePids: [pid_t]? = nil,
        executablePath: (pid_t) -> String? = { ProcessTable.executablePath(for: $0) },
        arguments: (pid_t) -> [String]? = { ProcessTable.getProcessArgs($0) },
        resolvingSymlinks: (String) -> String = { ($0 as NSString).resolvingSymlinksInPath },
        isSignedByGitHub: (String) -> Bool = { CopilotBinary.isSignedByGitHub(path: $0) }
    ) -> [pid_t] {
        (candidatePids ?? ProcessTable.allProcessIds()).filter { pid in
            guard let path = executablePath(pid) else { return false }
            let lowered = path.lowercased()
            if lowered.contains("/caskroom/copilot-cli/") || lowered.contains("/node_modules/@github/copilot-darwin-") {
                return true
            }
            if lowered.hasSuffix("/.local/bin/copilot") || lowered.hasSuffix("/usr/local/bin/copilot") {
                return isSignedByGitHub(path)
            }
            guard (lowered as NSString).lastPathComponent == "node", let args = arguments(pid) else { return false }
            return args.dropFirst().contains { argument in
                let loweredArgument = argument.lowercased()
                if loweredArgument.contains("/@github/copilot/npm-loader.js") { return true }
                // The link on PATH, which is what node is handed when the
                // loader runs by name.
                return loweredArgument.hasSuffix("/bin/copilot")
                    && resolvingSymlinks(argument).lowercased().contains("/node_modules/@github/copilot/")
            }
        }
    }

    /// The Cline CLI and Cline's desktop app. The CLI is npm's `cline`: a
    /// node resolver (`…/node_modules/cline/bin/cline`) that runs the
    /// compiled binary — its cached copy `…/cline/bin/.cline`, or the
    /// platform package's `…/@cline/cli-darwin-*/bin/cline`.
    ///
    /// Never the VS Code extension: it runs in VS Code's own processes, and
    /// monitoring VS Code's main process crashed it. Never Cline's Hub daemon
    /// (`--cline-hub-daemon`): the same binary, started detached in the
    /// folder of the client that first needed it, it hosts every CLI and
    /// desktop session at once and outlives them all. Matched by cwd it would
    /// stand for one session, and once launchd adopted it the orphan sweep
    /// would SIGTERM it with every session in it (as #332 did OpenCode's
    /// shared service). A process whose arguments can't be read is left out
    /// for the same reason.
    static func findClinePids(
        candidatePids: [pid_t]? = nil,
        executablePath: ((pid_t) -> String?)? = nil,
        arguments: ((pid_t) -> [String]?)? = nil
    ) -> [pid_t] {
        let resolveArgs: (pid_t) -> [String]? = arguments ?? { ProcessTable.getProcessArgs($0) }
        return findPids(
            matchingPathSubstrings: [
                "/node_modules/cline/bin/.cline",
                "/node_modules/@cline/cli-",
                "/cline.app/contents/macos/",
            ],
            argSubstrings: ["/node_modules/cline/bin/cline"],
            candidatePids: candidatePids,
            executablePath: executablePath,
            arguments: arguments
        ).filter { pid in
            guard let args = resolveArgs(pid) else { return false }
            return !isClineHubDaemon(arguments: args)
        }
    }

    /// `<cline> --cline-hub-daemon --cwd …`, or run from source its
    /// `hub/daemon/entry` script: Cline's Hub daemon.
    static func isClineHubDaemon(arguments: [String]) -> Bool {
        arguments.contains("--cline-hub-daemon")
            || arguments.contains { $0.contains("/hub/daemon/entry") }
    }

    /// The desktop app of each OpenCode channel (stable, Beta, Dev), as its
    /// lowercased bundle name.
    static let openCodeDesktopApps = ["opencode.app", "opencode beta.app", "opencode dev.app"]

    /// OpenCode's CLI: the curl install (~/.opencode/bin), npm's `@opencode/cli`
    /// (whose platform package, e.g. `@opencode/cli-darwin-arm64`, carries the
    /// binary), and the CLI a desktop app runs — in Contents/MacOS for the
    /// Tauri app, in Contents/Resources (`opencode-cli`) for the Electron one.
    static func findOpenCodePids(
        candidatePids: [pid_t]? = nil,
        executablePath: ((pid_t) -> String?)? = nil,
        arguments: ((pid_t) -> [String]?)? = nil
    ) -> [pid_t] {
        let resolveArgs: (pid_t) -> [String]? = arguments ?? { ProcessTable.getProcessArgs($0) }
        let desktopCLIs = openCodeDesktopApps.flatMap { app in
            ["/\(app)/contents/macos/opencode", "/\(app)/contents/resources/opencode-cli"]
        }
        return findPids(
            matchingPathSubstrings: desktopCLIs + [
                "/.opencode/bin/opencode",
                "/node_modules/@opencode/cli",
            ],
            candidatePids: candidatePids,
            executablePath: executablePath,
            arguments: arguments
        ).filter { pid in
            // OpenCode 2's shared background service is the same executable as
            // the TUI and inherits the first client's cwd, so a cwd match can
            // land on it. It is not a session's process: it outlives the client
            // that spawned it, and once reparented to launchd the orphan sweep
            // would SIGTERM it — every session with it (#332).
            guard let args = resolveArgs(pid) else { return true }
            return !isOpenCodeSharedService(arguments: args)
        }
    }

    /// The `mimo` CLI (MiMo Code). The Xiaomi MiMo desktop app is left out on
    /// purpose: its engine shares the app's main process, whose cwd is `/`, so
    /// a cwd match could never pick one of its sessions — its plugin reports
    /// the process instead.
    static func findMimoPids(candidatePids: [pid_t]? = nil) -> [pid_t] {
        (candidatePids ?? ProcessTable.allProcessIds()).filter { pid in
            guard let path = ProcessTable.executablePath(for: pid) else { return false }
            return CLIProcessResolver.isMimoCLIPath(path)
        }
    }

    /// `opencode serve --service` — OpenCode 2's per-user shared server.
    static func isOpenCodeSharedService(arguments: [String]) -> Bool {
        arguments.contains("serve") && arguments.contains("--service")
    }

    /// Find running Codex processes.
    /// Checks both executable path (Desktop app) and command-line args (npm/Homebrew: node script).
    static func isCodexExecutablePath(_ path: String) -> Bool {
        let resourceSuffix = "/contents/resources/codex"
        if !path.contains("..") {
            guard path.lowercased().hasSuffix(resourceSuffix) else { return false }
        }
        let executableURL = URL(fileURLWithPath: path).standardizedFileURL
        let lowerPath = executableURL.path.lowercased()
        guard lowerPath.hasSuffix(resourceSuffix) else { return false }

        let appURL = executableURL
            .deletingLastPathComponent() // Resources
            .deletingLastPathComponent() // Contents
            .deletingLastPathComponent() // *.app
        return isCodexHostAppBundle(appURL)
    }

    /// The Codex binary newer ChatGPT releases bundle in place of
    /// `Contents/Resources/codex`. Desktop's app-server, ChatGPT's terminal
    /// launcher (`codex-cli/bin/codex`) and its cloud `exec-server` all run
    /// this one file, so the path says Codex, not Desktop.
    private static let bundledCodexCLISuffixLower = "/" + AppState.bundledCodexCLIRelativePath.lowercased()

    static func isBundledCodexCLIPath(_ path: String) -> Bool {
        let suffix = bundledCodexCLISuffixLower
        if !path.contains("..") {
            guard path.lowercased().hasSuffix(suffix) else { return false }
        }
        let executableURL = URL(fileURLWithPath: path).standardizedFileURL
        guard executableURL.path.lowercased().hasSuffix(suffix) else { return false }
        var appURL = executableURL
        for _ in AppState.bundledCodexCLIRelativePath.split(separator: "/") {
            appURL.deleteLastPathComponent()
        }
        return isCodexHostAppBundle(appURL)
    }

    private static func isCodexHostAppBundle(_ appURL: URL) -> Bool {
        // Since Codex was folded into ChatGPT Desktop, the same com.openai.codex
        // bundle can now be installed as ChatGPT.app instead of Codex.app. Read
        // the bundle identifier first so future app renames continue to work.
        if Bundle(url: appURL)?.bundleIdentifier == AppState.codexAppBundleId {
            return true
        }

        // Keep the legacy path check for synthetic/test bundles without an
        // Info.plist and for older installations whose bundle cannot be read.
        let appName = appURL.deletingPathExtension().lastPathComponent.lowercased()
        return appName == "codex" || appName == "chatgpt"
    }

    private static func findCodexPids(candidatePids: [pid_t]? = nil) -> [pid_t] {
        findCodexProcesses(candidatePids: candidatePids).map(\.pid)
    }

    /// Running Codex processes discovery maps rollouts to, and whether each
    /// is Codex Desktop's shared app-server.
    static func findCodexProcesses(candidatePids: [pid_t]? = nil) -> [(pid: pid_t, isDesktop: Bool)] {
        var processes: [(pid: pid_t, isDesktop: Bool)] = []

        for pid in candidatePids ?? ProcessTable.allProcessIds() {
            guard let path = ProcessTable.executablePath(for: pid),
                  let pathLower = ProcessTable.lowercasedExecutablePath(for: pid) else { continue }

            // Match 1: Codex Desktop app (native binary). The executable may
            // live under Codex.app or ChatGPT.app depending on the release.
            if pathLower.hasSuffix("/contents/resources/codex"), isCodexExecutablePath(path) {
                processes.append((pid, true))
                continue
            }

            // Match 2: the binary newer ChatGPT releases bundle, shared by
            // Desktop's app-server and Codex CLI; argv and parent tell them apart.
            if pathLower.hasSuffix(bundledCodexCLISuffixLower), isBundledCodexCLIPath(path) {
                if let role = bundledCodexProcessRole(pid: pid, executablePath: path) {
                    processes.append((pid, role == .desktopHost))
                }
                continue
            }

            // Match 3: npm/Homebrew install — node running @openai/codex script.
            // proc_pidpath returns the node binary, so check command-line args instead.
            if pathLower.hasSuffix("/node") {
                if let args = ProcessTable.getProcessArgs(pid),
                   args.contains(where: { $0.contains("@openai/codex") || $0.contains("openai-codex") }) {
                    processes.append((pid, false))
                }
            }
        }
        return processes
    }

    /// Codex's app-server daemon (`CLIProcessResolver.isCodexAppServerDaemon`).
    /// A Codex process whose arguments can't be read (another user's) could
    /// be; `whenArgumentsUnreadable` is what it is taken for, by which mistake
    /// costs more. The orphan sweep and the TUI finder take it for the daemon,
    /// which must never be signalled; a card letting its process go doesn't,
    /// as that process may be the card's own TUI.
    static func isCodexAppServerDaemon(
        _ pid: pid_t,
        whenArgumentsUnreadable: Bool = true,
        executablePath: (pid_t) -> String? = { ProcessTable.executablePath(for: $0) },
        arguments: (pid_t) -> [String]? = { ProcessTable.getProcessArgs($0) }
    ) -> Bool {
        guard let path = executablePath(pid),
              CLIProcessResolver.sourceMatchesExecutablePath(path, source: "codex") else { return false }
        guard let args = arguments(pid) else { return whenArgumentsUnreadable }
        return CLIProcessResolver.isCodexAppServerDaemon(arguments: args)
    }

    /// The processes that can be the terminal side of a thread Codex's
    /// app-server daemon runs (`CLIProcessResolver.isCodexThreadClient`) in
    /// `cwd`: launched there, or pointed there by `-C`, and never one with
    /// `--worktree` (`CLIProcessResolver.codexThreadFolder`). What a card
    /// whose hooks come from the daemon (`_ppid` 0) watches.
    /// Homebrew's cask, the standalone package, cargo, and npm on a Node with
    /// `process.execve` all run the native binary, which `findCodexProcesses`
    /// doesn't match; an older Node's launcher runs it as a child, found here
    /// instead of the launcher, so each TUI is one process. Never Desktop's
    /// binary, a process ChatGPT's bundled binary runs for Desktop, or one
    /// the daemon runs (a tool call, a nested `codex exec`): no TUI runs
    /// below the daemon. Discovery doesn't use this.
    static func findCodexThreadClientPids(
        inCwd cwd: String,
        candidatePids: [pid_t]? = nil,
        executablePath: (pid_t) -> String? = { ProcessTable.executablePath(for: $0) },
        arguments: (pid_t) -> [String]? = { ProcessTable.getProcessArgs($0) },
        workingDirectory: (pid_t) -> String? = { ProcessTable.getCwd(for: $0) },
        parentPid: (pid_t) -> pid_t? = { ProcessTable.parentPid(of: $0) }
    ) -> [pid_t] {
        (candidatePids ?? ProcessTable.allProcessIds()).filter { pid in
            guard let path = executablePath(pid),
                  CLIProcessResolver.sourceMatchesExecutablePath(path, source: "codex"),
                  !isCodexExecutablePath(path),
                  let args = arguments(pid),
                  CLIProcessResolver.isCodexThreadClient(executablePath: path, arguments: args),
                  let launchFolder = workingDirectory(pid),
                  CLIProcessResolver.codexThreadFolder(arguments: args, launchFolder: launchFolder) == cwd else {
                return false
            }
            if isBundledCodexCLIPath(path),
               bundledCodexProcessRole(
                   pid: pid, executablePath: path, parentPid: parentPid,
                   parentExecutablePath: executablePath, arguments: arguments
               ) != .session {
                return false
            }
            return !runsUnderCodexAppServerDaemon(
                pid, executablePath: executablePath, arguments: arguments, parentPid: parentPid
            )
        }
    }

    /// Whether an ancestor of `pid` is Codex's app-server daemon.
    private static func runsUnderCodexAppServerDaemon(
        _ pid: pid_t,
        executablePath: (pid_t) -> String?,
        arguments: (pid_t) -> [String]?,
        parentPid: (pid_t) -> pid_t?
    ) -> Bool {
        var current = pid
        var seen: Set<pid_t> = [pid]
        for _ in 0..<32 {
            guard let parent = parentPid(current), parent > 1, seen.insert(parent).inserted else { return false }
            if isCodexAppServerDaemon(parent, executablePath: executablePath, arguments: arguments) { return true }
            current = parent
        }
        return false
    }

    static func bundledCodexProcessRole(
        pid: pid_t,
        executablePath path: String,
        parentPid: (pid_t) -> pid_t? = { ProcessTable.parentPid(of: $0) },
        parentExecutablePath: (pid_t) -> String? = { ProcessTable.executablePath(for: $0) },
        arguments: (pid_t) -> [String]? = { ProcessTable.getProcessArgs($0) }
    ) -> CodexProcessRole? {
        let parent = parentPid(pid)
        // CodeIsland's own app-server client runs this binary too, from `/`;
        // as a session process it would claim every CLI rollout.
        if parent == getpid() { return nil }

        var ancestry = [ProcessAncestor(pid: pid, executablePath: path, arguments: arguments(pid) ?? [])]
        if let parent, let parentPath = parentExecutablePath(parent) {
            ancestry.append(ProcessAncestor(
                pid: parent,
                executablePath: parentPath,
                // Newer ChatGPT builds start the app-server from a helper
                // that only its arguments mark as Desktop's host.
                arguments: arguments(parent) ?? [],
                bundleIdentifier: HostHarnessResolver.outermostAppBundlePath(forExecutable: parentPath)
                    .flatMap { Bundle(path: $0)?.bundleIdentifier }
            ))
        }
        return CLIProcessResolver.codexBundledProcessRole(ancestry: ancestry)
    }
}
