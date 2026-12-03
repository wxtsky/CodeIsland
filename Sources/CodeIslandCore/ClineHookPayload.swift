import Foundation

/// Cline's hook stdin (`--source cline`), in the two shapes Cline sends it.
///
/// Both run the hook files CodeIsland installs in `~/Documents/Cline/Hooks`
/// and name the event in `hookName`:
///
/// - The VS Code extension (its own hook runner, also in v4) names an event
///   as its file is named (`TaskStart`, `PreToolUse`, …) and the task in
///   `taskId`.
/// - Cline's SDK — the `cline` CLI from 3.0, and the desktop app and the
///   other hosts built on it — runs the same files but names each event its
///   own way (`agent_start`, `tool_call`, …; the file-to-event table is in
///   cline/cline sdk/packages/core/src/hooks/hook-file-config.ts). Its
///   `taskId` is the agent's conversation, which a new task replaces within
///   a session; the session itself is `sessionContext.rootSessionId`, the
///   id the SDK keeps it under in `~/.cline/data`. Every event carries the
///   agent that ran it (`agent_id`), and a subagent's its parent's
///   (`parent_agent_id`). A prompt is wrapped for the model, and a finished
///   run carries its reply in `turn.outputText`.
public enum ClineHookPayload {
    /// The SDK's event names, by the hook file each one runs.
    public static let hookFileNames: [String: String] = [
        "agent_start": "TaskStart",
        "agent_resume": "TaskResume",
        "prompt_submit": "UserPromptSubmit",
        "tool_call": "PreToolUse",
        "tool_result": "PostToolUse",
        "agent_end": "TaskComplete",
        "agent_abort": "TaskCancel",
        "agent_error": "TaskError",
        "session_shutdown": "SessionShutdown",
    ]

    /// The event a `hookName` stands for, by its hook file's name: the
    /// SDK's names map onto the files', the extension's already are those.
    public static func eventName(forHookName name: String) -> String {
        hookFileNames[name] ?? name
    }

    /// The SDK session an event belongs to, or nil for the extension's
    /// events, which name only the task.
    public static func sessionId(in json: [String: Any]) -> String? {
        guard let context = json["sessionContext"] as? [String: Any] else { return nil }
        return nonEmpty(context["rootSessionId"])
    }

    /// The agent a subagent works for; nil for the session's own agent.
    public static func parentAgentId(in json: [String: Any]) -> String? {
        nonEmpty(json["parent_agent_id"])
    }

    /// What the user typed. The SDK sends a prompt as the model gets it:
    /// wrapped in `<user_input mode="act">…</user_input>`, a slash command
    /// in `<user_command slash="…">…</user_command>`, and after a switch
    /// between plan and act with a `<mode_notice>…</mode_notice>` for the
    /// model in front. Text without them comes back as it is.
    public static func displayPrompt(_ raw: String) -> String {
        var text = raw
        while let open = text.range(of: "<mode_notice>"),
              let close = text.range(of: "</mode_notice>", range: open.upperBound..<text.endIndex) {
            text.removeSubrange(open.lowerBound..<close.upperBound)
        }
        let slash = firstMatch(of: #"<user_command\b[^>]*\bslash="([^"]*)""#, in: text)
        for tag in ["user_input", "user_command"] {
            text = text.replacingOccurrences(of: "<\(tag)\\b[^>]*>", with: "", options: .regularExpression)
            text = text.replacingOccurrences(of: "</\(tag)>", with: "")
        }
        text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let slash, !slash.isEmpty else { return text }
        return text.isEmpty ? "/\(slash)" : "/\(slash) \(text)"
    }

    private static func firstMatch(of pattern: String, in text: String) -> String? {
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
              match.numberOfRanges > 1,
              let range = Range(match.range(at: 1), in: text) else { return nil }
        return String(text[range])
    }

    private static func nonEmpty(_ value: Any?) -> String? {
        guard let string = value as? String else { return nil }
        let trimmed = string.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}
