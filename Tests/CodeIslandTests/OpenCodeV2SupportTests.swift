import XCTest
@testable import CodeIsland
import CodeIslandCore

/// #332 — OpenCode 2 runs plugins in one shared background server per user
/// (`opencode serve --service`), spawned by the first client and outliving it.
final class OpenCodeV2SupportTests: XCTestCase {
    /// Binding a session to the shared service would get it SIGTERMed by the
    /// orphan sweep once the client that spawned it quits, so the pid scan
    /// must be able to tell it apart from the TUI (same executable).
    func testSharedServiceIsRecognisedFromArgv() {
        XCTAssertTrue(AgentProcessFinder.isOpenCodeSharedService(arguments: ["/Users/u/.opencode/bin/opencode", "serve", "--service"]))
        XCTAssertFalse(AgentProcessFinder.isOpenCodeSharedService(arguments: ["/Users/u/.opencode/bin/opencode"]), "the TUI client")
        XCTAssertFalse(
            AgentProcessFinder.isOpenCodeSharedService(arguments: ["opencode", "serve", "--stdio", "--port", "0"]),
            "a standalone server is its client's child and dies with it"
        )
        XCTAssertFalse(AgentProcessFinder.isOpenCodeSharedService(arguments: ["opencode", "run", "--service"]))
    }

    func testBundledPluginServesBothPluginAPIs() throws {
        let url = try XCTUnwrap(
            Bundle.appModule.url(forResource: "codeisland-opencode", withExtension: "js", subdirectory: "Resources")
                ?? Bundle.appModule.url(forResource: "codeisland-opencode", withExtension: "js")
        )
        let source = try String(contentsOf: url, encoding: .utf8)
        XCTAssertTrue(source.contains("// version: v13"), "bump ConfigInstaller.opencodePluginVersion with the plugin")
        XCTAssertTrue(source.contains("setup: setupV2"), "OpenCode 2 loads {id, setup}")
        XCTAssertTrue(source.contains("server: async"), "OpenCode 1.x loads {id, server}")
        XCTAssertTrue(source.contains("_untracked_process: true"), "the shared service must never become a session's pid")
    }

    /// OpenCode 2's CLI runs from npm's `@opencode/cli` (its platform package
    /// carries the binary), from ~/.opencode/bin, or inside a desktop app of
    /// any channel — Contents/Resources/opencode-cli in the Electron app. The
    /// shared background service is never a session's process.
    func testProcessDiscoveryFindsEveryOpenCodeCLI() {
        let paths: [pid_t: String] = [
            10: "/Users/u/.opencode/bin/opencode",
            11: "/opt/homebrew/lib/node_modules/@opencode/cli-darwin-arm64/bin/opencode",
            12: "/Users/u/.bun/install/global/node_modules/@opencode/cli/bin/opencode.exe",
            13: "/Applications/OpenCode.app/Contents/Resources/opencode-cli",
            14: "/Applications/OpenCode Beta.app/Contents/Resources/opencode-cli",
            15: "/Applications/OpenCode Dev.app/Contents/Resources/opencode-cli",
            16: "/Applications/OpenCode.app/Contents/MacOS/opencode-cli",
            20: "/opt/homebrew/bin/node",
            21: "/Applications/OpenCode.app/Contents/Frameworks/OpenCode Helper (Renderer).app/Contents/MacOS/OpenCode Helper (Renderer)",
            22: "/Users/u/.opencode/bin/opencode",
        ]
        let argv: [pid_t: [String]] = [22: ["/Users/u/.opencode/bin/opencode", "serve", "--service"]]
        let found = AgentProcessFinder.findOpenCodePids(
            candidatePids: paths.keys.sorted(),
            executablePath: { paths[$0] },
            arguments: { argv[$0] ?? paths[$0].map { [$0] } }
        )
        XCTAssertEqual(Set(found), [10, 11, 12, 13, 14, 15, 16])
    }

    func testDesktopAppOfEveryChannelIsANativeProcess() {
        for path in [
            "/Applications/OpenCode.app/Contents/Resources/opencode-cli",
            "/Applications/OpenCode Beta.app/Contents/MacOS/OpenCode Beta",
            "/Applications/OpenCode Dev.app/Contents/Resources/opencode-cli",
        ] {
            XCTAssertTrue(AgentProcessFinder.isNativeAppProcess(1, source: "opencode", executablePath: { _ in path }), path)
        }
        XCTAssertFalse(AgentProcessFinder.isNativeAppProcess(
            1, source: "opencode", executablePath: { _ in "/Users/u/.opencode/bin/opencode" }
        ))
    }

    /// The Beta and Dev desktop apps install beside the stable one, each with
    /// a bundle id of its own.
    func testDesktopChannelsAreTheAppsOwnSessions() {
        for (bundleId, name) in [
            ("ai.opencode.desktop", "OpenCode"),
            ("ai.opencode.desktop.beta", "OpenCode Beta"),
            ("ai.opencode.desktop.dev", "OpenCode Dev"),
        ] {
            var session = SessionSnapshot()
            session.source = "opencode"
            session.termBundleId = bundleId
            XCTAssertTrue(session.isNativeAppMode, bundleId)
            XCTAssertFalse(session.isIDETerminal, bundleId)
            XCTAssertEqual(session.terminalName, name)
            XCTAssertEqual(SessionSnapshot.sourceForAppBundleId(bundleId), "opencode")
            XCTAssertEqual(TerminalActivator.nativeAppBundles[bundleId], name)
        }
    }
}
