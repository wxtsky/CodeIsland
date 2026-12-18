import Foundation

/// A running Codex process that session discovery maps rollouts to.
public enum CodexProcessRole: Equatable, Sendable {
    /// Codex Desktop's shared app-server: every Desktop thread, any cwd.
    case desktopHost
    /// A process that owns the rollouts started in its own cwd.
    case session
}

public enum CLIProcessResolver {
    /// Lowercased bundle markers of the Trae CN desktop IDE (bundle id
    /// `cn.trae.app`). It has shipped as `Trae CN.app` since its first macOS
    /// build (Homebrew `trae-cn` cask; TraeCode CN 3.3.104 still is), with
    /// `Electron` as the main binary and `Trae CN Helper …` helpers — so the
    /// generic `/traecn` substring rule never matched it. `TraeCode CN.app`
    /// covers the product's new `nameAlias`, and `TraeCN.app` the name this
    /// code first assumed. None of them matches the international `Trae.app`.
    public static let traeCNBundlePathMarkers = [
        "/trae cn.app/contents/",
        "/traecode cn.app/contents/",
        "/traecn.app/contents/",
    ]

    public static func isTraeCNBundlePath(_ path: String) -> Bool {
        let lowercasedPath = path.lowercased()
        return traeCNBundlePathMarkers.contains { lowercasedPath.contains($0) }
    }

    /// The MiMo Code CLI binary, however it was installed: the curl installer
    /// writes `~/.mimocode/bin/mimo`; npm's `@mimo-ai/cli` keeps the real
    /// binary at `bin/.mimocode` (its `bin/mimo` is a Node launcher, so the
    /// process is `node`) or runs `@mimo-ai/mimocode-<os>-<arch>/bin/mimo`.
    ///
    /// Deliberately not the Xiaomi MiMo desktop app: it runs the same engine
    /// inside its Electron main process and has an integrated terminal, so
    /// claiming its bundle here would pin any agent started in that terminal
    /// on MiMo during ancestry inference. The desktop reports itself through
    /// the plugin's `_source` instead.
    public static func isMimoCLIPath(_ path: String) -> Bool {
        let lowercasedPath = path.lowercased()
        let basename = (lowercasedPath as NSString).lastPathComponent
        return basename == "mimo"
            || (basename == ".mimocode" && lowercasedPath.contains("/@mimo-ai/cli/"))
            || lowercasedPath.contains("/@mimo-ai/mimocode-")
    }

    /// Lowercased bundle markers of the Xiaomi MiMo desktop app: the mainland
    /// edition (`Xiaomi MiMo.app`, com.xiaomi.mimo.desktop) and the overseas
    /// one (`Xiaomi MiMo AI.app`, com.xiaomi.mimo.desktop-ai). Read from the
    /// 26.929 builds' Info.plist and product table.
    public static let mimoDesktopBundlePathMarkers = [
        "/xiaomi mimo.app/contents/",
        "/xiaomi mimo ai.app/contents/",
    ]

    /// Where Qwen Code's standalone installer puts it (~/.local/lib/qwen-code,
    /// with its own Node in node/bin) and where Qwen Code Desktop bundles it.
    public static let qwenStandaloneInstallMarker = "/lib/qwen-code/"
    public static let qwenDesktopRuntimeMarker = "/qwen code desktop.app/contents/resources/runtime/qwen-code/"

    public static func isMimoDesktopBundlePath(_ path: String) -> Bool {
        let lowercasedPath = path.lowercased()
        return mimoDesktopBundlePathMarkers.contains { lowercasedPath.contains($0) }
    }

    public static func sourceMatchesExecutablePath(_ path: String, source: String?) -> Bool {
        guard let normalizedSource = SessionSnapshot.normalizedSupportedSource(source) else { return false }
        let lowercasedPath = path.lowercased()

        switch normalizedSource {
        case "traecn":
            // Trae CN runs hooks through `bash -c`, so the bridge's own parent
            // is a throwaway shell. Matching the bundle lets `_ppid` resolve to
            // the long-lived Trae CN process instead; tracking the shell would
            // idle or drop the card as soon as each hook returns.
            return isTraeCNBundlePath(lowercasedPath)
        case "traecli":
            // TRAE CLI 1.0 is `~/.local/share/trae-cli/trae-cli` (install.sh);
            // TRAE CLI 2.0 runs `traex` from ~/.local/share/traecli/releases/<v>/
            // (install_v2.sh). Both link `traecli` / `coco` to it, and the
            // process carries the file's own name, not the link's. Matched by
            // name, not by directory: 2.0 keeps its `rg` under the same root.
            return lowercasedPath.hasSuffix("/coco")
                || lowercasedPath.hasSuffix("/traecli")
                || lowercasedPath.hasSuffix("/trae-cli")
                || lowercasedPath.hasSuffix("/traex")
                || lowercasedPath.contains("/coco ")
                || lowercasedPath.contains("/traecli ")
                || lowercasedPath.contains("/trae-cli ")
                || lowercasedPath.contains("/traex ")
        case "codybuddycn":
            // CodeBuddy CN's IDE (`CodeBuddy CN.app`, main binary `Electron`,
            // helpers `CodeBuddy CN Helper …`). The generic `/codybuddycn` rule
            // matched nothing, so its cards tracked the hook's throwaway shell.
            // Not the international `CodeBuddy.app`.
            return lowercasedPath.contains("/codebuddy cn.app/contents/")
                || lowercasedPath.contains("/codebuddycn.app/contents/")
        case "codex":
            return lowercasedPath.hasSuffix("/codex") || lowercasedPath.contains("/codex ")
        case "claude":
            // The native installer (Claude Code's default) runs the binary
            // named by its version: ~/.local/share/claude/versions/2.1.294.
            return lowercasedPath.hasSuffix("/claude") || lowercasedPath.contains("/claude ")
                || lowercasedPath.contains("/.local/share/claude/versions/")
        case "dsh":
            // DeepSeek Harness CLI ships a `dsh` binary. It has no shell hooks —
            // the dsh-island plugin forwards events over the socket directly.
            return lowercasedPath.hasSuffix("/dsh") || lowercasedPath.contains("/dsh ")
        case "qwen":
            // The standalone install and the desktop app's copy run on Node of
            // their own, so the process is that `node`, inside the install.
            return lowercasedPath.hasSuffix("/qwen")
                || lowercasedPath.hasSuffix("/qwen-code")
                || lowercasedPath.contains("/qwen ")
                || lowercasedPath.contains("/qwen-code ")
                || lowercasedPath.contains(qwenStandaloneInstallMarker)
                || lowercasedPath.contains(qwenDesktopRuntimeMarker)
        case "gemini":
            return lowercasedPath.hasSuffix("/gemini") || lowercasedPath.contains("/gemini ")
        case "grok":
            // Managed Grok installs execute the versioned binary directly from
            // $GROK_HOME/downloads (e.g. grok-0.2.106-macos-aarch64), while
            // package-manager installs may expose a plain `.../bin/grok`.
            let basename = (lowercasedPath as NSString).lastPathComponent
            let inGrokDownloads = lowercasedPath.contains("/.grok/downloads/")
                || lowercasedPath.contains("/grok/downloads/")
            return basename == "grok"
                || (basename.hasPrefix("grok-") && inGrokDownloads)
                // Grok Build 2.0's unified build (2026-11-30) is one binary,
                // $GROK_HOME/downloads/agent-host-<version>-<platform>; grok,
                // agent and cursor-agent are links to it, so the process runs
                // under that name whichever link started it.
                || ((basename == "agent-host" || basename.hasPrefix("agent-host-"))
                    && (inGrokDownloads || lowercasedPath.contains("/.grok/bin/")
                        || isUnderGrokHomeDownloads(lowercasedPath)))
                // Homebrew's grok-build cask runs the versioned binary from
                // its Caskroom: Caskroom/grok-build/<v>/grok-<v>-<os>-<arch>.
                || lowercasedPath.contains("/caskroom/grok-build/")
                || lowercasedPath.contains("/caskroom/grok-build@")
        case "cursor":
            // Cursor's app installs as Grok Build.app since 2026-11-30. Its
            // executable is still `Cursor` (3.32.25); the bundle keeps it
            // matched should that change too.
            return lowercasedPath.contains("/cursor")
                || lowercasedPath.contains("/grok build.app/contents/")
        case "cursor-cli":
            // Cursor's CLI agent installs to ~/.local/share/cursor-agent/versions/<v>/cursor-agent
            // and is also referenced by /cursor-agent/index.js when invoked via Node.
            return lowercasedPath.contains("/cursor-agent")
        case "qoder-cli":
            // npm @qoder-ai/qodercli installs as `qodercli` in PATH (Homebrew/npm-global).
            // The China build ships as a SEPARATE binary named `qoderclicn`, rooted at
            // ~/.qoder-cn instead of ~/.qoder, and its managed install execs a versioned
            // file (`qoderclicn-1.1.5`) rather than a bare name — so match the prefix,
            // not just the exact basename (#289).
            let basename = (lowercasedPath as NSString).lastPathComponent
            return lowercasedPath.hasSuffix("/qodercli")
                || lowercasedPath.contains("/qodercli ")
                || lowercasedPath.contains("/@qoder-ai/qodercli")
                || basename == "qoderclicn"
                || basename.hasPrefix("qoderclicn-")
                || lowercasedPath.contains("/qoderclicn/")
                || lowercasedPath.contains("/.qoder-cn/")
        case "google-antigravity":
            return lowercasedPath.hasSuffix("/agy")
                || lowercasedPath.contains("/agy ")
                || lowercasedPath.contains("/google-antigravity")
        case "minimax":
            // MiniMax Code is `mcode` (npm @minimax-ai/code). The Node
            // runtime renames the process title to `minimax-code`, so the
            // renamed spelling shows up in argv where other CLIs carry their
            // launch path; the npm layout covers launches that keep the
            // original script path.
            let basename = (lowercasedPath as NSString).lastPathComponent
            return basename == "mcode"
                || basename == "minimax-code"
                || lowercasedPath.contains("/@minimax-ai/code/")
        case "mimo":
            return isMimoCLIPath(lowercasedPath)
        case "stepfun":
            // Step Code: the CLI is `~/.stepcode/bin/step` (its install.sh),
            // the desktop app `StepCode.app`. Not the rest of ~/.stepcode:
            // its agent/bin holds the rg and fd the agent runs. The generic
            // `/stepfun` rule is the old StepFun entry's.
            return lowercasedPath.contains("/stepcode.app/contents/")
                || lowercasedPath.hasSuffix("/.stepcode/bin/step")
                || lowercasedPath.contains("/.stepcode/bin/step ")
                || lowercasedPath.contains("/stepfun")
        case "pi":
            // pi and Oh My Pi by name: as a substring, "/pi" is also pinentry,
            // pip, pico, and every program under a home folder like /Users/pierre.
            let basename = (lowercasedPath as NSString).lastPathComponent
            return basename == "pi" || basename == "omp" || lowercasedPath.contains("/pi-coding-agent/")
        default:
            return lowercasedPath.contains("/\(normalizedSource)")
        }
    }

