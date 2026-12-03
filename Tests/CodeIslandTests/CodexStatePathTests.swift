import XCTest
@testable import CodeIsland
import CodeIslandCore

/// Codex's state database, looked up per Codex root: where the root's
/// config.toml `sqlite_home` moved it, else in the root. Temp dirs only.
final class CodexStatePathTests: XCTestCase {
    private let fm = FileManager.default
    private var dir = ""

    override func setUpWithError() throws {
        dir = fm.temporaryDirectory.appendingPathComponent("codeisland-codex-state-\(UUID().uuidString)").path
        try fm.createDirectory(atPath: dir + "/root", withIntermediateDirectories: true)
        try fm.createDirectory(atPath: dir + "/fast", withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? fm.removeItem(atPath: dir)
    }

    private var root: String { dir + "/root" }

    private func configure(_ text: String) throws {
        try text.write(toFile: root + "/config.toml", atomically: true, encoding: .utf8)
    }

    func testWithoutSqliteHomeItIsInTheRoot() throws {
        XCTAssertEqual(SessionDiscovery.codexStatePath(forRoot: root), root + "/state_5.sqlite")
        try configure("model = \"gpt-5.5\"\n")
        XCTAssertEqual(SessionDiscovery.codexStatePath(forRoot: root), root + "/state_5.sqlite")
    }

    func testSqliteHomeMovesIt() throws {
        try configure("sqlite_home = \"\(dir)/fast\"\n")
        XCTAssertTrue(fm.createFile(atPath: dir + "/fast/state_5.sqlite", contents: Data()))
        XCTAssertEqual(SessionDiscovery.codexStatePath(forRoot: root), dir + "/fast/state_5.sqlite")
    }

    func testARelativeSqliteHomeStartsAtTheRoot() throws {
        try configure("sqlite_home = \"../fast\"\n")
        XCTAssertTrue(fm.createFile(atPath: dir + "/fast/state_5.sqlite", contents: Data()))
        XCTAssertEqual(SessionDiscovery.codexStatePath(forRoot: root), dir + "/fast/state_5.sqlite")
    }

    /// Codex makes the database where `sqlite_home` points when it next
    /// starts; until then the threads are in the root's.
    func testUntilCodexHasMadeItThereItIsTheRoots() throws {
        try configure("sqlite_home = \"\(dir)/fast\"\n")
        XCTAssertEqual(SessionDiscovery.codexStatePath(forRoot: root), root + "/state_5.sqlite")
    }
}
