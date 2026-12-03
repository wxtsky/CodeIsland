import XCTest
@testable import CodeIsland
import CodeIslandCore

/// Qwen Code runs from npm's `@qwen-code/qwen-code`, from the standalone
/// installer's ~/.local/lib/qwen-code (with a Node of its own, launched by
/// ~/.local/bin/qwen), and inside Qwen Code Desktop (com.alibaba.qwen-code),
/// which bundles it in Contents/Resources/runtime/qwen-code
/// (QwenLM/qwen-code packages/desktop/src-tauri/tauri.conf.json).
final class QwenCodeInstallsTests: XCTestCase {
    private let standaloneNode = "/Users/u/.local/lib/qwen-code/node/bin/node"
    private let desktopNode = "/Applications/Qwen Code Desktop.app/Contents/Resources/runtime/qwen-code/node/bin/node"

    func testProcessDiscoveryFindsEveryInstall() {
        let paths: [pid_t: String] = [
            10: standaloneNode,
            11: desktopNode,
            12: "/opt/homebrew/bin/node",
            13: "/Users/u/.bun/bin/qwen",
            20: "/opt/homebrew/bin/node",
            21: "/Users/u/.local/lib/qwen-tools/bin/helper",
            22: "/Applications/Qwen Code Desktop.app/Contents/MacOS/qwen-code-desktop",
        ]
        let argv: [pid_t: [String]] = [
            12: ["node", "/opt/homebrew/lib/node_modules/@qwen-code/qwen-code/cli.js"],
            20: ["node", "/opt/homebrew/lib/node_modules/typescript/bin/tsserver"],
        ]
        let found = AgentProcessFinder.findQwenPids(
            candidatePids: paths.keys.sorted(),
            executablePath: { paths[$0] },
            arguments: { argv[$0] ?? paths[$0].map { [$0] } }
        )
        XCTAssertEqual(Set(found), [10, 11, 12, 13])
    }

    /// The bridge tracks the process a hook came from by its executable: the
    /// standalone install's and the desktop app's own Node are Qwen Code's.
    func testHookAncestryResolvesToTheInstallsOwnNode() {
        XCTAssertTrue(CLIProcessResolver.sourceMatchesExecutablePath(standaloneNode, source: "qwen"))
        XCTAssertTrue(CLIProcessResolver.sourceMatchesExecutablePath(desktopNode, source: "qwen"))
        XCTAssertTrue(CLIProcessResolver.sourceMatchesExecutablePath("/Users/u/.local/bin/qwen", source: "qwen"))
        XCTAssertFalse(CLIProcessResolver.sourceMatchesExecutablePath("/opt/homebrew/bin/node", source: "qwen"))
        XCTAssertFalse(CLIProcessResolver.sourceMatchesExecutablePath("/Users/u/.local/lib/qwen-tools/bin/helper", source: "qwen"))
    }

    func testDesktopAppsProcessesAreNative() {
        XCTAssertTrue(AgentProcessFinder.isNativeAppProcess(1, source: "qwen", executablePath: { _ in self.desktopNode }))
        XCTAssertTrue(AgentProcessFinder.isNativeAppProcess(
            1, source: "qwen",
            executablePath: { _ in "/Applications/Qwen Code Desktop.app/Contents/MacOS/qwen-code-desktop" }
        ))
        XCTAssertFalse(AgentProcessFinder.isNativeAppProcess(1, source: "qwen", executablePath: { _ in self.standaloneNode }))
    }

    func testDesktopAppsSessionIsTheAppsOwn() {
        var session = SessionSnapshot()
        session.source = "qwen"
        session.termBundleId = "com.alibaba.qwen-code"
        XCTAssertTrue(session.isNativeAppMode)
        XCTAssertFalse(session.isIDETerminal)
        XCTAssertEqual(session.terminalName, "Qwen Code Desktop")
        XCTAssertEqual(SessionSnapshot.sourceForAppBundleId("com.alibaba.qwen-code"), "qwen")
        XCTAssertEqual(TerminalActivator.nativeAppBundles["com.alibaba.qwen-code"], "Qwen Code Desktop")

        var terminal = SessionSnapshot()
        terminal.source = "qwen"
        terminal.termBundleId = "com.apple.Terminal"
        XCTAssertFalse(terminal.isNativeAppMode)
    }
}
