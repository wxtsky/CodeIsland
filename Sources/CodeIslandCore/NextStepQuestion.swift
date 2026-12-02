import Foundation

/// The question Claude Desktop's Code tab ends a turn on (#418).
///
/// Claude Desktop gives a Code-tab session a tool of its own,
/// `mcp__ccd_turn__wrap_up`, to fill the "next step" box it draws under the
/// turn: a recap and, when the next move is the user's call, one question
/// (`ask`) with one or two buttons (`actions`). That box ends the turn. Claude
/// Code reports a plain Stop, and no PermissionRequest or AskUserQuestion
/// reaches the island, while the session in fact waits on the user. Only
/// Claude Desktop can take the answer (a button sends its `message` as the
/// next prompt), so the island mirrors the wait display-only
/// (`DisplayOnlyWait`) until the next prompt.
///
/// Read from the call's input as its tool hooks carry it. The contract, as
/// the shipped app (v2.37337) declares and checks it: `recap` (required),
/// `ask` (one short question), `blocked` (work stops until the user
/// answers), `actions` (1–2 buttons: `{label, message}` for a reply,
/// `{action}` for an app action such as opening a PR); the earlier names
/// `next_ask`, `next_brief`, `next_actions` and `needs_user` are still read.
/// The box shows the question only when there is one and the call is blocked
/// or its first button can be drawn; otherwise the question goes into the
/// turn's closing reply, and the turn ends as usual.
public struct NextStepQuestion: Equatable, Sendable {
    /// Claude Desktop's tool that fills the box.
    public static let wrapUpToolName = "mcp__ccd_turn__wrap_up"
    /// How many buttons the box draws; it drops the rest.
    static let maxButtons = 2
    /// How much of a reply's label the box shows.
    static let labelLimit = 24

    /// The question, trimmed.
    public var text: String
    /// The buttons that answer it, recommendation first: a reply's label, or
    /// an app action's name.
    public var options: [String]

    public init(text: String, options: [String] = []) {
        self.text = text
        self.options = options
    }

    /// The question a wrap_up call puts in the box, or nil when the box shows
    /// none: no question, or one neither blocked nor with a button to draw.
    public init?(wrapUpInput input: [String: Any]) {
        guard let text = (Self.first(of: ["ask", "next_ask", "next_brief"], in: input) as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines),
            !text.isEmpty else { return nil }
        let actions = Self.first(of: ["actions", "next_actions"], in: input) as? [Any] ?? []
        let blocked = Self.isTrue(input["blocked"])
            || !((input["needs_user"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "").isEmpty
        guard blocked || Self.drawsButton(actions.first) else { return nil }
        self.text = text
        self.options = Self.buttons(actions)
    }

    // MARK: - The box's rules

    /// The first of `keys` that is there and not null (JavaScript's `??`).
    private static func first(of keys: [String], in input: [String: Any]) -> Any? {
        for key in keys {
            if let value = input[key], !(value is NSNull) { return value }
        }
        return nil
    }

    private static func isTrue(_ value: Any?) -> Bool {
        (value as? Bool) == true || (value as? String) == "true"
    }

    /// Whether the box can draw `entry` as its first button: an app action,
    /// or a reply with a label that sends nothing the app refuses.
    private static func drawsButton(_ entry: Any?) -> Bool {
        guard let entry = entry as? [String: Any] else { return false }
        if let action = entry["action"] as? String {
            return !action.isEmpty && action != "new_session"
        }
        guard let label = clean(entry["label"]), !label.isEmpty else { return false }
        return !refused(label) && !refused(clean(entry["message"]))
    }

    /// The buttons the box draws: its first two usable entries, but for
    /// "new_session", which takes a place and draws nothing.
    private static func buttons(_ actions: [Any]) -> [String] {
        var labels: [String] = []
        var places = 0
        for case let entry as [String: Any] in actions where places < maxButtons {
            if let action = entry["action"] as? String {
                guard !action.isEmpty else { continue }
                places += 1
                if action != "new_session" {
                    labels.append(appActionLabels[action] ?? action.replacingOccurrences(of: "_", with: " "))
                }
            } else if let label = clean(entry["label"]), !label.isEmpty {
                places += 1
                labels.append(String(label.prefix(labelLimit)))
            }
        }
        return labels
    }

    /// The app actions Claude Desktop draws with its own labels.
    private static let appActionLabels: [String: String] = [
        "commit": "Commit",
        "create_pr": "Create PR",
        "merge": "Merge",
        "fix_ci": "Fix CI",
        "address_comments": "Address comments",
        "resolve_conflicts": "Resolve conflicts",
        "verify": "Verify",
        "archive": "Archive",
    ]

    /// Text as the box reads it: control and format characters gone (but
    /// the joiners), whitespace collapsed, trimmed.
    private static func clean(_ value: Any?) -> String? {
        guard let string = value as? String else { return nil }
        var visible = String.UnicodeScalarView()
        for scalar in string.precomposedStringWithCanonicalMapping.unicodeScalars {
            switch scalar.properties.generalCategory {
            case .control, .lineSeparator, .paragraphSeparator:
                continue
            case .format where scalar.value != 0x200C && scalar.value != 0x200D:
                continue
            default:
                visible.append(scalar)
            }
        }
        return String(visible).split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    /// A reply the app drops rather than send: one that would mention a file
    /// (`@`), run a command (a leading `/` or `!`) or hide what it sends.
    private static func refused(_ text: String?) -> Bool {
        guard let text else { return false }
        return text.contains("@") || text.hasPrefix("/") || text.hasPrefix("!")
            || text.unicodeScalars.contains { $0.properties.isDefaultIgnorableCodePoint }
    }
}
