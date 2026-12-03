import XCTest
import CodeIslandCore
@testable import CodeIsland

/// Cline's desktop app, `bot.cline.app` (cline/cline
/// apps/examples/desktop-app/src-tauri/tauri.conf.json). Its sessions and
/// the CLI's run in Cline's Hub, whose environment every hook inherits, so a
/// hook's bundle id names whichever client started the Hub. The session's
/// own record in Cline's store says which sessions are the app's
/// (`ClineDesktop`), and those are the app's on the island: its name on the
/// card, a click that raises it.
@MainActor
final class ClineDesktopAppTests: XCTestCase {
    private func clineHook(_ sessionId: String, bundle: String) throws -> HookEvent {
        try XCTUnwrap(HookEvent(from: JSONSerialization.data(withJSONObject: [
            "hook_event_name": "UserPromptSubmit",
            "session_id": sessionId,
            "_source": "cline",
            "_term_bundle": bundle,
            "cwd": "/Users/u/project",
            "prompt": "go",
        ])))
    }

    private func card(source: String, bundle: String?) -> SessionSnapshot {
        var session = SessionSnapshot()
        session.source = source
        session.termBundleId = bundle
        return session
    }

    func testTheAppsSessionIsTheApps() {
        let session = card(source: "cline", bundle: "bot.cline.app")
        XCTAssertTrue(session.isNativeAppMode)
        XCTAssertFalse(session.isIDETerminal)
        XCTAssertEqual(session.terminalName, "Cline")
        XCTAssertEqual(SessionSnapshot.sourceForAppBundleId("bot.cline.app"), "cline")
        XCTAssertEqual(TerminalActivator.nativeAppBundles["bot.cline.app"], "Cline")
        // `cline` is the CLI's source too: an open app takes no terminal
        // session's jump.
        XCTAssertNil(TerminalActivator.sourceToNativeAppBundleId["cline"])
        XCTAssertEqual(ConfigInstaller.clineDesktopBundleId, ClineDesktop.bundleId)
    }

    func testTheCLIInATerminalAndOtherAgentsStayAsTheyWere() {
        XCTAssertFalse(card(source: "cline", bundle: "com.googlecode.iterm2").isNativeAppMode)
        XCTAssertFalse(card(source: "claude", bundle: "bot.cline.app").isNativeAppMode)
    }

    /// A Hub the app started gives every session's hooks the app's id, the
    /// CLI's included: a hook alone never makes a session the app's.
    func testAHookNeverMakesAClineSessionTheApps() throws {
        var sessions: [String: SessionSnapshot] = [:]
        _ = reduceEvent(sessions: &sessions, event: try clineHook("s", bundle: "bot.cline.app"), maxHistory: 20)
        let session = try XCTUnwrap(sessions["s"])
        XCTAssertEqual(session.source, "cline")
        XCTAssertNil(session.termBundleId)
        XCTAssertFalse(session.isNativeAppMode)

        // A terminal's id a CLI-started Hub gave is kept, as before.
        _ = reduceEvent(sessions: &sessions, event: try clineHook("s", bundle: "com.googlecode.iterm2"), maxHistory: 20)
        XCTAssertEqual(sessions["s"]?.termBundleId, "com.googlecode.iterm2")
        _ = reduceEvent(sessions: &sessions, event: try clineHook("s", bundle: "bot.cline.app"), maxHistory: 20)
        XCTAssertEqual(sessions["s"]?.termBundleId, "com.googlecode.iterm2")
    }

    /// A Hub a CLI started in a terminal gives the app's sessions that
    /// terminal's id: a card the store named the app's keeps the app's.
    func testACardTheStoreNamedTheAppsKeepsItThroughTheHubsTerminal() throws {
        var sessions = ["desktop": card(source: "cline", bundle: "bot.cline.app")]
        _ = reduceEvent(sessions: &sessions, event: try clineHook("desktop", bundle: "com.googlecode.iterm2"), maxHistory: 20)
        XCTAssertEqual(sessions["desktop"]?.termBundleId, "bot.cline.app")
        XCTAssertEqual(sessions["desktop"]?.isNativeAppMode, true)
    }

