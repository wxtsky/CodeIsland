import AppKit
import ApplicationServices
import CodeIslandCore

/// Activates the terminal window/tab running a specific Claude Code session.
/// Supports tab-level switching for: Ghostty, iTerm2, Terminal.app, WezTerm, kitty.
/// Falls back to app-level activation for: Alacritty, Warp, Hyper, Tabby, Rio.
struct TerminalActivator {
    /// DeepSeek Harness desktop — an Electron app with a single window and no
    /// terminal of its own. Sessions from it carry source `dsh`.
    static let deepSeekHarnessBundleId = "com.deepseek.dsh"

    /// The Factory App, whose sessions carry source `droid` like the Droid
    /// CLI's (the Homebrew factory cask's zap list, 1.25.0).
    static let factoryAppBundleId = "ai.factory.desktop"

    /// True for a DeepSeek Harness desktop session: a `dsh` session that names
    /// the app's bundle, or that names no terminal at all. The dsh-island plugin
    /// writes DSH's events to the socket itself, with no `_term_bundle`,
    /// `_term_app` or tty (the bridge, which adds them, never runs), and the
    /// desktop app is where DSH sessions run. A `dsh` session that does name a
    /// terminal — a plugin that forwards one for a terminal profile — keeps
    /// that terminal's jump.
    static func isDeepSeekHarnessDesktopSession(_ session: SessionSnapshot) -> Bool {
        guard session.source == "dsh" else { return false }
        if session.termBundleId == deepSeekHarnessBundleId { return true }
        let namesATerminal = session.termBundleId != nil
            || session.termApp?.isEmpty == false
            || session.ttyPath != nil
            || session.tmuxPane != nil
        return !namesATerminal
    }

    // Internal (not private) so support tests can assert a terminal is recognized,
    // matching sourceToNativeAppBundleId's visibility. See TeraxSupportTests.
    static let knownTerminals: [(name: String, bundleId: String)] = [
        ("cmux", "com.cmuxterm.app"),
        ("Ghostty", "com.mitchellh.ghostty"),
        ("iTerm2", "com.googlecode.iterm2"),
        ("WezTerm", "com.github.wez.wezterm"),
        ("Kaku", "fun.tw93.kaku"),
        ("kitty", "net.kovidgoyal.kitty"),
        ("Tern", "so.stencil.tern"),
        ("Alacritty", "org.alacritty"),
        ("Terax", "app.crynta.terax"),
        ("Warp", "dev.warp.Warp-Stable"),
        ("Terminal", "com.apple.Terminal"),
    ]

    /// Bundle IDs that commonly host Zellij as a child multiplexer process.
    /// When we detect a Zellij session, we activate the parent terminal first,
    /// then drive `zellij action go-to-tab` inside it to focus the right pane.
    private static let zellijParentBundleIDs: [String] = [
        "com.mitchellh.ghostty",
        "com.googlecode.iterm2",
        "com.github.wez.wezterm",
        "fun.tw93.kaku",
        "net.kovidgoyal.kitty",
        "dev.warp.Warp-Stable",
        "com.apple.Terminal",
        "com.cmuxterm.app",
    ]

    /// Fallback: source-based app jump for CLIs with NO terminal mode.
    /// Most sources should use nativeAppBundles instead (by bundle ID).
    private static let appSources: [String: String] = [:]

    /// IDEs whose integrated terminal is only identifiable by `TERM_PROGRAM`,
    /// because they hand the terminal a rebuilt environment that carries no
    /// `__CFBundleIdentifier`. Keys are lowercased TERM_PROGRAM values. (#307)
    static let termProgramToIDEBundleId: [String: String] = [
        "zed": "dev.zed.Zed",
    ]

    /// Reverse map: source → native app bundle ID. Used as a fallback when
    /// termBundleId is missing but the source's desktop app is running.
    static let sourceToNativeAppBundleId: [String: String] = [
        // Codex has both CLI and desktop sessions. Only an explicit desktop
        // bundle ID should route to Codex.app; a source-only fallback steals
        // Ghostty/tmux CLI jumps whenever the desktop app is also running.
        // Callers with no session use desktopAppBundleId(forSource:).
        "cursor": "com.todesktop.230313mzl4w4u92",
        "trae": "com.trae.app",
        // Trae CN is its own install with its own bundle id (Homebrew trae-cn
        // cask; TraeCode CN 3.3.104 Info.plist), not the international Trae.app.
        "traecn": "cn.trae.app",
        "qoder": "com.qoder.ide",
        // QoderWork is an app only: no terminal session to steal a jump from.
        "qoderwork": "com.qoder.work",
        // Factory is deliberately absent, as Codex is: `droid` is the Droid
        // CLI's source too, and a running Factory app must not take a terminal
        // session's jump. The app's own sessions carry its bundle id
        // (nativeAppBundles); desktopAppBundleId(forSource:) names it.
        "codebuddy": "com.tencent.codebuddy",
        "codybuddycn": "com.tencent.codebuddycn",
        // Step Code is left out, as Codex is: its `step` CLI runs in
        // terminals, and a running StepCode.app must not take their jumps.
        // Its desktop sessions carry the app's bundle id (nativeAppBundles).
        "opencode": "ai.opencode.desktop",
        "workbuddy": "com.tencent.workbuddy.mac",
        // AiWork GUI only. `aiwork-cli` is deliberately absent: a TUI session runs
        // in a terminal, so it must fall through to terminal tab-matching instead
        // of raising — or launching — the IDE.
        "aiwork": "com.alipay.dtcoder.ide",
        DoubaoWork.source: DoubaoWork.bundleID,
    ]

