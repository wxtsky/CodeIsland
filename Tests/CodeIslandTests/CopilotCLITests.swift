import XCTest
@testable import CodeIsland
import CodeIslandCore

/// GitHub Copilot CLI: the hooks CodeIsland installs and the processes it
/// knows as Copilot's. Temp dirs only.
final class CopilotCLITests: XCTestCase {
    private let fm = FileManager.default
    private var root = ""

    override func setUpWithError() throws {
        root = fm.temporaryDirectory.appendingPathComponent("codeisland-copilot-\(UUID().uuidString)").path
        try fm.createDirectory(atPath: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? fm.removeItem(atPath: root)
    }

    private func copilotCLI() throws -> CLIConfig {
        var cli = try XCTUnwrap(ConfigInstaller.allCLIs.first { $0.source == "copilot" })
        let root = self.root
        cli.rootOverride = { root }
        return cli
    }

    private func installedHooks(_ cli: CLIConfig) throws -> [String: Any] {
        let data = try Data(contentsOf: URL(fileURLWithPath: cli.fullPath))
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        return try XCTUnwrap(json["hooks"] as? [String: Any])
    }

    /// agentStop ends a turn and notification brings the terminal's permission
    /// prompt; permissionRequest stays out (ConfigInstaller says why), so the
    /// prompt is the only signal of an approval and rings as one.
    func testTheTurnEndAndNotificationsAreInstalledButNoPermissionRequest() throws {
        let cli = try copilotCLI()
        XCTAssertEqual(cli.fullPath, root + "/.copilot/hooks/codeisland.json")
        XCTAssertTrue(ConfigInstaller.installExternalHooks(cli: cli, fm: fm))
        XCTAssertFalse(fm.fileExists(atPath: cli.fullPath), "no ~/.copilot, no hooks")

        try fm.createDirectory(atPath: root + "/.copilot", withIntermediateDirectories: true)
        XCTAssertTrue(ConfigInstaller.installExternalHooks(cli: cli, fm: fm))
        let hooks = try installedHooks(cli)
        for event in ["agentStop", "notification"] {
            let command = try XCTUnwrap((hooks[event] as? [[String: Any]])?.first?["bash"] as? String, event)
            XCTAssertTrue(command.hasSuffix("--source copilot --event \(event)") || command.contains("--event \(event)"), command)
        }
        XCTAssertNil(hooks["permissionRequest"])
        XCTAssertNil(hooks["PermissionRequest"])
        XCTAssertTrue(ConfigInstaller.isHooksInstalled(for: cli, fm: fm))
        XCTAssertTrue(AppState.permissionPromptIsTheOnlySignal(source: "copilot"))
    }

    /// An install from before them reads as incomplete, so the next pass adds
    /// the two events and leaves the user's own hooks as they are.
    func testAnEarlierInstallGainsTheNewEvents() throws {
        let cli = try copilotCLI()
        try fm.createDirectory(atPath: root + "/.copilot/hooks", withIntermediateDirectories: true)
        XCTAssertTrue(ConfigInstaller.installExternalHooks(cli: cli, fm: fm))
        var hooks = try installedHooks(cli)
        hooks["agentStop"] = nil
        hooks["notification"] = nil
        hooks["sessionEnd"] = ((hooks["sessionEnd"] as? [[String: Any]]) ?? []) + [["type": "command", "bash": "say done", "timeoutSec": 5]]
        try JSONSerialization.data(withJSONObject: ["version": 1, "hooks": hooks]).write(to: URL(fileURLWithPath: cli.fullPath))
        XCTAssertFalse(ConfigInstaller.isHooksInstalled(for: cli, fm: fm))

        XCTAssertTrue(ConfigInstaller.installExternalHooks(cli: cli, fm: fm))
        XCTAssertTrue(ConfigInstaller.isHooksInstalled(for: cli, fm: fm))
        let upgraded = try installedHooks(cli)
        XCTAssertNotNil(upgraded["agentStop"])
        XCTAssertTrue(((upgraded["sessionEnd"] as? [[String: Any]]) ?? []).contains { $0["bash"] as? String == "say done" })
    }

    func testCopilotsInstallsAreItsProcessesButAWSCopilotIsNot() {
        let processes: [pid_t: (path: String, args: [String])] = [
            // npm: the loader and the native binary it starts.
            1: ("/opt/homebrew/Cellar/node/25.2.0/bin/node", ["node", "/opt/homebrew/lib/node_modules/@github/copilot/npm-loader.js"]),
            2: ("/opt/homebrew/lib/node_modules/@github/copilot-darwin-arm64/copilot", ["/opt/homebrew/lib/node_modules/@github/copilot-darwin-arm64/copilot"]),
            // Homebrew's cask, the install script's two places.
            3: ("/opt/homebrew/Caskroom/copilot-cli/1.0.119/copilot", ["copilot"]),
            4: ("/Users/u/.local/bin/copilot", ["copilot", "--resume"]),
            5: ("/usr/local/bin/copilot", ["copilot"]),
            // AWS Copilot's Homebrew formula, run by the full path of its
            // link, and an editor.
            6: ("/opt/homebrew/Cellar/copilot-cli/1.34.1/bin/copilot", ["/opt/homebrew/bin/copilot", "svc", "deploy"]),
            7: ("/Applications/Visual Studio Code.app/Contents/MacOS/Electron", ["Electron"]),
            // npm's loader run by the link npm put on PATH: Homebrew's node,
            // a global prefix of /usr/local, nvm's.
            10: ("/opt/homebrew/Cellar/node/25.2.0/bin/node", ["node", "/opt/homebrew/bin/copilot"]),
            11: ("/usr/local/bin/node", ["node", "/usr/local/bin/copilot", "--resume"]),
            12: ("/Users/u/.nvm/versions/node/v22.1.0/bin/node", ["node", "/Users/u/.nvm/versions/node/v22.1.0/bin/copilot"]),
            // Another package's `copilot` command.
            13: ("/usr/local/bin/node", ["node", "/usr/local/lib/node_modules/copilot-other/bin/copilot"]),
        ]
        let links = [
            "/opt/homebrew/bin/copilot": "/opt/homebrew/lib/node_modules/@github/copilot/npm-loader.js",
            "/usr/local/bin/copilot": "/usr/local/lib/node_modules/@github/copilot/npm-loader.js",
            "/Users/u/.nvm/versions/node/v22.1.0/bin/copilot":
                "/Users/u/.nvm/versions/node/v22.1.0/lib/node_modules/@github/copilot/npm-loader.js",
        ]
        func find(signedByGitHub: Bool) -> (pids: [pid_t], checked: Set<String>) {
            var checked: Set<String> = []
            let pids = AgentProcessFinder.findCopilotPids(
                candidatePids: processes.keys.sorted(),
                executablePath: { processes[$0]?.path },
                arguments: { processes[$0]?.args },
                resolvingSymlinks: { links[$0] ?? $0 },
                isSignedByGitHub: { path in
                    checked.insert(path)
                    return signedByGitHub
                }
            )
            return (pids, checked)
        }

        // GitHub's binary in the install script's folders.
        let gitHubs = find(signedByGitHub: true)
        XCTAssertEqual(gitHubs.pids, [1, 2, 3, 4, 5, 10, 11, 12])
        XCTAssertEqual(gitHubs.checked, ["/Users/u/.local/bin/copilot", "/usr/local/bin/copilot"], "only those folders' binaries are checked")

        // AWS Copilot's manual install there instead
        // (aws.github.io/copilot-cli/docs/getting-started/install).
        XCTAssertEqual(find(signedByGitHub: false).pids, [1, 2, 3, 10, 11, 12])
    }

    /// The real check: anything but a binary GitHub signed is not one.
    func testOnlyABinaryGitHubSignedPassesTheCheck() throws {
        XCTAssertFalse(CopilotBinary.isSignedByGitHub(path: root + "/missing"))
        XCTAssertFalse(CopilotBinary.isSignedByGitHub(path: root), "a folder")
        let unsigned = root + "/copilot"
        try Data("#!/bin/sh\necho copilot\n".utf8).write(to: URL(fileURLWithPath: unsigned))
        XCTAssertFalse(CopilotBinary.isSignedByGitHub(path: unsigned))
        XCTAssertFalse(CopilotBinary.isSignedByGitHub(path: "/bin/ls"), "Apple's, not GitHub's")
        XCTAssertFalse(CopilotBinary.isSignedByGitHub(path: "/bin/ls"), "the kept answer")
    }
}