    /// A `GROK_HOME` other than `~/.grok` (`~/.grok-work`, say) holds its
    /// own `downloads/`: a directory whose name starts with `.grok` or `grok`.
    static func isUnderGrokHomeDownloads(_ lowercasedPath: String) -> Bool {
        let components = lowercasedPath.split(separator: "/")
        guard let index = components.lastIndex(of: "downloads"), index > 0 else { return false }
        let home = components[index - 1]
        return home.hasPrefix(".grok") || home.hasPrefix("grok")
    }

    /// A Grok binary started for Grok's background service rather than for a
    /// session (Grok Build 2.0.9's help): `agent-host run`, the service
    /// itself from its bundle, and `agent-host warm`, the compile cache the
    /// installer writes; the hook service the service starts over stdio,
    /// `host-server` (`host stdio`); the shared leader that manages the
    /// service (`leader …`, `agent leader`); the shared workspace and
    /// Cursor's private worker (`workspace`, `worker`, `cursor-worker`).
    /// The unified binary under its own name takes `warm` and `run`
    /// directly. None of them runs a session: matched by cwd one would claim
    /// a session's card, and the long-lived ones outlive the TUI that started
    /// them, so once launchd adopted one the orphan sweep would SIGTERM it.
    public static func isGrokBackgroundInvocation(_ arguments: [String]) -> Bool {
        guard let program = arguments.first else { return false }
        let rest = arguments.dropFirst().map { $0.lowercased() }
        guard let first = rest.first else { return false }
        if (program as NSString).lastPathComponent.lowercased().hasPrefix("agent-host"),
           first == "warm" || first == "run" {
            return true
        }
        if grokBackgroundSubcommands.contains(first) { return true }
        return first == "agent" && rest.dropFirst().first == "leader"
    }

    static let grokBackgroundSubcommands: Set<String> = [
        "agent-host", "host-server", "host", "leader", "workspace", "worker", "cursor-worker",
    ]

    /// Grok Build 2.0's background service runs on node by default, unpacked
    /// with its scripts under the Grok home's `runtime/` folder
    /// (`~/.grok/runtime/…/node/bin/node`).
    public static func isGrokRuntimePath(_ path: String) -> Bool {
        let components = path.lowercased().split(separator: "/")
        return components.indices.dropFirst().contains { index in
            components[index] == "runtime"
                && (components[index - 1].hasPrefix(".grok") || components[index - 1].hasPrefix("grok"))
        }
    }

    /// The service's own script, wherever its runtime was unpacked
    /// (`…/host-dist/bin/xai-grok-agent-host.cjs`) and whatever runs it:
    /// node by default, but Grok 2.0.9 also reads GROK_AGENT_HOST_DENO and
    /// GROK_AGENT_HOST_BACKEND.
    public static func isGrokServiceArguments(_ arguments: [String]) -> Bool {
        arguments.contains { $0.lowercased().contains("xai-grok-agent-host") }
    }

    /// The Grok session's process for a hook, from its ancestry (nearest
    /// first): a Grok TUI that runs its hooks itself, as Grok did before 2.0.
    /// Nil when the hook ran in Grok Build 2.0's background service, which
    /// runs every session's agent and hooks — a process under its runtime
    /// folder or running its script, on whichever interpreter, or a Grok
    /// binary in a background role (`isGrokBackgroundInvocation`) — or when
    /// no Grok process is above it. The service is no session's process: it
    /// serves them all and outlives the TUI that started it, and above it is
    /// only that first TUI.
    public static func grokSessionPID(ancestry: [HookIntake.Ancestor]) -> Int32? {
        for ancestor in ancestry {
            let path = ancestor.executablePath ?? ""
            if isGrokRuntimePath(path) { return nil }
            if sourceMatchesExecutablePath(path, source: "grok") {
                return isGrokBackgroundInvocation(ancestor.arguments()) ? nil : ancestor.pid
            }
            if isGrokServiceArguments(ancestor.arguments()) { return nil }
        }
        return nil
    }

