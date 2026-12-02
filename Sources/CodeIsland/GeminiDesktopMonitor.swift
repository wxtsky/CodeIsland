import AppKit
import ApplicationServices

/// Gemini exposes task badges in the sidebar and the latest reply in the open
/// conversation. Reading these controls never opens a chat or touches the clipboard.
enum GeminiDesktop {
    static let bundleID = "com.google.GeminiMacOS"

    /// Every Gemini Desktop card's id starts with this.
    static let sessionPrefix = "gemini-desktop:"
    static let conversationSessionPrefix = sessionPrefix + "chat:"

    enum Phase { case working, ready, attention }
    struct Chat {
        var badge: Phase?
        var generating = false
        var window: CFHashCode?
        var turn: String?
        var turnNumber: Int?
        var reply: String?
        var ambiguous = false
    }
    struct Change {
        let title: String
        let event: String
        var reply: String? = nil
        let sessionID: String
        /// A Notification saying Gemini waits on the user: the card waits
        /// display-only, like a terminal's permission prompt.
        var needsAttention = false

        var payload: [String: String] {
            var fields = ["session_id": sessionID, "session_title": title,
                          "hook_event_name": event, "_source": "gemini", "_term_bundle": bundleID]
            fields["last_assistant_message"] = reply
            if needsAttention { fields["notification_type"] = "permission_prompt" }
            return fields
        }
    }

    struct Tracker {
        private struct Active {
            let sessionID: String
            var turn: String?
            var window: CFHashCode?
            var lastSeen: Date
            /// Gemini marked it "Needs attention" and the card waits.
            var waiting = false
        }
        private var active: [String: Active] = [:]
        private struct Finished {
            let turn: String?
            let number: Int?
            let at: Date
        }
        private var finished: [String: Finished] = [:]
        private var previous: [String: Chat] = [:]
        // Gemini exposes unique sidebar titles but no durable AX conversation
        // identifier. Keep card identity across turns, independently of the
        // short-lived state used to suppress duplicate completion events.
        private var sessionIDsByTitle: [String: String]

        init(sessionIDsByTitle: [String: String] = [:]) {
            self.sessionIDsByTitle = sessionIDsByTitle
        }

        /// A turn has started and not yet finished or been retired.
        var hasRunningTurn: Bool { !active.isEmpty }

        private mutating func sessionID(for title: String) -> String {
            if let existing = sessionIDsByTitle[title] { return existing }
            let id = GeminiDesktop.conversationSessionPrefix + UUID().uuidString
            sessionIDsByTitle[title] = id
            return id
        }

        mutating func reset() -> [Change] {
            defer { active.removeAll(); previous.removeAll(); finished.removeAll() }
            return active.map { Change(title: $0.key, event: "SessionEnd", sessionID: $0.value.sessionID) }
        }

