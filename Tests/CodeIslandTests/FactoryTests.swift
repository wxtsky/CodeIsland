import XCTest
@testable import CodeIsland
import CodeIslandCore

/// Factory: the Factory App's bundle ids and processes.
final class FactoryTests: XCTestCase {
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
}