    /// The source's desktop app for a caller with no session to route, such as
    /// Buddy's focus button when no card of that agent exists. Codex and Step
    /// Code are kept out of the map above so a running Codex.app or
    /// StepCode.app can't steal a CLI session's jump; with no session there is
    /// no jump to steal. WorkBuddy is two apps (`workBuddyEditionBundleIds`):
    /// the one that is open, else the one that is installed, WorkBuddy first.
    static func desktopAppBundleId(
        forSource source: String,
        isRunning: (String) -> Bool = { bundleId in
            NSWorkspace.shared.runningApplications.contains { $0.bundleIdentifier == bundleId }
        },
        isInstalled: (String) -> Bool = { NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0) != nil }
    ) -> String? {
        if source == "dsh" { return deepSeekHarnessBundleId }
        if source == "stepfun" { return "com.stepfun.stepcode" }
        if source == "droid" { return factoryAppBundleId }
        if source == "workbuddy" {
            let editions = workBuddyEditionBundleIds
            return editions.first(where: isRunning) ?? editions.first(where: isInstalled) ?? editions[0]
        }
        return sourceToNativeAppBundleId[source] ?? (source == "codex" ? AppState.codexAppBundleId : nil)
    }

    /// WorkBuddy (workbuddy.cn) and WorkBuddy AI (workbuddy.ai): separate
    /// installs of one app, whose sessions both report `workbuddy` (5.11
    /// Info.plist). A session carries its app's bundle id; Buddy's focus
    /// button, with no session, picks one of these.
    static let workBuddyEditionBundleIds = ["com.tencent.workbuddy.mac", "com.workbuddy.workbuddy-ai"]

    /// Bundle IDs of apps that have both APP and CLI modes.
    /// When termBundleId matches, bring that app to front;
    /// otherwise fall through to terminal tab-matching.
    static let nativeAppBundles: [String: String] = [
        // Codex's desktop app, named ChatGPT since 2026-07-09.
        "com.openai.codex": "ChatGPT",
        GeminiDesktop.bundleID: "Gemini",
        DoubaoWork.bundleID: DoubaoWork.displayName,
        // Google Antigravity's agent app and, since Antigravity 2.0, its editor.
        "com.google.antigravity": "Antigravity",
        "com.google.antigravity-ide": "Antigravity IDE",
        "com.todesktop.230313mzl4w4u92": "Grok Build",
        "com.trae.app": "TRAE",
        "cn.trae.app": "TRAE CN",
        "com.qoder.ide": "Qoder IDE",
        "com.qoder.app": "Qoder",
        "com.qodercn.app": "Qoder CN",
        "com.aliyun.lingma.ide": "Qoder CN IDE",
        "com.qoder.work": "QoderWork",
        // Factory App; com.electron.factory before it, com.factory.app kept
        // for sessions saved with it.
        factoryAppBundleId: "Factory",
        "com.electron.factory": "Factory",
        "com.factory.app": "Factory",
        "com.tencent.codebuddy": "CodeBuddy",
        "com.tencent.codebuddycn": "CodeBuddy CN",
        "com.tencent.codebuddy.cn": "CodeBuddy CN",
        "com.stepfun.stepcode": "Step Code",
        "com.stepfun.app": "Step Code",
        "ai.opencode.desktop": "OpenCode",
        "ai.opencode.desktop.beta": "OpenCode Beta",
        "ai.opencode.desktop.dev": "OpenCode Dev",
        "com.tencent.workbuddy.mac": "WorkBuddy",
        "com.workbuddy.workbuddy-ai": "WorkBuddy AI",
        "com.workbuddy.workbuddy": "WorkBuddy",
        "com.alipay.dtcoder.ide": "AiWork",
        // Xiaomi MiMo desktop, mainland and overseas editions. Like Claude
        // Desktop, deliberately NOT in sourceToNativeAppBundleId: the `mimo`
        // CLI is a separate product, and an open MiMo app must not steal the
        // jump of a terminal session. The app registers `xiaomi-mimo://`, but
        // only for share-join links — nothing opens a given session — so the
        // jump raises the app's window.
        "com.xiaomi.mimo.desktop": "Xiaomi MiMo",
        "com.xiaomi.mimo.desktop-ai": "Xiaomi MiMo AI",
        // Claude Code Desktop (#211). Deliberately NOT in sourceToNativeAppBundleId:
        // most "claude" sessions are terminal CLI runs, and that fallback would
        // steal their click-to-jump whenever the desktop app happens to be open.
        "com.anthropic.claudefordesktop": "Claude",
        // DeepSeek Harness desktop. Like Claude Desktop, deliberately NOT in
        // sourceToNativeAppBundleId — a `dsh` session that names a terminal
        // keeps its terminal jump; the early `dsh` branch in `activate`
        // (isDeepSeekHarnessDesktopSession) handles the desktop app.
        deepSeekHarnessBundleId: "DeepSeek Harness",
        "ai.openclaw.mac": "OpenClaw",
        "com.nousresearch.hermes": "Hermes",
        "com.nousresearch.hermes-light": "Hermes Light",
        "com.nousresearch.hermes-bundled": "Hermes Agent",
        "com.nousresearch.hermes-canary": "Hermes Canary",
        "com.nousresearch.hermes-light-canary": "Hermes Light Canary",
        "com.nousresearch.hermes-bundled-canary": "Hermes Agent Canary",
        "com.alibaba.qwen-code": "Qwen Code Desktop",
        "com.kimi.code.desktop": "Kimi Code",
        "com.kimi.code.desktop.preview": "Kimi Code Preview",
        "com.kimi.code.desktop.canary": "Kimi Code Canary",
        "dev.zcode.app": "ZCode",
        "dev.zcode.app.preview": "ZCode Preview",
        // Cline's desktop app. Like Factory, deliberately NOT in
        // sourceToNativeAppBundleId: `cline` is its CLI's source too. Only a
        // card Cline's session store names the app's carries this id; a
        // hook's is the Hub's, whichever client started it (ClineDesktop).
        ClineDesktop.bundleId: "Cline",
    ]

    static func activate(
        session: SessionSnapshot,
        sessionId: String? = nil,
        allowHerdr: Bool = true
    ) {
        if session.isRemote {
            activateRemoteHerdr(session: session, sessionId: sessionId)
            return
        }
        // Every caller is a user action (click, shortcut, Buddy button): the
        // user is now dealing with this session, so its follow-ups stop.
        if let sessionId {
            NotificationCenter.default.post(
                name: .codeIslandDidJumpToSession, object: nil, userInfo: ["sessionId": sessionId]
            )
        }
        // Claude Desktop Cowork/Chat cards come from Claude's session store, not
        // a terminal: open that exact conversation in Claude Desktop.
        if let sessionId, AppState.openCoworkSession(sessionKey: sessionId) {
            return
        }
        // A Claude Code session run from Claude Desktop's Code tab: open that
        // exact session. Raising the app alone left the user on whichever
        // session it last showed.
        if let hostId = session.claudeDesktopSessionId,
           let url = ClaudeDesktopCodeSession.deepLinkURL(hostSessionId: hostId) {
            AppState.openInClaudeDesktop(url)
            return
        }
        // A UI harness (T3 Code) owns the conversation: the terminal/multiplexer
        // env the CLI inherited belongs to wherever the harness server was
        // started, so jump to the harness instead — before Herdr/tmux routing,
        // which would otherwise aim at that unrelated pane (#321).
        if let harness = session.hostHarness {
            HostHarnessSupport.activate(harness: harness, session: session, sessionId: sessionId)
            return
        }
        if allowHerdr && activateHerdrIfAvailable(session: session, sessionId: sessionId) {
            return
        }

        // DeepSeek Harness desktop: an Electron app with one window and no
        // terminal, so app-level activation is the whole jump. It must happen
        // before the generic terminal path — a desktop session has no TTY and
        // would otherwise fall through to `detectRunningTerminal()` and raise
        // an unrelated terminal (or nothing). `activateByBundleId` deliberately
        // skips AppleScript, so the click needs no Automation permission and
        // still switches Spaces like other Electron apps.
        if isDeepSeekHarnessDesktopSession(session) {
            activateByBundleId(deepSeekHarnessBundleId)
            return
        }

        // Native app by bundle ID (e.g. Codex APP vs Codex CLI). These are IDE-style
        // apps (Cursor, Trae, Qoder, Factory, …) that can hold several workspace
        // windows at once, so match the one whose title contains the session's
        // project folder instead of just raising the most-recently-used window (#199).
        // activateIDEWindow falls back to a plain app-level activation when there's
        // no cwd or no matching window, so this never regresses single-window apps.
        if let bundleId = session.termBundleId,
           nativeAppBundles[bundleId] != nil {
            // Codex Desktop keeps every thread in one window: open the card's
            // own thread. Raising the app left the user on whichever thread it
            // last showed.
            if let link = codexDesktopThreadLink(for: session) {
                openInCodexDesktop(link, fallbackCwd: session.cwd)
                return
            }
            activateIDEWindow(bundleId: bundleId, cwd: session.cwd)
            return
        }

        // IDE integrated terminal: try window-level matching by CWD, fall back to app-level
        if session.isIDETerminal,
           let bundleId = session.termBundleId {
            activateIDEWindow(bundleId: bundleId, cwd: session.cwd)
            return
        }

        // IDE sources: just bring the app to front
        if let appName = appSources[session.source] {
            if let app = NSWorkspace.shared.runningApplications.first(where: {
                $0.localizedName == appName
            }) {
                if app.isHidden { app.unhide() }
                app.activate()
            } else {
                bringToFront(appName)
            }
            return
        }

        // --- Host GUI client detection (e.g. OpenChamber embedding OpenCode as a server) ---
        // When an agent is spawned by a GUI client app — not from a terminal and not the
        // agent's own desktop app — clicking the session should bring that host client to
        // front instead of falling through to the terminal or the agent's native desktop
        // app. Walk the CLI process ancestry looking for the nearest running regular GUI
        // app that is neither a known terminal nor a known agent-native app; that app is
        // the host. Generic by design: any current/future client (OpenChamber, …) works
        // without hardcoding bundle IDs. Runs BEFORE the sourceToNativeAppBundleId branch
        // below so a coincidentally-running agent desktop app never wins over the real host.
        if let hostBid = resolveHostClientBundleId(for: session) {
            activateByBundleId(hostBid)
            return
        }

        // When the source has a known desktop app that's running, prefer the desktop
        // app over the terminal. This handles e.g. OpenCode CLI launched from Ghostty but
        // editing in VS Code — without this, the inherited TERM_PROGRAM=ghostty would jump
        // to the wrong terminal. Also covers cases where the terminal bundle ID is present
        // but the user wants to focus the desktop IDE instead (e.g. opencode → OpenCode).
        if let nativeBundleId = sourceToNativeAppBundleId[session.source],
           NSWorkspace.shared.runningApplications.contains(where: { $0.bundleIdentifier == nativeBundleId }) {
            activateByBundleId(nativeBundleId)
            return
        }

        activateTerminal(session: session, sessionId: sessionId)
    }

    private static func activateTerminal(
        session: SessionSnapshot, sessionId: String?, tmuxAlreadySelected: Bool = false
    ) {
        // Resolve terminal: bundle ID (most accurate) → TERM_PROGRAM → scan running apps
        let termApp: String
        if let bundleId = session.termBundleId,
           let resolved = knownTerminals.first(where: { $0.bundleId == bundleId })?.name {
            termApp = resolved
        } else {
            let raw = session.termApp ?? ""
            // "tmux" / "screen" etc. are not GUI apps — fall back to scanning
            if raw.isEmpty || raw.lowercased() == "tmux" || raw.lowercased() == "screen" {
                termApp = detectRunningTerminal()
            } else {
                termApp = raw
            }
        }
        let lower = termApp.lowercased()

        // --- Superset (Electron agent-orchestration terminal): app-level activation ---
        // Must come before the kitty/cmux/iTerm branches. Superset spoofs TERM_PROGRAM to
        // "kitty" (so claude-code parses CSI-u keyboard input) and strips __CFBundleIdentifier
        // from the PTY env, so without this the loose `lower.contains("kitty")` branch would
        // launch/raise the REAL kitty app instead. Superset is a single-window Electron app with
        // internal xterm.js panes and ships no focus/activate CLI or AppleScript dictionary, so
        // pane precision is impossible upstream — we can only bring the Superset window forward
        // (same app-level behavior as Warp / Alacritty fallback). The presence of any SUPERSET_*
        // env var (captured into supersetWorkspaceId / supersetPaneId) uniquely identifies it.
        // __CFBundleIdentifier is stripped so we can't tell canary from stable; default to the
        // stable bundle and fall back to whichever variant is actually running. (#213)
        if session.supersetWorkspaceId != nil || session.supersetPaneId != nil {
            let supersetBundles = ["com.superset.desktop", "com.superset.desktop.canary"]
            let runningBundle = supersetBundles.first(where: { bid in
                NSWorkspace.shared.runningApplications.contains(where: { $0.bundleIdentifier == bid })
            })
            activateByBundleId(runningBundle ?? "com.superset.desktop")
            return
        }

        // --- Orca (Electron ADE: one git worktree + terminal per task) ---
        // Must come before the generic branches: Orca sets TERM_PROGRAM="Orca" on
        // most launch paths but DELETES it for Claude Agent Teams sessions, and its
        // PTY env carries no __CFBundleIdentifier — so those sessions used to fall
        // through to `bringToFront("Terminal")` and pop a blank Terminal.app window.
        // Its own ORCA_* vars survive every path, and ORCA_TERMINAL_HANDLE is what
        // `orca terminal switch` takes, which is the only way to reach one specific
        // worktree tab when several worktrees of the same repo are open (#302).
        if session.orcaTerminalHandle != nil
            || session.orcaWorktreeId != nil
            || session.termBundleId == orcaBundleId
            || lower == "orca" {
            activateOrca(terminalHandle: session.orcaTerminalHandle)
            return
        }

        // --- Zellij multiplexer: precise pane → tab focus, then activate parent terminal ---
        // Must come before tmux/cmux/iTerm/Ghostty branches AND the Terax branch below:
        // Zellij runs *inside* one of those terminals, so termApp/termBundleId points to
        // the host shell. The presence of zellijPaneId is what disambiguates "running
        // inside Zellij" from "plain shell".
        if let zellijPane = session.zellijPaneId, !zellijPane.isEmpty {
            activateZellij(
                paneId: zellijPane,
                sessionName: session.zellijSessionName,
                preferredParentBundleId: session.termBundleId
            )
            return
        }

        // --- Terax (native webview terminal): app-level activation only ---
        // Like Superset, Terax (app.crynta.terax) is a single-window app whose tabs are
        // drawn inside a webview. It exports no per-pane env id (only TERAX_TERMINAL /
        // TERAX_BLOCKS) and ships no URL scheme, AppleScript dictionary, focus CLI, or
        // native tab shortcut — and its tabs are absent from the accessibility tree — so
        // per-tab precision is impossible upstream. Without this branch Terax has no
        // TERM_PROGRAM, so detectRunningTerminal() would misroute the click to whichever
        // other terminal happens to be running. Bring its window forward (Space-aware,
        // same as Superset) via bundle id. Kept AFTER the Zellij branch so a Zellij
        // session hosted in Terax still gets precise pane focus first.
        if session.termBundleId == "app.crynta.terax" || lower == "terax" {
            activateByBundleId("app.crynta.terax")
            return
        }

        // --- tmux: switch pane first, then fall through to terminal-specific activation ---
        if !tmuxAlreadySelected, session.source == "codex",
           let pane = session.tmuxPane, !pane.isEmpty {
            activateCodexTmux(session: session, sessionId: sessionId, termApp: termApp)
            return
        }
        if !tmuxAlreadySelected, let pane = session.tmuxPane, !pane.isEmpty {
            activateTmux(pane: pane, tmuxEnv: session.tmuxEnv)
        }

        // In tmux, use the client TTY (outer terminal) for tab matching,
        // since ttyPath is the inner tmux pty which won't match the terminal's tab.
        // When tmux is detached (no client TTY), set effectiveTty to nil so terminal-specific
        // handlers skip useless TTY matching and fall back to CWD or app-level activation.
        let inTmux = session.tmuxPane != nil && !(session.tmuxPane ?? "").isEmpty
        let effectiveTty: String?
        if inTmux {
            effectiveTty = session.tmuxClientTty  // nil when detached — intentional
        } else {
            effectiveTty = session.ttyPath
        }

        // --- cmux: surface-level precise jump (workspace + surface) ---
        // Must be handled before generic tab-switching logic to avoid degrading to bringToFront
        if lower.contains("cmux") {
            activateCmux(
                surfaceId: session.cmuxSurfaceId,
                workspaceId: session.cmuxWorkspaceId
            )
            return
        }

        // --- Tab-level switching (5 terminals) ---

        if lower.contains("iterm") {
            if let itermId = session.itermSessionId, !itermId.isEmpty {
                activateITerm(sessionId: itermId)
            } else {
                // No session ID — fall back to tty or cwd matching
                activateITermByTtyOrCwd(tty: effectiveTty, cwd: session.cwd)
            }
            return
        }

        if lower == "ghostty" {
            // Herdr desktop embeds libghostty (TERM_PROGRAM=ghostty, no __CFBundleIdentifier).
            // When nested in tmux or when pane focus was skipped, raise Herdr.app if running
            // rather than opening Ghostty.app (#438).
            if session.hasHerdrCoreRoute,
               session.termBundleId == nil,
               NSWorkspace.shared.runningApplications.contains(where: {
                   $0.bundleIdentifier == HerdrController.desktopBundleId
               }) {
                activateByBundleId(HerdrController.desktopBundleId)
                return
            }
            activateGhostty(
                cwd: session.cwd,
                tty: effectiveTty,
                sessionId: sessionId,
                source: session.source,
                tmuxPane: session.tmuxPane,
                tmuxEnv: session.tmuxEnv
            )
            return
        }

        // Match Terminal.app by bundle ID only — Warp sets TERM_PROGRAM=Apple_Terminal
        if session.termBundleId == "com.apple.Terminal" || (session.termBundleId == nil && lower == "terminal") {
            activateTerminalApp(ttyPath: effectiveTty, cwd: session.cwd)
            return
        }

        // Kaku is a WezTerm fork: same `cli list` JSON shape, different binary + bundle id.
        // Match by bundle id (most reliable) or termApp string fallback.
        if session.termBundleId == "fun.tw93.kaku" || lower == "kaku" {
            activateKaku(ttyPath: effectiveTty, cwd: session.cwd, paneId: session.weztermPaneId, cliPid: session.cliPid)
            return
        }

        if lower.contains("wezterm") || lower.contains("wez") {
            activateWezTerm(ttyPath: effectiveTty, cwd: session.cwd, paneId: session.weztermPaneId, cliPid: session.cliPid)
            return
        }

        if lower.contains("kitty") {
            activateKitty(session: session)
            return
        }

        // --- Tern (CLI: tern focus <block>) ---
        // Tern sets TERM_PROGRAM=tern but leaves __CFBundleIdentifier empty, so it matched no
        // branch and fell through to the generic fallback — which, when no known terminal was
        // running, launched Terminal.app instead of the terminal the session lives in. TERN_PANE
        // carries the exact block id `tern focus` takes; TERN_WINDOW_KEY disambiguates windows.
        if session.termBundleId == ternBundleId || lower == "tern" || session.ternPaneId != nil {
            activateTern(paneId: session.ternPaneId, windowKey: session.ternWindowKey)
            return
        }

        // --- Warp (SQLite pane precision jump + Cmd+N tab switch) ---
        if lower.contains("warp") {
            activateWarp(cwd: session.cwd)
            return
        }

        // --- IDEs identified only by TERM_PROGRAM ---
        // Zed replaces the environment it hands its integrated terminal, so
        // __CFBundleIdentifier never reaches the hook and `isIDETerminal` (which
        // keys off the bundle id) is false. TERM_PROGRAM=zed is all that survives,
        // and `bringToFront("zed")` below looks for an app literally named "zed"
        // and silently does nothing — which is what clicking such a session did.
        // Resolve the bundle id from TERM_PROGRAM and match the workspace window
        // by project folder, same as any other IDE terminal. (#307)
        if let ideBundleId = termProgramToIDEBundleId[lower] {
            activateIDEWindow(bundleId: ideBundleId, cwd: session.cwd)
            return
        }

        // --- Other terminals (Alacritty, Hyper, Tabby, Rio, etc.) ---
        // Try window-level matching via System Events (title contains CWD folder name),
        // similar to IDE window matching. Falls back to app-level if no match.
        if let bundleId = session.termBundleId, let cwd = session.cwd, !cwd.isEmpty {
            activateTerminalWindow(bundleId: bundleId, cwd: cwd, fallbackName: termApp)
        } else {
            bringToFront(termApp)
        }
    }

    /// Walks the CLI process ancestry looking for the nearest running GUI app that is
    /// neither a known terminal nor a known agent-native app. Returns its bundle ID, or
    /// nil when the agent runs in a plain terminal / its own desktop app / under launchd.
    /// Used to jump back to GUI host clients (e.g. OpenChamber) that embed an agent such
    /// as OpenCode as a managed server process. The ancestor walk is bounded (≤32 hops)
    /// and click-driven, so cost is negligible.
    private static func resolveHostClientBundleId(for session: SessionSnapshot) -> String? {
        guard let pid = session.cliPid, pid > 0 else { return nil }

        // Snapshot once; match by processIdentifier while walking up the tree.
        let regularApps = NSWorkspace.shared.runningApplications.filter {
            $0.activationPolicy == .regular && $0.bundleIdentifier != nil
        }
        return hostClientBundleId(
            startingAt: pid,
            appBundleId: { candidate in
                regularApps.first(where: { $0.processIdentifier == candidate })?.bundleIdentifier
            },
            parentOf: { parentPID(of: $0) }
        )
    }

    /// `resolveHostClientBundleId`'s walk up from `pid`: `appBundleId` names
    /// the regular app a process is, if it is one, and `parentOf` its parent.
    static func hostClientBundleId(
        startingAt pid: pid_t,
        appBundleId: (pid_t) -> String?,
        parentOf: (pid_t) -> pid_t?
    ) -> String? {
        // Bundle IDs that must NEVER be treated as a "host client": known terminals
        // (handled by tab/window-level switching further down) and agent-native desktop
        // apps (handled by the nativeAppBundles / sourceToNativeAppBundleId branches).
        var excluded = Set(knownTerminals.map { $0.bundleId })
        excluded.formUnion(nativeAppBundles.keys)
        excluded.formUnion(sourceToNativeAppBundleId.values)
        // Except Cline's app. An agent's app is left out because its own cards
        // carry its id, and the nativeAppBundles branch raised the app for
        // them. A `cline` CLI run in the app's terminal panel carries none, by
        // design: a Cline hook's id is the Hub's and never goes on a card
        // (ClineDesktop). Cline.app is that CLI's host; left out, the click
        // went on to whatever terminal was running, or opened Terminal. A card
        // that carries the id never gets here: that branch returned for it.
        excluded.remove(ClineDesktop.bundleId)

        var current = pid
        var seen = Set<pid_t>()
        for _ in 0..<32 {
            guard current > 1, !seen.contains(current) else { break }
            seen.insert(current)
            if let bid = appBundleId(current), !excluded.contains(bid) {
                return bid
            }
            guard let ppid = parentOf(current), ppid > 1 else { break }
            current = ppid
        }
        return nil
    }

    private static func parentPID(of pid: pid_t) -> pid_t? {
        var info = proc_bsdinfo()
        let ret = proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, Int32(MemoryLayout<proc_bsdinfo>.size))
        guard ret > 0, info.pbi_ppid > 0 else { return nil }
        return pid_t(info.pbi_ppid)
    }

    // MARK: - Ghostty (AppleScript: match by CWD + session ID in title)

    private static func activateGhostty(
        cwd: String?,
        tty: String? = nil,
        sessionId: String? = nil,
        source: String = "claude",
        tmuxPane: String? = nil,
        tmuxEnv: String? = nil
    ) {
        guard let cwd = cwd, !cwd.isEmpty else { bringToFront("Ghostty"); return }
        // Ensure app is running, unhidden, and brought to front (Space switching)
        guard let app = NSWorkspace.shared.runningApplications.first(where: {
            $0.bundleIdentifier == "com.mitchellh.ghostty"
        }) else {
            bringToFront("Ghostty")
            return
        }
        if app.isHidden { app.unhide() }
        // Don't call app.activate() here — it triggers Ghostty's quick terminal.
        // The AppleScript's `focus t; activate` below will activate after focusing
        // the correct terminal window.

        // The remaining work (tmux key resolution + AppleScript construction +
        // osascript dispatch) is the last subprocess-bound path that wasn't
        // already off-main — match the rest of the activator and run it on a
        // userInitiated background queue so a stuck `tmux display-message`
        // can't freeze the UI. See #139.
        let scriptRunner = AppleScriptRunner.current
        DispatchQueue.global(qos: .userInitiated).async {
        // Resolve tmux title prefix (most reliable for tmux sessions in Ghostty).
        // Example Ghostty title often contains: "<session>:<winIdx>:<winName> - ..."
        var tmuxKey = ""
        var tmuxSession = ""
        if let pane = tmuxPane?.trimmingCharacters(in: .whitespacesAndNewlines),
           !pane.isEmpty,
           let tmuxBin = findBinary("tmux") {
            // Try full key first, fall back to session name only
            let formats = [
                "#{session_name}:#{window_index}:#{window_name}",
                "#{session_name}",
            ]
            for fmt in formats {
                if let data = runProcess(tmuxBin, args: ["display-message", "-p", "-t", pane, "-F", fmt], env: tmuxProcessEnv(tmuxEnv)),
                   let result = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines),
                   !result.isEmpty {
                    if fmt.contains("window_index") {
                        tmuxKey = result
                        if let first = result.split(separator: ":").first { tmuxSession = String(first) }
                    } else {
                        tmuxSession = result
                    }
                    break
                }
            }
        }

        // Normalize CWD variants:
        // - trim whitespace
        // - strip trailing slashes (except "/")
        // - include symlink-resolved path variant
        func stripTrailingSlashes(_ path: String) -> String {
            var p = path
            while p.count > 1, p.hasSuffix("/") { p.removeLast() }
            return p
        }
        let trimmedCwd = cwd.trimmingCharacters(in: .whitespacesAndNewlines)
        let cwd1 = stripTrailingSlashes(trimmedCwd)
        let cwd2 = stripTrailingSlashes(URL(fileURLWithPath: cwd1).resolvingSymlinksInPath().path)
        let dirName = (cwd1 as NSString).lastPathComponent

        let home = NSHomeDirectory()
        let tildeCwd: String = {
            if cwd1 == home { return "~" }
            if cwd1.hasPrefix(home + "/") {
                return "~" + String(cwd1.dropFirst(home.count))
            }
            return ""
        }()

        let escapedCwd1 = escapeAppleScript(cwd1)
        let escapedCwd2 = escapeAppleScript(cwd2)
        let escapedDir = escapeAppleScript(dirName)
        let escapedTilde = escapeAppleScript(tildeCwd)
        let escapedTmux = escapeAppleScript(tmuxKey)
        let escapedTmuxSession = escapeAppleScript(tmuxSession)

        // Match order:
        // 1) tmux title prefix (when available)
        // 2) session ID in title (disambiguates same-CWD sessions)
        // 3) source keyword in title ("claude"/"codex"/...)
        // 4) CWD match (working directory), then title-based fallback
        let idFilter: String
        if let sid = sessionId, !sid.isEmpty {
            let escapedSid = escapeAppleScript(String(sid.prefix(8)))
            idFilter = """
                repeat with t in matches
                    if name of t contains "\(escapedSid)" then
                        focus t
                        activate
                        return
                    end if
                end repeat
            """
        } else {
            idFilter = ""
        }
        let keyword = escapeAppleScript(source)
        let script = """
        tell application "Ghostty"
            set allTerms to terminals

            -- 1) tmux: match by tmux title prefix first (more robust than CWD in tmux)
            set tmuxKey to "\(escapedTmux)"
            set tmuxSession to "\(escapedTmuxSession)"

            -- 1a) exact window key when available: "<session>:<winIdx>:<winName>"
            if tmuxKey is not "" then
                repeat with t in allTerms
                    try
                        if name of t contains tmuxKey then
                            focus t
                            activate
                            return
                        end if
                    end try
                end repeat
            end if

            -- 1b) tmuxcc-style fallback: title starts with "<session>:"
            if tmuxSession is not "" then
                repeat with t in allTerms
                    try
                        set tname to (name of t as text)
                        if tname starts with (tmuxSession & ":") then
                            focus t
                            activate
                            return
                        end if
                    end try
                end repeat
            end if

            -- 2) TTY: Ghostty does not currently expose a `tty` property (only uuid,
            -- title, working directory). This block is kept for future-proofing and
            -- silently skips via try if the property doesn't exist.
            \(tty.map { t in
                let escaped = escapeAppleScript(t)
                return """
                if "\(escaped)" is not "" then
                    try
                        set ttyMatches to (every terminal whose tty is "\(escaped)")
                        if (count of ttyMatches) > 0 then
                            focus (item 1 of ttyMatches)
                            activate
                            return
                        end if
                    end try
                end if
                """
            } ?? "")

            -- 3) CWD: exact match on Ghostty's working directory property
            set matches to {}
            set cwd1 to "\(escapedCwd1)"
            set cwd2 to "\(escapedCwd2)"
            if cwd1 is not "" then
                try
                    set matches to (every terminal whose working directory is cwd1)
                end try
            end if
            if (count of matches) = 0 and cwd2 is not "" and cwd2 is not cwd1 then
                try
                    set matches to (every terminal whose working directory is cwd2)
                end try
            end if

            -- 4) Fallback: match by title when Ghostty can't report the true working directory (common in tmux)
            if (count of matches) = 0 then
                set dirName to "\(escapedDir)"
                set tildeCwd to "\(escapedTilde)"
                repeat with t in allTerms
                    try
                        set tname to (name of t as text)
                        if (tildeCwd is not "" and tname contains tildeCwd) or (cwd1 is not "" and tname contains cwd1) or (dirName is not "" and tname contains dirName) then
                            set end of matches to t
                        end if
                    end try
                end repeat
            end if

            \(idFilter)
            repeat with t in matches
                if name of t contains "\(keyword)" then
                    focus t
                    activate
                    return
                end if
            end repeat
            if (count of matches) > 0 then
                focus (item 1 of matches)
            end if
            activate
        end tell

        -- Final fallback via System Events: Ghostty's own `focus`/`activate` is unreliable
        -- in some versions (issue #84), and even when it brings the app to front it doesn't
        -- deminiaturize a window that's currently minimized to the dock. System Events
        -- Accessibility API forces both. Wrapped in `try` so it silently no-ops if the
        -- user hasn't granted Accessibility permission.
        try
            tell application "System Events"
                tell process "Ghostty"
                    set frontmost to true
                    repeat with w in windows
                        try
                            if value of attribute "AXMinimized" of w is true then
                                set value of attribute "AXMinimized" of w to false
                            end if
                        end try
                    end repeat
                end tell
            end tell
        end try
        """
        // Out of process like every other activation script (see AppleScriptRunner).
        // Already on a background queue (see DispatchQueue.global wrap above), so
        // launch directly instead of paying runAppleScript's extra dispatch hop.
        scriptRunner.launch(script)
        } // end DispatchQueue.global async
    }

    // MARK: - iTerm2 (AppleScript: match by session ID, tty, or cwd)

    /// Fallback when iTerm2 session ID is unavailable: try tty match, then cwd/name match.
    private static func activateITermByTtyOrCwd(tty: String?, cwd: String?) {
        guard let app = NSWorkspace.shared.runningApplications.first(where: {
            $0.bundleIdentifier == "com.googlecode.iterm2"
        }) else {
            bringToFront("iTerm2")
            return
        }
        if app.isHidden { app.unhide() }
        app.activate()
        // Strategy 1: match by tty (precise)
        if let tty = tty, !tty.isEmpty {
            let fullTty = tty.hasPrefix("/dev/") ? tty : "/dev/\(tty)"
            let script = """
            try
                tell application "iTerm2"
                    repeat with w in windows
                        repeat with t in tabs of w
                            repeat with s in sessions of t
                                try
                                    if tty of s is "\(escapeAppleScript(fullTty))" then
                                        try
                                            select w
                                        end try
                                        select t
                                        select s
                                        set index of w to 1
                                        return
                                    end if
                                end try
                            end repeat
                        end repeat
                    end repeat
                end tell
            end try
            """
            runAppleScript(script)
            return
        }
        // Strategy 2: match by cwd directory name in session name/path
        guard let cwd = cwd, !cwd.isEmpty else { return }
        let dirName = (cwd as NSString).lastPathComponent
        let script = """
        try
            tell application "iTerm2"
                repeat with w in windows
                    repeat with t in tabs of w
                        repeat with s in sessions of t
                            try
                                if name of s contains "\(escapeAppleScript(dirName))" or path of s contains "\(escapeAppleScript(dirName))" then
                                    try
                                        select w
                                    end try
                                    select t
                                    select s
                                    set index of w to 1
                                    return
                                end if
                            end try
                        end repeat
                    end repeat
                end repeat
            end tell
        end try
        """
        runAppleScript(script)
    }

    private static func activateITerm(sessionId: String) {
        guard let app = NSWorkspace.shared.runningApplications.first(where: {
            $0.bundleIdentifier == "com.googlecode.iterm2"
        }) else {
            bringToFront("iTerm2")
            return
        }
        if app.isHidden { app.unhide() }
        app.activate()
        let script = """
        try
            tell application "iTerm2"
                repeat with aWindow in windows
                    if miniaturized of aWindow then set miniaturized of aWindow to false
                    repeat with aTab in tabs of aWindow
                        repeat with aSession in sessions of aTab
                            if unique ID of aSession is "\(escapeAppleScript(sessionId))" then
                                set miniaturized of aWindow to false
                                try
                                    select aWindow
                                end try
                                select aTab
                                select aSession
                                return
                            end if
                        end repeat
                    end repeat
                end repeat
            end tell
        end try
        """
        runAppleScript(script)
    }

    // MARK: - Terminal.app (AppleScript: match by TTY, fallback to CWD)

    private static func activateTerminalApp(ttyPath: String?, cwd: String?) {
        // If Terminal.app is not running, launch it and return — no tab matching possible.
        guard let app = NSWorkspace.shared.runningApplications.first(where: {
            $0.bundleIdentifier == "com.apple.Terminal"
        }) else {
            bringToFront("Terminal")
            return
        }
        if app.isHidden { app.unhide() }
        app.activate()

        let ttyEscaped = ttyPath.map(escapeAppleScript) ?? ""
        let dirEscaped = cwd.map { escapeAppleScript(($0 as NSString).lastPathComponent) } ?? ""

        // Try tty → tab auto-name → user custom title → deminiaturize any window as a last resort.
        // Terminal.app auto-generates `name of t` containing the running command + cwd; `custom title`
        // only exists when the user set it explicitly, so matching against `name` works for the
        // overwhelming default case.
        // Note: locals named `targetTty` / `targetDir` (NOT `tty` / `dir`). AppleScript's
        // resolver can't reliably tell `if tty of t is tty` apart from `if tty of t is
        // tty of <implicit object>` — `tty` is also a tab property name, so reusing it as
        // a local variable causes Strategy 1 to silently misfire and Strategy 2 to
        // fall through, which manifested as "click any session, jumps to the same tab"
        // (issue #124).
        let script = """
        tell application "Terminal"
            set targetTty to "\(ttyEscaped)"
            set targetDir to "\(dirEscaped)"
            set found to false

            -- Strategy 1: precise tty match
            -- `tabs of w` is wrapped in its own try: Terminal.app can keep a window
            -- with no tabs at all (invisible utility window: name "", visible false).
            -- Asking it for tabs raises -10000, which would abort the whole tell block
            -- and skip every later window plus the final `activate`.
            if targetTty is not "" then
                repeat with w in windows
                    try
                        repeat with t in tabs of w
                            try
                                if tty of t is targetTty then
                                    if miniaturized of w then set miniaturized of w to false
                                    set selected tab of w to t
                                    set index of w to 1
                                    set found to true
                                    exit repeat
                                end if
                            end try
                        end repeat
                    end try
                    if found then exit repeat
                end repeat
            end if

            -- Strategy 2: auto tab title contains the cwd folder name
            if not found and targetDir is not "" then
                repeat with w in windows
                    try
                        repeat with t in tabs of w
                            try
                                if (name of t as text) contains targetDir then
                                    if miniaturized of w then set miniaturized of w to false
                                    set selected tab of w to t
                                    set index of w to 1
                                    set found to true
                                    exit repeat
                                end if
                            end try
                        end repeat
                    end try
                    if found then exit repeat
                end repeat
            end if

            -- Strategy 3: user-set custom title
            if not found and targetDir is not "" then
                repeat with w in windows
                    try
                        repeat with t in tabs of w
                            try
                                if custom title of t contains targetDir then
                                    if miniaturized of w then set miniaturized of w to false
                                    set selected tab of w to t
                                    set index of w to 1
                                    set found to true
                                    exit repeat
                                end if
                            end try
                        end repeat
                    end try
                    if found then exit repeat
                end repeat
            end if

            -- Fallback: unminimize the first miniaturized window so the user always sees something.
            if not found then
                repeat with w in windows
                    try
                        if miniaturized of w then
                            set miniaturized of w to false
                            set index of w to 1
                            exit repeat
                        end if
                    end try
                end repeat
            end if

            activate
        end tell

        -- Final fallback via System Events: when Terminal.app's `windows` collection doesn't
        -- include a minimized window (some macOS 14 cases), or when osascript silently no-ops,
        -- force both frontmost and AXMinimized=false through Accessibility (issue #124).
        try
            tell application "System Events"
                tell process "Terminal"
                    set frontmost to true
                    repeat with w in windows
                        try
                            if value of attribute "AXMinimized" of w is true then
                                set value of attribute "AXMinimized" of w to false
                            end if
                        end try
                    end repeat
                end tell
            end tell
        end try
        """
        runAppleScript(script)
    }

    // MARK: - WezTerm (CLI: wezterm cli list + activate-tab)

    private static func activateWezTerm(ttyPath: String?, cwd: String?, paneId: String? = nil, cliPid: pid_t? = nil) {
        activateWeztermFamily(
            displayName: "WezTerm",
            cliName: "wezterm",
            bundleCandidates: [
                "/Applications/WezTerm.app/Contents/MacOS/wezterm",
                NSHomeDirectory() + "/Applications/WezTerm.app/Contents/MacOS/wezterm",
            ],
            ttyPath: ttyPath,
            cwd: cwd,
            paneId: paneId,
            cliPid: cliPid
        )
    }

    // MARK: - Kaku (WezTerm fork, bundle id fun.tw93.kaku, CLI: `kaku cli ...`)

    private static func activateKaku(ttyPath: String?, cwd: String?, paneId: String? = nil, cliPid: pid_t? = nil) {
        activateWeztermFamily(
            displayName: "Kaku",
            cliName: "kaku",
            bundleCandidates: [
                "/Applications/Kaku.app/Contents/MacOS/kaku",
                NSHomeDirectory() + "/Applications/Kaku.app/Contents/MacOS/kaku",
            ],
            ttyPath: ttyPath,
            cwd: cwd,
            paneId: paneId,
            cliPid: cliPid
        )
    }

    /// Shared WezTerm-family pane activation: bring app to front, then ask its CLI
    /// to focus the matching pane. Match precedence: explicit paneId → TTY → CWD.
    private static func activateWeztermFamily(
        displayName: String,
        cliName: String,
        bundleCandidates: [String],
        ttyPath: String?,
        cwd: String?,
        paneId: String?,
        cliPid: pid_t?
    ) {
        bringToFront(displayName)
        guard let bin = findBinary(cliName, extraPaths: bundleCandidates) else { return }
        DispatchQueue.global(qos: .userInitiated).async {
            // Fast path: bridge captured WEZTERM_PANE — activate that pane directly without listing.
            if let pid = paneId,
               !pid.isEmpty,
               Int(pid) != nil {
                if runProcess(bin, args: ["cli", "activate-pane", "--pane-id", pid]) != nil {
                    return
                }
                // Fall through to list-based matching if activate-pane failed (older CLI etc.)
            }

            guard let json = runProcess(bin, args: ["cli", "list", "--format", "json"]),
                  let panes = try? JSONSerialization.jsonObject(with: json) as? [[String: Any]] else { return }

            // Find pane: prefer process-resolved TTY, then captured TTY, then CWD.
            var matchedPaneId: Int?
            var matchedTabId: Int?
            let processTty = cliPid.flatMap(ProcessRunner.ttyForPid)
            let candidateTtys = [processTty, ttyPath]
                .compactMap { $0 }
                .filter { !$0.isEmpty && $0 != "/dev/tty" }
            for tty in candidateTtys where matchedPaneId == nil && matchedTabId == nil {
                if let pane = panes.first(where: { ($0["tty_name"] as? String) == tty }) {
                    matchedPaneId = pane["pane_id"] as? Int
                    matchedTabId = pane["tab_id"] as? Int
                }
            }
            if matchedPaneId == nil, matchedTabId == nil, let cwd = cwd {
                let cwdUrl = "file://" + cwd
                if let pane = panes.first(where: {
                    guard let paneCwd = $0["cwd"] as? String else { return false }
                    return paneCwd == cwdUrl || paneCwd == cwd
                }) {
                    matchedPaneId = pane["pane_id"] as? Int
                    matchedTabId = pane["tab_id"] as? Int
                }
            }

            // Prefer pane-level activation (more precise — picks the right pane within a split tab),
            // fall back to tab-level if pane id wasn't reported.
            if let pid = matchedPaneId {
                _ = runProcess(bin, args: ["cli", "activate-pane", "--pane-id", "\(pid)"])
            } else if let tid = matchedTabId {
                _ = runProcess(bin, args: ["cli", "activate-tab", "--tab-id", "\(tid)"])
            }
        }
    }

    // MARK: - kitty (CLI: kitten @ --to <listen_on> focus-window/focus-tab)

    /// The `--to` address for a session's kitty instance, or nil when there is
    /// none this Mac may dial.
    ///
    /// `kitten @` finds its kitty through `--to`, then `KITTY_LISTEN_ON`, then
    /// — with neither — the *controlling terminal* of the process running it.
    /// CodeIsland is a GUI app: it has no tty and, launched from Finder, no
    /// `KITTY_LISTEN_ON` either, so every command used to die with "open
    /// /dev/tty: device not configured" and the click fell back to raising the
    /// app. The socket address is also per instance, so the session's own env
    /// (captured by the hook) names the right one when several kitty instances
    /// are open. Requires the user's kitty.conf to set `listen_on` (and
    /// `allow_remote_control`); kitty creates no socket otherwise.
    ///
    /// Only a UNIX socket this user owns is ever used (`usableKittySocket`).
    /// `--to` also takes `tcp:`, `ip:` and `fd:` addresses, and a hook's
    /// value is whatever its payload says: taken as it came, a payload could
    /// have a click — or a visibility check nobody clicked for — connect
    /// CodeIsland anywhere. A remote session gets none at all: its kitty, its
    /// socket and its pid are its own host's.
    static func kittyRemoteControlAddress(for session: SessionSnapshot) -> String? {
        guard !session.isRemote else { return nil }
        if let own = usableKittySocket(session.kittyListenOn) { return own }
        // The hook only carries the address when the agent's side knows the
        // key: a pi extension loaded before it existed keeps sending its old
        // list, and a card restored from an older build never had it. The CLI
        // process's own environment still names the kitty instance it runs in,
        // so read it there. That read needs no hook, no extension reload, and
        // no particular order of app, kitty and CLI start.
        if let pid = session.cliPid, pid > 1,
           ProcessTable.isLiveProcess(ProcessIdentity(pid: pid, startTime: session.cliStartTime)),
           let environment = ProcessTable.environment(for: pid, keys: ["KITTY_LISTEN_ON"]) {
            // Read in full, it answers for this session's kitty: its socket, or
            // none to drive. The app's own address below may be another
            // instance's, where this session's window id names another window.
            return usableKittySocket(environment["KITTY_LISTEN_ON"])
        }
        // A CodeIsland started from inside a socket-enabled kitty inherits it.
        return usableKittySocket(ProcessInfo.processInfo.environment["KITTY_LISTEN_ON"])
    }

    /// `address` when it names a UNIX socket this user owns: what kitty's
    /// `listen_on` creates, written into `KITTY_LISTEN_ON` as
    /// `unix:/absolute/path`. Nil for anything else — a `tcp:` or `ip:`
    /// address; an `fd:` one, which names a descriptor in that window's
    /// process, not one CodeIsland holds; an abstract name (Linux only); a
    /// relative path; or a path that is not this user's socket: gone with its
    /// kitty, a file, a symlink, or another user's.
    static func usableKittySocket(_ address: String?) -> String? {
        guard let address = address?.trimmingCharacters(in: .whitespacesAndNewlines),
              address.hasPrefix("unix:"), !address.contains("\0") else { return nil }
        let path = String(address.dropFirst("unix:".count))
        guard path.hasPrefix("/"), SocketPath.holder(of: path) == .thisUser else { return nil }
        return address
    }

    private static func activateKitty(session: SessionSnapshot) {
        // Raise first: even a failed match should leave the user in kitty.
        bringToFront("kitty")
        guard let bin = kittenPath() else { return }
        // Resolving the address may read another process's environment, and
        // kitten blocks until kitty answers: both belong off the main thread.
        DispatchQueue.global(qos: .userInitiated).async {
            guard let address = kittyRemoteControlAddress(for: session) else { return }
            let to = ["@", "--to", address]

            // Prefer window ID for precise switching. focus-window also selects the
            // tab holding that window and raises its OS window, and the id is the
            // session's KITTY_WINDOW_ID, which is what `--match id:` compares.
            // kitty's ids are numbers: anything else would be read as more of
            // the match expression.
            if let windowId = kittyWindowNumber(session.kittyWindowId) {
                _ = runProcess(bin, args: to + ["focus-window", "--match", "id:\(windowId)"])
                return
            }

            // Fallback to CWD matching, then title with source keyword
            guard let cwd = session.cwd, !cwd.isEmpty else { return }
            let source = session.source
            if runProcess(bin, args: to + ["focus-tab", "--match", kittyMatchTerm("cwd", literal: cwd)]) == nil {
                _ = runProcess(bin, args: to + ["focus-tab", "--match", kittyMatchTerm("title", literal: source)])
            }
        }
    }

    // MARK: - Tern (CLI: tern focus <block>)

    static let ternBundleId = "so.stencil.tern"

    /// Raise Tern and, when the hook carried TERN_PANE, switch its UI to that block.
    /// The `tern` binary is looked up at fixed paths only (TernCLI.binary), never on
    /// PATH or from the hook's TERN_EXE.
    private static func activateTern(paneId: String?, windowKey: String?) {
        // By bundle id: Tern's name would also match any running app whose
        // bundle id merely contains "tern" (bringToFront's loose match).
        activateByBundleId(ternBundleId)

        guard let args = TernCLI.focusArguments(paneId: paneId, windowKey: windowKey),
              let bin = TernCLI.binary() else { return }

        DispatchQueue.global(qos: .userInitiated).async {
            _ = runProcess(bin, args: args)
        }
    }

    /// Where kitty's CLI may be, absolute paths only: Homebrew links it into
    /// its bin folder, while kitty's own installer leaves it inside kitty.app
    /// (its docs suggest a link in ~/.local/bin, which a fixed list can't
    /// know). Without the bundle, a kitty installed from its disk image only
    /// ever came to the front.
    static let kittenCandidates: [String] = [
        "/opt/homebrew/bin/kitten",
        "/usr/local/bin/kitten",
        "/usr/bin/kitten",
        "/Applications/kitty.app/Contents/MacOS/kitten",
        NSHomeDirectory() + "/Applications/kitty.app/Contents/MacOS/kitten",
    ]

    /// The first of `kittenCandidates` that can be run.
    static func kittenPath(
        isExecutable: (String) -> Bool = { FileManager.default.isExecutableFile(atPath: $0) }
    ) -> String? {
        kittenCandidates.first(where: isExecutable)
    }

    /// The session's kitty window id as kitty's `id:` match takes it.
    static func kittyWindowNumber(_ windowId: String?) -> Int? {
        guard let value = windowId?.trimmingCharacters(in: .whitespacesAndNewlines),
              let number = Int(value), number > 0 else { return nil }
        return number
    }

    /// A `--match` term that finds `text` as it is written. kitty compiles the
    /// value as a regular expression and searches the field with it, so a
    /// folder name with a `+`, `(` or `$` in it would match the wrong tab or
    /// nothing at all. Before that, kitty's query parser splits the expression
    /// at spaces and reads `\\`, `\"`, `\(` and `\)` as escapes of its own,
    /// dropping their backslash: a regex-escaped `(` reached the regex bare,
    /// and a folder with a space in it was no term at all. So the value is
    /// regex-escaped, then quoted for the parser.
    static func kittyMatchTerm(_ field: String, literal text: String) -> String {
        var pattern = ""
        for character in text {
            if "\\^$.[]|()?*+{}".contains(character) { pattern.append("\\") }
            pattern.append(character)
        }
        let quoted = pattern
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
        return "\(field):\"\(quoted)\""
    }

    // MARK: - Orca (CLI: orca terminal switch)

    static let orcaBundleId = "com.stablyai.orca"

    /// Raise Orca and, when we know which terminal the session runs in, switch the
    /// UI to that tab. Window-title matching cannot do this job: two worktrees of
    /// one repo share the repo name, which is exactly the case that was broken.
    private static func activateOrca(terminalHandle: String?) {
        if NSWorkspace.shared.runningApplications.contains(where: { $0.bundleIdentifier == orcaBundleId }) {
            activateByBundleId(orcaBundleId)
        } else {
            bringToFront("Orca")
        }

        // The CLI ships inside the app bundle as well as on PATH, so check both.
        guard let handle = terminalHandle, !handle.isEmpty,
              let bin = findBinary("orca", extraPaths: [
                  "/Applications/Orca.app/Contents/Resources/bin/orca",
                  NSHomeDirectory() + "/Applications/Orca.app/Contents/Resources/bin/orca",
              ]) else { return }
        DispatchQueue.global(qos: .userInitiated).async {
            _ = runProcess(bin, args: ["terminal", "switch", "--terminal", handle, "--json"])
        }
    }

    /// Re-resolve the target before touching tmux. Hooks from a shared Codex
    /// daemon can all carry the pane where that daemon originally started.
    /// The target is `CodexTmuxRouting.resolution(for:tmuxPath:)`, the same
    /// answer TerminalVisibilityDetector checks the jump against. When nothing
    /// can be checked (no tmux binary, no server answer, the process is gone)
    /// the hook's pane is used exactly as for every other source.
    private static func activateCodexTmux(session: SessionSnapshot, sessionId: String?, termApp: String) {
        DispatchQueue.global(qos: .userInitiated).async {
            var target = session
            if let bin = findBinary("tmux") {
                let env = tmuxProcessEnv(session.tmuxEnv)
                switch CodexTmuxRouting.resolution(for: session, tmuxPath: bin) {
                case .located(let pane):
                    let clients = runProcess(bin, args: ["list-clients", "-F", CodexTmuxRouting.clientFormat], env: env)
                        .flatMap { String(data: $0, encoding: .utf8) }
                        .map(CodexTmuxRouting.parseClients) ?? []
                    let client = CodexTmuxRouting.client(for: pane, clients: clients, preferred: session.tmuxClientTty)
                    // Complete the switch before matching the outer terminal's window.
                    selectTmuxPane(bin, pane: pane.id, env: env, client: client)
                    target.tmuxPane = pane.id
                    if let client { target.tmuxClientTty = client }
                case .ambiguous:
                    // The hook's pane is another session's and no single pane shows
                    // this one: bring the terminal forward and leave tmux as it is.
                    // The jump check reports this as not landed (see the detector).
                    DispatchQueue.main.async {
                        raiseTerminalApp(termApp, termBundleId: session.termBundleId)
                    }
                    return
                case .unverified:
                    if let pane = session.tmuxPane { selectTmuxPane(bin, pane: pane, env: env) }
                }
            }
            DispatchQueue.main.async {
                activateTerminal(session: target, sessionId: sessionId, tmuxAlreadySelected: true)
            }
        }
    }

    /// App level only: no tab, window or tmux pane is picked, and CodeIsland
    /// itself never comes forward.
    private static func raiseTerminalApp(_ termApp: String, termBundleId: String?) {
        if let bundleId = appLevelTerminalBundleId(termApp: termApp, termBundleId: termBundleId) {
            raiseAppWithoutQuickTerminal(bundleId: bundleId)
        } else {
            bringToFront(termApp)
        }
    }

    /// The app `raiseTerminalApp` brings forward: the hook's bundle ID, else
    /// the known terminal `termApp` names; nil leaves it to `bringToFront`.
    static func appLevelTerminalBundleId(termApp: String, termBundleId: String?) -> String? {
        if let termBundleId, !termBundleId.isEmpty { return termBundleId }
        return knownTerminals.first { $0.name.caseInsensitiveCompare(termApp) == .orderedSame }?.bundleId
    }

    // MARK: - tmux (CLI: tmux switch-client + select-window/select-pane)

    private static func activateTmux(pane: String, tmuxEnv: String? = nil) {
        guard let bin = findBinary("tmux") else { return }
        DispatchQueue.global(qos: .userInitiated).async {
            selectTmuxPane(bin, pane: pane, env: tmuxProcessEnv(tmuxEnv))
        }
    }

    /// Blocking; call off the main thread. `client` nil lets tmux pick the client.
    private static func selectTmuxPane(_ bin: String, pane: String, env: [String: String]?, client: String? = nil) {
        // 1) Switch the attached client to the target session — needed when the user is
        //    currently attached to session A but the agent runs in session B. tmux derives
        //    the session from the pane target, so "switch-client -t <pane>" is sufficient.
        //    Failure is fine (e.g. no client attached, or pane belongs to current session).
        _ = runProcess(bin, args: ["switch-client"] + (client.map { ["-c", $0] } ?? []) + ["-t", pane], env: env)
        // 2) Within that session, switch to the window containing the pane, then select the pane
        _ = runProcess(bin, args: ["select-window", "-t", pane], env: env)
        _ = runProcess(bin, args: ["select-pane", "-t", pane], env: env)
    }

    // MARK: - Zellij (CLI: zellij action list-panes → go-to-tab + activate parent terminal)

    /// Zellij is a terminal multiplexer (no .app bundle of its own); it lives inside a parent
    /// terminal emulator. Activation strategy:
    ///   1. Look up the tab position for the given pane id via `zellij action list-panes`
    ///   2. Drive `zellij action go-to-tab <position>` (1-indexed in Zellij)
    ///   3. Bring the parent terminal forward so the user actually sees the focus change
    private static func activateZellij(
        paneId: String,
        sessionName: String?,
        preferredParentBundleId: String?
    ) {
        // Fire-and-forget: subprocess + parent activation can take a couple hundred ms,
        // we don't want to block the click handler thread.
        DispatchQueue.global(qos: .userInitiated).async {
            // Activate the parent terminal as soon as we know which one — even if zellij CLI
            // is missing or list-panes fails, the user at least gets the right window forward.
            // Use the non-activating raise path: `app.activate()` triggers Ghostty's quick
            // terminal pop-up (issue same shape as #84 / activateGhostty's note), which is
            // worse UX than just bringing the existing window forward via openApplication.
            let parentBundleId = resolveZellijParentBundleId(preferred: preferredParentBundleId)
            if let parent = parentBundleId {
                DispatchQueue.main.async { raiseAppWithoutQuickTerminal(bundleId: parent) }
            }

            guard let zellijBin = findBinary("zellij", extraPaths: [
                NSHomeDirectory() + "/.local/bin/zellij",
            ]) else {
                return
            }

            // ZELLIJ_PANE_ID may be a bare integer "N" or prefixed "terminal_N"
            // depending on Zellij version. list-panes JSON returns numeric `id`,
            // so we have to normalise the env-derived value back to Int.
            guard let paneIDInt = parseZellijPaneId(paneId) else { return }

            // List panes (optionally scoped to a specific session) and find the tab position.
            var listArgs: [String] = []
            if let sessionName, !sessionName.isEmpty {
                listArgs += ["--session", sessionName]
            }
            listArgs += ["action", "list-panes", "--json", "--tab"]

            guard let listJSON = runProcess(zellijBin, args: listArgs) else { return }

            // Zellij prints either `[ {pane}, ... ]` or `{tabIndex: [ {pane}, ... ]}` depending
            // on version; handle both shapes by flattening.
            let parsed = try? JSONSerialization.jsonObject(with: listJSON)
            let panes: [[String: Any]] = {
                if let arr = parsed as? [[String: Any]] { return arr }
                if let dict = parsed as? [String: [[String: Any]]] {
                    return dict.values.flatMap { $0 }
                }
                return []
            }()

            let tabPosition = panes.first(where: {
                ($0["id"] as? Int) == paneIDInt
            })?["tab_position"] as? Int

            guard let tabPosition else { return }

            // Zellij `go-to-tab` is 1-indexed
            var goArgs: [String] = []
            if let sessionName, !sessionName.isEmpty {
                goArgs += ["--session", sessionName]
            }
            goArgs += ["action", "go-to-tab", "\(tabPosition + 1)"]
            _ = runProcess(zellijBin, args: goArgs)
        }
    }

    /// Parse Zellij's `ZELLIJ_PANE_ID` env value into a numeric pane id.
    /// Zellij's `PaneId` enum Display impl formats as `"terminal_N"` / `"plugin_N"`, so
    /// recent versions may inject the prefixed form; older versions / docs suggest a
    /// bare integer N (documented as equivalent to terminal_N). Plugin panes are not
    /// terminal panes — agents don't run there, so we return nil and skip activation.
    static func parseZellijPaneId(_ raw: String) -> Int? {
        if let n = Int(raw) { return n }
        if raw.hasPrefix("terminal_"), let n = Int(raw.dropFirst("terminal_".count)) { return n }
        return nil
    }

    /// Pick the parent terminal app to raise for a Zellij session. Prefer the bundle id the
    /// hook captured (`__CFBundleIdentifier`); fall back to the first running app from the
    /// known-host list so we always raise *something* and don't leave the user staring at
    /// the previous app.
    private static func resolveZellijParentBundleId(preferred: String?) -> String? {
        let running = NSWorkspace.shared.runningApplications
        if let preferred,
           !preferred.isEmpty,
           zellijParentBundleIDs.contains(preferred),
           running.contains(where: { $0.bundleIdentifier == preferred }) {
            return preferred
        }
        return zellijParentBundleIDs.first { id in
            running.contains(where: { $0.bundleIdentifier == id })
        }
    }

    // MARK: - IDE window-level activation (JetBrains, VS Code, Zed, etc.)

    /// Activate the specific IDE window whose title contains the project folder name.
    /// Falls back to app-level activation if no CWD or no matching window found.
    private static func activateIDEWindow(bundleId: String, cwd: String?) {
        guard let cwd = cwd, !cwd.isEmpty else {
            activateByBundleId(bundleId)
            return
        }
        let folderName = (cwd as NSString).lastPathComponent
        guard !folderName.isEmpty else {
            activateByBundleId(bundleId)
            return
        }

        guard let app = NSWorkspace.shared.runningApplications.first(where: {
            $0.bundleIdentifier == bundleId
        }) else {
            activateByBundleId(bundleId)
            return
        }

        if app.isHidden { app.unhide() }
        app.activate()

        // Use System Events to iterate windows and AXRaise the best match.
        // Priority: exact folder name at word boundary > shortest title containing folder name.
        // This avoids jumping to the wrong window when multiple projects share a folder name
        // (e.g., /work/app vs /backup/app).
        let appName = app.localizedName ?? "Application"
        let escapedFolder = escapeAppleScript(folderName)
        let script = """
        tell application "System Events"
            tell process "\(escapeAppleScript(appName))"
                set frontmost to true
                set bestWindow to missing value
                set bestLen to 999999
                repeat with w in windows
                    try
                        set wName to name of w as text
                        if wName contains "\(escapedFolder)" then
                            set wLen to count of wName
                            if wLen < bestLen then
                                set bestWindow to w
                                set bestLen to wLen
                            end if
                        end if
                    end try
                end repeat
                if bestWindow is not missing value then
                    perform action "AXRaise" of bestWindow
                end if
            end tell
        end tell
        """
        runAppleScript(script)
    }

    // MARK: - Generic terminal window matching (Alacritty, Warp, Hyper, etc.)

    /// For terminals without tab-switching APIs, try to raise the window whose title
    /// contains the project folder name via System Events. Falls back to app-level.
    private static func activateTerminalWindow(bundleId: String, cwd: String, fallbackName: String) {
        guard let app = NSWorkspace.shared.runningApplications.first(where: {
            $0.bundleIdentifier == bundleId
        }) else {
            bringToFront(fallbackName)
            return
        }
        if app.isHidden { app.unhide() }
        app.activate()

        let folderName = (cwd as NSString).lastPathComponent
        guard !folderName.isEmpty else { return }

        let appName = app.localizedName ?? fallbackName
        let script = """
        tell application "System Events"
            tell process "\(escapeAppleScript(appName))"
                repeat with w in windows
                    try
                        if name of w contains "\(escapeAppleScript(folderName))" then
                            perform action "AXRaise" of w
                            return
                        end if
                    end try
                end repeat
            end tell
        end tell
        """
        runAppleScript(script)
    }

    /// A remote session running in a terminal this Mac's Herdr shows. The only
    /// jump there is for a remote session: when Herdr can't show it, nothing
    /// else here is raised.
    private static func activateRemoteHerdr(session: SessionSnapshot, sessionId: String?) {
        guard let identity = HerdrController.remoteIdentity(from: session) else { return }
        if let sessionId {
            NotificationCenter.default.post(
                name: .codeIslandDidJumpToSession, object: nil, userInfo: ["sessionId": sessionId]
            )
        }
        DispatchQueue.global(qos: .userInitiated).async {
            guard HerdrController.focus(identity) else { return }
            DispatchQueue.main.async {
                raiseAppWithoutQuickTerminal(bundleId: HerdrController.desktopBundleId)
            }
        }
    }

    private static func activateHerdrIfAvailable(
        session: SessionSnapshot,
        sessionId: String?
    ) -> Bool {
        guard HerdrController.shouldRoute(session),
              let identity = HerdrController.identity(from: session) else {
            return false
        }
        DispatchQueue.global(qos: .userInitiated).async {
            if HerdrController.focus(identity) {
                let targetBundleId: String?
                switch identity.kind {
                case .desktop:
                    targetBundleId = HerdrController.desktopBundleId
                case .legacy:
                    targetBundleId = herdrHostBundleId(for: session)
                }
                if let bundleId = targetBundleId {
                    DispatchQueue.main.async {
                        raiseAppWithoutQuickTerminal(bundleId: bundleId)
                    }
                }
            } else {
                DispatchQueue.main.async {
                    activate(session: session, sessionId: sessionId, allowHerdr: false)
                }
            }
        }
        return true
    }

    private static func herdrHostBundleId(for session: SessionSnapshot) -> String? {
        if let bundleId = session.termBundleId, !bundleId.isEmpty {
            return bundleId
        }
        guard let app = session.termApp?.lowercased() else { return nil }
        return knownTerminals.first { terminal in
            let name = terminal.name.lowercased()
            return app == name || app == "\(name).app"
        }?.bundleId
    }

    // MARK: - Activate by bundle ID

    /// `codex://threads/<id>`, the link Codex Desktop itself uses for a local
    /// thread. Desktop cards are keyed `codexapp:<id>` here, but the thread's
    /// own id stays in `providerSessionId`. Nil for anything but a Desktop
    /// session with a well-formed thread id, so a click never opens a guessed
    /// URL — a Codex CLI run in Codex's own terminal included.
    static func codexDesktopThreadLink(for session: SessionSnapshot) -> URL? {
        guard session.termBundleId == AppState.codexAppBundleId,
              session.isNativeAppMode,
              let threadId = session.providerSessionId,
              UUID(uuidString: threadId) != nil
        else { return nil }
        return URL(string: "codex://threads/\(threadId)")
    }

    /// Hands the link to the Codex that is running. More than one installed
    /// app can claim Codex's bundle id and the `codex:` scheme, and the
    /// system's default handler need not be the one holding the thread. Codex
    /// brings its window back (minimized included) and shows the thread; if
    /// macOS can't deliver the link, the jump raises the app as before.
    private static func openInCodexDesktop(_ link: URL, fallbackCwd: String?) {
        let bundleId = AppState.codexAppBundleId
        guard let codexURL = appURL(forBundleId: bundleId) else {
            activateIDEWindow(bundleId: bundleId, cwd: fallbackCwd)
            return
        }
        if let running = NSRunningApplication.runningApplications(withBundleIdentifier: bundleId).first,
           running.isHidden {
            running.unhide()
        }
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true
        NSWorkspace.shared.open([link], withApplicationAt: codexURL, configuration: configuration) { _, error in
            guard error != nil else { return }
            DispatchQueue.main.async { activateIDEWindow(bundleId: bundleId, cwd: fallbackCwd) }
        }
    }

    /// The copy of an app to hand an open to: the one running, else the one
    /// Launch Services prefers. Several installs can share a bundle id (an old
    /// Codex.app next to ChatGPT.app, a beta, a second copy in Downloads), and
    /// opening the preferred one would launch it next to the copy holding the
    /// user's windows.
    static func appURL(forBundleId bundleId: String) -> URL? {
        NSRunningApplication.runningApplications(withBundleIdentifier: bundleId).first?.bundleURL
            ?? NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleId)
    }

    private static func activateByBundleId(_ bundleId: String) {
        if let app = NSWorkspace.shared.runningApplications.first(where: {
            $0.bundleIdentifier == bundleId
        }) {
            if app.isHidden { app.unhide() }
            app.activate()
        }
        // Also use openApplication for reliable Space switching (Electron apps like VSCode)
        if let url = appURL(forBundleId: bundleId) {
            NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
        }
    }

    /// Bring an app forward without calling `NSRunningApplication.activate()`.
    /// `activate()` triggers Ghostty's quick-terminal pop-up when Ghostty has no visible
    /// window — that's why activateGhostty avoids it too. Using only unhide +
    /// `NSWorkspace.openApplication` is safe across all parent terminals (Ghostty, iTerm2,
    /// WezTerm, Kaku, kitty, Warp, Terminal.app, cmux) and still handles Space switching.
    private static func raiseAppWithoutQuickTerminal(bundleId: String) {
        if let app = NSWorkspace.shared.runningApplications.first(where: {
            $0.bundleIdentifier == bundleId
        }) {
            if app.isHidden { app.unhide() }
        }
        if let url = appURL(forBundleId: bundleId) {
            NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
        }
    }

    // MARK: - Generic (bring app to front)

    private static func bringToFront(_ termApp: String) {
        let name: String
        let lower = termApp.lowercased()
        if lower.contains("cmux") { name = "cmux" }
        else if lower == "ghostty" { name = "Ghostty" }
        else if lower.contains("iterm") { name = "iTerm2" }
        else if lower.contains("terminal") || lower.contains("apple_terminal") { name = "Terminal" }
        else if lower == "kaku" { name = "Kaku" }
        else if lower.contains("wezterm") || lower.contains("wez") { name = "WezTerm" }
        else if lower.contains("alacritty") || lower.contains("lacritty") { name = "Alacritty" }
        else if lower.contains("kitty") { name = "kitty" }
        else if lower.contains("warp") { name = "Warp" }
        else if lower.contains("hyper") { name = "Hyper" }
        else if lower.contains("tabby") { name = "Tabby" }
        else if lower.contains("rio") { name = "Rio" }
        else { name = termApp }

        // Try NSRunningApplication first — handles Space switching and unhide
        if let app = NSWorkspace.shared.runningApplications.first(where: {
            $0.localizedName == name || ($0.bundleIdentifier ?? "").localizedCaseInsensitiveContains(name)
        }) {
            if app.isHidden { app.unhide() }
            app.activate()
            return
        }
        // Fallback: open -a (app not running yet)
        DispatchQueue.global(qos: .userInitiated).async {
            let proc = Process()
            proc.executableURL = URL(fileURLWithPath: "/usr/bin/open")
            proc.arguments = ["-a", name]
            try? proc.run()
        }
    }

    // MARK: - Helpers

    private static func detectRunningTerminal() -> String {
        let running = NSWorkspace.shared.runningApplications
        for (name, bundleId) in knownTerminals {
            if running.contains(where: { $0.bundleIdentifier == bundleId }) {
                return name
            }
        }
        return "Terminal"
    }

    /// Fire-and-forget, off the caller's queue as before, so a click on the main
    /// thread never waits for osascript to spawn. Out of process rather than
    /// NSAppleScript, which is main-thread-only — see AppleScriptRunner. The
    /// runner is read here, not on the queue, so a test that swaps it around a
    /// call sees that call's script.
    private static func runAppleScript(_ source: String) {
        let runner = AppleScriptRunner.current
        DispatchQueue.global(qos: .userInitiated).async {
            runner.launch(source)
        }
    }

    /// Escape special characters for AppleScript string interpolation
    private static func escapeAppleScript(_ s: String) -> String {
        s.replacingOccurrences(of: "\\", with: "\\\\")
         .replacingOccurrences(of: "\"", with: "\\\"")
    }

    /// Find a CLI binary in common paths (Homebrew Intel + Apple Silicon, system)
    /// Support extraPaths for priority search (e.g. app-bundled binaries like cmux)
    private static func findBinary(_ name: String, extraPaths: [String] = []) -> String? {
        let paths = extraPaths + [
            "/opt/homebrew/bin/\(name)",
            "/usr/local/bin/\(name)",
            "/usr/bin/\(name)",
        ]
        return paths.first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    /// Run a process and return stdout. Returns nil on failure or timeout.
    /// 10s cap on each call so a stuck osascript / tmux invocation can't
    /// freeze the UI when activate() is dispatched on the main thread (#139).
    @discardableResult
    private static func runProcess(_ path: String, args: [String], env: [String: String]? = nil) -> Data? {
        ProcessRunner.run(path: path, args: args, env: env, timeout: 10)
    }

    private static func tmuxProcessEnv(_ tmuxEnv: String?) -> [String: String]? {
        guard let tmuxEnv = tmuxEnv?.trimmingCharacters(in: .whitespacesAndNewlines),
              !tmuxEnv.isEmpty else { return nil }
        return ["TMUX": tmuxEnv]
    }

    // MARK: - cmux (CLI: focus-panel cross-workspace surface jump)

    /// Activate cmux and precisely focus on the specified surface.
    /// Prefers surface UUID (CMUX_SURFACE_ID); optionally pass workspace UUID to narrow scope.
    /// - Parameters:
    ///   - surfaceId: cmux surface UUID string (from CMUX_SURFACE_ID env var)
    ///   - workspaceId: cmux workspace UUID string (from CMUX_WORKSPACE_ID env var, optional)
    private static func activateCmux(surfaceId: String?, workspaceId: String?) {
        // Reuse activateByBundleId: unified handling of Space switching, hidden state, app not running, etc.
        activateByBundleId("com.cmuxterm.app")

        // No surface ID — degrade to app-level activation (already done above)
        guard let sid = surfaceId, !sid.isEmpty else { return }

        // Prefer bundle-embedded binary, then fall back to Homebrew / system paths
        guard let cmuxBin = findBinary("cmux", extraPaths: [
            "/Applications/cmux.app/Contents/Resources/bin/cmux",
            NSHomeDirectory() + "/Applications/cmux.app/Contents/Resources/bin/cmux",
        ]) else { return }

        // Invoke focus-panel CLI asynchronously to avoid blocking the main thread
        DispatchQueue.global(qos: .userInitiated).async {
            var args = ["focus-panel", "--panel", sid]
            if let wid = workspaceId, !wid.isEmpty {
                args += ["--workspace", wid]
            }
            _ = runProcess(cmuxBin, args: args)
        }
    }

    // MARK: - Warp (SQLite pane lookup + optional tab keystroke)

    /// Bring Warp forward, and when the SQLite state shows that the target cwd lives
    /// in a non-active tab, send the default "go to tab N" keystroke (Cmd+digit).
    ///
    /// The keystroke path requires Accessibility permission; without it CGEvent.post
    /// becomes a silent no-op and we gracefully degrade to plain app activation —
    /// which is what the previous implementation did unconditionally, so this is a
    /// strict improvement rather than a regression risk.
    private static func activateWarp(cwd: String?) {
        let warpBundleId = "dev.warp.Warp-Stable"

        guard let warpApp = NSWorkspace.shared.runningApplications.first(where: {
            $0.bundleIdentifier == warpBundleId
        }) else {
            bringToFront("Warp")
            return
        }
        raiseAppWithoutQuickTerminal(bundleId: warpBundleId)

        guard let cwd, !cwd.isEmpty else { return }

        // SQLite I/O is fast (sub-ms on a warm cache) but run it off the main thread
        // anyway; we've already handed the user a visible activation.
        DispatchQueue.global(qos: .userInitiated).async {
            let resolver = WarpPaneResolver()
            let matches: [WarpPaneMatch]
            do {
                matches = try resolver.resolve(cwd: cwd)
            } catch {
                return
            }
            guard let best = matches.first else { return }
            if best.isActiveTab { return }

            guard let targetPosition = warpShortcutPosition(for: best) else {
                return
            }
            guard hasAccessibilityPermission(prompt: true) else { return }

            sendWarpGoToTabWhenFrontmost(
                position: targetPosition,
                bundleId: warpBundleId,
                pid: warpApp.processIdentifier
            )
        }
    }

    /// Convert Warp's 0-based tab index to its built-in shortcut semantics:
    /// Cmd+1...Cmd+8 select tabs 1...8, and Cmd+9 selects the last tab.
    private static func warpShortcutPosition(for match: WarpPaneMatch) -> Int? {
        let targetPosition = match.tabIndexInWindow + 1
        if (1...8).contains(targetPosition) { return targetPosition }
        if targetPosition == match.tabCountInWindow { return 9 }
        return nil
    }

    /// Synthesize Warp's default "jump to tab" shortcut for the frontmost window.
    /// Positions 1...8 mean tabs 1...8; position 9 means the last tab.
    private static func sendWarpGoToTab(position: Int, pid: pid_t) {
        guard (1...9).contains(position) else { return }
        // ANSI virtual keycodes for digits 1..9 (QWERTY layout).
        let digitKeyCodes: [CGKeyCode] = [18, 19, 20, 21, 23, 22, 26, 28, 25]
        let keyCode = digitKeyCodes[position - 1]
        guard let source = CGEventSource(stateID: .combinedSessionState) else { return }

        if let down = CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: true) {
            down.flags = .maskCommand
            down.postToPid(pid)
        }
        if let up = CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: false) {
            up.flags = .maskCommand
            up.postToPid(pid)
        }
    }

    private static func sendWarpGoToTabWhenFrontmost(
        position: Int,
        bundleId: String,
        pid: pid_t,
        attemptsRemaining: Int = 6
    ) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
            let frontBundleId = NSWorkspace.shared.frontmostApplication?.bundleIdentifier
            if frontBundleId == bundleId {
                sendWarpGoToTab(position: position, pid: pid)
                return
            }

            guard attemptsRemaining > 0 else { return }
            if let url = appURL(forBundleId: bundleId) {
                NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
            }
            sendWarpGoToTabWhenFrontmost(
                position: position,
                bundleId: bundleId,
                pid: pid,
                attemptsRemaining: attemptsRemaining - 1
            )
        }
    }

    private static func hasAccessibilityPermission(prompt: Bool) -> Bool {
        let options = [
            kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: prompt
        ] as CFDictionary
        return AXIsProcessTrustedWithOptions(options)
    }
}