    func testTheRecordDecides() {
        XCTAssertEqual(ClineDesktop.termBundle(afterRecord: "bot.cline.app", current: nil), "bot.cline.app")
        XCTAssertEqual(ClineDesktop.termBundle(afterRecord: "bot.cline.app", current: "com.googlecode.iterm2"), "bot.cline.app")
        XCTAssertNil(ClineDesktop.termBundle(afterRecord: nil, current: "bot.cline.app"))
        XCTAssertEqual(ClineDesktop.termBundle(afterRecord: nil, current: "com.googlecode.iterm2"), "com.googlecode.iterm2")
        XCTAssertNil(ClineDesktop.termBundle(afterRecord: nil, current: nil))
    }

    /// Through the island: discovery's record makes the app's session the
    /// app's, however late it reads, and takes the app's id off a CLI
    /// session a hook gave it before this.
    func testDiscoveryNamesTheAppsSessionsAndOnlyThose() throws {
        let app = AppState()
        app.handleEvent(try clineHook("desktop", bundle: "bot.cline.app"))
        XCTAssertNil(app.sessions["desktop"]?.termBundleId)
        app.sessions["cli"] = card(source: "cline", bundle: "bot.cline.app")

        let readBefore = Date().addingTimeInterval(-60)
        app.integrateDiscovered([
            DiscoveredSession(
                sessionId: "desktop", cwd: "/Users/u/project", tty: nil, model: nil, pid: nil,
                modifiedAt: readBefore, recentMessages: [], source: "cline", termBundleId: "bot.cline.app"
            ),
            DiscoveredSession(
                sessionId: "cli", cwd: "/Users/u/other", tty: nil, model: nil, pid: nil,
                modifiedAt: readBefore, recentMessages: [], source: "cline"
            ),
        ])
        XCTAssertEqual(app.sessions["desktop"]?.termBundleId, "bot.cline.app")
        XCTAssertEqual(app.sessions["desktop"]?.isNativeAppMode, true)
        XCTAssertNil(app.sessions["cli"]?.termBundleId)
        XCTAssertEqual(app.sessions["cli"]?.isNativeAppMode, false)

        app.handleEvent(try clineHook("desktop", bundle: "com.googlecode.iterm2"))
        XCTAssertEqual(app.sessions["desktop"]?.termBundleId, "bot.cline.app")
    }

    /// A `cline` CLI run in the app's terminal panel, whose shell the app
    /// spawns itself (src-tauri/src/terminal.rs), carries no app id: a click
    /// finds the app above the CLI's process and raises it. A terminal or
    /// another agent's app above a process is still no host.
    func testACLIRunInTheAppsTerminalPanelJumpsToTheApp() {
        // cline 300 ← zsh 200 ← Cline.app 100; the same under iTerm2 (110)
        // and under ChatGPT, Codex's app (120).
        let apps: [pid_t: String] = [100: "bot.cline.app", 110: "com.googlecode.iterm2", 120: "com.openai.codex"]
        let parents: [pid_t: pid_t] = [
            300: 200, 200: 100, 100: 1,
            310: 210, 210: 110, 110: 1,
            320: 220, 220: 120, 120: 1,
        ]
        func host(_ pid: pid_t) -> String? {
            TerminalActivator.hostClientBundleId(startingAt: pid, appBundleId: { apps[$0] }, parentOf: { parents[$0] })
        }
        XCTAssertEqual(host(300), "bot.cline.app")
        XCTAssertNil(host(310))
        XCTAssertNil(host(320))
    }

    /// The app, and the Cline CLI it bundles beside it (its backend and the
    /// Hub it starts), are the app's processes; a CLI installed on its own
    /// is not.
    func testTheAppsProcessesAreItsOwn() {
        let paths: [pid_t: String] = [
            1: "/Applications/Cline.app/Contents/MacOS/Cline",
            2: "/Applications/Cline.app/Contents/MacOS/cline-cli",
            3: "/opt/homebrew/lib/node_modules/cline/bin/.cline",
            4: "/Users/u/.npm-global/lib/node_modules/@cline/cli-darwin-arm64/bin/cline",
        ]
        let apps = paths.keys.sorted().filter {
            AgentProcessFinder.isNativeAppProcess($0, source: "cline", executablePath: { paths[$0] })
        }
        XCTAssertEqual(apps, [1, 2])
    }
}