        mutating func update(_ chats: [String: Chat], now: Date = Date()) -> [Change] {
            var changes: [Change] = []
            // Multiple visible conversations share this label. A later unique
            // observation could be either one, so it cannot inherit this card.
            for (title, chat) in chats where chat.ambiguous {
                if let run = active.removeValue(forKey: title) {
                    changes.append(Change(title: title, event: "SessionEnd", sessionID: run.sessionID))
                }
                sessionIDsByTitle.removeValue(forKey: title)
                finished.removeValue(forKey: title)
            }
            finished = finished.filter { now.timeIntervalSince($0.value.at) < 600 }

            // A new chat initially uses the prompt as its window title. Gemini
            // can replace it with a generated title before the final reply.
            for (title, chat) in chats where sessionIDsByTitle[title] == nil {
                guard let window = chat.window, let turn = chat.turn, !turn.isEmpty else { continue }
                let matches = sessionIDsByTitle.keys.filter { old in
                    guard chats[old] == nil else { return false }
                    if let run = active[old], run.window == window {
                        return run.turn == turn || (run.turn == nil && turn.hasPrefix(old))
                    }
                    return previous[old]?.window == window && previous[old]?.turn == turn
                }
                if matches.count == 1, let old = matches.first {
                    sessionIDsByTitle[title] = sessionIDsByTitle.removeValue(forKey: old)
                    active[title] = active.removeValue(forKey: old)
                    finished[title] = finished.removeValue(forKey: old)
                }
            }
            for (title, chat) in chats where !chat.ambiguous {
                if chat.generating || chat.badge == .working {
                    if var run = active[title] {
                        if run.waiting {
                            // Answered in Gemini: the turn runs on.
                            run.waiting = false
                            changes.append(Change(title: title, event: "UserPromptSubmit", sessionID: run.sessionID))
                        }
                        run.turn = chat.turn ?? run.turn
                        run.window = chat.window ?? run.window
                        run.lastSeen = now
                        active[title] = run
                    } else {
                        // Gemini can expose a stale generating control or a working badge
                        // for one snapshot after the settled reply has been announced.
                        if let last = finished[title] {
                            if let turn = chat.turn, last.turn == turn, last.number == chat.turnNumber { continue }
                            if chat.turn == nil, previous[title]?.badge != .working { continue }
                        }
                        finished.removeValue(forKey: title)
                        let start = Change(title: title, event: "UserPromptSubmit", sessionID: sessionID(for: title))
                        active[title] = Active(sessionID: start.sessionID, turn: chat.turn,
                                               window: chat.window, lastSeen: now)
                        changes.append(start)
                    }
                } else if let run = active[title] {
                    let sameTurn = chat.turn != nil && chat.turn == run.turn
                    if chat.badge == .ready || (sameTurn && chat.reply != nil) {
                        changes.append(Change(title: title, event: "Stop", reply: sameTurn || run.turn == nil ? chat.reply : nil, sessionID: run.sessionID))
                        finished[title] = Finished(turn: chat.turn ?? run.turn, number: chat.turnNumber, at: now)
                        active.removeValue(forKey: title)
                    } else if chat.badge == .attention {
                        // "Gemini needs your input to continue": the card waits
                        // with it, for as long as the badge shows, and can only
                        // be answered in Gemini.
                        if !run.waiting {
                            changes.append(Change(title: title, event: "Notification", sessionID: run.sessionID,
                                                  needsAttention: true))
                        }
                        active[title]?.waiting = true
                        active[title]?.lastSeen = now
                    }
                } else if let old = previous[title], let turn = chat.turn, let reply = chat.reply,
                          old.window != nil, old.window == chat.window, old.turn != nil, old.turn != turn,
                          let before = old.turnNumber, let after = chat.turnNumber, after > before {
                    // A short turn can finish between observations of the same open chat.
                    finished[title] = Finished(turn: turn, number: after, at: now)
                    changes.append(Change(title: title, event: "Stop", reply: reply, sessionID: sessionID(for: title)))
                }
            }
            // A closed window, a filtered sidebar or an abandoned turn is no
            // evidence of completion. Retire its old card without a chime.
            for (title, run) in active where now.timeIntervalSince(run.lastSeen) > 60 {
                changes.append(Change(title: title, event: "SessionEnd", sessionID: run.sessionID))
                active.removeValue(forKey: title)
            }
            previous = chats
            return changes
        }
    }

    /// Matchers built from Gemini's own localized strings (its `App` table),
    /// so labels are recognised in whatever language Gemini runs in. Some
    /// languages quote the title or put the status first, and the chat
    /// window's title differs too: "Gemini — Title" in English, "Gemini -
    /// Title" in Chinese, "Gemini – Title" in German.
    struct Labels {
        /// The text around the title in a label.
        struct Affixes: Equatable {
            let prefix: String
            let suffix: String

            func title(in label: String) -> String? {
                guard label.count > prefix.count + suffix.count,
                      label.hasPrefix(prefix), label.hasSuffix(suffix) else { return nil }
                return String(label.dropFirst(prefix.count).dropLast(suffix.count))
            }
        }
        struct Badge {
            let affixes: Affixes
            let phase: Phase
        }
        private(set) var badges: [Badge] = []
        /// A chat window's title around the conversation's title.
        private(set) var chatWindows: [Affixes] = []
        /// The title of a chat window that has no conversation title yet.
        private(set) var newChatWindows: Set<String> = []
        private var navigationLabels: [NSRegularExpression] = []

