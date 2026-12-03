import XCTest
@testable import CodeIsland
import CodeIslandCore

/// WorkBuddy ships as two separate installs of one Electron app (5.11
/// Info.plist and product.json): WorkBuddy (workbuddy.cn, `WorkBuddy.app`,
/// `com.tencent.workbuddy.mac`, data folder `~/.workbuddy`) and WorkBuddy AI
/// (workbuddy.ai, `WorkBuddy AI.app`, `com.workbuddy.workbuddy-ai`,
/// `~/.workbuddy-ai`). Both main binaries are `Electron`. CodeIsland knew only
/// a guessed `com.workbuddy.workbuddy` and a `MacOS/WorkBuddy` binary, and
/// installed nothing for WorkBuddy AI.
final class WorkBuddySupportTests: XCTestCase {
    private func session(bundle: String) throws -> SessionSnapshot {
        let payload: [String: Any] = [
            "hook_event_name": "SessionStart",
            "session_id": "workbuddy-\(bundle)",
            "_source": "workbuddy",
            "_term_bundle": bundle,
            "cwd": "/Users/u/project",
        ]
        let event = try XCTUnwrap(HookEvent(from: JSONSerialization.data(withJSONObject: payload)))
        var sessions: [String: SessionSnapshot] = [:]
        _ = reduceEvent(sessions: &sessions, event: event, maxHistory: 20)
        return try XCTUnwrap(sessions["workbuddy-\(bundle)"])
    }

    func testBothEditionsAreNativeAppSessionsUnderTheirOwnNames() throws {
        let workBuddy = try session(bundle: "com.tencent.workbuddy.mac")
        XCTAssertTrue(workBuddy.isNativeAppMode)
        XCTAssertFalse(workBuddy.isIDETerminal)
        XCTAssertEqual(workBuddy.sourceLabel, "WorkBuddy")
        XCTAssertEqual(workBuddy.terminalName, "WorkBuddy")

        let workBuddyAI = try session(bundle: "com.workbuddy.workbuddy-ai")
        XCTAssertTrue(workBuddyAI.isNativeAppMode)
        XCTAssertEqual(workBuddyAI.sourceLabel, "WorkBuddy AI")
        XCTAssertEqual(workBuddyAI.terminalName, "WorkBuddy AI")
        XCTAssertEqual(workBuddyAI.mascotSource, "workbuddy")

        // The id this code first assumed keeps working.
        XCTAssertTrue(try session(bundle: "com.workbuddy.workbuddy").isNativeAppMode)
        XCTAssertEqual(TerminalActivator.sourceToNativeAppBundleId["workbuddy"], "com.tencent.workbuddy.mac")
        XCTAssertEqual(SessionSnapshot.normalizedSupportedSource("workbuddy-ai"), "workbuddy")
    }

    /// With no WorkBuddy card, Buddy's focus button raises the WorkBuddy that
    /// is open, WorkBuddy AI as well as WorkBuddy: it only ever tried
    /// WorkBuddy's id. WorkBuddy comes first when both are open; with neither
    /// open, the one that is installed.
    func testBuddysFocusButtonFindsEitherEdition() {
        let workBuddy = "com.tencent.workbuddy.mac"
        let workBuddyAI = "com.workbuddy.workbuddy-ai"
        func pick(running: Set<String>, installed: Set<String>) -> String? {
            TerminalActivator.desktopAppBundleId(
                forSource: "workbuddy",
                isRunning: { running.contains($0) },
                isInstalled: { installed.contains($0) }
            )
        }
        XCTAssertEqual(pick(running: [workBuddyAI], installed: [workBuddy, workBuddyAI]), workBuddyAI)
        XCTAssertEqual(pick(running: [workBuddy, workBuddyAI], installed: [workBuddy, workBuddyAI]), workBuddy)
        XCTAssertEqual(pick(running: [], installed: [workBuddyAI]), workBuddyAI)
        XCTAssertEqual(pick(running: [], installed: [workBuddy, workBuddyAI]), workBuddy)
        XCTAssertEqual(pick(running: [], installed: []), workBuddy)
    }

    func testTheAppsOwnProcessesAreWorkBuddys() {
        let paths: [pid_t: String] = [
            1: "/Applications/WorkBuddy.app/Contents/MacOS/Electron",
            2: "/Applications/WorkBuddy AI.app/Contents/MacOS/Electron",
            3: "/Applications/WorkBuddy AI.app/Contents/Frameworks/WorkBuddy AI Helper (Plugin).app/Contents/MacOS/WorkBuddy AI Helper (Plugin)",
            4: "/opt/homebrew/bin/node",
            5: "/Applications/CodeBuddy.app/Contents/MacOS/Electron",
            6: "/opt/homebrew/bin/node",
        ]
        let argv: [pid_t: [String]] = [
            4: ["node", "/Users/u/.workbuddy-ai/bin/agent.js"],
            6: ["node", "/Users/u/project/server.js"],
        ]
        for pid: pid_t in [1, 2, 3] {
            XCTAssertTrue(AgentProcessFinder.isNativeAppProcess(pid, source: "workbuddy", executablePath: { paths[$0] }), paths[pid]!)
        }
        XCTAssertFalse(AgentProcessFinder.isNativeAppProcess(5, source: "workbuddy", executablePath: { paths[$0] }))

        let found = AgentProcessFinder.findWorkBuddyPids(
            candidatePids: paths.keys.sorted(),
            executablePath: { paths[$0] },
            arguments: { argv[$0] ?? [paths[$0] ?? ""] }
        )
        XCTAssertEqual(Set(found), [1, 2, 3, 4])
    }

    func testWorkBuddyAIGetsHooksOnlyWhenItIsThere() throws {
        let entry = try XCTUnwrap(ConfigInstaller.allCLIs.first { $0.source == "workbuddy-ai" })
        XCTAssertEqual(entry.name, "WorkBuddy AI")
        XCTAssertEqual(entry.configPath, ".workbuddy-ai/settings.json")
        XCTAssertEqual(entry.bridgeSourceOverride, "workbuddy")

        let fm = FileManager.default
        let home = fm.temporaryDirectory.appendingPathComponent("codeisland-workbuddy-ai-\(UUID().uuidString)")
        try fm.createDirectory(at: home, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: home) }
        let cli = CLIConfig(
            name: entry.name, source: entry.source,
            configPath: entry.configPath, configKey: entry.configKey,
            format: entry.format, events: entry.events,
            rootOverride: { home.path },
            bridgeSourceOverride: entry.bridgeSourceOverride
        )

        // Not installed: nothing is created.
        XCTAssertTrue(ConfigInstaller.installExternalHooks(cli: cli, fm: fm))
        XCTAssertFalse(fm.fileExists(atPath: home.appendingPathComponent(".workbuddy-ai").path))

        try fm.createDirectory(at: home.appendingPathComponent(".workbuddy-ai"), withIntermediateDirectories: true)
        XCTAssertTrue(ConfigInstaller.installExternalHooks(cli: cli, fm: fm))
        let data = try Data(contentsOf: home.appendingPathComponent(".workbuddy-ai/settings.json"))
        let root = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let hooks = try XCTUnwrap(root["hooks"] as? [String: Any])
        let stop = try XCTUnwrap(hooks["Stop"] as? [[String: Any]])
        let command = try XCTUnwrap((stop.first?["hooks"] as? [[String: Any]])?.first?["command"] as? String)
        XCTAssertTrue(command.hasSuffix("codeisland-bridge --source workbuddy"), command)
    }
}
