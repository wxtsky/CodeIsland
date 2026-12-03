import XCTest
@testable import CodeIsland
import CodeIslandCore

/// Cline v4: its SDK (the `cline` CLI, the desktop app and, from v4, the VS
/// Code extension) runs two hooks more. Temp dirs only.
final class ClineV4Tests: XCTestCase {
    private let fm = FileManager.default
    private var root = ""

    override func setUpWithError() throws {
        root = fm.temporaryDirectory.appendingPathComponent("codeisland-cline-\(UUID().uuidString)").path
        try fm.createDirectory(atPath: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? fm.removeItem(atPath: root)
    }

    // MARK: - Hooks

    private func clineCLI() throws -> CLIConfig {
        var cli = try XCTUnwrap(ConfigInstaller.allCLIs.first { $0.source == "cline" })
        let root = self.root
        cli.rootOverride = { root }
        return cli
    }

    /// The SDK runs a TaskError and a SessionShutdown file too; an install
    /// from before them reads as incomplete, so the next pass adds them.
    func testTheSDKsTwoMoreHooksAreInstalled() throws {
        let cli = try clineCLI()
        XCTAssertTrue(cli.events.contains { $0.0 == "TaskError" })
        XCTAssertTrue(cli.events.contains { $0.0 == "SessionShutdown" })
        XCTAssertEqual(cli.fullPath, root + "/Documents/Cline/Hooks", "one place: the SDK also reads ~/.cline/hooks")

        try fm.createDirectory(atPath: root + "/Documents/Cline", withIntermediateDirectories: true)
        XCTAssertTrue(ConfigInstaller.installExternalHooks(cli: cli, fm: fm))
        XCTAssertTrue(ConfigInstaller.isHooksInstalled(for: cli, fm: fm))
        XCTAssertFalse(fm.fileExists(atPath: root + "/.cline/hooks"))

        try fm.removeItem(atPath: cli.fullPath + "/SessionShutdown")
        XCTAssertFalse(ConfigInstaller.isHooksInstalled(for: cli, fm: fm))
        XCTAssertTrue(ConfigInstaller.installExternalHooks(cli: cli, fm: fm))
        let script = try String(contentsOfFile: cli.fullPath + "/SessionShutdown", encoding: .utf8)
        XCTAssertTrue(script.contains("codeisland-bridge --source cline"))
    }
}