    /// When the caller passed `--source cursor` or `--source qoder` but the
    /// process ancestry actually came from the CLI agent rather than the
    /// desktop IDE (both write to the same hooks file — see issue #134),
    /// promote the source to its `-cli` variant so CodeIsland renders it
    /// as "Cursor CLI" / "Qoder CLI" and routes terminal jumps correctly.
    public static func cliVariantOverride(
        declaredSource: String?,
        ancestry: [(pid: Int32, executablePath: String?)]
    ) -> String? {
        guard let normalized = SessionSnapshot.normalizedSupportedSource(declaredSource) else {
            return nil
        }
        switch normalized {
        case "cursor":
            if ancestry.contains(where: { sourceMatchesExecutablePath($0.executablePath ?? "", source: "cursor-cli") }) {
                return "cursor-cli"
            }
        case "qoder":
            if ancestry.contains(where: { sourceMatchesExecutablePath($0.executablePath ?? "", source: "qoder-cli") }) {
                return "qoder-cli"
            }
        default:
            break
        }
        return nil
    }

    /// CodeBuddy CN's IDE runs the same agent as CodeBuddy and fires the hooks
    /// in ~/.codebuddy/settings.json, which say `--source codebuddy`: its own
    /// `~/.codebuddycn` holds no hooks. The hook process inherits the IDE's
    /// bundle id, which is all that tells the editions apart.
    public static func editionOverride(source: String?, hostBundle: String?) -> String? {
        guard SessionSnapshot.normalizedSupportedSource(source) == "codebuddy",
              let hostBundle,
              SessionSnapshot.sourceForAppBundleId(hostBundle) == "codybuddycn" else { return nil }
        return "codybuddycn"
    }

    /// Qoder CN's IDE and desktop app fire the hooks in ~/.qoder-cn, which
    /// report `qoder-cli` as the Qoder CN CLI's own do, and a CLI run in the
    /// IDE's integrated terminal inherits the IDE's bundle id: only the
    /// ancestry tells the IDE's agent from a CLI in its terminal. Walking up
    /// from the hook, a Qoder CLI reached before any app's process is such a
    /// CLI, and its card stays a CLI card in that terminal, as the
    /// international Qoder's CLI is told from its IDE (`cliVariantOverride`).
    public static func isCLIInAppTerminal(
        source: String?,
        hostBundle: String?,
        ancestry: [HookIntake.Ancestor]
    ) -> Bool {
        guard SessionSnapshot.normalizedSupportedSource(source) == "qoder-cli",
              let hostBundle,
              SessionSnapshot.sourceForAppBundleId(hostBundle) == "qoder-cli" else { return false }
        for ancestor in ancestry {
            if let path = ancestor.executablePath?.lowercased(), path.contains(".app/contents/") {
                return false
            }
            if isQoderCLIProcess(executablePath: ancestor.executablePath, arguments: ancestor.arguments) {
                return true
            }
        }
        return false
    }

    /// A Qoder CLI: the international `qodercli` or the China `qoderclicn`,
    /// a native build (versioned files under ~/.qoder/bin, ~/.qoder-cn/bin) or
    /// the npm package Node runs, named by its script or by the command it was
    /// started through (`qodercn` is the China package's other command).
    static func isQoderCLIProcess(executablePath: String?, arguments: () -> [String]) -> Bool {
        if let executablePath, isQoderCLIPath(executablePath) { return true }
        return arguments().dropFirst().contains(where: isQoderCLIPath)
    }

    private static func isQoderCLIPath(_ path: String) -> Bool {
        let lowercasedPath = path.lowercased()
        let name = (lowercasedPath as NSString).lastPathComponent
        return name == "qodercli" || name == "qoderclicn" || name == "qodercn"
            || name.hasPrefix("qodercli-") || name.hasPrefix("qoderclicn-")
            || lowercasedPath.contains("/@qoder-ai/qodercli/")
            || lowercasedPath.contains("/@qodercn-ai/qoderclicn/")
    }

    /// The source the bridge stamps on an event, and whether it came through
    /// another agent's hook (`_via_plugin`).
    ///
    /// Declared = `--source`, or — for a direct plugin (OpenCode, MiMo Code,
    /// Pi / OMP, OpenClaw) piping its own blocking request in without the flag
    /// — the supported `_source` already in its payload. Only an undeclared
    /// event is attributed by ancestry and marked as proxied. Treating a
    /// plugin's own request as proxied let ancestry relabel it, and handed its
    /// approval to Agent Sub-Sessions, whose "hide" mode answers `_via_plugin`
    /// permission requests with an automatic allow.
    ///
    /// The one hook installed without `--source` is Claude Code's
    /// (`codeisland-hook.sh`, so that another agent firing it — omo — is still
    /// inferred). When the ancestry says Claude, it is Claude's own hook, not
    /// a proxy: otherwise "hide" would auto-allow and hide every Claude Code
    /// session whose binary ends in `/claude` (Homebrew cask, Claude Desktop).
    ///
    /// Cursor runs that hook too, as one of the Claude Code hooks it imports,
    /// and hands it its own payload (`cursorPayload`, see ``CursorHookPayload``).
    /// That is Cursor's event, declared the way its `--source cursor` hooks
    /// are: its processes are never inferred (#220), so it used to fall to the
    /// app's default and show as Claude (#377).
    public static func bridgeSource(
        sourceTag: String?,
        payloadSource: String?,
        cursorPayload: Bool = false,
        hostBundle: String? = nil,
        ancestry: [(pid: Int32, executablePath: String?)]
    ) -> (source: String?, viaPlugin: Bool) {
        let declared = sourceTag
            ?? SessionSnapshot.normalizedSupportedSource(payloadSource)
            ?? (cursorPayload ? CursorHookPayload.source : nil)
        let inferred = declared ?? inferSource(ancestry: ancestry)
        let variant = cliVariantOverride(declaredSource: inferred, ancestry: ancestry) ?? inferred
        let effective = editionOverride(source: variant, hostBundle: hostBundle) ?? variant
        let viaPlugin = declared == nil && effective != nil && effective != "claude"
        return (effective, viaPlugin)
    }

    public static func resolvedTrackedPID(
        immediateParentPID: Int32,
        source: String?,
        ancestry: [(pid: Int32, executablePath: String?)]
    ) -> Int32 {
        guard immediateParentPID > 0 else { return immediateParentPID }

        if let directMatch = ancestry.first(where: {
            sourceMatchesExecutablePath($0.executablePath ?? "", source: source)
        }) {
            return directMatch.pid
        }

        return immediateParentPID
    }

    /// Stable per-session PID for fallback session_id generation. Walks the
    /// ancestry from root downward and picks the *highest* binary matching
    /// the source, so sub-agent processes spawned by the same parent CLI
    /// (e.g. Cursor IDE running multiple parallel agent subprocesses, #148)
    /// collapse onto a single session card instead of fanning out into one
    /// card per sub-agent ppid.
    ///
    /// Falls back to `immediateParentPID` when no source-matching binary is
    /// in the ancestry — preserves prior behavior for everything else.
    public static func resolvedSessionPID(
        immediateParentPID: Int32,
        source: String?,
        ancestry: [(pid: Int32, executablePath: String?)]
    ) -> Int32 {
        guard immediateParentPID > 0 else { return immediateParentPID }

        if let rootMatch = ancestry.last(where: {
            sourceMatchesExecutablePath($0.executablePath ?? "", source: source)
        }) {
            return rootMatch.pid
        }

        return immediateParentPID
    }

    /// TRAE CLI 2.0 runs its `traex` as a server too: the per-user daemon
    /// (`traex app-server daemon …`, its records under
    /// ~/.trae/cli/app-server-daemon) and the `traex app-server` other apps
    /// start. The daemon can run conversations from several terminals at once,
    /// so their hooks can fire from it, and it outlives the TUI that started
    /// it: a `traex` with an `app-server` argument is never one session's
    /// process. Any position counts; a TUI misread as one only goes untracked.
    ///
    /// The subcommand has that one spelling: Codex's CLI, which traex derives
    /// from, gives it no alias, and Codex's daemon starts its server as
    /// `app-server --listen unix://`. Any other word is a prompt to the TUI.
    public static func isTraeCliAppServer(arguments: [String]) -> Bool {
        arguments.dropFirst().contains("app-server")
    }