        /// Separators Gemini has put between its name and the conversation,
        /// for a Gemini whose bundle no longer has the format.
        static let fallbackChatWindows = [" - ", " — ", " – "].map { Affixes(prefix: "Gemini" + $0, suffix: "") }

        init() {}

        /// `languages`: the preference to resolve Gemini's localization
        /// with; nil reads Gemini's own, then the system's.
        init(bundle: Bundle, languages: [String]? = nil) {
            let preferences = languages
                ?? CFPreferencesCopyAppValue("AppleLanguages" as CFString, bundleID as CFString) as? [String]
                ?? Locale.preferredLanguages
            let preferred = Bundle.preferredLocalizations(from: bundle.localizations, forPreferences: preferences)
            var seen = Set<String>()
            for language in preferred + ["en"] where seen.insert(language).inserted {
                guard let path = bundle.path(forResource: language, ofType: "lproj"),
                      let localized = Bundle(path: path) else { continue }
                // A key this Gemini doesn't have comes back as the key itself.
                func value(_ key: String) -> String? {
                    let text = localized.localizedString(forKey: key, value: nil, table: "App")
                    return text.isEmpty || text == key ? nil : text
                }
                if let format = value("SIDEBAR_ROW_TASK_BADGE_ACCESSIBILITY_LABEL") {
                    let badges: [(String, Phase)] = [("SIDEBAR_TASK_BADGE_IN_PROGRESS", .working),
                                                     ("SIDEBAR_TASK_BADGE_READY", .ready),
                                                     ("SIDEBAR_TASK_BADGE_NEEDS_ATTENTION", .attention)]
                        .compactMap { key, phase in value(key).map { ($0, phase) } }
                    addBadges(format: format, labels: badges)
                }
                if let name = value("OMNICHAT_WINDOW_TITLE") {
                    addChatWindow(name: name, format: value("OMNICHAT_WINDOW_TITLE_WITH_SUBTITLE_FORMAT"))
                }
                if let format = value("CHAT_NAVIGATION_TURN_ACCESSIBILITY_LABEL") {
                    addNavigationLabel(format: format)
                }
            }
            addChatWindow(name: "Gemini", format: nil)
            for fallback in Self.fallbackChatWindows where !chatWindows.contains(fallback) {
                chatWindows.append(fallback)
            }
        }

        /// The sidebar row label: `format` takes the title, then the status.
        mutating func addBadges(format: String, labels: [(String, Phase)]) {
            for (label, phase) in labels {
                guard let affixes = LocalizedFormat.affixes(of: format, kinds: [.object, .object],
                                                            around: 1, filling: [2: label]) else { continue }
                badges.append(Badge(affixes: affixes, phase: phase))
            }
        }

        /// The chat window's title: `format` takes Gemini's name, then the
        /// conversation's title.
        mutating func addChatWindow(name: String, format: String?) {
            newChatWindows.insert(name)
            guard let format,
                  let affixes = LocalizedFormat.affixes(of: format, kinds: [.object, .object],
                                                        around: 2, filling: [1: name]),
                  !chatWindows.contains(affixes) else { return }
            chatWindows.append(affixes)
        }

        /// A transcript turn's label: `format` takes the turn's number, then
        /// its prompt.
        mutating func addNavigationLabel(format: String) {
            guard let pieces = LocalizedFormat.pieces(of: format, kinds: [.integer, .object]) else { return }
            let pattern = pieces.map { piece -> String in
                switch piece {
                case .text(let text): return NSRegularExpression.escapedPattern(for: text)
                case .argument(let number): return number == 1 ? "([0-9]+)" : ".+"
                }
            }.joined()
            if let regex = try? NSRegularExpression(pattern: "^" + pattern + "$", options: .dotMatchesLineSeparators) {
                navigationLabels.append(regex)
            }
        }

        func turnNumber(_ label: String) -> Int? {
            let range = NSRange(label.startIndex..., in: label)
            for regex in navigationLabels {
                if let match = regex.firstMatch(in: label, range: range),
                   let number = Range(match.range(at: 1), in: label) { return Int(label[number]) }
            }
            return nil
        }

        func parse(_ label: String) -> (String, Phase)? {
            for badge in badges {
                if let title = badge.affixes.title(in: label) { return (title, badge.phase) }
            }
            return nil
        }

