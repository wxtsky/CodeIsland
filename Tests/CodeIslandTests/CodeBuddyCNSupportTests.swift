import XCTest
@testable import CodeIsland
import CodeIslandCore

/// CodeBuddy CN is `CodeBuddy CN.app` (bundle id `com.tencent.codebuddycn`,
/// main binary `Electron`, data folder `~/.codebuddycn`; 4.12.4 Info.plist
/// and product.json). Its agent runs the hooks in ~/.codebuddy/settings.json,
/// which say `--source codebuddy`. CodeIsland expected `com.tencent.codebuddy.cn`
/// and hooks in a `~/.codybuddycn` nothing reads, took the international
/// `CodeBuddy.app` for it, and called it "CodyBuddyCN".
final class CodeBuddyCNSupportTests: XCTestCase {
    private let cnMain = "/Applications/CodeBuddy CN.app/Contents/MacOS/Electron"
    private let cnPluginHelper = "/Applications/CodeBuddy CN.app/Contents/Frameworks/CodeBuddy CN Helper (Plugin).app/Contents/MacOS/CodeBuddy CN Helper (Plugin)"
    private let intlMain = "/Applications/CodeBuddy.app/Contents/MacOS/Electron"

    // MARK: Attribution

    func testTheCNIDEsCodeBuddyHooksAreCodeBuddyCN() {
        for bundle in ["com.tencent.codebuddycn", "com.tencent.codebuddy.cn"] {
            XCTAssertEqual(
                CLIProcessResolver.bridgeSource(sourceTag: "codebuddy", payloadSource: nil, hostBundle: bundle, ancestry: []).source,
                "codybuddycn",
                bundle
            )
        }
        // The international IDE, a terminal, or no bundle at all: CodeBuddy.
        for bundle in ["com.tencent.codebuddy", "com.apple.Terminal", nil] as [String?] {
            XCTAssertEqual(
                CLIProcessResolver.bridgeSource(sourceTag: "codebuddy", payloadSource: nil, hostBundle: bundle, ancestry: []).source,
                "codebuddy",
                bundle ?? "nil"
            )
        }
        // Another agent's hook in the CN IDE keeps its own source.
        XCTAssertEqual(
            CLIProcessResolver.bridgeSource(sourceTag: "claude", payloadSource: nil, hostBundle: "com.tencent.codebuddycn", ancestry: []).source,
            "claude"
        )
    }

    func testAHookFromTheCNIDEOpensANativeCodeBuddyCNCard() throws {
        let facts = HookIntake.Facts(sourceTag: "codebuddy", environment: ["__CFBundleIdentifier": "com.tencent.codebuddycn"])
        var intake = try XCTUnwrap(HookIntake(stdin: [
            "hook_event_name": "SessionStart", "session_id": "codebuddy-cn-session", "cwd": "/Users/u/project",
        ], facts: facts))
        intake.addTerminalContext()
        XCTAssertEqual(intake.source, "codybuddycn")
        XCTAssertEqual(intake.payload["_source"] as? String, "codybuddycn")
        XCTAssertEqual(intake.payload["_term_bundle"] as? String, "com.tencent.codebuddycn")

        let event = try XCTUnwrap(HookEvent(from: JSONSerialization.data(withJSONObject: intake.payload)))
        var sessions: [String: SessionSnapshot] = [:]
        _ = reduceEvent(sessions: &sessions, event: event, maxHistory: 20)
        let session = try XCTUnwrap(sessions["codebuddy-cn-session"])
        XCTAssertEqual(session.source, "codybuddycn")
        XCTAssertTrue(session.isNativeAppMode)
        XCTAssertFalse(session.isIDETerminal)
        XCTAssertEqual(session.sourceLabel, "CodeBuddy CN")
        XCTAssertEqual(session.terminalName, "CodeBuddy CN")
        XCTAssertEqual(TerminalActivator.sourceToNativeAppBundleId["codybuddycn"], "com.tencent.codebuddycn")
    }

    /// Claude Code in the CN IDE's integrated terminal is a terminal session
    /// there, not the IDE's own agent.
    func testClaudeCodeInTheCNIDEsTerminalIsNotCodeBuddyCN() {
        var session = SessionSnapshot()
        session.source = "claude"
        session.termBundleId = "com.tencent.codebuddycn"
        XCTAssertFalse(session.isNativeAppMode)
        XCTAssertTrue(session.isIDETerminal)
        XCTAssertEqual(session.terminalName, "CodeBuddy CN")
    }

    // MARK: Processes

    func testTheBridgeTracksTheCNIDEInsteadOfTheHookShell() {
        let ancestry: [(pid: Int32, executablePath: String?)] = [
            (pid: 100, executablePath: "/bin/zsh"),
            (pid: 200, executablePath: cnPluginHelper),
            (pid: 300, executablePath: cnMain),
        ]
        XCTAssertEqual(
            CLIProcessResolver.resolvedTrackedPID(immediateParentPID: 100, source: "codybuddycn", ancestry: ancestry),
            200
        )
        XCTAssertFalse(CLIProcessResolver.sourceMatchesExecutablePath(intlMain, source: "codybuddycn"))
        // Still an IDE host: a CLI in its terminal is not re-branded by ancestry.
        XCTAssertNil(CLIProcessResolver.inferSource(ancestry: [(pid: 200, executablePath: cnPluginHelper)]))
    }

