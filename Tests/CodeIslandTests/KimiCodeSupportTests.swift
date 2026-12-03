import XCTest
@testable import CodeIsland
import CodeIslandCore

/// Kimi Code (MoonshotAI/kimi-code): the hooks only its own home gets, the
/// approval prompts it shows in its terminal and reports to the island, its
/// npm install and its desktop app.
@MainActor
final class KimiCodeSupportTests: XCTestCase {
    private var played: [String] = []
    private var savedDefaults: [String: Any?] = [:]
    private var savedVersionProvider: (() -> String?)?
    private let watchedKeys = [
        SettingsKey.soundEnabled,
        SettingsKey.soundTaskComplete,
        SettingsKey.soundTaskError,
        SettingsKey.soundApprovalNeeded,
        SettingsKey.soundPromptSubmit,
        SettingsKey.quietHoursEnabled,
        SettingsKey.autoMuteWhenAway,
        SettingsKey.completionNotificationStyle,
    ]

    override func setUp() {
        super.setUp()
        played = []
        for key in watchedKeys {
            savedDefaults[key] = UserDefaults.standard.object(forKey: key)
        }
        savedVersionProvider = ConfigInstaller.kimiCodeVersionProvider
        SoundManager.shared.playSink = { [weak self] name in self?.played.append(name) }
        for key in [
            SettingsKey.soundEnabled, SettingsKey.soundTaskComplete, SettingsKey.soundTaskError,
            SettingsKey.soundApprovalNeeded, SettingsKey.soundPromptSubmit,
        ] {
            UserDefaults.standard.set(true, forKey: key)
        }
        UserDefaults.standard.set(false, forKey: SettingsKey.quietHoursEnabled)
        UserDefaults.standard.set(false, forKey: SettingsKey.autoMuteWhenAway)
        UserDefaults.standard.set("expand", forKey: SettingsKey.completionNotificationStyle)
    }

    override func tearDown() {
        SoundManager.shared.playSink = nil
        if let savedVersionProvider { ConfigInstaller.kimiCodeVersionProvider = savedVersionProvider }
        for key in watchedKeys {
            if let value = savedDefaults[key] ?? nil {
                UserDefaults.standard.set(value, forKey: key)
            } else {
                UserDefaults.standard.removeObject(forKey: key)
            }
        }
        savedDefaults = [:]
        super.tearDown()
    }

    private func hook(_ payload: [String: Any]) throws -> HookEvent {
        try XCTUnwrap(HookEvent(from: JSONSerialization.data(withJSONObject: payload)))
    }

    private func kimi(_ event: String, _ sessionId: String, _ extra: [String: Any] = [:]) throws -> HookEvent {
        var payload: [String: Any] = [
            "hook_event_name": event, "session_id": sessionId, "cwd": "/Users/dev/app", "_source": "kimi",
        ]
        payload.merge(extra) { _, new in new }
        return try hook(payload)
    }

    private func prompt(_ event: String, _ sessionId: String, call: String, command: String, decision: String? = nil) throws -> HookEvent {
        var extra: [String: Any] = [
            "id": "approval_\(call)", "agent_id": "main", "turn_id": 2, "tool_call_id": call,
            "tool_name": "Shell", "action": "Run a shell command",
            "display": ["kind": "command", "command": command], "tool_input": ["command": command],
        ]
        if let decision { extra["decision"] = decision }
        return try kimi(event, sessionId, extra)
    }

    private func tool(_ event: String, _ sessionId: String, call: String, path: String) throws -> HookEvent {
        try kimi(event, sessionId, ["tool_name": "ReadFile", "tool_call_id": call, "tool_input": ["path": path]])
    }

    // MARK: - Approval prompts