        /// The conversation a window shows, from the window's title; nil for
        /// any window that isn't a chat window.
        func conversationTitle(windowTitle: String) -> String? {
            if newChatWindows.contains(windowTitle) { return windowTitle }
            for affixes in chatWindows {
                if let title = affixes.title(in: windowTitle) { return title }
            }
            return nil
        }
    }

    /// A format string from Gemini's bundle, read without `String(format:)`.
    /// Gemini updates itself, and a format that changed shape (another
    /// specifier, a third argument) would have `String(format:)` read
    /// arguments that were never passed, which crashes. Such a format is
    /// rejected instead.
    enum LocalizedFormat {
        enum Kind { case object, integer }
        enum Piece: Equatable {
            case text(String)
            case argument(Int)
        }

        /// The format's literal text and arguments in order, when it takes
        /// exactly `kinds` (argument n is a `kinds[n - 1]`), each once, with
        /// no flags, width or precision; nil for any other format.
        static func pieces(of format: String, kinds: [Kind]) -> [Piece]? {
            let scalars = Array(format.unicodeScalars)
            var pieces: [Piece] = []
            var literal = ""
            var used = Set<Int>()
            var sequential = 0
            var i = 0
            while i < scalars.count {
                guard scalars[i] == "%" else {
                    literal.unicodeScalars.append(scalars[i])
                    i += 1
                    continue
                }
                i += 1
                if i < scalars.count, scalars[i] == "%" {
                    literal.append("%")
                    i += 1
                    continue
                }
                // "n$" names the argument; digits without "$" are a width.
                var end = i
                var number = 0
                while end < scalars.count, ("0"..."9").contains(scalars[end]) {
                    number = number * 10 + Int(scalars[end].value - 48)
                    end += 1
                }
                let position: Int
                if end > i {
                    guard end < scalars.count, scalars[end] == "$" else { return nil }
                    position = number
                    i = end + 1
                } else {
                    sequential += 1
                    position = sequential
                }
                var length = ""
                while i < scalars.count, "hlqLztj".unicodeScalars.contains(scalars[i]) {
                    length.unicodeScalars.append(scalars[i])
                    i += 1
                }
                guard i < scalars.count, kinds.indices.contains(position - 1),
                      used.insert(position).inserted else { return nil }
                let conversion = scalars[i]
                i += 1
                switch kinds[position - 1] {
                case .object:
                    guard conversion == "@", length.isEmpty else { return nil }
                case .integer:
                    guard "diuDU".unicodeScalars.contains(conversion),
                          ["", "h", "hh", "l", "ll", "q", "z", "t", "j"].contains(length) else { return nil }
                }
                if !literal.isEmpty {
                    pieces.append(.text(literal))
                    literal = ""
                }
                pieces.append(.argument(position))
            }
            if !literal.isEmpty { pieces.append(.text(literal)) }
            return used.count == kinds.count ? pieces : nil
        }

        /// The text before and after argument `slot` once the others are
        /// filled in from `values`.
        static func affixes(of format: String, kinds: [Kind], around slot: Int,
                            filling values: [Int: String]) -> Labels.Affixes? {
            guard let pieces = pieces(of: format, kinds: kinds) else { return nil }
            var prefix = ""
            var suffix = ""
            var passedSlot = false
            for piece in pieces {
                let text: String
                switch piece {
                case .text(let literal):
                    text = literal
                case .argument(let number) where number == slot:
                    passedSlot = true
                    continue
                case .argument(let number):
                    guard let value = values[number] else { return nil }
                    text = value
                }
                if passedSlot { suffix += text } else { prefix += text }
            }
            return Labels.Affixes(prefix: prefix, suffix: suffix)
        }
    }

    /// Reads one Gemini process, on the monitor's utility task. It traverses
    /// the window chrome and the tail of the transcript, never the message
    /// history.
    ///
    /// Each read waits at most `callTimeout`, set on every element: a timeout
    /// set on the application element covers that element only, so its
    /// windows and their children waited the system's default six seconds
    /// apiece. After the first read that doesn't complete (a busy or hung
    /// Gemini), or once a poll has run `pollBudget`, the rest of the poll
    /// returns at once and the poll reports nothing rather than a half-read
    /// window.
    final class Reader {
        static let callTimeout: Float = 0.25
        static let pollBudget: TimeInterval = 1.5

