import XCTest
@testable import CodeIsland

/// The hint under a question Cursor asked in its own UI (#265) names where
/// to answer it, in every language: Cursor's app, Grok Build's since
/// 2026-11-30 and still Cursor where it updated in place, or Cursor CLI.
final class CursorQuestionHintTests: XCTestCase {
    func testTheHintFollowsTheSessionsSource() {
        XCTAssertEqual(CursorQuestionHint.l10nKey(forSource: "cursor"), "cursor_question_answer_hint")
        XCTAssertEqual(CursorQuestionHint.l10nKey(forSource: "cursor-cli"), "cursor_cli_question_answer_hint")
        XCTAssertEqual(CursorQuestionHint.l10nKey(forSource: "cursor-agent"), "cursor_cli_question_answer_hint")
        XCTAssertEqual(CursorQuestionHint.l10nKey(forSource: nil), "cursor_question_answer_hint")
    }

    func testEveryLanguageNamesTheAppAndTheCLI() throws {
        XCTAssertEqual(Set(L10n.strings.keys), ["en", "zh", "zh-Hant", "de", "ja", "ko", "tr"])
        for (language, table) in L10n.strings {
            let app = try XCTUnwrap(table["cursor_question_answer_hint"], language)
            let cli = try XCTUnwrap(table["cursor_cli_question_answer_hint"], language)
            XCTAssertTrue(app.contains("Grok Build (Cursor)"), "\(language): \(app)")
            XCTAssertTrue(cli.contains("Cursor CLI"), "\(language): \(cli)")
            XCTAssertFalse(cli.contains("Grok"), "\(language): \(cli)")
            XCTAssertNotEqual(app, cli, language)
        }
        XCTAssertEqual(L10n.strings["en"]?["cursor_question_answer_hint"], "Answer in Grok Build (Cursor) to continue")
        XCTAssertEqual(L10n.strings["en"]?["cursor_cli_question_answer_hint"], "Answer in Cursor CLI to continue")
    }
}
