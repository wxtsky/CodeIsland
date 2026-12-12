import XCTest
@testable import CodeIsland
@testable import CodeIslandCore

/// Antigravity 2.0 (2026-05-19) gave com.google.antigravity to a new agent app
/// and moved the editor to Antigravity IDE.app (com.google.antigravity-ide).
/// The app, the editor and the agy CLI all read ~/.gemini/config/hooks.json
/// (https://antigravity.google/docs/hooks).
final class GoogleAntigravity2Tests: XCTestCase {
    private var root: String!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("ag2-\(UUID().uuidString)").path
        try FileManager.default.createDirectory(atPath: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(atPath: root)
    }

    // MARK: - Bundles and names

    func testEditorBundleIsGoogleAntigravity() {
        XCTAssertEqual(SessionSnapshot.sourceForAppBundleId("com.google.antigravity-ide"), "google-antigravity")
        XCTAssertEqual(SessionSnapshot.sourceForAppBundleId("com.google.antigravity"), "google-antigravity")
        for spelling in ["agy-ide", "Antigravity IDE", "antigravity-ide", "agy", "antigravity-cli"] {
            XCTAssertEqual(SessionSnapshot.normalizedSupportedSource(spelling), "google-antigravity", spelling)
        }

        // Claude Code in the editor's terminal: the badge names the editor.
        var claude = SessionSnapshot()
        claude.source = "claude"
        claude.termBundleId = "com.google.antigravity-ide"
        XCTAssertEqual(claude.terminalName, "Antigravity IDE")
        XCTAssertEqual(claude.mascotSource, "claude")

        var app = SessionSnapshot()
        app.source = "claude"
        app.termBundleId = "com.google.antigravity"
        XCTAssertEqual(app.terminalName, "Antigravity")
    }

    /// A click brings the app the session runs in to the front.
    func testBothAppsAreRaisedByBundleId() {
        XCTAssertNotNil(TerminalActivator.nativeAppBundles["com.google.antigravity"])
        XCTAssertNotNil(TerminalActivator.nativeAppBundles["com.google.antigravity-ide"])
        // agy runs in terminals: no source-wide app jump that could steal one.
        XCTAssertNil(TerminalActivator.sourceToNativeAppBundleId["google-antigravity"])
    }

    func testIslandAndBuddyDrawTheAntigravityMascot() {
        XCTAssertEqual(MascotID(sourceName: "google-antigravity"), .antigravity)
        XCTAssertEqual(MascotID(sourceName: "antigravity"), .antigravity)
        XCTAssertEqual(MascotID.antigravity.sourceName, "google-antigravity")
        XCTAssertEqual(MascotID(sourceName: "gemini"), .gemini)
    }

    func testSavedDefaultMascotFollowsTheSource() throws {
        let suite = "ag2-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        defaults.set("antigravity", forKey: SettingsKey.defaultSource)
        SettingsManager.renameRetiredSources(in: defaults)
        XCTAssertEqual(defaults.string(forKey: SettingsKey.defaultSource), "google-antigravity")

        defaults.set("gemini", forKey: SettingsKey.defaultSource)
        SettingsManager.renameRetiredSources(in: defaults)
        XCTAssertEqual(defaults.string(forKey: SettingsKey.defaultSource), "gemini")
    }

    // MARK: - Processes

    func testAppsAndCLIAreGoogleAntigravitysProcesses() {
        let paths: [pid_t: String] = [
            1: "/Applications/Antigravity.app/Contents/MacOS/Antigravity",
            2: "/Applications/Antigravity IDE.app/Contents/MacOS/Electron",
            3: "/Applications/Antigravity IDE.app/Contents/Frameworks/Antigravity IDE Helper (Renderer).app/Contents/MacOS/Antigravity IDE Helper (Renderer)",
            4: "/opt/homebrew/bin/agy",
            5: "/Users/test/.antigravity/antigravity/bin/antigravity",
            6: "/Applications/Gemini.app/Contents/MacOS/Gemini",
            7: "/usr/local/bin/node",
        ]
        let args: [pid_t: [String]] = [
            7: ["node", "/Users/test/.npm/lib/node_modules/@google/antigravity-cli/dist/agy.js"],
        ]
        let found = AgentProcessFinder.findGoogleAntigravityPids(
            candidatePids: Array(1...7),
            executablePath: { paths[$0] },
            arguments: { args[$0] }
        )
        XCTAssertEqual(found, [1, 2, 4, 5, 7], "the main processes, agy and the editor's launcher; no helper")

        for pid: pid_t in [1, 2, 3] {
            XCTAssertTrue(AgentProcessFinder.isNativeAppProcess(pid, source: "google-antigravity", executablePath: { paths[$0] }), "\(pid)")
        }
        XCTAssertFalse(AgentProcessFinder.isNativeAppProcess(6, source: "google-antigravity", executablePath: { paths[$0] }))
        // The new agent app's main process is no "antigravity" fork's.
        XCTAssertFalse(AgentProcessFinder.isNativeAppProcess(1, source: "antigravity", executablePath: { paths[$0] }))
    }

    // MARK: - Detection and install

    func testEveryAntigravityDataFolderCountsButBareGeminiDoesNot() throws {
        let fm = FileManager.default
        let gemini = root + "/.gemini"
        try fm.createDirectory(atPath: gemini + "/tmp", withIntermediateDirectories: true)
        fm.createFile(atPath: gemini + "/settings.json", contents: Data("{}".utf8))
        XCTAssertFalse(ConfigInstaller.antigravityPresenceDetected(geminiRoot: gemini, fm: fm),
                       "a Gemini CLI home is not Antigravity's")

        for folder in ["antigravity", "antigravity-ide", "antigravity-cli", "config"] {
            let path = gemini + "/" + folder
            try fm.createDirectory(atPath: path, withIntermediateDirectories: true)
            XCTAssertTrue(ConfigInstaller.antigravityPresenceDetected(geminiRoot: gemini, fm: fm), folder)
            try fm.removeItem(atPath: path)
        }
    }