    /// Kimi's PermissionRequest only reports the prompt it shows in its own
    /// terminal: never held as a card, mirrored as activity.
    func testKimiPromptIsActivityNotACard() throws {
        XCTAssertEqual(HookServer.routeKind(for: try prompt("PermissionRequest", "k", call: "c1", command: "ls")), .event)
        XCTAssertEqual(HookServer.routeKind(for: try hook([
            "hook_event_name": "PermissionRequest", "session_id": "c", "_source": "claude", "tool_name": "Bash",
        ])), .permission)
        XCTAssertEqual(
            RemovedSessionRevivalEvidence.forHookEvent(try prompt("PermissionRequest", "k", call: "c1", command: "ls"), normalizedEventName: "PermissionRequest"),
            .blockingRequest,
            "a prompt blocks the agent on the user, so a removed card comes back for it"
        )
    }

    /// The card waits on the prompt, display-only, and rings once as it
    /// begins. The agent's other calls of the step finish beside it without
    /// ending the wait; the prompt's own answer does.
    func testKimiPromptWaitsAndRingsOnce() throws {
        let appState = AppState()
        let sessionId = "kimi-wait"
        appState.handleEvent(try kimi("UserPromptSubmit", sessionId, ["prompt": "clean up"]))
        appState.handleEvent(try tool("PreToolUse", sessionId, call: "c0", path: "README.md"))
        appState.handleEvent(try kimi("PreToolUse", sessionId, ["tool_name": "Shell", "tool_call_id": "c1", "tool_input": ["command": "rm -rf build"]]))
        played = []

        appState.handleEvent(try prompt("PermissionRequest", sessionId, call: "c1", command: "rm -rf build"))
        XCTAssertEqual(appState.sessions[sessionId]?.status, .waitingApproval)
        XCTAssertEqual(appState.sessions[sessionId]?.toolDescription, "rm -rf build")
        XCTAssertEqual(appState.displayOnlyWaitKind(forSession: sessionId), .approval)
        XCTAssertTrue(appState.permissionQueue.isEmpty, "the island holds nothing to answer")
        XCTAssertEqual(played, ["8bit_approval"])

        appState.handleEvent(try tool("PostToolUse", sessionId, call: "c0", path: "README.md"))
        XCTAssertEqual(appState.sessions[sessionId]?.status, .waitingApproval, "another call finishing says nothing of the prompt")

        appState.handleEvent(try prompt("PermissionRequest", sessionId, call: "c2", command: "git push"))
        XCTAssertEqual(played, ["8bit_approval"], "a second prompt while one is up does not ring again")

        appState.handleEvent(try prompt("PermissionResult", sessionId, call: "c1", command: "rm -rf build", decision: "approved"))
        XCTAssertEqual(appState.sessions[sessionId]?.status, .waitingApproval)
        appState.handleEvent(try prompt("PermissionResult", sessionId, call: "c2", command: "git push", decision: "approved"))
        XCTAssertEqual(appState.sessions[sessionId]?.status, .running)
        XCTAssertNil(appState.displayOnlyWaitKind(forSession: sessionId))
        XCTAssertEqual(played, ["8bit_approval"])
    }

    /// A prompt whose answer never arrived goes with its turn.
    func testKimiPromptEndsWithTheTurn() throws {
        let appState = AppState()
        let sessionId = "kimi-wait-stop"
        appState.handleEvent(try kimi("UserPromptSubmit", sessionId, ["prompt": "clean up"]))
        appState.handleEvent(try prompt("PermissionRequest", sessionId, call: "c1", command: "rm -rf build"))
        appState.handleEvent(try kimi("Stop", sessionId))
        XCTAssertEqual(appState.sessions[sessionId]?.status, .idle)
        XCTAssertNil(appState.displayOnlyWaitKind(forSession: sessionId))
    }

    // MARK: - Turn ends

    /// Esc: Interrupt in place of Stop. The turn is over without a chime.
    func testKimiInterruptIsQuiet() throws {
        let appState = AppState()
        let sessionId = "kimi-esc"
        appState.handleEvent(try kimi("UserPromptSubmit", sessionId, ["prompt": "go"]))
        played = []
        appState.handleEvent(try kimi("Interrupt", sessionId, ["turn_id": 2, "reason": "cancelled"]))
        XCTAssertEqual(appState.sessions[sessionId]?.status, .idle)
        XCTAssertEqual(appState.sessions[sessionId]?.interrupted, true)
        XCTAssertEqual(played, [])
    }

