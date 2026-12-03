import Foundation

/// Where Codex keeps its state database, `state_5.sqlite`: the threads of
/// the CLI and of Codex's desktop app (the ChatGPT app), their rollouts and
/// their spawn edges.
///
/// Codex opens it in the folder `sqlite_home` in its config.toml names,
/// else in `$CODEX_SQLITE_HOME`, else in its root (`$CODEX_HOME`, by
/// default ~/.codex) (codex-rs/core/src/config/mod.rs; the file name is in
/// codex-rs/state/src/sqlite.rs). Only the config file is read here: a
/// variable a shell sets is not one CodeIsland can see.
public enum CodexStateDatabase {
    public static let fileName = "state_5.sqlite"

    /// The folder `sqlite_home` names in `config`, the text of the
    /// config.toml in the Codex root `root`, read as Codex reads it: a
    /// leading `~` is `home`, and a relative path starts at the config
    /// file's own folder, the root (codex-rs/utils/absolute-path). Nil when
    /// the file sets no `sqlite_home` among its top-level keys.
    public static func configuredFolder(config: String, root: String, home: String) -> String? {
        guard let value = topLevelString("sqlite_home", in: config), !value.isEmpty else { return nil }
        let path: String
        if value == "~" {
            path = home
        } else if value.hasPrefix("~/") {
            path = home + "/" + value.dropFirst(2)
        } else if value.hasPrefix("/") {
            path = value
        } else {
            path = root + "/" + value
        }
        return URL(fileURLWithPath: path, isDirectory: true).standardized.path
    }

    /// The string `toml` sets `key` to among its top-level keys, those
    /// before its first table. Nil when it sets none there, sets something
    /// other than a one-line string, or reads in a way this doesn't follow:
    /// then the caller's default stands.
    static func topLevelString(_ key: String, in toml: String) -> String? {
        var scanner = TopLevelScanner(Array(toml.unicodeScalars))
        return scanner.string(for: key)
    }

    /// Reads a TOML document's top-level keys and steps over their values:
    /// strings of every kind, and arrays and inline tables across lines, so
    /// nothing inside a value is taken for a key or a table.
    private struct TopLevelScanner {
        private let text: [Unicode.Scalar]
        private var index = 0

        init(_ text: [Unicode.Scalar]) { self.text = text }

        private var current: Unicode.Scalar? { index < text.count ? text[index] : nil }

        mutating func string(for wanted: String) -> String? {
            while true {
                while let c = current, c == " " || c == "\t" || c == "\n" || c == "\r" || c == "\u{FEFF}" {
                    index += 1
                }
                guard let c = current else { return nil }
                if c == "#" { skipComment(); continue }
                // The first table: no top-level key after it.
                if c == "[" { return nil }
                guard let key = readKey(), current == "=" else { return nil }
                index += 1
                skipSpaces()
                if key == [wanted] { return readOneLineString() }
                guard skipValue() else { return nil }
            }
        }

        private mutating func skipSpaces() {
            while let c = current, c == " " || c == "\t" { index += 1 }
        }

        private mutating func skipComment() {
            while let c = current, c != "\n" { index += 1 }
        }

        private func startsTriple(_ quote: Unicode.Scalar) -> Bool {
            index + 2 < text.count && text[index] == quote && text[index + 1] == quote && text[index + 2] == quote
        }

        /// A bare, quoted or dotted key: its parts.
        private mutating func readKey() -> [String]? {
            var parts: [String] = []
            while true {
                skipSpaces()
                guard let c = current else { return nil }
                if c == "\"" || c == "'" {
                    guard let part = readOneLineString() else { return nil }
                    parts.append(part)
                } else {
                    let start = index
                    while let c = current, ("0"..."9").contains(c) || ("A"..."Z").contains(c)
                            || ("a"..."z").contains(c) || c == "_" || c == "-" {
                        index += 1
                    }
                    guard index > start else { return nil }
                    parts.append(String(String.UnicodeScalarView(text[start..<index])))
                }
                skipSpaces()
                guard current == "." else { return parts }
                index += 1
            }
        }

        /// A basic string with its escapes read, or a literal string, on one
        /// line. Nil for anything else, a multi-line string among them.
        private mutating func readOneLineString() -> String? {
            guard let quote = current, quote == "\"" || quote == "'", !startsTriple(quote) else { return nil }
            index += 1
            var value = String.UnicodeScalarView()
            while let c = current {
                index += 1
                if c == quote { return String(value) }
                if c == "\n" || c == "\r" { return nil }
                if quote == "\"", c == "\\" {
                    guard let escaped = readEscape() else { return nil }
                    value.append(escaped)
                } else {
                    value.append(c)
                }
            }
            return nil
        }

        private mutating func readEscape() -> Unicode.Scalar? {
            guard let c = current else { return nil }
            index += 1
            switch c {
            case "b": return "\u{08}"
            case "t": return "\t"
            case "n": return "\n"
            case "f": return "\u{0C}"
            case "r": return "\r"
            case "\"": return "\""
            case "\\": return "\\"
            case "u", "U":
                let count = c == "u" ? 4 : 8
                guard index + count <= text.count,
                      let code = UInt32(String(String.UnicodeScalarView(text[index..<index + count])), radix: 16),
                      let scalar = Unicode.Scalar(code) else { return nil }
                index += count
                return scalar
            default:
                return nil
            }
        }

        /// Past another key's value and the rest of its line. False where
        /// the text doesn't read as TOML.
        private mutating func skipValue() -> Bool {
            var depth = 0
            while let c = current {
                switch c {
                case "\"", "'":
                    guard skipString() else { return false }
                case "#":
                    skipComment()
                case "\n":
                    if depth == 0 { return true }
                    index += 1
                case "[", "{":
                    depth += 1
                    index += 1
                case "]", "}":
                    depth -= 1
                    guard depth >= 0 else { return false }
                    index += 1
                default:
                    index += 1
                }
            }
            return depth == 0
        }

        private mutating func skipString() -> Bool {
            guard let quote = current else { return false }
            if startsTriple(quote) {
                index += 3
                while index < text.count {
                    if quote == "\"", text[index] == "\\" {
                        index += 2
                    } else if startsTriple(quote) {
                        index += 3
                        // A string may end in one or two quotes of its own.
                        while current == quote { index += 1 }
                        return true
                    } else {
                        index += 1
                    }
                }
                return false
            }
            index += 1
            while let c = current {
                index += 1
                if c == quote { return true }
                if c == "\n" { return false }
                if quote == "\"", c == "\\" { index += 1 }
            }
            return false
        }
    }
}