    /// The bundle id of ChatGPT's helper apps: in ChatGPT 26.1120
    /// `Codex (Aperitif).app`, `Codex (Service).app` and both GPU helpers
    /// declare it. A Codex hook that inherited it is no terminal's, so its
    /// ancestry decides whether it belongs to Desktop.
    public static let codexHelperBundleIdentifier = "com.openai.codex.helper"

    /// `_term_bundle` for a Codex hook that reached the bridge without the Desktop app's bundle.
    /// ChatGPT starts Codex Desktop's app-server
    /// (`ChatGPT.app/Contents/Resources/codex-cli/CodexCLI.app/Contents/MacOS/codex`)
    /// without `__CFBundleIdentifier`, so its hooks were keyed as a CLI
    /// thread next to the `codexapp:` card discovery makes for the same thread.
    ///
    /// The binary cannot tell: it also runs Codex CLI from a terminal (ChatGPT's
    /// `codex-cli/bin/codex` launcher) and the app-server Claude Code's Codex
    /// plugin starts (#368), and its own outermost `.app` is ChatGPT.app every
    /// time. So the nearest Codex process must run the `app-server` subcommand,
    /// and its direct parent must be the app itself; `exec codex` in ChatGPT's
    /// own terminal also leaves ChatGPT as the parent.
    /// Bundled tool hosts share that outer bundle ID, so the parent must also
    /// be the app itself (see ``isCodexDesktopHost(_:appPath:)``).
    public static func codexDesktopTermBundle(ancestry: [ProcessAncestor]) -> String? {
        guard let codexIndex = ancestry.firstIndex(where: {
            sourceMatchesExecutablePath($0.executablePath ?? "", source: "codex")
        }), isCodexAppServerInvocation(ancestry[codexIndex].arguments),
              codexIndex + 1 < ancestry.count,
              ancestry[codexIndex + 1].bundleIdentifier == "com.openai.codex",
              let parentPath = ancestry[codexIndex + 1].executablePath,
              let appPath = HostHarnessResolver.outermostAppBundlePath(forExecutable: parentPath),
              isCodexDesktopHost(ancestry[codexIndex + 1], appPath: appPath) else {
            return nil
        }
        return "com.openai.codex"
    }

    /// Whether the app-server's parent is ChatGPT itself rather than a tool it
    /// bundles (`Contents/Resources/cua_node/bin/node_repl`). Older builds start
    /// the app-server from the main executable in `Contents/MacOS`; newer ones
    /// (ChatGPT 26.1117) start it from a Node-service utility process: a helper
    /// app inside the app's own `Contents/Frameworks`, run with
    /// `--type=utility --utility-sub-type=node.mojom.NodeService`.
    ///
    /// Only those arguments mark the helper, not its name or place. ChatGPT
    /// 26.1120 runs it as `Codex Framework.framework/Versions/<v>/Helpers/
    /// Codex (Aperitif).app` because Chromium 157 turned on its AperitifHelpers
    /// feature; with the feature off the same process runs from the helpers'
    /// pre-157 names, and an Electron build keeps its helpers directly in
    /// `Contents/Frameworks` (`Codex Helper.app`).
    static func isCodexDesktopHost(_ parent: ProcessAncestor, appPath: String) -> Bool {
        guard let parentPath = parent.executablePath else { return false }
        let parentDirectory = URL(fileURLWithPath: parentPath).standardizedFileURL.deletingLastPathComponent().path
        let app = URL(fileURLWithPath: appPath).standardizedFileURL
        if parentDirectory == app.appendingPathComponent("Contents/MacOS").path {
            return true
        }
        let frameworks = app.appendingPathComponent("Contents/Frameworks").path + "/"
        return parentDirectory.hasPrefix(frameworks)
            && parentDirectory.hasSuffix(".app/Contents/MacOS")
            && parent.arguments.contains("--type=utility")
            && parent.arguments.contains("--utility-sub-type=node.mojom.NodeService")
    }

    /// Desktop runs `codex [-c key=value]… app-server …`. Anything else ahead
    /// of `app-server` (`exec`, `--`, another option) means it is a prompt or
    /// an option value, not the subcommand. argv[0] must be `codex` too: an
    /// empty one is dropped by ProcArgsParser and shifts the rest left.
    static func isCodexAppServerInvocation(_ arguments: [String]) -> Bool {
        codexSubcommand(arguments) == "app-server"
    }

    /// The first word after `codex [-c key=value]…`, or nil when argv[0] is
    /// not `codex` or that word is an option. A bare prompt reads as one too,
    /// so callers only compare it against known subcommand names.
    static func codexSubcommand(_ arguments: [String]) -> String? {
        guard let program = arguments.first, (program as NSString).lastPathComponent == "codex" else {
            return nil
        }
        var index = 1
        while index < arguments.count, arguments[index] == "-c" || arguments[index] == "--config" {
            index += 2
        }
        guard index < arguments.count, !arguments[index].hasPrefix("-") else { return nil }
        return arguments[index]
    }

    /// Codex's app-server daemon, the shared background server Codex CLI's
    /// TUI runs its threads in by default since 0.157 (`daemon_auto_start`):
    /// the first TUI starts it, detached, from the package under
    /// `~/.codex/packages/app-server-daemon` as `codex app-server --listen
    /// unix:// [--remote-control] --analytics-default-enabled [-c …]
    /// [--managed-daemon]`, and every TUI connects to it. Any app-server a
    /// user puts on a socket (`unix://PATH`, `ws://IP:PORT`) serves whoever
    /// connects as well. It runs every client's threads and fires their
    /// hooks, and it outlives the TUI that started it: it is never one
    /// session's process. An app-server on stdio, the default, has the one
    /// client that started it: Codex Desktop, an IDE, Claude Code's Codex
    /// plugin.
    public static func isCodexAppServerDaemon(arguments: [String]) -> Bool {
        guard isCodexAppServerInvocation(arguments) else { return false }
        for (index, argument) in arguments.enumerated() {
            if argument == "--managed-daemon" || argument == "--remote-control" { return true }
            let listen: String?
            if argument == "--listen" {
                listen = arguments.indices.contains(index + 1) ? arguments[index + 1] : nil
            } else if argument.hasPrefix("--listen=") {
                listen = String(argument.dropFirst("--listen=".count))
            } else {
                listen = nil
            }
            if let listen, !listen.lowercased().hasPrefix("stdio") { return true }
        }
        return false
    }

    /// Subcommands that never write a rollout. ChatGPT keeps `exec-server`
    /// (cloud environments) running next to Desktop's app-server, from its
    /// Resources directory.
    static let codexNonSessionSubcommands: Set<String> = [
        "exec-server", "login", "logout", "completion", "sandbox", "debug",
        "apply", "cloud", "features", "mcp", "responses-api-proxy", "stdio-to-uds",
    ]

    /// What a process running ChatGPT's bundled Codex binary is to session
    /// discovery, from its argv and its parent (`ancestry[0]` is the Codex
    /// process). The same file runs Desktop's app-server, which hosts every
    /// Desktop thread; ChatGPT's helpers and an app-server daemon
    /// (``isCodexAppServerDaemon(arguments:)``), which host no thread of
    /// their own and must not claim rollouts by cwd; and everything else (a
    /// terminal TUI, `exec`, the app-server Claude Code's Codex plugin
    /// starts), which owns its own.
    public static func codexBundledProcessRole(ancestry: [ProcessAncestor]) -> CodexProcessRole? {
        guard let process = ancestry.first else { return nil }
        if codexDesktopTermBundle(ancestry: ancestry) != nil {
            return .desktopHost
        }
        if let subcommand = codexSubcommand(process.arguments),
           codexNonSessionSubcommands.contains(subcommand) {
            return nil
        }
        if isCodexAppServerDaemon(arguments: process.arguments) {
            return nil
        }
        return .session
    }

