import Foundation

/// A hook Kiro CLI ran.
///
/// Kiro CLI's V3 harness, its default for chat since 3.0, runs the hook files
/// in ~/.kiro/hooks in every session and, for a session started with an
/// agent (`kiro-cli --agent codeisland`), that agent's hooks as well
/// (kiro.dev/docs/hooks.md, kiro.dev/docs/custom-agents/configuration-reference.md).
/// CodeIsland's are in both places: its V3 files, and the agent file V2 needs.
public enum KiroHookPayload {
    /// How far apart the island takes two deliveries of one stdin for the
    /// two copies of one event. Kiro starts both of an event's hooks within
    /// moments of each other, while its Stop carries nothing that tells one
    /// turn's from the next (no reply, no turn id): a longer window would
    /// take the end of a quick next turn for a copy, and leave the card
    /// working.
    public static let repeatWindow: TimeInterval = 1

    /// Whether this delivery may be one of two copies of one event, which the
    /// island tells apart by the stdin's digest. Both copies of a V3 event
    /// read the same stdin, which names the event in PascalCase also for a
    /// hook listed under V2's camelCase trigger (kirodotdev/Kiro#12163). V2
    /// runs the agent's hooks alone, and names its events in camelCase.
    public static func mayArriveTwice(source: String?, payload: [String: Any]) -> Bool {
        guard SessionSnapshot.normalizedSupportedSource(source) == "kiro",
              let event = payload["hook_event_name"] as? String, !event.isEmpty else { return false }
        return EventNormalizer.normalize(event) == event
    }

    /// The answer as Kiro CLI reads it: `{"hookSpecificOutput": {"decision":
    /// {"behavior": "allow" | "deny", "message"?}}}`, nothing more
    /// (kiro.dev/docs/hooks/types.md, Permission Request: any other
    /// `hookSpecificOutput` is no decision and leaves Kiro's own prompt up).
    /// Anything that is not an allow or a deny, the island's `{}` among
    /// them, goes through as it is: no decision.
    public static func permissionAnswer(_ response: Data) -> Data {
        guard let json = try? JSONSerialization.jsonObject(with: response) as? [String: Any],
              let output = json["hookSpecificOutput"] as? [String: Any],
              let decision = output["decision"] as? [String: Any],
              let behavior = decision["behavior"] as? String,
              behavior == "allow" || behavior == "deny" else { return response }
        var kiroDecision: [String: Any] = ["behavior": behavior]
        if behavior == "deny", let message = decision["message"] as? String, !message.isEmpty {
            kiroDecision["message"] = message
        }
        let answer: [String: Any] = ["hookSpecificOutput": ["decision": kiroDecision]]
        return (try? JSONSerialization.data(withJSONObject: answer, options: [.sortedKeys])) ?? response
    }
}