        let labels: Labels
        private var deadline = Date.distantPast
        private var abandoned = false

        init(labels: Labels) {
            self.labels = labels
        }

        func read(pid: pid_t) -> [String: Chat]? {
            deadline = Date().addingTimeInterval(Self.pollBudget)
            abandoned = false
            let chats = readWindows(of: AXUIElementCreateApplication(pid))
            return abandoned ? nil : chats
        }

        private func readWindows(of app: AXUIElement) -> [String: Chat]? {
            guard let windows: [AXUIElement] = axValue(app, "AXWindows") else { return nil }
            var chats: [String: Chat] = [:]
            var ambiguous = Set<String>()
            var openTitles = Set<String>()
            for window in windows {
                let windowTitle = axString(window, "AXTitle")
                let title = labels.conversationTitle(windowTitle: windowTitle) ?? ""
                var selected = Chat()
                var transcript: [AXUIElement] = []
                var seen = Set<String>()
                func visit(_ element: AXUIElement, depth: Int) {
                    guard depth <= 8 else { return }
                    let role = axRole(element)
                    if role == "AXOutline" {
                        let rows: [AXUIElement] = axValue(element, "AXVisibleRows") ?? []
                        for row in rows {
                            guard let cell = axChildren(row).first, let button = axChildren(cell).first,
                                  axRole(button) == "AXButton" else { continue }
                            let label = axString(button, "AXDescription")
                            let parsed = labels.parse(label)
                            let key = parsed?.0 ?? label
                            if !seen.insert(key).inserted { ambiguous.insert(key) }
                            if let (name, badge) = parsed {
                                chats[name, default: Chat()].badge = badge
                            } else if chats[key] == nil {
                                // Seeing the old title still in the sidebar distinguishes a
                                // switch to another chat from an automatic title change.
                                chats[key] = Chat()
                            }
                        }
                        return
                    }
                    if role == "AXButton" {
                        if axString(element, "AXIdentifier") == "stop_button" { selected.generating = true }
                        if let n = labels.turnNumber(axString(element, "AXDescription")) {
                            selected.turnNumber = max(selected.turnNumber ?? 0, n)
                        }
                        return
                    }
                    guard ["AXWindow", "AXGroup", "AXSplitGroup", "AXScrollArea"].contains(role) else { return }
                    let children = axChildren(element)
                    if let first = children.first, axRole(first) == "AXRow" {
                        transcript = children
                        return
                    }
                    for child in children { visit(child, depth: depth + 1) }
                }
                visit(window, depth: 0)
                // Recheck identity after reading remote UI across process boundaries.
                if axString(window, "AXTitle") == windowTitle && !title.isEmpty {
                    if !openTitles.insert(title).inserted { ambiguous.insert(title) }
                    let tail = readTail(transcript)
                    selected.window = CFHash(window)
                    selected.turn = tail.turn
                    selected.reply = tail.reply
                    selected.badge = chats[title]?.badge
                    chats[title] = selected
                }
            }
            for name in ambiguous { chats[name] = Chat(ambiguous: true) }
            return chats
        }

        private func readTail(_ rows: [AXUIElement]) -> (turn: String?, reply: String?) {
            var reply: String?
            for row in rows.reversed().prefix(12) {
                guard let cell = axChildren(row).first, let group = axChildren(cell).first else { continue }
                let content = axChildren(group)
                if let heading = content.first(where: { axRole($0) == "AXHeading" }) {
                    let prompt = axString(heading, "AXDescription")
                    if !prompt.isEmpty { return (String(prompt.prefix(160)), reply) }
                    continue
                }
                guard reply == nil else { continue }
                // Feedback actions identify a settled assistant row. A thought,
                // tool approval, user heading or older answer is not a preview.
                let hasFeedback = content.contains { item in
                    axRole(item) == "AXGroup" && axChildren(item).contains {
                        axString($0, "AXIdentifier").hasPrefix("thumb-up-")
                    }
                }
                guard hasFeedback else { continue }
                let body = content.first { item in
                    let role = axRole(item)
                    return ["AXStaticText", "AXGroup", "AXTextArea", "AXButton"].contains(role)
                        && (role != "AXButton" || axString(item, "AXIdentifier").contains("copy-button"))
                        && !axString(item, "AXDescription").isEmpty
                }
                let text = axString(body ?? cell, "AXDescription")
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                if !text.isEmpty { reply = String(text.prefix(600)) }
            }
            return (nil, nil)
        }

