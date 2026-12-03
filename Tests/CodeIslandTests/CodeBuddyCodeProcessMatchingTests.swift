import XCTest
@testable import CodeIsland
import CodeIslandCore

/// CodeBuddy Code (npm `@tencent-ai/codebuddy-code`) ships several launchers
/// under its `bin/`: `codebuddy`, `cbc` (1.2.0), `codebuddy-code` (2.124.0),
/// `codebuddy-lowmem` (2.147.0). Its `rust` dist-tag (2.182.0-rust) runs a
/// native binary from `@tencent-ai/codebuddy-rust-<platform>`. Discovery only
/// knew `bin/codebuddy`, so the other launchers and the native build were
/// never found by their working directory.
final class CodeBuddyCodeProcessMatchingTests: XCTestCase {
    private let package = "/opt/homebrew/lib/node_modules/@tencent-ai/codebuddy-code"

    func testDiscoveryFindsEveryLauncherAndTheNativeBuild() {
        let paths: [pid_t: String] = [
            1: "/opt/homebrew/bin/node",
            2: "/opt/homebrew/bin/node",
            3: "/opt/homebrew/bin/node",
            4: "/opt/homebrew/lib/node_modules/@tencent-ai/codebuddy-code/node_modules/@tencent-ai/codebuddy-rust-darwin-arm64/bin/codebuddy",
            5: "/Applications/CodeBuddy.app/Contents/MacOS/Electron",
            6: "/opt/homebrew/bin/node",
            7: "/Applications/CodeBuddy CN.app/Contents/MacOS/Electron",
        ]
        let argv: [pid_t: [String]] = [
            1: ["node", package + "/bin/codebuddy"],
            2: ["node", package + "/bin/cbc"],
            3: ["node", package + "/bin/codebuddy-lowmem"],
            4: ["codebuddy"],
            5: ["/Applications/CodeBuddy.app/Contents/MacOS/Electron"],
            // Someone else's Node program.
            6: ["node", "/Users/u/project/server.js"],
            7: ["/Applications/CodeBuddy CN.app/Contents/MacOS/Electron"],
        ]
        let found = AgentProcessFinder.findCodeBuddyPids(
            candidatePids: paths.keys.sorted(),
            executablePath: { paths[$0] },
            arguments: { argv[$0] }
        )
        XCTAssertEqual(Set(found), [1, 2, 3, 4, 5])
    }

    func testTheBridgeTracksTheNativeBuild() {
        let native = "/Users/u/.npm-global/lib/node_modules/@tencent-ai/codebuddy-code/node_modules/@tencent-ai/codebuddy-rust-darwin-arm64/bin/codebuddy"
        let ancestry: [(pid: Int32, executablePath: String?)] = [
            (pid: 100, executablePath: "/bin/zsh"),
            (pid: 200, executablePath: native),
        ]
        XCTAssertEqual(
            CLIProcessResolver.resolvedTrackedPID(immediateParentPID: 100, source: "codebuddy", ancestry: ancestry),
            200
        )
    }
}
