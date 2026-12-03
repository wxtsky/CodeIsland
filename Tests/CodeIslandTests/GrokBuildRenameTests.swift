import XCTest
@testable import CodeIsland
@testable import CodeIslandCore

/// Cursor's desktop app became Grok Build's app on 2026-11-30, and Grok
/// Build 2.0 (the same day) runs one unified binary, `agent-host`. Sources
/// keep their keys (`cursor`, `cursor-cli`, `grok`); names and process
/// paths follow the products.
final class GrokBuildRenameTests: XCTestCase {
    // MARK: - Names

    func testDisplayNamesFollowTheRename() {
        var snapshot = SessionSnapshot()
        snapshot.source = "cursor"
        XCTAssertEqual(snapshot.sourceLabel, "Grok Build (Cursor)")
        snapshot.source = "cursor-cli"
        XCTAssertEqual(snapshot.sourceLabel, "Cursor CLI", "Cursor's CLI still ships as Cursor CLI")
        snapshot.source = "grok"
        XCTAssertEqual(snapshot.sourceLabel, "Grok Build CLI")
    }

    func testOldAndNewSpellingsKeepTheirSources() {
        for spelling in ["cursor", "Cursor", "Grok Build (Cursor)", "grok-build-app", "Grok Build App", "agents window"] {
            XCTAssertEqual(SessionSnapshot.normalizedSupportedSource(spelling), "cursor", spelling)
        }
        for spelling in ["cursor-agent", "cursorcli", "cursor-cli"] {
            XCTAssertEqual(SessionSnapshot.normalizedSupportedSource(spelling), "cursor-cli", spelling)
        }
        for spelling in ["grok", "Grok CLI", "grok-cli", "grok-build", "Grok Build", "Grok Build CLI"] {
            XCTAssertEqual(SessionSnapshot.normalizedSupportedSource(spelling), "grok", spelling)
        }
    }

    /// The badge names the app the session is in; Grok Build is what it is called now.
    func testHostAppBadgeNamesGrokBuild() {
        var session = SessionSnapshot()
        session.source = "claude"
        session.termBundleId = "com.todesktop.230313mzl4w4u92"
        XCTAssertEqual(session.terminalName, "Grok Build")
        XCTAssertEqual(session.mascotSource, "claude")
        XCTAssertEqual(SessionSnapshot.sourceForAppBundleId("com.todesktop.230313mzl4w4u92"), "cursor")
    }

    func testSettingsAndGroupingUseTheNewNames() throws {
        let sections = Dictionary(uniqueKeysWithValues: SessionListGrouping.cliSections.map { ($0.source, $0.name) })
        XCTAssertEqual(sections["cursor"], "Grok Build (Cursor)")
        XCTAssertEqual(sections["grok"], "Grok Build CLI")
        let cursor = try XCTUnwrap(ConfigInstaller.allCLIs.first { $0.source == "cursor" })
        XCTAssertEqual(cursor.name, "Grok Build (Cursor)")
        XCTAssertEqual(cursor.configPath, ".cursor/hooks.json", "the app still reads ~/.cursor/hooks.json")
        let grok = try XCTUnwrap(ConfigInstaller.allCLIs.first { $0.source == "grok" })
        XCTAssertEqual(grok.name, "Grok Build CLI")
        XCTAssertEqual(ConfigDirCLI.grok.displayName, "Grok Build CLI")
    }

    // MARK: - Grok Build.app