    /// What a `codex` that is never a thread's terminal side runs, besides
    /// ``codexNonSessionSubcommands``: every app-server (the daemon, and the
    /// one on stdio an IDE starts in the same folder), and the rest of Codex
    /// 0.173's commands that run no thread of their own (`Subcommand` in
    /// codex-rs/cli/src/main.rs; `a` and `cloud-tasks` are aliases,
    /// `mcp-server` an older release's).
    static let codexNonClientSubcommands: Set<String> = codexNonSessionSubcommands.union([
        "app-server", "a", "app", "archive", "cloud-tasks", "delete", "doctor",
        "execpolicy", "git-credential", "mcp-server", "migrate-nfs-db",
        "migrate-rollouts", "plugin", "queue", "remote-control", "tcp-tunnel",
        "unarchive", "update",
    ])

    /// A `codex` that can be the terminal side of a thread the app-server
    /// daemon runs (``isCodexAppServerDaemon(arguments:)``): the TUI
    /// (`codex`, `codex "a prompt"`, `resume`, `fork`, `agents`), `exec`
    /// or `review`. The daemon's hooks name no process, so this is what a
    /// card of theirs looks for in its folder. Run as `codex`: for tool
    /// calls, in the thread's folder, Codex runs its own binary as
    /// `apply_patch` (argv[0]) and as `--codex-run-as-…` helpers (argv[1];
    /// codex-rs/arg0, rust-v0.173.0).
    public static func isCodexThreadClient(executablePath: String, arguments: [String]) -> Bool {
        guard sourceMatchesExecutablePath(executablePath, source: "codex"),
              let program = arguments.first,
              (program as NSString).lastPathComponent == "codex" else { return false }
        if arguments.count > 1, arguments[1].hasPrefix("--codex-run-as-") { return false }
        if runsCodexServer(arguments) { return false }
        guard let subcommand = codexSubcommand(arguments) else { return true }
        return !codexNonClientSubcommands.contains(subcommand)
    }

    /// The servers a `codex` can run, each never a thread's terminal side.
    static let codexServerSubcommands: Set<String> = ["app-server", "mcp-server", "exec-server"]

    /// Whether a `codex` runs one of ``codexServerSubcommands``, named
    /// anywhere before `--`. ``codexSubcommand(_:)`` reads past `-c` pairs
    /// only, so any other option in front hides it: `--profile p
    /// app-server`, `-m o3 mcp-server`, `--config=k=v exec-server`. Telling
    /// an option's value from a subcommand needs Codex's whole option table;
    /// only `-C`/`--cd`'s, a folder that can bear such a name, is read past.
    static func runsCodexServer(_ arguments: [String]) -> Bool {
        var index = 1
        while index < arguments.count, arguments[index] != "--" {
            let argument = arguments[index]
            if codexServerSubcommands.contains(argument) { return true }
            index += argument == "-C" || argument == "--cd" ? 2 : 1
        }
        return false
    }

    /// The folder a `codex` launched in `launchFolder` runs its thread in,
    /// as Codex 0.173 resolves it (core/src/config/mod.rs): `-C`/`--cd DIR`,
    /// against the launch folder when relative, made lexically normal
    /// (utils/absolute-path/src/absolutize.rs); otherwise the launch folder,
    /// as Codex never changes its own. Nil for `--worktree`: the thread runs
    /// in a new managed worktree that no argument names. Not seen here: a
    /// thread moved by `/cd` or `/worktree`, or a resume that goes back to
    /// the session's own folder.
    public static func codexThreadFolder(arguments: [String], launchFolder: String) -> String? {
        var folder: String?
        var index = 1
        while index < arguments.count, arguments[index] != "--" {
            let argument = arguments[index]
            index += 1
            if argument == "--worktree" { return nil }
            if argument == "-C" || argument == "--cd" {
                if index < arguments.count { folder = arguments[index] }
                index += 1
            } else if argument.hasPrefix("--cd=") {
                folder = String(argument.dropFirst("--cd=".count))
            } else if argument.hasPrefix("-C=") {
                folder = String(argument.dropFirst("-C=".count))
            } else if argument.hasPrefix("-C") {
                folder = String(argument.dropFirst("-C".count))
            }
        }
        guard let folder else { return launchFolder }
        var components: [Substring] = []
        for component in (folder.hasPrefix("/") ? folder : launchFolder + "/" + folder).split(separator: "/") {
            if component == "." { continue }
            if component == ".." {
                if !components.isEmpty { components.removeLast() }
                continue
            }
            components.append(component)
        }
        return "/" + components.joined(separator: "/")
    }

    /// Walk the process ancestry and return the first known CLI source whose binary
    /// appears along the chain. Used when a hook event reaches the bridge without a
    /// `--source` tag (e.g. omo plugin firing Claude hooks from inside OpenCode), so
    /// we can recover the real source instead of letting the event default to Claude.
    public static func inferSource(ancestry: [(pid: Int32, executablePath: String?)]) -> String? {
        // Try `-cli` variants first so `cursor-agent` doesn't get mis-attributed
        // to the desktop `cursor` source (see issue #134).
        //
        // Exclude desktop-IDE *host* sources entirely: their GUI host/helper
        // processes appear in the ancestry of any CLI run from the IDE's
        // integrated terminal and would be greedily matched by the loose
        // `/<source>` substring rule, mis-attributing e.g. Claude Code run in
        // Cursor's terminal to "cursor". Desktop IDEs always report themselves
        // via `--source`, so they never need ancestry inference. (#220)
        let all = SessionSnapshot.supportedSources.subtracting(SessionSnapshot.ideHostSources)
        let cliFirst = all.filter { $0.hasSuffix("-cli") }.sorted()
            + all.filter { !$0.hasSuffix("-cli") }.sorted()
        for entry in ancestry {
            guard let path = entry.executablePath, !path.isEmpty else { continue }
            for source in cliFirst {
                if sourceMatchesExecutablePath(path, source: source) {
                    return source
                }
            }
        }
        return nil
    }
}

public enum AgentStatus: Sendable, Equatable {
    case idle
    case processing
    case running
    case waitingApproval
    case waitingQuestion
}

/// Stable activity groups used for compact status text. The raw tool name stays
/// on ``HookEvent`` for permission routing and provider-specific behavior.
public enum ToolActivityCategory: String, Sendable {
    case reading
    case searching
    case editing
    case shell
    case browser
    case mcp
    case delegation
    case question
    case other
}

public struct HookEvent {
    public let eventName: String
    public let sessionId: String?
    public let toolName: String?
    public let toolUseId: String?
    public let agentId: String?
    public let toolInput: [String: Any]?
    public let rawJSON: [String: Any]  // Full payload for event-specific fields

