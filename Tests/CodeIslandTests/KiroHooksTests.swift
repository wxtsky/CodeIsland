import XCTest
@testable import CodeIsland
import CodeIslandCore

/// Kiro CLI's hooks: CodeIsland's files in ~/.kiro/hooks for its V3 harness,
/// the agent file for V2 (kept as the list V3 rewrites it to), and one event
/// on the island when a V3 session runs both. Temp dirs only.
@MainActor
final class KiroHooksTests: XCTestCase {
    private let fm = FileManager.default
    private var root = ""
    private var played: [String] = []
    private var savedArguments: [String: Any] = [:]

    override func setUpWithError() throws {
        root = fm.temporaryDirectory.appendingPathComponent("codeisland-kiro-\(UUID().uuidString)").path
        try fm.createDirectory(atPath: root, withIntermediateDirectories: true)
        played = []
        SoundManager.shared.playSink = { [weak self] name in
            self?.played.append(name)
        }
        // Pinned in this process's argument domain, which outranks the
        // defaults every `swift test` on this Mac shares: another run can't
        // turn a sound off between a test's two turns, and a locked screen
        // doesn't hold one back.
        savedArguments = UserDefaults.standard.volatileDomain(forName: UserDefaults.argumentDomain)
        let pinned: [String: Any] = [
            SettingsKey.soundEnabled: true,
            SettingsKey.soundTaskComplete: true,
            SettingsKey.soundPromptSubmit: true,
            SettingsKey.quietHoursEnabled: false,
            SettingsKey.autoMuteWhenAway: false,
        ]
        UserDefaults.standard.setVolatileDomain(
            savedArguments.merging(pinned) { _, pinnedValue in pinnedValue },
            forName: UserDefaults.argumentDomain
        )
    }

    override func tearDownWithError() throws {
        SoundManager.shared.playSink = nil
        UserDefaults.standard.setVolatileDomain(savedArguments, forName: UserDefaults.argumentDomain)
        try? fm.removeItem(atPath: root)
    }

    // MARK: - Files

    private var kiroRoot: String { root + "/.kiro" }
    private var agentPath: String { kiroRoot + "/agents/codeisland.json" }
    private var statusPath: String { kiroRoot + "/hooks/codeisland.json" }
    private var approvalsPath: String { kiroRoot + "/hooks/codeisland-approvals.json" }

    private func kiroCLI() throws -> CLIConfig {
        var cli = try XCTUnwrap(ConfigInstaller.allCLIs.first { $0.source == "kiro" })
        let root = self.root
        cli.rootOverride = { root }
        return cli
    }