    func testGrokBuildAppIsCursorsHost() {
        let paths: [pid_t: String] = [
            1: "/Applications/Grok Build.app/Contents/MacOS/Cursor",
            2: "/Applications/Grok Build.app/Contents/Frameworks/Cursor Helper (Plugin).app/Contents/MacOS/Cursor Helper (Plugin)",
            3: "/Applications/Cursor.app/Contents/MacOS/Cursor",
            4: "/Applications/Grok Build.app/Contents/MacOS/Grok Build",
            5: "/Applications/Ghostty.app/Contents/MacOS/ghostty",
        ]
        for pid: pid_t in [1, 2, 3, 4] {
            XCTAssertTrue(AgentProcessFinder.isNativeAppProcess(pid, source: "cursor", executablePath: { paths[$0] }), "\(pid)")
        }
        XCTAssertFalse(AgentProcessFinder.isNativeAppProcess(5, source: "cursor", executablePath: { paths[$0] }))

        let found = AgentProcessFinder.findCursorPids(
            candidatePids: [1, 2, 3, 4, 5],
            executablePath: { paths[$0] },
            arguments: { _ in [] }
        )
        XCTAssertEqual(found, [1, 2, 3, 4])

        XCTAssertTrue(CLIProcessResolver.sourceMatchesExecutablePath(paths[1]!, source: "cursor"))
        XCTAssertTrue(CLIProcessResolver.sourceMatchesExecutablePath(paths[4]!, source: "cursor"))
        XCTAssertFalse(CLIProcessResolver.sourceMatchesExecutablePath(paths[1]!, source: "grok"),
                       "the app is not the Grok Build CLI")
    }

    // MARK: - Grok Build 2.0's agent-host

    func testUnifiedBinaryAndCaskroomInstallsAreGrok() {
        for path in [
            "/Users/test/.grok/downloads/agent-host-2.0.7-macos-aarch64",
            "/Users/test/.grok-work/downloads/agent-host-2.0.7-macos-x86_64",
            "/Users/test/.grok/bin/agent-host",
            "/opt/homebrew/Caskroom/grok-build/1.0.98/grok-1.0.98-macos-aarch64",
            "/usr/local/Caskroom/grok-build@beta/1.0.40/grok-1.0.40-macos-x86_64",
            "/Users/test/.grok/downloads/grok-0.2.106-macos-aarch64",
        ] {
            XCTAssertTrue(CLIProcessResolver.sourceMatchesExecutablePath(path, source: "grok"), path)
        }
        for path in [
            "/usr/local/bin/agent-host",
            "/Users/test/Downloads/agent-host-1.0",
            "/opt/homebrew/Caskroom/grok-build-app/3.32.25/whatever",
            "/Applications/Browser.app/Contents/MacOS/grok-helper",
        ] {
            XCTAssertFalse(CLIProcessResolver.sourceMatchesExecutablePath(path, source: "grok"), path)
        }
    }

    func testWarmIsNotASessionProcess() {
        let binary = "/Users/test/.grok/downloads/agent-host-2.0.7-macos-aarch64"
        XCTAssertTrue(CLIProcessResolver.isGrokBackgroundInvocation([binary, "agent-host", "warm"]))
        XCTAssertTrue(CLIProcessResolver.isGrokBackgroundInvocation(["agent-host", "warm"]))
        XCTAssertTrue(CLIProcessResolver.isGrokBackgroundInvocation([binary, "warm"]))
        XCTAssertFalse(CLIProcessResolver.isGrokBackgroundInvocation(["grok", "warm"]),
                       "a prompt that happens to be \"warm\" starts a session")
        XCTAssertFalse(CLIProcessResolver.isGrokBackgroundInvocation(["grok"]))
        XCTAssertFalse(CLIProcessResolver.isGrokBackgroundInvocation([binary]))
        XCTAssertFalse(CLIProcessResolver.isGrokBackgroundInvocation([binary, "agent-host"]))
        XCTAssertFalse(CLIProcessResolver.isGrokBackgroundInvocation([]))

        let paths: [pid_t: String] = [
            10: binary,
            11: binary,
            12: "/Users/test/.local/bin/other",
        ]
        let args: [pid_t: [String]] = [
            10: ["grok"],
            11: [binary, "agent-host", "warm"],
            12: ["other"],
        ]
        XCTAssertEqual(
            AgentProcessFinder.findGrokPids(
                candidatePids: [10, 11, 12],
                executablePath: { paths[$0] },
                arguments: { args[$0] }
            ),
            [10]
        )
    }
}
