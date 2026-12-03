import Foundation
import XCTest
@testable import CodeIsland
import CodeIslandCore

/// Every install and uninstall takes CodeIsland's own hooks out of the hook
/// files it once wrote that nothing reads any more,
/// ~/.codybuddycn/settings.json, ~/.stepfun/settings.json and
/// ~/.antigravity/settings.json, and leaves everything else in them.
///
/// install() and uninstall() write into the home folder their process started
/// with, so each runs in a child test process (`testAsTheChildProcess`, which
/// does nothing in a normal run) whose home is a new temporary folder:
/// CFFIXED_USER_HOME and HOME name it, and the child runs nothing unless that
/// is the home it sees. It runs under sandbox-exec, which keeps it from
/// writing anywhere in the real home folder and from starting any program,
/// with the settings that could point a hook file elsewhere (a Claude config
/// folder, extra config folders, custom CLIs) pinned empty.
final class RetiredHookFilesInstallTests: XCTestCase {
    /// Set for the child: the step it runs, and the home it must have.
    /// TestDefaultsReset leaves the shared defaults domain alone in a child.
    private static let stepVariable = "CODEISLAND_TEST_CHILD"
    private static let homeVariable = "CODEISLAND_TEST_CHILD_HOME"
    private static let homeMarker = ".codeisland-test-home"

    func testInstallLeavesOnlyTheUsersHooksInTheRetiredFiles() throws {
        try runInAChild(step: "install")
    }

    func testUninstallLeavesOnlyTheUsersHooksInTheRetiredFiles() throws {
        try runInAChild(step: "uninstall")
    }

    // MARK: The child

    func testAsTheChildProcess() throws {
        let environment = ProcessInfo.processInfo.environment
        guard let step = environment[Self.stepVariable] else {
            throw XCTSkip("Runs only as the child process the tests above start.")
        }
        let expectedHome = try XCTUnwrap(environment[Self.homeVariable])
        guard Self.realPath(NSHomeDirectory()) == expectedHome,
              Self.realPath(FileManager.default.homeDirectoryForCurrentUser.path) == expectedHome,
              FileManager.default.fileExists(atPath: expectedHome + "/" + Self.homeMarker) else {
            XCTFail("The home folder is \(NSHomeDirectory()), not the test's \(expectedHome): nothing was run.")
            return
        }
        var arguments = UserDefaults.standard.volatileDomain(forName: UserDefaults.argumentDomain)
        arguments[ClaudeConfigPaths.preferenceKey] = ""
        arguments[ExtraConfigDirs.preferenceKey] = ""
        arguments[SessionSnapshot.customCLIConfigsKey] = Data("[]".utf8)
        UserDefaults.standard.setVolatileDomain(arguments, forName: UserDefaults.argumentDomain)

        switch step {
        case "install": _ = ConfigInstaller.install()
        case "uninstall": ConfigInstaller.uninstall()
        default:
            XCTFail("No step \(step).")
            return
        }
        try Data().write(to: URL(fileURLWithPath: expectedHome + "/.codeisland-test-ran-" + step))
    }

    // MARK: The parent

    private func runInAChild(step: String) throws {
        let fm = FileManager.default
        let sandboxExec = "/usr/bin/sandbox-exec"
        guard let xctest = Bundle.main.executablePath, fm.isExecutableFile(atPath: sandboxExec) else {
            throw XCTSkip("Needs the xctest runner and sandbox-exec.")
        }
        let root = Self.realPath(fm.temporaryDirectory.path) + "/codeisland-retired-files-\(UUID().uuidString)"
        let home = root + "/home"
        try fm.createDirectory(atPath: home, withIntermediateDirectories: true)
        defer { try? fm.removeItem(atPath: root) }
        try Data().write(to: URL(fileURLWithPath: home + "/" + Self.homeMarker))
        let files = [
            home + "/.codybuddycn/settings.json": "codybuddycn",
            home + "/.stepfun/settings.json": "stepfun",
            home + "/.antigravity/settings.json": "antigravity",
        ]
        for (path, source) in files {
            try seed(path, source: source)
        }

        let logPath = root + "/child.log"
        let status = try runSandboxed(
            sandboxExec: sandboxExec, xctest: xctest, step: step, home: home, root: root, logPath: logPath
        )
        let log = String((try? String(contentsOfFile: logPath, encoding: .utf8))?.suffix(4000) ?? "")
        XCTAssertEqual(status, 0, log)
        guard fm.fileExists(atPath: home + "/.codeisland-test-ran-" + step) else {
            XCTFail("The child didn't run \(step):\n" + log)
            return
        }
        for path in files.keys.sorted() {
            try assertOnlyTheUsersHooksAreLeft(in: path)
        }
    }