    /// A turn that died on an error reads ERROR on its card and rings the
    /// error sound, not the chime.
    func testKimiStopFailureRingsTheErrorSound() throws {
        let appState = AppState()
        let sessionId = "kimi-failed"
        appState.handleEvent(try kimi("UserPromptSubmit", sessionId, ["prompt": "go"]))
        played = []
        appState.handleEvent(try kimi("StopFailure", sessionId, ["error_type": "APIStatusError", "error_message": "429 Too Many Requests"]))
        XCTAssertEqual(appState.sessions[sessionId]?.status, .idle)
        XCTAssertEqual(appState.sessions[sessionId]?.lastTurnFailed, true)
        XCTAssertEqual(played, ["8bit_error"])
    }

    // MARK: - Hooks

    private func makeHome() throws -> URL {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent("kimi-home-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        return home
    }

    private func kimiCLI(configPath: String) -> CLIConfig {
        CLIConfig(
            name: "Kimi Code CLI", source: "kimi", configPath: configPath, configKey: "hooks",
            format: .kimi, events: ConfigInstaller.defaultEvents(for: .kimi)
        )
    }

    private func installedEvents(_ path: String) throws -> Set<String> {
        let contents = try String(contentsOfFile: path, encoding: .utf8)
        return Set(contents.components(separatedBy: "\n").compactMap { line -> String? in
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard trimmed.hasPrefix("event = ") else { return nil }
            return trimmed.dropFirst("event = ".count).trimmingCharacters(in: CharacterSet(charactersIn: "\""))
        })
    }

    /// ~/.kimi-code gets Kimi Code's own hooks; ~/.kimi (kimi-cli) keeps the
    /// table it always had.
    func testKimiCodeHomeGetsItsOwnHooks() throws {
        ConfigInstaller.kimiCodeVersionProvider = { "2.8.1" }
        let fm = FileManager.default
        let home = try makeHome()
        defer { try? fm.removeItem(at: home) }
        let modernDir = home.appendingPathComponent(".kimi-code")
        let legacyDir = home.appendingPathComponent(".kimi")
        try fm.createDirectory(at: modernDir, withIntermediateDirectories: true)
        try fm.createDirectory(at: legacyDir, withIntermediateDirectories: true)
        let modern = kimiCLI(configPath: modernDir.appendingPathComponent("config.toml").path)
        let legacy = kimiCLI(configPath: legacyDir.appendingPathComponent("config.toml").path)

        XCTAssertTrue(ConfigInstaller.installKimiHooks(cli: modern, fm: fm))
        XCTAssertTrue(ConfigInstaller.installKimiHooks(cli: legacy, fm: fm))
        let own: Set<String> = ["StopFailure", "Interrupt", "PermissionRequest", "PermissionResult"]
        let shared = Set(ConfigInstaller.defaultEvents(for: .kimi).map { $0.0 })
        XCTAssertEqual(try installedEvents(modern.fullPath), shared.union(own))
        XCTAssertEqual(try installedEvents(legacy.fullPath), shared)
        XCTAssertTrue(ConfigInstaller.isKimiHooksInstalled(at: modern.fullPath, cli: modern, fm: fm))
        XCTAssertTrue(ConfigInstaller.isKimiHooksInstalled(at: legacy.fullPath, cli: legacy, fm: fm))
    }

    /// A Kimi Code home that still has only the shared table is not fully
    /// installed, so the next repair pass adds Kimi Code's own hooks; a
    /// second install leaves one block per event.
    func testAnEarlierKimiCodeInstallIsUpgraded() throws {
        ConfigInstaller.kimiCodeVersionProvider = { "2.8.1" }
        let fm = FileManager.default
        let home = try makeHome()
        defer { try? fm.removeItem(at: home) }
        let dir = home.appendingPathComponent(".kimi-code")
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        let cli = kimiCLI(configPath: dir.appendingPathComponent("config.toml").path)
        let earlier = kimiCLI(configPath: home.appendingPathComponent("earlier.toml").path)
        XCTAssertTrue(ConfigInstaller.installKimiHooks(cli: earlier, fm: fm))
        try fm.copyItem(atPath: earlier.fullPath, toPath: cli.fullPath)
        XCTAssertFalse(ConfigInstaller.isKimiHooksInstalled(at: cli.fullPath, cli: cli, fm: fm))

        XCTAssertTrue(ConfigInstaller.installKimiHooks(cli: cli, fm: fm))
        XCTAssertTrue(ConfigInstaller.installKimiHooks(cli: cli, fm: fm))
        XCTAssertTrue(ConfigInstaller.isKimiHooksInstalled(at: cli.fullPath, cli: cli, fm: fm))
        let contents = try String(contentsOfFile: cli.fullPath, encoding: .utf8)
        XCTAssertEqual(contents.components(separatedBy: "event = \"Interrupt\"").count, 2, "one Interrupt hook")
        XCTAssertEqual(contents.components(separatedBy: "[[hooks]]").count - 1, ConfigInstaller.kimiEvents(for: cli).count)
    }

    // MARK: - Processes and the desktop app

    func testProcessDiscoveryFindsEveryInstall() {
        let paths: [pid_t: String] = [
            10: "/Users/u/.kimi-code/bin/kimi",
            11: "/opt/homebrew/bin/node",
            12: "/Users/u/.local/bin/kimi",
            20: "/opt/homebrew/bin/node",
            21: "/Users/u/.kimi-tools/bin/helper",
        ]
        let argv: [pid_t: [String]] = [
            11: ["node", "/opt/homebrew/lib/node_modules/@moonshot-ai/kimi-code/dist/main.mjs"],
            20: ["node", "/opt/homebrew/lib/node_modules/@moonshot-ai/kimi-sdk/dist/cli.mjs"],
        ]
        let found = AgentProcessFinder.findKimiPids(
            candidatePids: paths.keys.sorted(),
            executablePath: { paths[$0] },
            arguments: { argv[$0] ?? paths[$0].map { [$0] } }
        )
        XCTAssertEqual(Set(found), [10, 11, 12])
    }

    func testDesktopAppsProcessesAreNative() {
        for app in ["Kimi Code", "Kimi Code Preview", "Kimi Code Canary"] {
            XCTAssertTrue(AgentProcessFinder.isNativeAppProcess(
                1, source: "kimi", executablePath: { _ in "/Applications/\(app).app/Contents/MacOS/\(app)" }
            ), app)
        }
        XCTAssertFalse(AgentProcessFinder.isNativeAppProcess(1, source: "kimi", executablePath: { _ in "/Users/u/.kimi-code/bin/kimi" }))
    }

    func testDesktopAppsSessionIsTheAppsOwn() {
        for (bundleId, name) in [
            ("com.kimi.code.desktop", "Kimi Code"),
            ("com.kimi.code.desktop.preview", "Kimi Code Preview"),
            ("com.kimi.code.desktop.canary", "Kimi Code Canary"),
        ] {
            var session = SessionSnapshot()
            session.source = "kimi"
            session.termBundleId = bundleId
            XCTAssertTrue(session.isNativeAppMode, bundleId)
            XCTAssertEqual(session.terminalName, name)
            XCTAssertEqual(SessionSnapshot.sourceForAppBundleId(bundleId), "kimi")
            XCTAssertEqual(TerminalActivator.nativeAppBundles[bundleId], name)
        }
        var terminal = SessionSnapshot()
        terminal.source = "kimi"
        terminal.termBundleId = "com.apple.Terminal"
        XCTAssertFalse(terminal.isNativeAppMode)
    }
}
