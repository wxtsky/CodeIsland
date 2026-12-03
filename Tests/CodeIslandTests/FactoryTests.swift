import XCTest
@testable import CodeIsland
import CodeIslandCore

/// Factory: the Factory App's bundle ids and processes, and where CodeIsland's
/// hook goes when ~/.factory/hooks.json takes an event over from
/// settings.json. Temp dirs only.
final class FactoryTests: XCTestCase {
    private let fm = FileManager.default
    private var root = ""

    override func setUpWithError() throws {
        root = fm.temporaryDirectory.appendingPathComponent("codeisland-factory-\(UUID().uuidString)").path
        try fm.createDirectory(atPath: root + "/.factory", withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? fm.removeItem(atPath: root)
    }

    // MARK: - App and processes

    func testTheFactoryAppIsKnownByItsBundleIds() {
        for bundleId in ["ai.factory.desktop", "com.electron.factory", "com.factory.app"] {
            var session = SessionSnapshot()
            session.source = "droid"
            session.termBundleId = bundleId
            XCTAssertTrue(session.isNativeAppMode, bundleId)
            XCTAssertEqual(TerminalActivator.nativeAppBundles[bundleId], "Factory", bundleId)
        }
        XCTAssertEqual(TerminalActivator.desktopAppBundleId(forSource: "droid"), "ai.factory.desktop")
        XCTAssertNil(TerminalActivator.sourceToNativeAppBundleId["droid"],
                     "a running Factory app must not take a Droid CLI session's jump")
    }

    func testTheAppAndDroidAreFactorysProcesses() {
        let processes: [pid_t: String] = [
            1: "/Applications/Factory.app/Contents/MacOS/Factory",
            2: "/Applications/Factory.app/Contents/MacOS/Electron",
            3: "/Applications/Factory.app/Contents/Frameworks/Factory Helper (Renderer).app/Contents/MacOS/Factory Helper (Renderer)",
            4: "/Users/u/.local/bin/droid",
            5: "/opt/homebrew/Caskroom/droid/1.25.0/droid",
            6: "/Applications/Cursor.app/Contents/MacOS/Cursor",
        ]
        let pids = AgentProcessFinder.findFactoryPids(
            candidatePids: processes.keys.sorted(),
            executablePath: { processes[$0] },
            arguments: { _ in [] }
        )
        XCTAssertEqual(pids, [1, 2, 3, 4, 5])
    }

    // MARK: - Hooks

    private var settingsPath: String { root + "/.factory/settings.json" }
    private var hooksPath: String { root + "/.factory/hooks.json" }

    private func factoryCLI() throws -> CLIConfig {
        var cli = try XCTUnwrap(ConfigInstaller.allCLIs.first { $0.source == "droid" })
        let root = self.root
        cli.rootOverride = { root }
        return cli
    }

    private func write(_ object: Any, to path: String) throws {
        try fm.createDirectory(atPath: (path as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        try JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .sortedKeys]).write(to: URL(fileURLWithPath: path))
    }

    private func read(_ path: String) throws -> [String: Any] {
        try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: URL(fileURLWithPath: path))) as? [String: Any])
    }

    private func handlers(_ event: String, in hooks: [String: Any]) -> [String] {
        ((hooks[event] as? [[String: Any]]) ?? []).flatMap { group in
            ((group["hooks"] as? [[String: Any]]) ?? []).compactMap { $0["command"] as? String }
        }
    }

    private func ours(_ event: String, in hooks: [String: Any]) -> Bool {
        handlers(event, in: hooks).contains { $0.contains("codeisland") }
    }

    private func group(_ command: String) -> [String: Any] {
        ["matcher": "*", "hooks": [["type": "command", "command": command, "timeout": 30]]]
    }

    func testWithoutHooksJsonEverythingStaysInSettings() throws {
        let cli = try factoryCLI()
        XCTAssertTrue(ConfigInstaller.installExternalHooks(cli: cli, fm: fm))
        let hooks = try XCTUnwrap(try read(settingsPath)["hooks"] as? [String: Any])
        for (event, _, _) in cli.events { XCTAssertTrue(ours(event, in: hooks), event) }
        XCTAssertFalse(fm.fileExists(atPath: hooksPath), "CodeIsland never creates hooks.json")
        XCTAssertTrue(ConfigInstaller.isHooksInstalled(for: cli, fm: fm))
    }

    /// An event hooks.json defines, an empty list included, gets ours there
    /// after the user's; settings.json keeps ours for the rest, and the user's
    /// own handlers stay where they are.
    func testAnEventHooksJsonDefinesGetsOursThere() throws {
        let cli = try factoryCLI()
        XCTAssertTrue(ConfigInstaller.installExternalHooks(cli: cli, fm: fm))   // an earlier install
        var settings = try read(settingsPath)
        var settingsHooks = try XCTUnwrap(settings["hooks"] as? [String: Any])
        settingsHooks["Stop"] = ((settingsHooks["Stop"] as? [Any]) ?? []) + [group("say settings-stop")]
        settings["hooks"] = settingsHooks
        settings["model"] = "custom"
        try write(settings, to: settingsPath)
        try write(["Stop": [group("say hooks-stop")], "PreToolUse": [Any](), "hooksDisabled": false], to: hooksPath)

        XCTAssertFalse(ConfigInstaller.isHooksInstalled(for: cli, fm: fm), "Stop and PreToolUse from settings.json never run")
        XCTAssertTrue(ConfigInstaller.installExternalHooks(cli: cli, fm: fm))

        let standalone = try read(hooksPath)
        XCTAssertEqual(handlers("Stop", in: standalone).first, "say hooks-stop")
        XCTAssertTrue(ours("Stop", in: standalone))
        XCTAssertTrue(ours("PreToolUse", in: standalone))
        XCTAssertEqual(standalone["hooksDisabled"] as? Bool, false)
        XCTAssertNil(standalone["PostToolUse"], "no event added to hooks.json")

        settings = try read(settingsPath)
        settingsHooks = try XCTUnwrap(settings["hooks"] as? [String: Any])
        XCTAssertFalse(ours("Stop", in: settingsHooks))
        XCTAssertFalse(ours("PreToolUse", in: settingsHooks))
        XCTAssertEqual(handlers("Stop", in: settingsHooks), ["say settings-stop"], "the user's own handler stays")
        XCTAssertTrue(ours("PostToolUse", in: settingsHooks))
        XCTAssertEqual(settings["model"] as? String, "custom")
        XCTAssertTrue(ConfigInstaller.isHooksInstalled(for: cli, fm: fm))

        let before = try Data(contentsOf: URL(fileURLWithPath: hooksPath))
        XCTAssertTrue(ConfigInstaller.installExternalHooks(cli: cli, fm: fm))
        XCTAssertEqual(try Data(contentsOf: URL(fileURLWithPath: hooksPath)), before, "a second pass changes nothing")
    }

    /// While hooks.json is absent Droid reads the legacy hooks/hooks.json, and
    /// a new hooks.json would hide it.
    func testTheLegacyFileTakesOursWhileHooksJsonIsAbsent() throws {
        let cli = try factoryCLI()
        let legacy = root + "/.factory/hooks/hooks.json"
        try write(["Stop": [group("say legacy-stop")]], to: legacy)
        XCTAssertTrue(ConfigInstaller.installExternalHooks(cli: cli, fm: fm))
        XCTAssertTrue(ours("Stop", in: try read(legacy)))
        XCTAssertFalse(fm.fileExists(atPath: hooksPath))
        XCTAssertFalse(ours("Stop", in: try XCTUnwrap(try read(settingsPath)["hooks"] as? [String: Any])))
        XCTAssertTrue(ConfigInstaller.isHooksInstalled(for: cli, fm: fm))
    }

    /// Each pass looks again: an event the user takes out of hooks.json (ours
    /// with it) gets ours back in settings.json.
    func testAnEventLeavingHooksJsonGoesBackToSettings() throws {
        let cli = try factoryCLI()
        try write(["Stop": [group("say hooks-stop")]], to: hooksPath)
        XCTAssertTrue(ConfigInstaller.installExternalHooks(cli: cli, fm: fm))
        try write(["SessionStart": [group("say hello")]], to: hooksPath)
        XCTAssertFalse(ConfigInstaller.isHooksInstalled(for: cli, fm: fm))

        XCTAssertTrue(ConfigInstaller.installExternalHooks(cli: cli, fm: fm))
        let settingsHooks = try XCTUnwrap(try read(settingsPath)["hooks"] as? [String: Any])
        XCTAssertTrue(ours("Stop", in: settingsHooks))
        XCTAssertFalse(ours("SessionStart", in: settingsHooks))
        XCTAssertTrue(ours("SessionStart", in: try read(hooksPath)))
        XCTAssertTrue(ConfigInstaller.isHooksInstalled(for: cli, fm: fm))
    }

    /// Switched off, ours goes from both files; every event hooks.json
    /// defined stays defined, so the user's settings.json handlers it
    /// replaced stay replaced.
    func testUninstallTakesOnlyOursFromBothFiles() throws {
        let cli = try factoryCLI()
        try write(["Stop": [group("say hooks-stop")], "PreToolUse": [Any]()], to: hooksPath)
        XCTAssertTrue(ConfigInstaller.installExternalHooks(cli: cli, fm: fm))

        ConfigInstaller.uninstallHooks(cli: cli, fm: fm)
        let standalone = try read(hooksPath)
        XCTAssertEqual(handlers("Stop", in: standalone), ["say hooks-stop"])
        XCTAssertEqual((standalone["PreToolUse"] as? [Any])?.count, 0)
        let settingsHooks = try read(settingsPath)["hooks"] as? [String: Any] ?? [:]
        for (event, _, _) in cli.events { XCTAssertFalse(ours(event, in: settingsHooks), event) }
    }

    func testAnUnreadableHooksJsonIsLeftAlone() throws {
        let cli = try factoryCLI()
        let broken = Data("{ \"Stop\": [ oops".utf8)
        try broken.write(to: URL(fileURLWithPath: hooksPath))
        XCTAssertTrue(ConfigInstaller.installExternalHooks(cli: cli, fm: fm))
        XCTAssertEqual(try Data(contentsOf: URL(fileURLWithPath: hooksPath)), broken)
        XCTAssertTrue(ours("Stop", in: try XCTUnwrap(try read(settingsPath)["hooks"] as? [String: Any])))
    }
}