    /// The user's own hook and CodeIsland's, as the old entries wrote them.
    private func seed(_ path: String, source: String) throws {
        let ours: [String: Any] = [
            "matcher": "*",
            "hooks": [["type": "command", "command": "~/.codeisland/codeisland-bridge --source \(source)", "timeout": 5]],
        ]
        let theirs: [String: Any] = ["matcher": "", "hooks": [["type": "command", "command": "~/bin/notify-me"]]]
        let settings: [String: Any] = [
            "model": "kept",
            "hooks": ["SessionStart": [theirs, ours], "Stop": [ours]],
        ]
        try FileManager.default.createDirectory(
            atPath: (path as NSString).deletingLastPathComponent, withIntermediateDirectories: true
        )
        try JSONSerialization.data(withJSONObject: settings, options: [.prettyPrinted])
            .write(to: URL(fileURLWithPath: path))
    }

    private func assertOnlyTheUsersHooksAreLeft(in path: String) throws {
        let data = try Data(contentsOf: URL(fileURLWithPath: path))
        let text = String(decoding: data, as: UTF8.self)
        XCTAssertFalse(text.contains("codeisland"), path + ":\n" + text)
        let settings = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any], path)
        XCTAssertEqual(settings["model"] as? String, "kept", path)
        let hooks = try XCTUnwrap(settings["hooks"] as? [String: Any], path)
        let commands = (hooks["SessionStart"] as? [[String: Any]] ?? []).flatMap { group in
            (group["hooks"] as? [[String: Any]] ?? []).compactMap { $0["command"] as? String }
        }
        XCTAssertEqual(commands, ["~/bin/notify-me"], path)
    }

    private func runSandboxed(
        sandboxExec: String, xctest: String, step: String, home: String, root: String, logPath: String
    ) throws -> Int32 {
        let account = try XCTUnwrap(getpwuid(getuid()))
        let realHome = Self.realPath(String(cString: account.pointee.pw_dir))
        let profile = """
            (version 1)
            (allow default)
            (deny file-write* (subpath \(Self.quoted(realHome))))
            (deny file-write* (subpath \(Self.quoted(Self.realPath(NSHomeDirectory())))))
            (allow file-write* (subpath \(Self.quoted(root))))
            (deny process-exec)
            (allow process-exec (literal \(Self.quoted(xctest))) (literal \(Self.quoted(Self.realPath(xctest)))))
            """
        let process = Process()
        process.executableURL = URL(fileURLWithPath: sandboxExec)
        process.arguments = [
            "-p", profile,
            xctest, "-XCTest", NSStringFromClass(Self.self) + "/testAsTheChildProcess",
            Bundle(for: Self.self).bundlePath,
        ]
        process.environment = [
            "PATH": "/usr/bin:/bin:/usr/sbin:/sbin",
            "HOME": home,
            "CFFIXED_USER_HOME": home,
            "TMPDIR": root,
            Self.stepVariable: step,
            Self.homeVariable: home,
        ]
        process.currentDirectoryURL = URL(fileURLWithPath: root)
        FileManager.default.createFile(atPath: logPath, contents: nil)
        let log = try FileHandle(forWritingTo: URL(fileURLWithPath: logPath))
        defer { try? log.close() }
        process.standardOutput = log
        process.standardError = log
        let finished = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in finished.signal() }
        try process.run()
        guard finished.wait(timeout: .now() + 120) == .success else {
            process.terminate()
            XCTFail("The child test process didn't finish in 120 s.")
            return -1
        }
        return process.terminationStatus
    }

    private static func quoted(_ path: String) -> String {
        "\"" + path.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\""
    }

    private static func realPath(_ path: String) -> String {
        guard let resolved = realpath(path, nil) else { return path }
        defer { free(resolved) }
        return String(cString: resolved)
    }
}