    public init?(from data: Data) {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return nil
        }
        self.init(json: json)
    }

    /// A hook from its payload already parsed (HookServer parses one once to
    /// route it under Agent Sub-Sessions).
    public init?(json: [String: Any]) {
        guard let eventName = HookEvent.firstString(in: json, keys: ["hook_event_name", "hookEventName", "event_name", "eventName"]) else {
            return nil
        }
        self.eventName = eventName
        self.sessionId = HookEvent.firstString(in: json, keys: ["session_id", "sessionId"])
            .map { HookEvent.cardSessionId(forRawSessionId: $0, in: json) }
        self.toolName = HookEvent.firstString(in: json, keys: ["tool_name", "toolName", "tool", "name"])
            ?? HookEvent.firstString(inNestedDictionary: json, containerKeys: ["tool", "payload", "data"], keys: ["name", "tool_name", "toolName"])
            ?? HookEvent.firstString(inNestedDictionary: json, containerKeys: ["toolCall"], keys: ["name"])
        // `toolCallId` is ZCode's flat spelling of the same invocation id (its
        // kernel emits {toolCallId, toolName, toolInput} on every tool event).
        // Parsing it keeps zcode permission requests correlated by id so they
        // are never mistaken for orphans and auto-resolved on session activity.
        // `_pi_tool_call_id` is the pi/OMP extension's spelling of the same id.
        self.toolUseId = HookEvent.firstString(
            in: json,
            keys: ["tool_use_id", "toolUseId", "toolCallId", "_pi_tool_call_id"]
        )
            ?? HookEvent.firstString(inNestedDictionary: json, containerKeys: ["tool", "tool_use", "toolUse", "payload", "data"], keys: ["id", "tool_use_id", "toolUseId"])
        self.toolInput = HookEvent.firstDictionary(in: json, keys: ["tool_input", "toolInput", "input", "arguments", "args", "params"])
            ?? HookEvent.firstDictionary(inNestedDictionary: json, containerKeys: ["tool", "payload", "data"], keys: ["input", "tool_input", "toolInput", "arguments", "args", "params"])
            ?? HookEvent.firstDictionary(inNestedDictionary: json, containerKeys: ["toolCall"], keys: ["args"])
        let agentId = HookEvent.agentIdMarksSubagent(source: json["_source"] as? String)
            ? json["agent_id"] as? String
            : nil
        // A MiniMax task whose parent has no card: its hooks name the task
        // both as the session and as the agent. It is the card, not a
        // subagent of itself.
        let isItsOwnSession = agentId != nil
            && agentId == HookEvent.firstString(in: json, keys: ["session_id", "sessionId"])
            && SessionSnapshot.normalizedSupportedSource(json["_source"] as? String) == "minimax"
        self.agentId = isItsOwnSession ? nil : agentId
        self.rawJSON = json
    }

    /// The card a session id from a payload is filed under. Remote hosts get
    /// a namespace of their own, and Codex Desktop hooks, app-server
    /// notifications, rollout discovery and state-DB polling must all address
    /// one `codexapp:` card. The provider's raw id stays in rawJSON for title
    /// lookup and the persisted providerSessionId.
    public static func cardSessionId(forRawSessionId rawSessionId: String, in json: [String: Any]) -> String {
        if let remoteHostId = json["_remote_host_id"] as? String,
           !remoteHostId.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return "remote:\(remoteHostId):\(rawSessionId)"
        }
        if (json["_source"] as? String)?.lowercased() == "codex",
           json["_term_bundle"] as? String == "com.openai.codex" {
            return rawSessionId.hasPrefix("codexapp:")
                ? rawSessionId
                : "codexapp:\(rawSessionId)"
        }
        return rawSessionId
    }

    /// Whether a payload's `agent_id` identifies a subagent working under the
    /// session (Claude Code's contract, which the reducer's subagent routing
    /// is built on).
    ///
    /// TRAE's desktop IDE (Trae / Trae CN) stamps EVERY hook with the id of
    /// the agent running it — the main conversation included — as a common
    /// field next to `agent_type` (docs.trae.cn/enterprise_hook-configuration-reference,
    /// 请求体通用字段). The main agent's id is a stable built-in name such as
    /// `solo_agent` or `builder_v3`, or a custom agent's id, and TraeCode has
    /// no SubagentStart/SubagentStop events. Treated as a subagent, the whole
    /// conversation was parked in `subagents` (SessionStart and prompts never
    /// reached the card) and its first Stop tombstoned the id, so every later
    /// turn was dropped. The raw id stays in `rawJSON`.
    ///
    /// The dsh-island plugin that bridges DeepSeek Harness does the same: it
    /// sends every event of an agent with that agent's id as both `session_id`
    /// and `agent_id`, a subagent's included, which gets a card of its own. Read
    /// as a subagent, a DSH conversation's tool steps and approvals were filed
    /// under a subagent of its own card instead of on the card.
    ///
    /// So does Cline's SDK (the `cline` CLI, the desktop app): every hook
    /// carries the running agent's `agent_id`, the session's own agent's too;
    /// a subagent is the one with a `parent_agent_id`, and HookIntake gives it
    /// a card of its own under the session's (`ClineHookPayload`).
    ///
    /// Kimi Code puts the id of the agent that asked on its approval hooks
    /// (PermissionRequest / PermissionResult), `main` for the conversation
    /// itself; no other Kimi hook carries one, and its subagents report as
    /// SubagentStart / SubagentStop under the session. A prompt waits on the
    /// user whichever agent put it, so it belongs on the card.
    static func agentIdMarksSubagent(source: String?) -> Bool {
        switch SessionSnapshot.normalizedSupportedSource(source) {
        case "trae", "traecn", "dsh", "kimi", "cline": return false
        default: return true
        }
    }

    public var toolDescription: String? {
        if isCodexEvent {
            return codexToolDescription
        }
        if let input = toolInput {
            switch toolName {
            case "Bash", "execute_command", "run_command":
                let desc = HookEvent.normalizedMultilineString(input["description"])
                let cmd = HookEvent.normalizedMultilineString(input["CommandLine"] ?? input["command"])
                if let desc, let cmd {
                    if desc == cmd || desc.contains(cmd) {
                        return desc
                    }
                    return "\(desc)\nCommand:\n\(cmd)"
                }
                if let desc { return desc }
                if let cmd { return cmd }
            case "Read", "read_file", "view_file":
                if let fp = (input["AbsolutePath"] ?? input["file_path"]) as? String {
                    let name = (fp as NSString).lastPathComponent
                    if let start = input["StartLine"] as? Int, let end = input["EndLine"] as? Int {
                        return "\(name):\(start)-\(end)"
                    }
                    if let offset = input["offset"] as? Int {
                        return "\(name):\(offset)"
                    }
                    return name
                }
            case "Edit", "apply_diff", "replace_file_content", "multi_replace_file_content":
                if let fp = (input["TargetFile"] ?? input["file_path"]) as? String {
                    return (fp as NSString).lastPathComponent
                }
            case "Write", "write_to_file":
                if let fp = (input["TargetFile"] ?? input["file_path"]) as? String {
                    return (fp as NSString).lastPathComponent
                }
            case "Grep", "search_files", "grep_search":
                if let pattern = (input["Query"] ?? input["pattern"]) as? String {
                    let path = ((input["SearchPath"] ?? input["path"]) as? String).map { " in \(($0 as NSString).lastPathComponent)" } ?? ""
                    return "\(pattern)\(path)"
                }
            case "Glob":
                if let pattern = input["pattern"] as? String { return pattern }
            case "WebSearch":
                if let query = input["query"] as? String { return query }
            case "WebFetch":
                if let url = input["url"] as? String {
                    // Show domain only
                    if let host = URL(string: url)?.host { return host }
                    return String(url.prefix(40))
                }
            case "Task", "Agent":
                if let desc = input["description"] as? String, !desc.isEmpty { return desc }
                if let prompt = input["prompt"] as? String { return String(prompt.prefix(40)) }
            case "TodoWrite":
                return "Updating tasks"
            default:
                // Generic: try common fields
                if let fp = input["file_path"] as? String { return (fp as NSString).lastPathComponent }
                if let pattern = input["pattern"] as? String { return pattern }
                if let command = input["command"] as? String { return String(command.prefix(60)) }
                if let prompt = input["prompt"] as? String { return String(prompt.prefix(40)) }
            }
        }
        // Fall back to top-level fields
        if let msg = HookEvent.firstString(in: rawJSON, keys: ["message", "text", "summary", "status", "detail", "content"]) {
            return msg
        }
        if let msg = HookEvent.firstString(inNestedDictionary: rawJSON, containerKeys: ["payload", "data"], keys: ["message", "text", "summary", "status", "detail", "content"]) {
            return msg
        }
        if let agentType = rawJSON["agent_type"] as? String { return agentType }
        if let prompt = rawJSON["prompt"] as? String { return String(prompt.prefix(40)) }
        return nil
    }

    /// A concise, provider-neutral label for the current Codex action. Other
    /// providers retain their original tool names to avoid changing established
    /// display, color, permission, or history behavior.
    public var activityLabel: String? {
        guard let toolName else { return nil }
        guard isCodexEvent else { return toolName }

        switch activityCategory {
        case .reading: return "Reading"
        case .searching: return "Searching"
        case .editing: return "Editing"
        case .shell: return "Running command"
        case .browser: return "Using browser"
        case .mcp: return "Calling MCP"
        case .delegation: return "Delegating"
        case .question: return "Asking user"
        case .other: return HookEvent.sanitizedSummary(toolName, limit: 48)
        }
    }

    public var activityCategory: ToolActivityCategory {
        guard isCodexEvent, let rawName = toolName?.lowercased() else { return .other }
        let name = rawName.replacingOccurrences(of: "-", with: "_")

        if name.hasPrefix("mcp__")
            || name.contains("mcp_resource")
            || name == "list_mcp_resources"
            || name == "list_mcp_resource_templates" {
            return .mcp
        }
        if name.contains("spawn_agent")
            || name.contains("send_message")
            || name.contains("followup_task")
            || name.contains("wait_agent")
            || name.contains("subagent")
            || name == "task"
            || name == "agent" {
            return .delegation
        }
        if name.contains("request_user_input") || name.contains("ask_user") {
            return .question
        }
        if name.contains("browser")
            || name.contains("playwright")
            || name.contains("navigate")
            || name == "web_search"
            || name == "web_fetch" {
            return .browser
        }
        if name.contains("apply_patch")
            || name.contains("edit_file")
            || name.contains("write_file")
            || name.contains("delete_file")
            || name.contains("move_file")
            || name.contains("replace_file") {
            return .editing
        }
        if name.contains("grep")
            || name.contains("glob")
            || name.contains("search")
            || name == "find"
            || name.hasPrefix("rg_") {
            return .searching
        }
        if name.contains("read_file")
            || name.contains("view_file")
            || name.contains("view_image")
            || name.contains("list_dir") {
            return .reading
        }
        if name.contains("exec_command")
            || name.contains("write_stdin")
            || name.contains("shell")
            || name == "bash"
            || name == "command"
            || name == "run_command" {
            return .shell
        }
        return .other
    }

    private var isCodexEvent: Bool {
        (rawJSON["_source"] as? String)?.lowercased() == "codex"
    }

    private var codexToolDescription: String? {
        let input = toolInput ?? [:]
        switch activityCategory {
        case .reading, .editing:
            if let path = HookEvent.firstString(
                in: input,
                keys: ["file_path", "path", "filename", "AbsolutePath", "TargetFile"]
            ) {
                return HookEvent.sanitizedFilename(path)
            }
            return activityCategory == .editing ? "Applying changes" : nil
        case .searching:
            guard let query = HookEvent.firstString(in: input, keys: ["query", "pattern", "Query"]) else {
                return nil
            }
            return HookEvent.sanitizedSummary(query, limit: 80)
        case .shell:
            guard let command = HookEvent.firstString(
                in: input,
                keys: ["command", "cmd", "CommandLine"]
            ) else { return nil }
            return HookEvent.sanitizedSummary(command, limit: 120)
        case .browser:
            if let rawURL = HookEvent.firstString(in: input, keys: ["url", "uri"]),
               let host = URL(string: rawURL)?.host,
               !host.isEmpty {
                return host
            }
            if let query = HookEvent.firstString(in: input, keys: ["query", "search_query"]) {
                return HookEvent.sanitizedSummary(query, limit: 72)
            }
            return nil
        case .mcp:
            guard let toolName else { return nil }
            let pieces = toolName.components(separatedBy: "__").filter { !$0.isEmpty }
            if pieces.count >= 3 {
                return HookEvent.sanitizedSummary(pieces.dropFirst().joined(separator: " / "), limit: 72)
            }
            return nil
        case .delegation:
            if let detail = HookEvent.firstString(in: input, keys: ["task_name", "description", "agent_type"]) {
                return HookEvent.sanitizedSummary(detail, limit: 72)
            }
            return nil
        case .question:
            return "Waiting for input"
        case .other:
            if let path = HookEvent.firstString(in: input, keys: ["file_path", "path"]) {
                return HookEvent.sanitizedFilename(path)
            }
            if let detail = HookEvent.firstString(in: input, keys: ["description", "summary"]) {
                return HookEvent.sanitizedSummary(detail, limit: 80)
            }
            return nil
        }
    }

    private static func sanitizedFilename(_ path: String) -> String? {
        let trimmed = path.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        return sanitizedSummary((trimmed as NSString).lastPathComponent, limit: 80)
    }

    /// Credential / home-path redactions applied by ``sanitizedSummary(_:limit:)``,
    /// compiled once — the summary runs on every Codex PreToolUse and approval.
    ///
    /// Keyed shapes only match where the key is plainly a credential slot — a
    /// header, a `--flag`, an assignment, a quoted JSON key, a URL's userinfo
    /// or query — never a bare word followed by a space, so prose like "the
    /// token refresh" or "the auth module" (completion pushes run replies
    /// through here) keeps its words.
    private static let summaryRedactions: [(regex: NSRegularExpression, template: String)] = [
        // scheme://user:password@host — git remotes, database URLs.
        (#"(?i)\b([a-z][a-z0-9+.-]*://)[^\s/@:"']+:[^\s/@"']+@"#, "$1[REDACTED]@"),
        (#"(?i)(authorization\s*[:=]\s*(?:(?:bearer|basic|token|digest|negotiate|bot)\s+)?)([\"']?)[^\"'\s]+"#, "$1[REDACTED]"),
        (#"(?i)((?:aws[-_]?secret[-_]?access[-_]?key|aws[-_]?(?:session|security)[-_]?token|x[-_]amz[-_]security[-_]token)\s*[:=]\s*)([\"']?)[^\"'\s]+"#, "$1[REDACTED]"),
        (#"(?i)((?:x[-_])?(?:api[-_]?key|(?:auth|access|private|refresh|id|bearer|bot|deploy|session)[-_]?token|client[-_]?secret|secret|password|passwd)\s*:\s*)([\"']?)[^\"'\s]+"#, "$1[REDACTED]"),
        // {"api_key": "…"}, {'password': '…'}
        (#"(?i)(["'][a-z0-9_.-]*?(?:api[-_]?key|apikey|token|secret|password|passwd|private[-_]?key|access[-_]?key|credentials?)["']\s*:\s*["'])[^"']*(["'])"#, "$1[REDACTED]$2"),
        // Cookie / Set-Cookie headers carry session credentials whole.
        (#"(?i)((?:set-)?cookie\s*:\s*)[^"'\n]+"#, "$1[REDACTED]"),
        // curl -u user:password, curl -b 'session=…'
        (#"(?i)(\bcurl\b[^|;&]*?\s(?:-u\s*|--user(?:\s+|=)))(["']?)([^\s:"']*):[^\s"']+"#, "$1$2$3:[REDACTED]"),
        (#"(?i)(\bcurl\b[^|;&]*?\s(?:-b|--cookie)(?:\s+|=))(["']?)[^\s"']+"#, "$1$2[REDACTED]"),
        // mysql -phunter2 (a bare -p prompts instead), sshpass -p hunter2
        (#"(\bmysql\w*\b[^|;&]*?\s-p)([^\s"'-][^\s"']*)"#, "$1[REDACTED]"),
        (#"(\bsshpass\b[^|;&]*?\s-p\s*)([^\s"']+)"#, "$1[REDACTED]"),
        (#"(?i)(--(?:api[-_]?key|token|secret|password|passwd|auth|auth[-_]?token|access[-_]?token)(?:\s+|=))([\"']?)[^\s\"']+"#, "$1$2[REDACTED]"),
        // TOKEN=…, DB_PASSWORD=…, password="…"
        (#"(?i)((?:api[-_]?key|apikey|token|secret|password|passwd)=)([\"']?)[^\s\"'&]+"#, "$1$2[REDACTED]"),
        (#"(?i)([?&](?:api[-_]?key|apikey|key|access[-_]?key|secret[-_]?key|token|access[-_]?token|auth[-_]?token|refresh[-_]?token|id[-_]?token|private[-_]?token|secret|client[-_]?secret|signature|sig|sign|password|passwd|auth)=)[^&\s\"'#]+"#, "$1[REDACTED]"),
        (#"\b(?:gh[pousr]_[A-Za-z0-9_]{20,}|github_pat_[A-Za-z0-9_]{20,}|sk-[A-Za-z0-9_-]{20,}|(?:AKIA|ASIA)[A-Z0-9]{16})\b"#, "[REDACTED]"),
        // GitLab, Slack, Google API key / OAuth, npm, Hugging Face, Stripe,
        // SendGrid, PyPI, JWTs.
        (#"\b(?:glpat-[A-Za-z0-9_-]{20,}|xox[abposre]-[A-Za-z0-9-]{10,}|xapp-[A-Za-z0-9-]{10,}|AIza[0-9A-Za-z_-]{35}|ya29\.[A-Za-z0-9_-]{20,}|npm_[A-Za-z0-9]{36}|hf_[A-Za-z0-9]{30,}|[rs]k_(?:live|test)_[A-Za-z0-9]{16,}|SG\.[A-Za-z0-9_-]{16,}\.[A-Za-z0-9_-]{16,}|pypi-[A-Za-z0-9_-]{20,}|eyJ[A-Za-z0-9_-]{8,}\.eyJ[A-Za-z0-9_-]{8,}\.[A-Za-z0-9_-]{8,})"#, "[REDACTED]"),
        // Telegram bot token, bare or in a /bot<token>/ URL path.
        (#"\b(?:bot)?\d{6,12}:[A-Za-z0-9_-]{30,}"#, "[REDACTED]"),
        (#"/(?:Users|home)/[^/\s]+"#, "~"),
        (#"\b[A-Za-z0-9_\-+/=]{48,}\b"#, "[REDACTED]"),
    ].compactMap { pattern, template in
        guard let regex = try? NSRegularExpression(pattern: pattern) else {
            assertionFailure("invalid redaction pattern: \(pattern)")
            return nil
        }
        return (regex, template)
    }

    /// Removes common credential shapes and home-directory usernames before a
    /// bounded detail string reaches the notch, companion payloads, history,
    /// or a phone push (PushMessageFormatter).
    static func sanitizedSummary(_ value: String, limit: Int) -> String? {
        var result = value
            .components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
        guard !result.isEmpty else { return nil }

        for (regex, template) in summaryRedactions {
            let range = NSRange(result.startIndex..., in: result)
            result = regex.stringByReplacingMatches(
                in: result,
                range: range,
                withTemplate: template
            )
        }

        guard result.count > limit, limit > 3 else { return result }
        return String(result.prefix(limit - 3)) + "..."
    }

    private static func normalizedMultilineString(_ value: Any?) -> String? {
        guard let text = value as? String else { return nil }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    private static func firstString(in dict: [String: Any], keys: [String]) -> String? {
        for key in keys {
            if let value = dict[key] as? String {
                let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty { return trimmed }
            }
        }
        return nil
    }

    private static func firstDictionary(in dict: [String: Any], keys: [String]) -> [String: Any]? {
        for key in keys {
            if let value = dict[key] as? [String: Any] { return value }
        }
        return nil
    }

    private static func firstString(
        inNestedDictionary dict: [String: Any],
        containerKeys: [String],
        keys: [String]
    ) -> String? {
        for containerKey in containerKeys {
            if let nested = dict[containerKey] as? [String: Any],
               let value = firstString(in: nested, keys: keys) {
                return value
            }
        }
        return nil
    }

    private static func firstDictionary(
        inNestedDictionary dict: [String: Any],
        containerKeys: [String],
        keys: [String]
    ) -> [String: Any]? {
        for containerKey in containerKeys {
            if let nested = dict[containerKey] as? [String: Any],
               let value = firstDictionary(in: nested, keys: keys) {
                return value
            }
        }
        return nil
    }
}

public struct SubagentState: Equatable, Sendable {
    public let agentId: String
    public let agentType: String
    public var status: AgentStatus = .running
    public var currentTool: String? {
        didSet { if currentTool != oldValue { currentToolUseId = nil } }
    }
    /// As ``SessionSnapshot/currentToolUseId``, for this subagent's tool.
    public var currentToolUseId: String?
    public var toolDescription: String?
    public var startTime: Date = Date()
    public var lastActivity: Date = Date()
    /// The subagent's own model and effort — never copied from the parent,
    /// since a Task routinely runs on a different model than its caller.
    public var model: String?
    public var reasoningEffort: String?
    /// Set when this row is a child session folded into the card (see
    /// ``SubsessionLink``) rather than the agent's own subagent; the child's
    /// later hooks follow it here.
    public var subsessionKind: SubsessionLink.Kind?

    public init(agentId: String, agentType: String) {
        self.agentId = agentId
        self.agentType = agentType
    }

    /// As ``SessionSnapshot/finishesAnotherToolUse(_:)``, for this subagent.
    public func finishesAnotherToolUse(_ event: HookEvent) -> Bool {
        SessionSnapshot.isStep(event, ofAnotherToolUseThan: currentToolUseId, showing: currentTool)
    }
}

public struct ToolHistoryEntry: Equatable, Identifiable, Sendable {
    public let id = UUID()
    public let tool: String
    public let description: String?
    public let timestamp: Date
    public let success: Bool
    public let agentType: String?  // nil = main thread

    public init(tool: String, description: String?, timestamp: Date, success: Bool, agentType: String?) {
        self.tool = tool
        self.description = description
        self.timestamp = timestamp
        self.success = success
        self.agentType = agentType
    }
}

public struct ChatMessage: Equatable, Identifiable, Sendable {
    public let id = UUID()
    public let isUser: Bool
    public let text: String

    public init(isUser: Bool, text: String) {
        self.isUser = isUser
        self.text = text
    }
}

public struct QuestionPayload {
    public let question: String
    public let options: [String]?
    public let descriptions: [String]?
    public let header: String?
    /// When true the answer is sensitive (e.g. a Codex `isSecret` plan-mode
    /// prompt). Remote peripherals (companion / ESP32) must not stream the
    /// question text or options to avoid leaking secrets off-device.
    public let isSecret: Bool

    public init(
        question: String,
        options: [String]?,
        descriptions: [String]? = nil,
        header: String? = nil,
        isSecret: Bool = false
    ) {
        self.question = question
        self.options = options
        self.descriptions = descriptions
        self.header = header
        self.isSecret = isSecret
    }

    /// Try to extract question from a Notification hook event
    public static func from(event: HookEvent) -> QuestionPayload? {
        if let question = event.rawJSON["question"] as? String {
            let options = event.rawJSON["options"] as? [String]
            return QuestionPayload(question: question, options: options)
        }
        // Don't use "?" heuristic — normal status text like "Should I update tests?"
        // would be misclassified as a blocking question, stalling the hook.
        return nil
    }
}
