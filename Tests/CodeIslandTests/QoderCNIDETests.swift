import XCTest
@testable import CodeIsland
import CodeIslandCore

/// Qoder CN IDE is its own install: `Qoder CN IDE.app`, main binary
/// `Qoder CN`, bundle id `com.aliyun.lingma.ide`, data folder `~/.qoder-cn`
/// (1.42.2 Info.plist and product.json). Its hooks are the ~/.qoder-cn ones,
/// which report `qoder-cli`, so like the Qoder CN desktop app (#403) it is a
/// `qoder-cli` session under its own bundle — which nothing mapped.
final class QoderCNIDETests: XCTestCase {
    private let ideMain = "/Applications/Qoder CN IDE.app/Contents/MacOS/Qoder CN"
    private let ideHelper = "/Applications/Qoder CN IDE.app/Contents/Frameworks/Qoder CN Helper (Plugin).app/Contents/MacOS/Qoder CN Helper (Plugin)"

    func testAHookFromTheCNIDEIsANativeQoderCNIDESession() throws {
        let payload: [String: Any] = [
            "hook_event_name": "SessionStart",
            "session_id": "qoder-cn-ide",
            "_source": "qoder-cn",
            "_term_bundle": "com.aliyun.lingma.ide",
            "cwd": "/Users/u/project",
        ]
        let event = try XCTUnwrap(HookEvent(from: JSONSerialization.data(withJSONObject: payload)))
        var sessions: [String: SessionSnapshot] = [:]
        _ = reduceEvent(sessions: &sessions, event: event, maxHistory: 20)

        let session = try XCTUnwrap(sessions["qoder-cn-ide"])
        XCTAssertEqual(session.source, "qoder-cli")
        XCTAssertTrue(session.isNativeAppMode)
        XCTAssertFalse(session.isIDETerminal)
        XCTAssertEqual(session.terminalName, "Qoder CN IDE")
        XCTAssertEqual(session.sourceLabel, "Qoder CN IDE")
        XCTAssertEqual(SessionSnapshot.sourceForAppBundleId("com.aliyun.lingma.ide"), "qoder-cli")
    }

    /// The CN desktop app (#403) is named for what it is, not "Qoder CLI".
    func testEachQoderCNAppIsNamedForItself() {
        var desktop = SessionSnapshot()
        desktop.source = "qoder-cli"
        desktop.termBundleId = "com.qodercn.app"
        XCTAssertEqual(desktop.sourceLabel, "Qoder CN")

        var cli = SessionSnapshot()
        cli.source = "qoder-cli"
        cli.termBundleId = "com.apple.Terminal"
        XCTAssertEqual(cli.sourceLabel, "Qoder CLI")
        XCTAssertFalse(cli.isNativeAppMode)
    }

    /// Claude Code in the CN IDE's terminal is a terminal session there.
    func testAnotherAgentInTheCNIDEsTerminalIsNotQoders() {
        var session = SessionSnapshot()
        session.source = "claude"
        session.termBundleId = "com.aliyun.lingma.ide"
        XCTAssertFalse(session.isNativeAppMode)
        XCTAssertTrue(session.isIDETerminal)
        XCTAssertEqual(session.terminalName, "Qoder CN IDE")
    }

    func testTheCNAppsAreNeverOrphansButNotAncestryMatches() {
        let paths: [pid_t: String] = [
            1: ideMain,
            2: ideHelper,
            3: "/Applications/Qoder CN.app/Contents/MacOS/Qoder CN",
            4: "/Users/u/.qoder-cn/bin/qoderclicn/qoderclicn-1.1.5",
            5: "/Applications/Qoder IDE.app/Contents/MacOS/Qoder",
        ]
        for pid: pid_t in [1, 2, 3] {
            XCTAssertTrue(AgentProcessFinder.isNativeAppProcess(pid, source: "qoder-cli", executablePath: { paths[$0] }), paths[pid]!)
        }
        // The CLI itself may be cleaned up when orphaned, and the international
        // IDE is Qoder's, not the CLI's.
        XCTAssertFalse(AgentProcessFinder.isNativeAppProcess(4, source: "qoder-cli", executablePath: { paths[$0] }))
        XCTAssertFalse(AgentProcessFinder.isNativeAppProcess(5, source: "qoder-cli", executablePath: { paths[$0] }))
        // A CLI started in the IDE's terminal must not be taken for Qoder CLI (#220).
        XCTAssertNil(CLIProcessResolver.inferSource(ancestry: [(pid: 2, executablePath: ideHelper)]))
    }

    /// The China build's npm package is `@qodercn-ai/qoderclicn`; discovery
    /// looked for an `@qoder-ai/qoderclicn` that was never published.
    func testDiscoveryFindsTheChinaNpmPackage() {
        let paths: [pid_t: String] = [
            1: "/opt/homebrew/bin/node",
            2: "/opt/homebrew/lib/node_modules/@qodercn-ai/qoderclicn/bin/qoderclicn",
            3: "/opt/homebrew/bin/node",
        ]
        let argv: [pid_t: [String]] = [
            1: ["node", "/opt/homebrew/lib/node_modules/@qodercn-ai/qoderclicn/bin/cli.js"],
            2: ["qoderclicn"],
            3: ["node", "/Users/u/project/server.js"],
        ]
        let found = AgentProcessFinder.findQoderCliPids(
            candidatePids: [1, 2, 3],
            executablePath: { paths[$0] },
            arguments: { argv[$0] }
        )
        XCTAssertEqual(Set(found), [1, 2])
    }

}