    func testInstallsWhereOnlyTheAppHasRun() throws {
        let fm = FileManager.default
        var cli = try XCTUnwrap(ConfigInstaller.allCLIs.first { $0.source == "google-antigravity" })
        let home = root!
        cli.rootOverride = { home + "/.gemini" }

        try fm.createDirectory(atPath: home + "/.gemini", withIntermediateDirectories: true)
        XCTAssertTrue(ConfigInstaller.installExternalHooks(cli: cli, fm: fm))
        XCTAssertFalse(fm.fileExists(atPath: home + "/.gemini/config"), "no Antigravity here")

        try fm.createDirectory(atPath: home + "/.gemini/antigravity", withIntermediateDirectories: true)
        XCTAssertTrue(ConfigInstaller.installExternalHooks(cli: cli, fm: fm))
        let root = try XCTUnwrap(
            JSONSerialization.jsonObject(with: try XCTUnwrap(fm.contents(atPath: home + "/.gemini/config/hooks.json"))) as? [String: Any]
        )
        XCTAssertNotNil(root["codeisland"])
    }

    // MARK: - The retired ~/.antigravity/settings.json

    func testNothingInstallsIntoTheRetiredFile() {
        XCTAssertFalse(ConfigInstaller.allCLIs.contains { $0.source == "antigravity" })
        XCTAssertFalse(ConfigInstaller.allCLIs.contains { $0.configPath.contains(".antigravity/") })
        XCTAssertFalse(SessionListGrouping.cliSections.contains { $0.source == "antigravity" })
    }

    func testCleanupTakesOutOnlyCodeIslandsEntries() throws {
        let fm = FileManager.default
        let path = root + "/.antigravity/settings.json"
        try fm.createDirectory(atPath: root + "/.antigravity", withIntermediateDirectories: true)
        let original = """
        {
          "theme": "dark",
          "hooks": {
            "Stop": [
              {"hooks": [{"type": "command", "command": "\\"/Users/test/.codeisland/codeisland-bridge\\" --source antigravity", "timeout": 5}]},
              {"hooks": [{"type": "command", "command": "echo mine"}]}
            ],
            "PreToolUse": [
              {"matcher": "*", "hooks": [{"type": "command", "command": "/Users/test/.codeisland/codeisland-bridge --source antigravity"}]}
            ]
          }
        }
        """
        fm.createFile(atPath: path, contents: Data(original.utf8))

        ConfigInstaller.removeRetiredHookEntries(home: root, fm: fm)

        let cleaned = try XCTUnwrap(
            JSONSerialization.jsonObject(with: try XCTUnwrap(fm.contents(atPath: path))) as? [String: Any]
        )
        XCTAssertEqual(cleaned["theme"] as? String, "dark")
        let hooks = try XCTUnwrap(cleaned["hooks"] as? [String: Any])
        XCTAssertNil(hooks["PreToolUse"])
        let stop = try XCTUnwrap(hooks["Stop"] as? [[String: Any]])
        XCTAssertEqual(stop.count, 1)
        let command = (stop.first?["hooks"] as? [[String: Any]])?.first?["command"] as? String
        XCTAssertEqual(command, "echo mine")

        // Only CodeIsland's entries: the hooks key goes, the file stays.
        let onlyOurs = #"{"hooks":{"Stop":[{"hooks":[{"type":"command","command":"/Users/test/.codeisland/codeisland-bridge --source antigravity"}]}]}}"#
        fm.createFile(atPath: path, contents: Data(onlyOurs.utf8))
        ConfigInstaller.removeRetiredHookEntries(home: root, fm: fm)
        XCTAssertTrue(fm.fileExists(atPath: path))
        let emptied = try XCTUnwrap(
            JSONSerialization.jsonObject(with: try XCTUnwrap(fm.contents(atPath: path))) as? [String: Any]
        )
        XCTAssertNil(emptied["hooks"])
    }

    func testCleanupLeavesOtherFilesUntouched() throws {
        let fm = FileManager.default
        // No file, no folder: nothing is created.
        ConfigInstaller.removeRetiredHookEntries(home: root, fm: fm)
        XCTAssertFalse(fm.fileExists(atPath: root + "/.antigravity"))

        // A file without CodeIsland's entries is not rewritten.
        try fm.createDirectory(atPath: root + "/.antigravity", withIntermediateDirectories: true)
        let path = root + "/.antigravity/settings.json"
        let mine = "{\n  \"hooks\" : { \"Stop\": [ {\"hooks\": [{\"type\": \"command\", \"command\": \"echo mine\"}]} ] }\n}\n"
        fm.createFile(atPath: path, contents: Data(mine.utf8))
        ConfigInstaller.removeRetiredHookEntries(home: root, fm: fm)
        XCTAssertEqual(String(data: try XCTUnwrap(fm.contents(atPath: path)), encoding: .utf8), mine)

        // Nor is one that does not parse.
        let broken = "{ not json"
        fm.createFile(atPath: path, contents: Data(broken.utf8))
        ConfigInstaller.removeRetiredHookEntries(home: root, fm: fm)
        XCTAssertEqual(String(data: try XCTUnwrap(fm.contents(atPath: path)), encoding: .utf8), broken)
    }
}
