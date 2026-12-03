import XCTest
@testable import CodeIsland
import CodeIslandCore

/// Step Code is built on pi: it loads pi extensions from
/// ~/.stepcode/agent/extensions and fires pi's events (stepfun-ai/Step-Code,
/// packages/coding-agent/src/core/extensions/loader.ts and types.ts).
/// CodeIsland's "StepFun" entry wrote Claude-format hooks to
/// ~/.stepfun/settings.json instead, which nothing reads.
final class StepCodeExtensionTests: XCTestCase {
    private let fm = FileManager.default
    private var home: URL!

    override func setUpWithError() throws {
        home = fm.temporaryDirectory.appendingPathComponent("codeisland-stepcode-\(UUID().uuidString)")
        try fm.createDirectory(at: home, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? fm.removeItem(at: home)
    }

    private var agentDir: String { home.appendingPathComponent(".stepcode/agent").path }
    private var extensionDir: String { agentDir + "/extensions" }
    private var extensionPath: String { extensionDir + "/codeisland.ts" }

    private func install() -> Bool {
        ConfigInstaller.installStepCodeExtension(
            agentDir: agentDir,
            extensionDir: extensionDir,
            extensionPath: extensionPath,
            fm: fm
        )
    }

    private func isInstalled() -> Bool {
        ConfigInstaller.isStepCodeExtensionInstalled(extensionPath: extensionPath, fm: fm)
    }

    func testTheStepCodeEntryIsTheExtension() throws {
        let cli = try XCTUnwrap(ConfigInstaller.allCLIs.first { $0.source == "stepfun" })
        XCTAssertEqual(cli.name, "Step Code")
        XCTAssertEqual(cli.configPath, ".stepcode/agent/extensions/codeisland.ts")
        XCTAssertTrue(cli.format == .none)
        XCTAssertTrue(cli.events.isEmpty)
        XCTAssertFalse(ConfigInstaller.allCLIs.contains { $0.configPath.hasPrefix(".stepfun/") })
        XCTAssertTrue(ConfigInstaller.retiredHookFiles.contains(".stepfun/settings.json"))
    }

    func testTheCopyIsPisExtensionReportingStepfun() throws {
        try fm.createDirectory(atPath: agentDir, withIntermediateDirectories: true)
        XCTAssertTrue(install())

        let text = try String(contentsOfFile: extensionPath, encoding: .utf8)
        XCTAssertTrue(text.contains("CodeIsland pi extension"))
        XCTAssertTrue(text.contains(ConfigInstaller.stepCodeExtensionSourceLine))
        XCTAssertFalse(text.contains(ConfigInstaller.stepCodeExtensionSourceMarker))
        XCTAssertTrue(text.contains("_source: SOURCE,"))
        XCTAssertTrue(isInstalled())
    }

    func testNothingIsWrittenWithoutStepCode() {
        XCTAssertTrue(install())
        XCTAssertFalse(fm.fileExists(atPath: home.appendingPathComponent(".stepcode").path))
    }

    /// An older copy, or pi's own (which would report pi), is replaced.
    func testStaleAndPiLabelledCopiesAreReplaced() throws {
        let piAgentDir = home.appendingPathComponent(".pi/agent").path
        try fm.createDirectory(atPath: piAgentDir, withIntermediateDirectories: true)
        XCTAssertTrue(ConfigInstaller.installPiExtension(
            piAgentDir: piAgentDir,
            piExtensionDir: piAgentDir + "/extensions",
            piExtensionPath: piAgentDir + "/extensions/codeisland.ts",
            fm: fm
        ))
        let pisOwn = try String(contentsOfFile: piAgentDir + "/extensions/codeisland.ts", encoding: .utf8)
        XCTAssertTrue(pisOwn.contains(ConfigInstaller.stepCodeExtensionSourceMarker))

        try fm.createDirectory(atPath: extensionDir, withIntermediateDirectories: true)
        for stale in ["// CodeIsland pi extension\n// version: v7\n", pisOwn] {
            try stale.write(toFile: extensionPath, atomically: true, encoding: .utf8)
            XCTAssertFalse(isInstalled())
            XCTAssertTrue(install())
            XCTAssertTrue(isInstalled())
        }
    }

    func testTheLineIsRewrittenOnlyWhenItIsThereOnce() {
        let marker = ConfigInstaller.stepCodeExtensionSourceMarker
        XCTAssertEqual(
            ConfigInstaller.stepCodeExtensionSource(from: "a\n\(marker)\nb"),
            "a\n\(ConfigInstaller.stepCodeExtensionSourceLine)\nb"
        )
        XCTAssertNil(ConfigInstaller.stepCodeExtensionSource(from: "a\nb"))
        XCTAssertNil(ConfigInstaller.stepCodeExtensionSource(from: "\(marker)\n\(marker)"))
    }

    func testUninstallRemovesOnlyOurCopy() throws {
        try fm.createDirectory(atPath: extensionDir, withIntermediateDirectories: true)
        try "export default function mine() {}\n".write(toFile: extensionPath, atomically: true, encoding: .utf8)
        ConfigInstaller.uninstallStepCodeExtension(extensionPath: extensionPath, fm: fm)
        XCTAssertTrue(fm.fileExists(atPath: extensionPath))

        XCTAssertTrue(install())
        ConfigInstaller.uninstallStepCodeExtension(extensionPath: extensionPath, fm: fm)
        XCTAssertFalse(fm.fileExists(atPath: extensionPath))
        XCTAssertTrue(fm.fileExists(atPath: agentDir))
    }

    /// The old entry's hooks leave ~/.stepfun/settings.json; the user's stay,
    /// and the file is never deleted or created.
    func testTheOldStepFunHooksAreTakenOut() throws {
        ConfigInstaller.removeOurEntriesFromRetiredHookFiles(home: home.path, fm: fm)
        XCTAssertFalse(fm.fileExists(atPath: home.appendingPathComponent(".stepfun").path))

        let file = home.appendingPathComponent(".stepfun/settings.json")
        try fm.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        let ours: [String: Any] = ["hooks": [["type": "command", "command": "~/.codeisland/codeisland-bridge --source stepfun", "timeout": 5]]]
        let theirs: [String: Any] = ["hooks": [["type": "command", "command": "echo mine"]]]
        try JSONSerialization.data(withJSONObject: [
            "model": "kept",
            "hooks": ["Stop": [theirs, ours], "SessionStart": [ours]],
        ] as [String: Any]).write(to: file)

        ConfigInstaller.removeOurEntriesFromRetiredHookFiles(home: home.path, fm: fm)

        let root = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any])
        XCTAssertEqual(root["model"] as? String, "kept")
        let hooks = try XCTUnwrap(root["hooks"] as? [String: Any])
        XCTAssertNil(hooks["SessionStart"])
        let stop = try XCTUnwrap(hooks["Stop"] as? [[String: Any]])
        XCTAssertEqual(stop.count, 1)
        XCTAssertEqual((stop.first?["hooks"] as? [[String: Any]])?.first?["command"] as? String, "echo mine")
    }
}
