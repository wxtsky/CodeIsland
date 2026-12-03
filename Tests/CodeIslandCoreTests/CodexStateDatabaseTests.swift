import XCTest
@testable import CodeIslandCore

/// Where config.toml's `sqlite_home` moves Codex's state database
/// (codex-rs/config/src/config_toml.rs), read as Codex reads the path
/// (codex-rs/utils/absolute-path).
final class CodexStateDatabaseTests: XCTestCase {
    private let root = "/Users/u/.codex"
    private let home = "/Users/u"

    private func folder(_ config: String) -> String? {
        CodexStateDatabase.configuredFolder(config: config, root: root, home: home)
    }

    func testWithoutSqliteHomeThereIsNoOtherFolder() {
        XCTAssertNil(folder(""))
        XCTAssertNil(folder("model = \"gpt-5.5\"\n[features]\nhooks = true\n"))
    }

    func testAnAbsoluteFolderIsTakenAsItIs() {
        XCTAssertEqual(folder("sqlite_home = \"/Volumes/Fast/codex-db\"\n"), "/Volumes/Fast/codex-db")
        XCTAssertEqual(folder("sqlite_home = '/Volumes/Fast/codex-db/'  # local disk\n"), "/Volumes/Fast/codex-db")
    }

    func testATildeIsTheHomeFolder() {
        XCTAssertEqual(folder("sqlite_home = \"~\""), home)
        XCTAssertEqual(folder("sqlite_home = \"~/Library/Codex\""), home + "/Library/Codex")
    }

    func testARelativeFolderStartsAtTheRoot() {
        XCTAssertEqual(folder("sqlite_home = \"db\""), root + "/db")
        XCTAssertEqual(folder("sqlite_home = \"../codex-state\""), "/Users/u/codex-state")
    }

    func testOnlyATopLevelKeyCounts() {
        XCTAssertNil(folder("[profiles.work]\nsqlite_home = \"/elsewhere\"\n"))
        XCTAssertNil(folder("# sqlite_home = \"/elsewhere\"\n"))
        XCTAssertNil(folder("history.sqlite_home = \"/elsewhere\"\n"))
    }

    /// Nothing inside another key's value is read as a key or a table.
    func testOtherValuesAreSteppedOver() {
        let config = #"""
            model = "gpt-5.5" # the default
            notify = [
              "terminal-notifier",
              "[not a table]",
              { name = "x", sqlite_home = "/not/this" },
            ]
            developer_instructions = """
            sqlite_home = "/nor/this"
            [nor this]
            """
            literal = '''a ' b'''
            "sqlite_home" = "/Volumes/Fast/db" # a quoted key
            [features]
            hooks = true
            """#
        XCTAssertEqual(folder(config), "/Volumes/Fast/db")
    }

    func testEscapesAreRead() {
        XCTAssertEqual(folder(#"sqlite_home = "/Volumes/A \"B\"/db""#), #"/Volumes/A "B"/db"#)
        XCTAssertEqual(folder(#"sqlite_home = "/Volumes/\u00C9t\u00E9""#), "/Volumes/\u{C9}t\u{E9}")
        XCTAssertEqual(folder(#"sqlite_home = 'C:\db'"#), root + #"/C:\db"#, "a literal string keeps its backslash")
    }

    func testAnythingElseLeavesItInTheRoot() {
        XCTAssertNil(folder("sqlite_home = 42\n"))
        XCTAssertNil(folder("sqlite_home = \"\"\n"))
        XCTAssertNil(folder("sqlite_home = \"/unterminated\n"))
        XCTAssertNil(folder("sqlite_home = \"\"\"\n/multi\n\"\"\"\n"))
        XCTAssertNil(folder("notify = [\"a\"\nsqlite_home = \"/after/a/broken/array\"\n"))
    }
}