/// Tern's command line, for the two things CodeIsland asks of it: show a block
/// (`tern focus`) and tell whether a block is the one on screen
/// (`tern ls --json`). The block id and the window key come from the hook's
/// environment (TERN_PANE, TERN_WINDOW_KEY), so they are checked before they go
/// on a command line, and the binary is found at fixed paths only.
enum TernCLI {
    /// A block id as Tern hands them out (TERN_PANE): digits.
    static func blockId(_ raw: String?) -> String? {
        guard let raw, !raw.isEmpty, raw.count <= 20,
              raw.unicodeScalars.allSatisfy({ $0.isASCII && CharacterSet.decimalDigits.contains($0) })
        else { return nil }
        return raw
    }

    /// A window key for `--window`: a plain ASCII token. nil for the first
    /// window, whose key is empty and which tern picks without one, and for
    /// anything else — a value starting with `-` would read as another flag.
    static func windowKey(_ raw: String?) -> String? {
        guard let raw, !raw.isEmpty, raw.count <= 128, !raw.hasPrefix("-") else { return nil }
        let token = raw.unicodeScalars.allSatisfy { scalar in
            scalar.isASCII && (CharacterSet.alphanumerics.contains(scalar) || "._:-".unicodeScalars.contains(scalar))
        }
        return token ? raw : nil
    }

