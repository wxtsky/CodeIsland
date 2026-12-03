import XCTest
@testable import CodeIsland
import CodeIslandCore

/// Hermes ships three desktop apps (NousResearch/hermes-agent apps/desktop
/// product-identity.cjs): Hermes (com.nousresearch.hermes), the remote-only
/// Hermes Light (com.nousresearch.hermes-light) and Hermes Agent
/// (com.nousresearch.hermes-bundled), each app's executable named after it.
final class HermesDesktopAppTests: XCTestCase {
    private let apps = [
        ("com.nousresearch.hermes", "Hermes"),
        ("com.nousresearch.hermes-light", "Hermes Light"),
        ("com.nousresearch.hermes-bundled", "Hermes Agent"),
    ]

    func testEveryDesktopAppsSessionIsTheAppsOwn() {
        for (bundleId, name) in apps {
            var session = SessionSnapshot()
            session.source = "hermes"
            session.termBundleId = bundleId
            XCTAssertTrue(session.isNativeAppMode, bundleId)
            XCTAssertFalse(session.isIDETerminal, bundleId)
            XCTAssertEqual(session.terminalName, name)
            XCTAssertEqual(SessionSnapshot.sourceForAppBundleId(bundleId), "hermes")
            XCTAssertEqual(TerminalActivator.nativeAppBundles[bundleId], name)
        }
    }

    /// Another agent run in a terminal the app hosts is not the app's session.
    func testAnotherAgentInsideTheAppIsNotNativeAppMode() {
        var session = SessionSnapshot()
        session.source = "claude"
        session.termBundleId = "com.nousresearch.hermes"
        XCTAssertFalse(session.isNativeAppMode)
        XCTAssertTrue(session.isIDETerminal)
    }

    func testProcessDiscoveryFindsEveryDesktopApp() {
        let paths: [pid_t: String] = [
            10: "/Users/u/.local/bin/hermes",
            11: "/Applications/Hermes.app/Contents/MacOS/Hermes",
            12: "/Applications/Hermes Light.app/Contents/MacOS/Hermes Light",
            13: "/Applications/Hermes Agent.app/Contents/MacOS/Hermes Agent",
            14: "/Applications/Hermes Agent.app/Contents/Resources/agent-payload/venv/bin/python3",
            15: "/Users/u/.hermes/hermes-agent/venv/bin/python3",
            20: "/Applications/Hermes Light.app/Contents/Frameworks/Hermes Light Helper (Renderer).app/Contents/MacOS/Hermes Light Helper (Renderer)",
            21: "/opt/homebrew/bin/python3",
        ]
        let found = AgentProcessFinder.findHermesPids(
            candidatePids: paths.keys.sorted(),
            executablePath: { paths[$0] },
            arguments: { paths[$0].map { [$0] } }
        )
        XCTAssertEqual(Set(found), [10, 11, 12, 13, 14, 15])
    }

    /// The orphan sweep never signals a process inside one of the apps.
    func testEveryDesktopAppsProcessesAreNative() {
        for path in [
            "/Applications/Hermes.app/Contents/MacOS/Hermes",
            "/Applications/Hermes Light.app/Contents/MacOS/Hermes Light",
            "/Applications/Hermes Agent.app/Contents/Resources/agent-payload/venv/bin/python3",
        ] {
            XCTAssertTrue(AgentProcessFinder.isNativeAppProcess(1, source: "hermes", executablePath: { _ in path }), path)
        }
        XCTAssertFalse(AgentProcessFinder.isNativeAppProcess(1, source: "hermes", executablePath: { _ in "/Users/u/.local/bin/hermes" }))
    }
}
