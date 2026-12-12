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

    /// Label shown on a card while waiting on background work without an
    /// active tool name.
    public static let backgroundTaskLabel = "Background task"

    /// What the bridge must print for this hook invocation before anything
    /// else can exit it, or nil when the invocation owes Antigravity nothing.
    public static func hookStdout(source: String?, eventName: String?) -> String? {
        isAntigravityPreToolUse(source: source, eventName: eventName) ? deferToNativePermission : nil
    }

    /// Whether a source identifier refers to Google Antigravity (including
    /// `agy` wired through `--source gemini`).
    public static func isAntigravitySource(_ source: String?) -> Bool {
        switch SessionSnapshot.normalizedSupportedSource(source) {
        case "google-antigravity", "gemini": return true
        default: return false
        }
    }

    /// Whether a `Stop` hook ended because the user canceled execution.
    public static func stopWasInterrupted(_ event: HookEvent, sessionSource: String? = nil) -> Bool {
        let effectiveSource = sessionSource ?? (event.rawJSON["_source"] as? String)
        if let effectiveSource, !isAntigravitySource(effectiveSource) {
            return false
        }
        let reason = (event.rawJSON["terminationReason"] as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .uppercased()
        return reason == "USER_CANCELED"
    }

    /// Whether a `Stop` hook only ended the current LLM turn while background
    /// work (such as an async terminal command) is still running.
    public static func stopWaitsOnBackgroundWork(_ event: HookEvent, sessionSource: String? = nil) -> Bool {
        let effectiveSource = sessionSource ?? (event.rawJSON["_source"] as? String)
        if let effectiveSource, !isAntigravitySource(effectiveSource) {
            return false
        }
        if stopWasInterrupted(event, sessionSource: effectiveSource) { return false }
        if let error = event.rawJSON["error"] as? String,
           !error.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return false
        }
        if let reason = event.rawJSON["terminationReason"] as? String {
            let trimmed = reason.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty, trimmed.uppercased() != "NO_TOOL_CALL" {
                return false
            }
        }
        let fullyIdle = (event.rawJSON["fullyIdle"] as? Bool)
            ?? (event.rawJSON["fully_idle"] as? Bool)
        if fullyIdle == true { return false }
        if event.rawJSON["is_truncation_recovery"] as? Bool == true {
            return true
        }
        return fullyIdle == false
    }
}