        // MARK: - Bounded reads

        private func axValue<T>(_ element: AXUIElement, _ key: String) -> T? {
            guard !abandoned else { return nil }
            guard !Task.isCancelled, Date() < deadline else {
                abandoned = true
                return nil
            }
            AXUIElementSetMessagingTimeout(element, Self.callTimeout)
            var value: CFTypeRef?
            switch AXUIElementCopyAttributeValue(element, key as CFString, &value) {
            case .success:
                return value as? T
            case .cannotComplete, .apiDisabled:
                abandoned = true
                return nil
            default:
                return nil
            }
        }

        private func axString(_ element: AXUIElement, _ key: String) -> String { axValue(element, key) ?? "" }
        private func axRole(_ element: AXUIElement) -> String { axString(element, "AXRole") }
        private func axChildren(_ element: AXUIElement) -> [AXUIElement] { axValue(element, "AXChildren") ?? [] }
    }
}

extension GeminiDesktop {
    /// Seconds until the next read while Gemini runs: 2 while it is the
    /// frontmost app (a prompt can start any moment) or a turn is running,
    /// 10 while it waits in the background. Without Accessibility access
    /// the 10 s pass only checks for it.
    static func pollInterval(trusted: Bool, geminiFrontmost: Bool, turnRunning: Bool) -> TimeInterval {
        trusted && (geminiFrontmost || turnRunning) ? 2 : 10
    }

    /// Owns no timer on the UI thread. While Gemini isn't running it does
    /// nothing at all: NSWorkspace's launch notification wakes it. An
    /// isolated launch never starts this task.
    static func observe(sessionIDsByTitle: [String: String] = [:], deliver: @escaping @Sendable ([Change]) async -> Void) async {
        let (launches, signal) = AsyncStream<Void>.makeStream(bufferingPolicy: .bufferingNewest(1))
        let center = NSWorkspace.shared.notificationCenter
        let observers = [NSWorkspace.didLaunchApplicationNotification,
                         NSWorkspace.didTerminateApplicationNotification].map { name in
            center.addObserver(forName: name, object: nil, queue: nil) { note in
                let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
                if app?.bundleIdentifier == bundleID { signal.yield() }
            }
        }
        defer {
            observers.forEach(center.removeObserver)
            signal.finish()
        }
        var wake = launches.makeAsyncIterator()
        var tracker = Tracker(sessionIDsByTitle: sessionIDsByTitle)
        var app: NSRunningApplication?
        var reader: Reader?
        var readPID: pid_t?
        while !Task.isCancelled {
            // Looked up when Gemini starts or stops, not on every read: the
            // lookup asks LaunchServices about every running app.
            if app?.isTerminated ?? true {
                app = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID)
                    .first { !$0.isTerminated }
            }
            let trusted = AXIsProcessTrusted()
            let pid = trusted ? app?.processIdentifier : nil
            if pid != readPID {
                // Gemini quit or relaunched, or the permission was taken
                // away: what was running ends without a chime.
                let removals = tracker.reset()
                if !removals.isEmpty { await deliver(removals) }
                reader = nil
                readPID = pid
            }
            guard let app else {
                guard await wake.next() != nil else { return }
                continue
            }
            if let pid {
                if reader == nil, let url = app.bundleURL, let bundle = Bundle(url: url) {
                    reader = Reader(labels: Labels(bundle: bundle))
                }
                if let chats = reader?.read(pid: pid), !Task.isCancelled {
                    let changes = tracker.update(chats)
                    if !changes.isEmpty { await deliver(changes) }
                }
            }
            let interval = pollInterval(trusted: trusted, geminiFrontmost: app.isActive,
                                        turnRunning: tracker.hasRunningTurn)
            try? await Task.sleep(nanoseconds: UInt64(interval * 1_000_000_000))
        }
    }
}