    /// `tern focus [--window KEY] BLOCK`, or nil without a usable block id.
    static func focusArguments(paneId: String?, windowKey: String?) -> [String]? {
        guard let block = blockId(paneId) else { return nil }
        var args = ["focus"]
        if let key = self.windowKey(windowKey) { args += ["--window", key] }
        args.append(block)
        return args
    }

    /// `tern ls --json` for the block's window: tern lists one window's
    /// sessions, the first window's unless told otherwise.
    static func listArguments(windowKey: String?) -> [String] {
        var args = ["ls", "--json"]
        if let key = self.windowKey(windowKey) { args += ["--window", key] }
        return args
    }

    /// The `tern` binary: inside the app, the link Tern's installer puts in
    /// ~/.local/bin, then Homebrew's and the system's places. Never PATH, and
    /// never the TERN_EXE a hook reports.
    static func binary(fileManager: FileManager = .default) -> String? {
        let home = NSHomeDirectory()
        return [
            "/Applications/Tern.app/Contents/MacOS/tern",
            home + "/Applications/Tern.app/Contents/MacOS/tern",
            home + "/.local/bin/tern",
            "/opt/homebrew/bin/tern",
            "/usr/local/bin/tern",
        ].first { fileManager.isExecutableFile(atPath: $0) }
    }

    /// Whether `block` is the one on screen in a `tern ls --json` listing:
    /// the focused block of the shown tab of the shown session. Tern keeps a
    /// focused block in every tab, hidden tabs included, so `focused` alone
    /// would call a block in a background tab visible. A listing without
    /// these fields tells nothing — not shown, and the notification goes out.
    static func isBlockShown(_ block: String, inListing data: Data) -> Bool {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let sessions = root["sessions"] as? [[String: Any]] else { return false }
        for session in sessions {
            for tab in session["tabs"] as? [[String: Any]] ?? [] {
                for candidate in tab["blocks"] as? [[String: Any]] ?? [] where idString(candidate["id"]) == block {
                    return session["shown"] as? Bool == true
                        && tab["shown"] as? Bool == true
                        && candidate["focused"] as? Bool == true
                }
            }
        }
        return false
    }

    private static func idString(_ value: Any?) -> String? {
        if let string = value as? String { return string }
        if let number = value as? NSNumber { return number.stringValue }
        return nil
    }
}
