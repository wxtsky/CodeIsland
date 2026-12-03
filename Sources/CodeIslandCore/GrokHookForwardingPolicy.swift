import Foundation

/// Keeps CodeIsland's dedicated Grok hook while suppressing duplicate hooks
/// imported by Grok from Claude Code and Cursor configurations.
///
/// Grok Build reads the hooks of Claude Code (`.claude/settings.json`) and
/// Cursor (`.cursor/hooks.json`) as well as its own (`[compat.claude]` /
/// `[compat.cursor]`, `hooks = true` by default;
/// https://docs.grok.com/build/features/hooks.md), so inside Grok a hook
/// CodeIsland installed for one of those agents runs too. With CodeIsland's
/// own Grok hook in place each such run is a second copy of an event that
/// hook delivers. Without it — Grok Build 2.0's unified runtime reached
/// through `cursor-agent update --channel grok`, or the Grok integration
/// switched off — the imported copies are the only ones there are.
public enum GrokHookForwardingPolicy {
    /// Hook events installed in `$GROK_HOME/hooks/codeisland.json`.
    public static let managedHookEvents = [
        "SessionStart",
        "UserPromptSubmit",
        "PreToolUse",
        "PostToolUse",
        "PostToolUseFailure",
        "PermissionDenied",
        "Stop",
        "StopFailure",
        "Notification",
        "SubagentStart",
        "SubagentStop",
        "PreCompact",
        "PostCompact",
        "SessionEnd",
    ]

    /// Grok sets at least one of these variables for hook subprocesses.
    /// Whitespace-only values are treated as absent.
    public static func isGrokRuntime(environment: [String: String]) -> Bool {
        isNonEmpty(environment["GROK_SESSION_ID"])
            || isNonEmpty(environment["GROK_HOOK_EVENT"])
    }

    /// Outside Grok, all existing hook sources keep their original behavior.
    /// Inside Grok, CodeIsland's explicitly managed `--source grok` hook is
    /// always forwarded; an imported Claude/Cursor hook only when that managed
    /// hook is not installed where this Grok reads hooks. `managedHookInstalled`
    /// is asked only for an imported hook inside Grok; the default keeps the
    /// dedup for callers that cannot look (an edge on another machine).
    public static func shouldForward(
        source: String?,
        environment: [String: String],
        managedHookInstalled: () -> Bool = { true }
    ) -> Bool {
        guard isGrokRuntime(environment: environment), source != "grok" else { return true }
        return !managedHookInstalled()
    }

    /// The source a forwarded hook's event belongs to: inside Grok every hook
    /// that gets through is Grok's event, whichever agent's config it was
    /// installed in.
    public static func forwardedSource(_ source: String?, environment: [String: String]) -> String? {
        isGrokRuntime(environment: environment) ? "grok" : source
    }

    /// Whether this hook is a copy Grok imported from another agent's config.
    public static func isImportedHook(source: String?, environment: [String: String]) -> Bool {
        isGrokRuntime(environment: environment) && source != "grok"
    }

    /// Bridge field marking an event that came through a hook Grok imported
    /// from Claude Code's or Cursor's config, on this Mac. Grok switched off
    /// in CodeIsland means none of them is shown (`HookServer`).
    public static let importedHookKey = "_grok_imported_hook"

    /// Fields of Grok's hook payload that Grok may stamp on each hook run
    /// rather than on the step, so the copies of one step it hands Claude
    /// Code's and Cursor's configs can differ in them: `timestamp`. Every
    /// event carries it (Grok Build 2.0.9's hook docs: `hookEventName`,
    /// `sessionId`, `cwd`, `workspaceRoot`, `timestamp`, `permissionMode`,
    /// `promptId`, plus a tool event's `toolUseId`).
    public static let perRunFields: Set<String> = ["timestamp"]

    /// What tells the copies of one step from two steps: the payload without
    /// its per-run fields, keys sorted, so neither their time nor how Grok
    /// wrote each copy out tells them apart. A step's `promptId` or
    /// `toolUseId` still does. Nil when the payload can't be written as JSON.
    public static func importedCopyDigest(of payload: [String: Any]) -> String? {
        let stable = payload.filter { !perRunFields.contains($0.key) }
        guard JSONSerialization.isValidJSONObject(stable),
              let data = try? JSONSerialization.data(withJSONObject: stable, options: [.sortedKeys]) else {
            return nil
        }
        return CursorHookPayload.deliveryDigest(of: data)
    }

    /// CodeIsland's own Grok hook file for the Grok a hook runs in:
    /// `$GROK_HOME/hooks/codeisland.json`, `~/.grok/hooks/codeisland.json`
    /// when `GROK_HOME` is unset. Grok hands its hooks its own environment.
    public static func managedHookPath(environment: [String: String], homeDirectory: String) -> String {
        let raw = environment["GROK_HOME"]?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let root: String
        if raw.isEmpty {
            root = (homeDirectory as NSString).appendingPathComponent(".grok")
        } else if raw == "~" {
            root = homeDirectory
        } else if raw.hasPrefix("~/") {
            root = (homeDirectory as NSString).appendingPathComponent(String(raw.dropFirst(2)))
        } else {
            root = raw
        }
        return (root as NSString).appendingPathComponent("hooks/codeisland.json")
    }

    /// Whether that file holds CodeIsland's Grok hook. Uninstalling leaves the
    /// file without it, so its presence alone does not count.
    public static func isManagedHookInstalled(
        environment: [String: String],
        homeDirectory: String,
        contentsOfFile: (String) -> String?
    ) -> Bool {
        guard let contents = contentsOfFile(managedHookPath(environment: environment, homeDirectory: homeDirectory)) else {
            return false
        }
        return contents.contains("codeisland-bridge") && contents.contains("--source grok")
    }

    private static func isNonEmpty(_ value: String?) -> Bool {
        guard let value else { return false }
        return !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
}
