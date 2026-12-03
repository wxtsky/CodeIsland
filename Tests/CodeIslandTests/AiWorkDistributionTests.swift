import XCTest
@testable import CodeIsland
@testable import CodeIslandCore

/// AiWork ships three distributions (install-aiwork.sh `--dist`): internal
/// (`aiwork`), external, the default (`aiworkcn`, with a `dtcodercn` link),
/// and global (`aiworkcli`, with `dtcodercli`, and its state in
/// ~/.agentix-global), plus the TUI (`aiwork-tui`, formerly `dtcoder-tui`).
final class AiWorkDistributionTests: XCTestCase {
    func testEveryDistributionsCommandIsAiWorkCLI() throws {
        let fm = FileManager.default
        let base = fm.temporaryDirectory.appendingPathComponent("aiwork-cli-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: base) }
        let bin = base.appendingPathComponent("bin", isDirectory: true)
        try fm.createDirectory(at: bin, withIntermediateDirectories: true)
        let noState = [base.appendingPathComponent("no-agentix").path]

        XCTAssertFalse(ConfigInstaller.aiworkCliIsPresent(fileManager: fm, searchPath: bin.path, stateDirs: noState))
        for name in ["aiwork", "aiworkcn", "aiworkcli", "aiwork-tui", "dtcoder", "dtcodercn", "dtcodercli", "dtcoder-tui"] {
            let tool = bin.appendingPathComponent(name).path
            XCTAssertTrue(fm.createFile(atPath: tool, contents: Data("#!/bin/sh\n".utf8), attributes: [.posixPermissions: 0o755]))
            XCTAssertTrue(
                ConfigInstaller.aiworkCliIsPresent(fileManager: fm, searchPath: "/nonexistent:" + bin.path, stateDirs: noState),
                name
            )
            try fm.removeItem(atPath: tool)
        }
    }

    /// A GUI-launched CodeIsland has launchd's PATH, so the state directory
    /// decides: the global distribution's counts like the others'.
    func testTheGlobalDistributionsStateDirIsAiWorkCLI() throws {
        let fm = FileManager.default
        let base = fm.temporaryDirectory.appendingPathComponent("aiwork-state-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: base) }
        let primary = base.appendingPathComponent(".agentix").path
        let global = base.appendingPathComponent(".agentix-global").path

        XCTAssertFalse(ConfigInstaller.aiworkCliIsPresent(fileManager: fm, searchPath: nil, stateDirs: [primary, global]))
        try fm.createDirectory(atPath: global + "/run", withIntermediateDirectories: true)
        XCTAssertTrue(ConfigInstaller.aiworkCliIsPresent(fileManager: fm, searchPath: nil, stateDirs: [primary, global]))
    }

    func testDistributionCommandsNormalizeToAiWorkCLI() {
        for name in ["aiworkcn", "aiworkcli", "aiwork-tui", "dtcodercn", "dtcodercli", "dtcoder-tui", "dtcoder-cli"] {
            XCTAssertEqual(SessionSnapshot.normalizedSupportedSource(name), "aiwork-cli", name)
        }
        XCTAssertEqual(SessionSnapshot.normalizedSupportedSource("dtcoder"), "aiwork")
        XCTAssertEqual(SessionSnapshot.normalizedSupportedSource("aiwork"), "aiwork")
    }
}
