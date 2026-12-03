import XCTest
@testable import CodeIsland
import CodeIslandCore

/// Step Code is StepFun's coding agent (stepfun-ai/Step-Code): a CLI,
/// `~/.stepcode/bin/step` from its install.sh, and a desktop app,
/// `StepCode.app` with bundle id `com.stepfun.stepcode` (1.0.2 Info.plist).
/// CodeIsland knew it only as "StepFun", under a guessed `com.stepfun.app`
/// and `StepFun.app`, so no Step Code process or app was ever recognised.
final class StepCodeSupportTests: XCTestCase {

    func testStepCodeSpellingsNormalizeOntoTheStepfunSource() {
        for spelling in ["stepcode", "StepCode", "step-code", "step_code", "step code", "Step Code", "stepfun", "StepFun"] {
            XCTAssertEqual(SessionSnapshot.normalizedSupportedSource(spelling), "stepfun", spelling)
        }
        // "step" alone is too common a word to claim.
        XCTAssertNil(SessionSnapshot.normalizedSupportedSource("step"))
    }

    func testTheSourceIsNamedStepCode() {
        var session = SessionSnapshot()
        session.source = "stepfun"
        XCTAssertEqual(session.sourceLabel, "Step Code")
    }

    /// The id the old "StepFun" entry guessed stays an alias of Step Code's
    /// app, and a session under it is named for Step Code too.
    func testTheOldGuessedAppIdIsNamedStepCode() {
        var session = SessionSnapshot()
        session.source = "stepfun"
        session.termBundleId = "com.stepfun.app"
        XCTAssertEqual(session.terminalName, "Step Code")
    }

    func testADesktopSessionIsANativeStepCodeSession() {
        XCTAssertEqual(SessionSnapshot.sourceForAppBundleId("com.stepfun.stepcode"), "stepfun")
        for bundle in ["com.stepfun.stepcode", "com.stepfun.app"] {
            var session = SessionSnapshot()
            session.source = "stepfun"
            session.termBundleId = bundle
            XCTAssertTrue(session.isNativeAppMode, bundle)
        }
        var session = SessionSnapshot()
        session.source = "stepfun"
        session.termBundleId = "com.stepfun.stepcode"
        XCTAssertEqual(session.terminalName, "Step Code")
    }

    /// A `step` session in a terminal jumps to the terminal, even while
    /// StepCode.app is open; with no session, Buddy's focus button raises the app.
    func testARunningStepCodeAppDoesNotTakeTheCLIsJump() {
        var session = SessionSnapshot()
        session.source = "stepfun"
        session.termBundleId = "com.mitchellh.ghostty"
        XCTAssertFalse(session.isNativeAppMode)
        XCTAssertNil(TerminalActivator.sourceToNativeAppBundleId["stepfun"])
        XCTAssertEqual(TerminalActivator.desktopAppBundleId(forSource: "stepfun"), "com.stepfun.stepcode")
    }

    func testTheCLIAndTheAppAreStepCodesProcesses() {
        let matches = [
            "/Users/u/.stepcode/bin/step",
            "/Applications/StepCode.app/Contents/MacOS/StepCode",
            "/Applications/StepCode.app/Contents/Frameworks/StepCode Helper.app/Contents/MacOS/StepCode Helper",
        ]
        for path in matches {
            XCTAssertTrue(CLIProcessResolver.sourceMatchesExecutablePath(path, source: "stepfun"), path)
        }
        // Its agent/bin holds the rg and fd the agent runs: never the session's process.
        for path in ["/Users/u/.stepcode/agent/bin/rg", "/Users/u/.stepcode/agent/bin/fd", "/opt/homebrew/bin/step"] {
            XCTAssertFalse(CLIProcessResolver.sourceMatchesExecutablePath(path, source: "stepfun"), path)
        }
    }

    func testOnlyTheDesktopAppIsSparedAsANativeApp() {
        let paths: [pid_t: String] = [
            1: "/Applications/StepCode.app/Contents/MacOS/StepCode",
            2: "/Applications/StepCode.app/Contents/Frameworks/StepCode Helper.app/Contents/MacOS/StepCode Helper",
            3: "/Users/u/.stepcode/bin/step",
        ]
        XCTAssertTrue(AgentProcessFinder.isNativeAppProcess(1, source: "stepfun", executablePath: { paths[$0] }))
        XCTAssertTrue(AgentProcessFinder.isNativeAppProcess(2, source: "stepfun", executablePath: { paths[$0] }))
        XCTAssertFalse(AgentProcessFinder.isNativeAppProcess(3, source: "stepfun", executablePath: { paths[$0] }))
    }

    func testDiscoveryFindsTheCLIAndTheAppButNotItsTools() {
        let paths: [pid_t: String] = [
            1: "/Users/u/.stepcode/bin/step",
            2: "/Applications/StepCode.app/Contents/MacOS/StepCode",
            3: "/Users/u/.stepcode/agent/bin/rg",
            4: "/Users/u/.stepcode/bin/photon_rs_bg.wasm",
            5: "/opt/homebrew/bin/node",
        ]
        let found = AgentProcessFinder.findStepFunPids(
            candidatePids: [1, 2, 3, 4, 5],
            executablePath: { paths[$0] },
            arguments: { _ in [] }
        )
        XCTAssertEqual(Set(found), [1, 2])
    }

    func testStepCodesFolderIsAgentMetadataNotAProjectName() {
        var session = SessionSnapshot()
        session.cwd = "/Users/me/work/bucket/.stepcode"
        XCTAssertEqual(session.displayName, "bucket")
    }
}