    func testOnlyTheCNIDEIsCodeBuddyCNsNativeProcess() {
        let paths: [pid_t: String] = [1: cnMain, 2: cnPluginHelper, 3: intlMain]
        XCTAssertTrue(AgentProcessFinder.isNativeAppProcess(1, source: "codybuddycn", executablePath: { paths[$0] }))
        XCTAssertTrue(AgentProcessFinder.isNativeAppProcess(2, source: "codybuddycn", executablePath: { paths[$0] }))
        XCTAssertFalse(AgentProcessFinder.isNativeAppProcess(3, source: "codybuddycn", executablePath: { paths[$0] }))
        // Either IDE stays safe from orphan cleanup under a `codebuddy` session.
        XCTAssertTrue(AgentProcessFinder.isNativeAppProcess(3, source: "codebuddy", executablePath: { paths[$0] }))
        XCTAssertTrue(AgentProcessFinder.isNativeAppProcess(1, source: "codebuddy", executablePath: { paths[$0] }))

        let found = AgentProcessFinder.findCodyBuddyCNPids(
            candidatePids: [1, 2, 3],
            executablePath: { paths[$0] },
            arguments: { _ in [] }
        )
        XCTAssertEqual(Set(found), [1, 2])
    }

    // MARK: Names

    func testTheProductsSpellingsResolveToTheSource() {
        for spelling in ["codebuddy-cn", "CodeBuddy CN", "codebuddy_cn", "codebuddycn", "codybuddy-cn", "codybuddycn"] {
            XCTAssertEqual(SessionSnapshot.normalizedSupportedSource(spelling), "codybuddycn", spelling)
        }
        XCTAssertEqual(SessionSnapshot.normalizedSupportedSource("codebuddy"), "codebuddy")
        XCTAssertEqual(SessionSnapshot.sourceForAppBundleId("com.tencent.codebuddycn"), "codybuddycn")
        XCTAssertEqual(SessionSnapshot.sourceForAppBundleId("com.tencent.codebuddy.cn"), "codybuddycn")
    }

    // MARK: Hook files

    func testNoHooksAreWrittenToTheMisspeltFolder() {
        XCTAssertFalse(ConfigInstaller.allCLIs.contains { $0.configPath.contains("codybuddycn") })
        XCTAssertTrue(ConfigInstaller.retiredHookFiles().contains { $0.configPath == ".codybuddycn/settings.json" })
    }

    func testOnlyCodeIslandsEntriesLeaveTheRetiredFile() throws {
        let fm = FileManager.default
        let home = fm.temporaryDirectory.appendingPathComponent("codeisland-retired-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: home) }
        let file = home.appendingPathComponent(".codybuddycn/settings.json")
        try fm.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        let ours: [String: Any] = ["matcher": "*", "hooks": [["type": "command", "command": "~/.codeisland/codeisland-bridge --source codybuddycn", "timeout": 5]]]
        let theirs: [String: Any] = ["matcher": "", "hooks": [["type": "command", "command": "echo mine"]]]
        let original: [String: Any] = [
            "model": "kept",
            "hooks": ["SessionStart": [theirs, ours], "Stop": [ours]],
        ]
        try JSONSerialization.data(withJSONObject: original, options: [.prettyPrinted]).write(to: file)

        ConfigInstaller.removeRetiredHookEntries(home: home.path, fm: fm)

        let root = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any])
        XCTAssertEqual(root["model"] as? String, "kept")
        let hooks = try XCTUnwrap(root["hooks"] as? [String: Any])
        XCTAssertNil(hooks["Stop"])
        let sessionStart = try XCTUnwrap(hooks["SessionStart"] as? [[String: Any]])
        XCTAssertEqual(sessionStart.count, 1)
        XCTAssertEqual((sessionStart[0]["hooks"] as? [[String: Any]])?.first?["command"] as? String, "echo mine")

        // Nothing of ours left: the file is not rewritten, and never deleted.
        let settled = try Data(contentsOf: file)
        ConfigInstaller.removeRetiredHookEntries(home: home.path, fm: fm)
        XCTAssertEqual(try Data(contentsOf: file), settled)

        // Only ours: the hooks key goes, the file stays.
        try JSONSerialization.data(withJSONObject: ["hooks": ["Stop": [ours]]]).write(to: file)
        ConfigInstaller.removeRetiredHookEntries(home: home.path, fm: fm)
        let emptied = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any])
        XCTAssertNil(emptied["hooks"])
    }

    /// A retired file with nothing of CodeIsland's in it, an emptied event
    /// list included, is left exactly as it was.
    func testARetiredFileWithoutOurEntriesIsNotRewritten() throws {
        let fm = FileManager.default
        let home = fm.temporaryDirectory.appendingPathComponent("codeisland-retired-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: home) }
        let file = home.appendingPathComponent(".codybuddycn/settings.json")
        try fm.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        let original = Data(#"{"hooks":{"Stop":[]},"model":"kept"}"#.utf8)
        try original.write(to: file)

        ConfigInstaller.removeRetiredHookEntries(home: home.path, fm: fm)

        XCTAssertEqual(try Data(contentsOf: file), original)
    }

    func testNoRetiredFolderIsCreated() {
        let fm = FileManager.default
        let home = fm.temporaryDirectory.appendingPathComponent("codeisland-retired-\(UUID().uuidString)")
        try? fm.createDirectory(at: home, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: home) }
        ConfigInstaller.removeRetiredHookEntries(home: home.path, fm: fm)
        XCTAssertFalse(fm.fileExists(atPath: home.appendingPathComponent(".codybuddycn").path))
    }
}
