import Foundation
import CodeIslandCore

/// Where a card tells the user to answer a question Cursor asked in its own
/// UI (#265), by the session's source. Cursor's app became Grok Build's app
/// on 2026-11-30 (same bundle id, same ~/.cursor/hooks.json), but an install
/// that updated in place keeps its old name, so the app is named both ways,
/// as its card's source label is. Cursor's CLI still ships as Cursor CLI,
/// and its question waits in the terminal it runs in.
enum CursorQuestionHint {
    static func l10nKey(forSource source: String?) -> String {
        SessionSnapshot.normalizedSupportedSource(source) == "cursor-cli"
            ? "cursor_cli_question_answer_hint"
            : "cursor_question_answer_hint"
    }
}
