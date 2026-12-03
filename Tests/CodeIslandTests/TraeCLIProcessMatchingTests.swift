import XCTest
@testable import CodeIsland
import CodeIslandCore

/// TRAE CLI 1.0 installs `~/.local/share/trae-cli/trae-cli` and links
/// `traecli` / `coco` to it (trae.cn/trae-cli/install.sh); TRAE CLI 2.0 runs
/// `traex` from `~/.local/share/traecli/releases/<version>/` behind the same
/// links (install_v2.sh). A process carries the linked file's own name, so
/// matching only `coco` and `traecli` recognised neither: the bridge tracked
/// the hook's throwaway shell, and discovery never found the CLI.
final class TraeCLIProcessMatchingTests: XCTestCase {
    private let v2 = "/Users/u/.local/share/traecli/releases/0.217.0/traex"
    private let v2DaemonLayout = "/Users/u/.local/share/traecli/releases/0.217.0/bin/traex"
    private let v1 = "/Users/u/.local/share/trae-cli/trae-cli"
    private let homebrewV1 = "/opt/homebrew/Cellar/trae-cli/0.98.0/bin/trae-cli"
    /// 2.0 keeps ripgrep and its code-mode host next to `traex`; neither is
    /// the CLI, and a short-lived `rg` must not claim a session.
    private let notTraeCLI = [
        "/Users/u/.local/share/traecli/releases/0.217.0/traecli-resources/rg",
        "/Users/u/.local/share/traecli/releases/0.217.0/traex-code-mode-host",
        "/Applications/Trae.app/Contents/MacOS/Electron",
        "/Users/u/.local/bin/traexyz",
        "/bin/zsh",
    ]

    func testTheBridgeRecognisesBothGenerations() {
        for path in [v2, v2DaemonLayout, v1, homebrewV1, "/opt/homebrew/bin/traecli", "/Users/u/.local/bin/coco"] {
            XCTAssertTrue(CLIProcessResolver.sourceMatchesExecutablePath(path, source: "traecli"), path)
        }
        for path in notTraeCLI {
            XCTAssertFalse(CLIProcessResolver.sourceMatchesExecutablePath(path, source: "traecli"), path)
        }
    }

    /// Hooks run through a shell that exits as soon as the hook returns; the
    /// card has to follow the CLI process instead.
    func testTheBridgeTracksTheCLIInsteadOfTheHookShell() {
        for cli in [v2, v1] {
            let ancestry: [(pid: Int32, executablePath: String?)] = [
                (pid: 100, executablePath: "/bin/zsh"),
                (pid: 200, executablePath: cli),
                (pid: 300, executablePath: "/Applications/Ghostty.app/Contents/MacOS/ghostty"),
            ]
            XCTAssertEqual(
                CLIProcessResolver.resolvedTrackedPID(immediateParentPID: 100, source: "traecli", ancestry: ancestry),
                200,
                cli
            )
            XCTAssertEqual(CLIProcessResolver.inferSource(ancestry: ancestry), "traecli", cli)
        }
    }

    func testDiscoveryFindsBothGenerations() {
        var paths: [pid_t: String] = [:]
        var argv: [pid_t: [String]] = [:]
        var expected: Set<pid_t> = []
        var next: pid_t = 100
        for path in notTraeCLI {
            paths[next] = path
            argv[next] = [(path as NSString).lastPathComponent]
            next += 1
        }
        for path in [v2, v2DaemonLayout, v1, homebrewV1] {
            paths[next] = path
            // Started through a link: argv[0] is the link's name.
            argv[next] = ["traecli"]
            expected.insert(next)
            next += 1
        }

        let found = AgentProcessFinder.findTraeCliPids(
            candidatePids: paths.keys.sorted(),
            executablePath: { paths[$0] },
            arguments: { argv[$0] }
        )
        XCTAssertEqual(Set(found), expected)
    }

    /// The product is spelled TRAE now (docs.trae.ai, trae.cn); the source
    /// keys stay as they were.
    func testTRAEIsSpelledTheWayTheProductIs() {
        var ide = SessionSnapshot()
        ide.source = "trae"
        XCTAssertEqual(ide.sourceLabel, "TRAE")
        ide.termBundleId = "com.trae.app"
        XCTAssertEqual(ide.terminalName, "TRAE")

        var cn = SessionSnapshot()
        cn.source = "traecn"
        XCTAssertEqual(cn.sourceLabel, "TRAE CN")

        var cli = SessionSnapshot()
        cli.source = "traecli"
        XCTAssertEqual(cli.sourceLabel, "TRAE CLI")
        // Claude Code in TRAE's integrated terminal names the IDE.
        cli.source = "claude"
        cli.termBundleId = "com.trae.app"
        XCTAssertEqual(cli.terminalName, "TRAE")

        let rows = Dictionary(uniqueKeysWithValues: ConfigInstaller.allCLIs.map { ($0.source, $0.name) })
        XCTAssertEqual(rows["trae"], "TRAE")
        XCTAssertEqual(rows["traecn"], "TRAE CN")
        XCTAssertEqual(rows["traecli"], "TRAE CLI")
        XCTAssertEqual(rows["traecli-next"], "TRAE CLI 2.0")
    }
}