    private func read(_ path: String) throws -> [String: Any] {
        try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: URL(fileURLWithPath: path))) as? [String: Any])
    }

    private func write(_ object: Any, to path: String) throws {
        try fm.createDirectory(atPath: (path as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        try JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .sortedKeys]).write(to: URL(fileURLWithPath: path))
    }

    private func bytes(_ path: String) throws -> Data {
        try Data(contentsOf: URL(fileURLWithPath: path))
    }

    private func list(_ path: String) throws -> [[String: Any]] {
        try XCTUnwrap(try read(path)["hooks"] as? [[String: Any]])
    }

    private func command(_ hook: [String: Any]) -> String? {
        (hook["action"] as? [String: Any])?["command"] as? String
    }

    private func isOurs(_ hook: [String: Any]) -> Bool {
        command(hook)?.contains("codeisland-bridge --source kiro") == true
    }

    private func userHook(_ name: String, trigger: String) -> [String: Any] {
        ["name": name, "trigger": trigger, "action": ["type": "command", "command": "npm run \(name)"]]
    }

    // MARK: - Install

    func testNothingIsWrittenWithoutKiro() throws {
        let cli = try kiroCLI()
        XCTAssertTrue(ConfigInstaller.installExternalHooks(cli: cli, fm: fm))
        XCTAssertFalse(fm.fileExists(atPath: kiroRoot))
    }

    /// V3 needs no `--agent`: its folder runs CodeIsland's hooks in every
    /// session. The agent file stays for V2.
    func testAnInstallWritesV3sFilesAndV2sAgent() throws {
        try fm.createDirectory(atPath: kiroRoot, withIntermediateDirectories: true)
        let cli = try kiroCLI()
        XCTAssertTrue(ConfigInstaller.installExternalHooks(cli: cli, fm: fm))

        let status = try read(statusPath)
        XCTAssertEqual(status["version"] as? String, "v1")
        let statusHooks = try list(statusPath)
        XCTAssertEqual(statusHooks.map { $0["trigger"] as? String },
                       ["SessionStart", "UserPromptSubmit", "PreToolUse", "PostToolUse", "Stop", "SessionEnd"])
        for hook in statusHooks {
            XCTAssertTrue(isOurs(hook))
            XCTAssertEqual((hook["action"] as? [String: Any])?["type"] as? String, "command")
            XCTAssertEqual(hook["timeout"] as? Int, 5)
            XCTAssertNil(hook["matcher"], "every tool")
            XCTAssertNotNil(hook["name"])
        }

        // PermissionRequest (Kiro CLI 3.4) alone in its own file.
        let approvals = try list(approvalsPath)
        XCTAssertEqual(approvals.map { $0["trigger"] as? String }, ["PermissionRequest"])
        XCTAssertEqual(approvals.first?["timeout"] as? Int, 86400)
        XCTAssertTrue(approvals.allSatisfy(isOurs))
        XCTAssertEqual(try read(approvalsPath)["version"] as? String, "v1")

        let agent = try read(agentPath)
        XCTAssertEqual(agent["name"] as? String, "codeisland")
        XCTAssertTrue((agent["description"] as? String)?.contains("kiro-cli --agent codeisland") == true)
        let agentHooks = try XCTUnwrap(agent["hooks"] as? [String: Any])
        XCTAssertEqual(Set(agentHooks.keys), ["agentSpawn", "userPromptSubmit", "preToolUse", "postToolUse", "stop"])
        XCTAssertTrue(ConfigInstaller.isHooksInstalled(for: cli, fm: fm))

        let before = try [statusPath, approvalsPath, agentPath].map(bytes)
        XCTAssertTrue(ConfigInstaller.installExternalHooks(cli: cli, fm: fm))
        XCTAssertEqual(try [statusPath, approvalsPath, agentPath].map(bytes), before, "a second pass changes nothing")
    }

    /// A V3 build from before PermissionRequest may refuse the trigger; the
    /// rest of CodeIsland's hooks are in a file it still reads. Either file
    /// missing is not an install.
    func testEachV3FileIsCheckedAndPutBack() throws {
        try fm.createDirectory(atPath: kiroRoot, withIntermediateDirectories: true)
        let cli = try kiroCLI()
        XCTAssertTrue(ConfigInstaller.installExternalHooks(cli: cli, fm: fm))
        for path in [approvalsPath, statusPath] {
            try fm.removeItem(atPath: path)
            XCTAssertFalse(ConfigInstaller.isHooksInstalled(for: cli, fm: fm), path)
            XCTAssertTrue(ConfigInstaller.installExternalHooks(cli: cli, fm: fm))
            XCTAssertTrue(ConfigInstaller.isHooksInstalled(for: cli, fm: fm), path)
        }
    }

    func testTheUsersHooksAreLeftWhereTheyAre() throws {
        try fm.createDirectory(atPath: kiroRoot, withIntermediateDirectories: true)
        let theirs = kiroRoot + "/hooks/lint.json"
        try write(["version": "v1", "hooks": [userHook("lint", trigger: "PostToolUse")]], to: theirs)
        // A hook the user added to CodeIsland's own file stays too, before ours.
        try write(["version": "v1", "hooks": [userHook("audit", trigger: "PreToolUse")], "note": "mine"], to: statusPath)
        let theirsBefore = try bytes(theirs)
        let cli = try kiroCLI()

        XCTAssertTrue(ConfigInstaller.installExternalHooks(cli: cli, fm: fm))
        XCTAssertEqual(try bytes(theirs), theirsBefore)
        let status = try list(statusPath)
        XCTAssertEqual(status.first?["name"] as? String, "audit")
        XCTAssertEqual(status.dropFirst().count, 6)
        XCTAssertEqual(try read(statusPath)["note"] as? String, "mine")

        ConfigInstaller.uninstallHooks(cli: cli, fm: fm)
        XCTAssertEqual(try bytes(theirs), theirsBefore)
        XCTAssertEqual(try list(statusPath).map { $0["name"] as? String }, ["audit"])
        XCTAssertEqual(try list(approvalsPath).count, 0, "the file stays, with the list it must have")
        XCTAssertEqual(try read(approvalsPath)["version"] as? String, "v1")
        XCTAssertNil(try read(agentPath)["hooks"])
        XCTAssertEqual(try read(agentPath)["name"] as? String, "codeisland")
    }

    func testAnUnreadableV3FileIsLeftAlone() throws {
        try fm.createDirectory(atPath: kiroRoot + "/hooks", withIntermediateDirectories: true)
        let broken = Data("{ \"version\": \"v1\", \"hooks\": [ oops".utf8)
        try broken.write(to: URL(fileURLWithPath: statusPath))
        let cli = try kiroCLI()
        XCTAssertFalse(ConfigInstaller.installExternalHooks(cli: cli, fm: fm))
        XCTAssertEqual(try bytes(statusPath), broken)
        XCTAssertFalse(ConfigInstaller.isHooksInstalled(for: cli, fm: fm))
    }

    // MARK: - The agent file once V3 has listed it

    /// What a V3 launch makes of the V2 agent file (.json.bak beside it):
    /// one list entry per hook, the camelCase event kept as the trigger.
    private func listedAgent(command: String, droppingTrigger dropped: String? = nil) -> [String: Any] {
        let triggers: [String] = ["agentSpawn", "userPromptSubmit", "preToolUse", "postToolUse", "stop"]
        let ours = triggers
            .filter { $0 != dropped }
            .map { trigger -> [String: Any] in
                [
                    "name": "\(trigger)-0",
                    "trigger": trigger,
                    "matcher": "*",
                    "action": ["type": "command", "command": command],
                    "timeout": 5,
                ]
            }
        return [
            "name": "codeisland",
            "description": "Auto-generated by CodeIsland",
            "hooks": ours + [userHook("lint", trigger: "PostToolUse")],
            "kiroUpgrade": ["generated": "v3"],
        ]
    }

    private func installedCommand(_ cli: CLIConfig) throws -> String {
        let agent = try read(agentPath)
        let stop = try XCTUnwrap((agent["hooks"] as? [String: Any])?["stop"] as? [[String: Any]])
        return try XCTUnwrap(stop.first?["command"] as? String)
    }

    func testAListedAgentCountsAsInstalledAndIsLeftAsItIs() throws {
        try fm.createDirectory(atPath: kiroRoot, withIntermediateDirectories: true)
        let cli = try kiroCLI()
        XCTAssertTrue(ConfigInstaller.installExternalHooks(cli: cli, fm: fm))
        try write(listedAgent(command: try installedCommand(cli)), to: agentPath)
        let listed = try bytes(agentPath)

        XCTAssertTrue(ConfigInstaller.isHooksInstalled(for: cli, fm: fm))
        XCTAssertTrue(ConfigInstaller.installExternalHooks(cli: cli, fm: fm))
        XCTAssertEqual(try bytes(agentPath), listed, "never turned back into V2's object")
    }

    func testAListedAgentMissingOneOfOursGetsItBackAsAListEntry() throws {
        try fm.createDirectory(atPath: kiroRoot, withIntermediateDirectories: true)
        let cli = try kiroCLI()
        XCTAssertTrue(ConfigInstaller.installExternalHooks(cli: cli, fm: fm))
        try write(listedAgent(command: try installedCommand(cli), droppingTrigger: "stop"), to: agentPath)
        XCTAssertFalse(ConfigInstaller.isHooksInstalled(for: cli, fm: fm))

        XCTAssertTrue(ConfigInstaller.installExternalHooks(cli: cli, fm: fm))
        let agent = try read(agentPath)
        let hooks = try XCTUnwrap(agent["hooks"] as? [[String: Any]])
        XCTAssertEqual(hooks.first { !isOurs($0) }?["name"] as? String, "lint")
        XCTAssertEqual(hooks.filter(isOurs).compactMap { $0["trigger"] as? String },
                       ["agentSpawn", "userPromptSubmit", "preToolUse", "postToolUse", "stop"])
        XCTAssertEqual(hooks.first?["name"] as? String, "agentSpawn-0", "the entries V3 wrote stay as they are")
        XCTAssertNotNil(agent["kiroUpgrade"])
        XCTAssertTrue(ConfigInstaller.isHooksInstalled(for: cli, fm: fm))
    }

    func testUninstallTakesOursOutOfAListedAgent() throws {
        try fm.createDirectory(atPath: kiroRoot, withIntermediateDirectories: true)
        let cli = try kiroCLI()
        XCTAssertTrue(ConfigInstaller.installExternalHooks(cli: cli, fm: fm))
        try write(listedAgent(command: try installedCommand(cli)), to: agentPath)

        ConfigInstaller.uninstallHooks(cli: cli, fm: fm)
        let agent = try read(agentPath)
        XCTAssertEqual((agent["hooks"] as? [[String: Any]])?.map { $0["name"] as? String }, ["lint"])
        XCTAssertNotNil(agent["kiroUpgrade"])
        XCTAssertEqual(try list(statusPath).count, 0)
    }

    // MARK: - One event on the island

    /// The stdin Kiro CLI's V3 hands each hook of an event, as the bridge
    /// forwards it (its digest from those bytes).
    private func delivered(_ stdin: [String: Any]) throws -> HookEvent {
        let bytes = try JSONSerialization.data(withJSONObject: stdin)
        let intake = try XCTUnwrap(HookIntake(stdin: stdin, facts: HookIntake.Facts(
            sourceTag: "kiro",
            stdinDigest: { CursorHookPayload.deliveryDigest(of: bytes) }
        )))
        return try XCTUnwrap(HookEvent(from: JSONSerialization.data(withJSONObject: intake.payload)))
    }

    /// A V3 session started with `--agent codeisland` runs CodeIsland's hook
    /// from ~/.kiro/hooks and from the agent: the island hears each event
    /// once. The next turn's Stop reads the same as this one's, and is still
    /// an event of its own.
    func testAV3SessionWithTheAgentChimesOncePerEvent() throws {
        let appState = AppState()
        let stop: [String: Any] = [
            "hook_event_name": "Stop", "session_id": "sess_5e748cf0", "cwd": "/Users/u/project",
        ]
        for turn in 1...2 {
            if turn == 2 { Thread.sleep(forTimeInterval: KiroHookPayload.repeatWindow + 0.2) }
            let prompt: [String: Any] = [
                "hook_event_name": "UserPromptSubmit", "session_id": "sess_5e748cf0",
                "cwd": "/Users/u/project", "prompt": "",
            ]
            for stdin in [prompt, stop] {
                appState.handleEvent(try delivered(stdin))
                appState.handleEvent(try delivered(stdin))
            }
            XCTAssertEqual(appState.sessions["sess_5e748cf0"]?.status, .idle, "turn \(turn)")
        }
        XCTAssertEqual(played, ["8bit_submit", "8bit_complete", "8bit_submit", "8bit_complete"])
        XCTAssertEqual(appState.sessions["sess_5e748cf0"]?.source, "kiro")
    }

    /// V2 runs the agent's hooks alone: each delivery is an event.
    func testV2DeliveriesAreNeverMerged() throws {
        let appState = AppState()
        let prompt: [String: Any] = [
            "hook_event_name": "userPromptSubmit", "session_id": "4c1f0a52-0000-4000-8000-000000000001",
            "cwd": "/Users/u/project", "prompt": "again",
        ]
        appState.handleEvent(try delivered(prompt))
        appState.handleEvent(try delivered(prompt))
        XCTAssertEqual(played, ["8bit_submit", "8bit_submit"])
    }
}
