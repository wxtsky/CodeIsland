import Foundation

/// How CodeIsland answers Google Antigravity's (`agy`) `PreToolUse` hook (#339).
///
/// Antigravity runs `PreToolUse` synchronously before every tool call and reads a
/// decision from stdout (https://antigravity.google/docs/hooks):
/// `allow | auto_approve | deny | ask | force_ask | deny_unless_prior_grant`.
/// The gate fails closed: empty stdout, `{}`, a non-zero exit or a timeout all
/// refuse the tool call (manaflow-ai/cmux#5358).
///
/// Per Antigravity's hook contract, `allow` delegates to the next hook or default
/// permission policy (unlike `auto_approve`, it does not bypass native prompts),
/// whereas `ask` actively forces a confirmation prompt — which on `agy` 1.5.27+
/// breaks tools without static permission resources (hanging `ask_question` under
/// `always-proceed` and denying them in headless `-p` runs).
///
/// The island therefore observes and answers `allow` straight away, leaving all
/// permission decisions to Antigravity's own engine.
public enum AntigravityHookContract {
    /// `PreToolUse` stdout that leaves the decision to Antigravity itself.
    public static let deferToNativePermission = #"{"decision":"allow"}"#

    /// Sources whose `PreToolUse` comes from Antigravity. Gemini CLI never emits
    /// `PreToolUse` (its approval hook is `BeforeTool`), so a Gemini-tagged
    /// `PreToolUse` is `agy` reading hooks wired with `--source gemini` (#233).
    public static func isAntigravityPreToolUse(source: String?, eventName: String?) -> Bool {
        guard let eventName, EventNormalizer.normalize(eventName) == "PreToolUse" else { return false }
        switch SessionSnapshot.normalizedSupportedSource(source) {
        case "google-antigravity", "gemini":
            return true
        default:
            return false
        }
    }

    /// What the bridge must print for this hook invocation before anything
    /// else can exit it, or nil when the invocation owes Antigravity nothing.
    public static func hookStdout(source: String?, eventName: String?) -> String? {
        isAntigravityPreToolUse(source: source, eventName: eventName) ? deferToNativePermission : nil
    }
}
