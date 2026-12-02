import AppKit
import XCTest
import CodeIslandCore
@testable import CodeIsland

final class GeminiDesktopTests: XCTestCase {
    typealias Chat = GeminiDesktop.Chat

    func testDiscoversAnActiveTurnAtLaunchAndCompletesItOnce() {
        var tracker = GeminiDesktop.Tracker()
        let running = Chat(generating: true, window: 1, turn: "question")
        let finished = Chat(window: 1, turn: "question", reply: "the actual answer")
        let start = tracker.update(["Chat": running])
        XCTAssertEqual(start.map(\.event), ["UserPromptSubmit"])
        XCTAssertTrue(tracker.update(["Chat": running]).isEmpty)
        let stop = tracker.update(["Chat": finished])
        XCTAssertEqual(stop.map(\.event), ["Stop"])
        XCTAssertEqual(stop.first?.sessionID, start.first?.sessionID)
        XCTAssertEqual(stop.first?.payload["last_assistant_message"], "the actual answer")
        XCTAssertTrue(tracker.update(["Chat": finished]).isEmpty)
    }

    func testGeneratedTitleKeepsTheOriginalCard() {
        var tracker = GeminiDesktop.Tracker()
        let start = tracker.update(["Temporary": Chat(generating: true, window: 4, turn: "prompt")])
        let stop = tracker.update(["Generated title": Chat(window: 4, turn: "prompt", reply: "answer")])
        XCTAssertEqual(stop.map(\.event), ["Stop"])
        XCTAssertEqual(stop.first?.sessionID, start.first?.sessionID)
        XCTAssertEqual(stop.first?.title, "Generated title")
    }

    func testBackgroundCompletionNeverBorrowsTheOpenChatsReply() {
        var tracker = GeminiDesktop.Tracker()
        _ = tracker.update(["A": Chat(badge: .working), "B": Chat(generating: true, window: 2, turn: "B1")])
        let changes = tracker.update(["A": Chat(badge: .ready),
                                      "B": Chat(window: 2, turn: "B1", reply: "only for B")])
        XCTAssertEqual(changes.count, 2)
        XCTAssertNil(changes.first { $0.title == "A" }?.reply)
        XCTAssertEqual(changes.first { $0.title == "B" }?.reply, "only for B")
    }

    func testHistoricalRepliesAndDisappearingChatsNeverChime() {
        var tracker = GeminiDesktop.Tracker()
        let now = Date()
        XCTAssertTrue(tracker.update(["Past": Chat(badge: .ready, window: 2, turn: "old", reply: "old answer")]).isEmpty)
        // Waiting on the user before monitoring began is old news too.
        XCTAssertTrue(tracker.update(["Blocked": Chat(badge: .attention)]).isEmpty)
        _ = tracker.update(["A": Chat(badge: .working)], now: now)
        XCTAssertTrue(tracker.update([:], now: now.addingTimeInterval(1)).isEmpty)
        XCTAssertEqual(tracker.update([:], now: now.addingTimeInterval(65)).map(\.event), ["SessionEnd"])
        XCTAssertTrue(tracker.reset().isEmpty)
    }

    /// "Needs attention" is Gemini waiting on the user ("Gemini needs your
    /// input to continue"). The card used to disappear right then; it now
    /// waits, display-only, until the badge moves on.
    func testAChatThatNeedsAttentionWaitsUntilGeminiMovesOn() {
        var tracker = GeminiDesktop.Tracker()
        let now = Date()
        let start = tracker.update(["B": Chat(generating: true, turn: "new")], now: now)
        let wait = tracker.update(["B": Chat(badge: .attention)], now: now.addingTimeInterval(2))
        XCTAssertEqual(wait.map(\.event), ["Notification"])
        XCTAssertEqual(wait.first?.payload["notification_type"], "permission_prompt")
        // Still waiting a while later: no repeat, and not retired as unseen.
        XCTAssertTrue(tracker.update(["B": Chat(badge: .attention)], now: now.addingTimeInterval(50)).isEmpty)
        XCTAssertTrue(tracker.update(["B": Chat(badge: .attention)], now: now.addingTimeInterval(100)).isEmpty)
        // Answered in Gemini: running again, then done.
        let resumed = tracker.update(["B": Chat(badge: .working)], now: now.addingTimeInterval(110))
        XCTAssertEqual(resumed.map(\.event), ["UserPromptSubmit"])
        XCTAssertTrue(tracker.update(["B": Chat(badge: .working)], now: now.addingTimeInterval(112)).isEmpty)
        let done = tracker.update(["B": Chat(badge: .ready)], now: now.addingTimeInterval(114))
        XCTAssertEqual(done.map(\.event), ["Stop"])
        XCTAssertEqual(Set((start + wait + resumed + done).map(\.sessionID)).count, 1)
    }

    /// The same changes through AppState: the card waits on the user
    /// without anything the island could answer, then runs and finishes.
    @MainActor
    func testANeedsAttentionCardWaitsOnTheUserUntilGeminiRunsAgain() throws {
        let state = AppState()
        var tracker = GeminiDesktop.Tracker()
        func apply(_ changes: [GeminiDesktop.Change]) throws {
            for change in changes {
                var payload = change.payload
                if change.needsAttention { payload["message"] = "Gemini needs your input" }
                state.handleEvent(try XCTUnwrap(HookEvent(json: payload)))
            }
        }
        try apply(tracker.update(["Trip": Chat(badge: .working)]))
        let id = try XCTUnwrap(state.sessions.keys.first { $0.hasPrefix(GeminiDesktop.conversationSessionPrefix) })
        XCTAssertEqual(state.sessions[id]?.status, .processing)

        try apply(tracker.update(["Trip": Chat(badge: .attention)]))
        XCTAssertEqual(state.sessions[id]?.status, .waitingApproval)
        XCTAssertEqual(state.sessions[id]?.toolDescription, "Gemini needs your input")
        XCTAssertEqual(state.displayOnlyWaitKind(forSession: id), .approval)
        XCTAssertTrue(state.permissionQueue.isEmpty)

        try apply(tracker.update(["Trip": Chat(badge: .working)]))
        XCTAssertEqual(state.sessions[id]?.status, .processing)
        XCTAssertNil(state.displayOnlyWaitKind(forSession: id))

        try apply(tracker.update(["Trip": Chat(badge: .ready)]))
        XCTAssertEqual(state.sessions[id]?.status, .idle)
        XCTAssertEqual(state.sessions.count, 1)
    }

    /// The waiting card says what Gemini waits for and where to answer: the
    /// card names no tool, and the message the wait came with ("Gemini needs
    /// your input to continue — answer in Gemini") was nowhere on it, so it
    /// read "Needs you" over an empty card.
    @MainActor
    func testANeedsAttentionCardSaysWhereToAnswer() throws {
        _ = NSApplication.shared
        func waitingCard() throws -> (AppState, String) {
            let state = AppState()
            var tracker = GeminiDesktop.Tracker()
            for chats in [["Trip": Chat(badge: .working)], ["Trip": Chat(badge: .attention)]] {
                for change in tracker.update(chats) {
                    var payload = change.payload
                    if change.needsAttention { payload["message"] = "Gemini needs your input to continue — answer in Gemini" }
                    state.handleEvent(try XCTUnwrap(HookEvent(json: payload)))
                }
            }
            let id = try XCTUnwrap(state.sessions.keys.first { $0.hasPrefix(GeminiDesktop.conversationSessionPrefix) })
            XCTAssertEqual(state.displayOnlyWaitKind(forSession: id), .approval)
            state.surface = .sessionList
            return (state, id)
        }
        func panelHeight(_ state: AppState, density: String) throws -> CGFloat {
            let panel = try RetainedPanelLifecycleTests.RealPanel(
                state: state, notchHeight: 32, settings: [SettingsKey.sessionListDensity: density])
            defer { panel.close() }
            panel.settle()
            return panel.height - (try panel.gapUnderPanel())
        }
        for density in ["comfortable", "compact"] {
            let (state, id) = try waitingCard()
            let saying = try panelHeight(state, density: density)
            // The same card with nothing recorded of what the wait asks.
            state.displayOnlyWaitAsks[id] = nil
            XCTAssertGreaterThan(saying, try panelHeight(state, density: density) + 2,
                                 "\(density): the waiting card doesn't say what Gemini waits for")
        }
    }

    func testRapidTurnInSameChatHasItsOwnAnswer() {
        var tracker = GeminiDesktop.Tracker()
        _ = tracker.update(["A": Chat(window: 1, turn: "first", turnNumber: 1, reply: "previous reply")])
        let changes = tracker.update(["A": Chat(window: 1, turn: "second", turnNumber: 2, reply: "new reply")])
        XCTAssertEqual(changes.map(\.reply), ["new reply"])
    }

    func testRevisitingAnOlderTurnDoesNotReportACompletion() {
        var tracker = GeminiDesktop.Tracker()
        _ = tracker.update(["A": Chat(window: 1, turn: "second", turnNumber: 2, reply: "two")])
        XCTAssertTrue(tracker.update(["A": Chat(window: 1, turn: "first", turnNumber: 1, reply: "one")]).isEmpty)
    }

    func testRepeatedWorkingAndReadyForTheSameTurnProduceOneStop() {
        var tracker = GeminiDesktop.Tracker()
        let working = Chat(badge: .working, generating: true, window: 1, turn: "prompt", turnNumber: 1)
        let ready = Chat(badge: .ready, window: 1, turn: "prompt", turnNumber: 1, reply: "answer")
        let phases = [working, ready, working, ready, working, ready, working, ready]
        let events = phases.flatMap { tracker.update(["A": $0]) }
        XCTAssertEqual(events.map(\.event), ["UserPromptSubmit", "Stop"])
        let next = Chat(generating: true, window: 1, turn: "prompt", turnNumber: 2)
        XCTAssertEqual(tracker.update(["A": next]).map(\.event), ["UserPromptSubmit"])
    }

    func testSuccessiveTurnsAndAFastCompletionReuseTheConversationCard() {
        var tracker = GeminiDesktop.Tracker()
        let now = Date()
        var events: [GeminiDesktop.Change] = []
        for number in 1...2 {
            // More time than the duplicate-completion suppression interval.
            let at = now.addingTimeInterval(Double(number) * 1000)
            let prompt = "question \(number)"
            events += tracker.update(["A": Chat(generating: true, window: 1, turn: prompt, turnNumber: number)], now: at)
            events += tracker.update(["A": Chat(window: 1, turn: prompt, turnNumber: number, reply: "answer")], now: at)
        }
        events += tracker.update(["A": Chat(window: 1, turn: "quick", turnNumber: 3, reply: "quick reply")], now: now.addingTimeInterval(3000))
        XCTAssertEqual(events.map(\.event), ["UserPromptSubmit", "Stop", "UserPromptSubmit", "Stop", "Stop"])
        XCTAssertEqual(Set(events.map(\.sessionID)).count, 1)
        XCTAssertEqual(events.last?.reply, "quick reply")
    }

    func testRenamedChatKeepsItsCardButANewChatCanReuseTheTemporaryTitle() {
        var tracker = GeminiDesktop.Tracker()
        let start = tracker.update(["Temporary": Chat(generating: true, window: 3, turn: "one")])
        _ = tracker.update(["Generated": Chat(window: 3, turn: "one", reply: "done")])
        let next = tracker.update(["Generated": Chat(generating: true, window: 3, turn: "two")])
        let other = tracker.update(["Generated": Chat(badge: .working),
                                    "Temporary": Chat(generating: true, window: 3, turn: "two")])
        XCTAssertEqual(start.first?.sessionID, next.first?.sessionID)
        XCTAssertEqual(other.count, 1)
        XCTAssertNotEqual(other.first?.sessionID, start.first?.sessionID)
    }

    func testDuplicateTitlesDoNotInheritAnAmbiguousCard() {
        var tracker = GeminiDesktop.Tracker()
        let first = tracker.update(["Shared": Chat(generating: true, window: 1, turn: "first")])
        let ambiguous = Chat(badge: .working, ambiguous: true)
        XCTAssertEqual(tracker.update(["Shared": ambiguous]).map(\.event), ["SessionEnd"])
        XCTAssertTrue(tracker.update(["Shared": ambiguous]).isEmpty)
        let second = tracker.update(["Shared": Chat(generating: true, window: 2, turn: "another")])
        XCTAssertEqual(second.count, 1)
        XCTAssertNotEqual(second.first?.sessionID, first.first?.sessionID)
    }

    func testRestoredBackgroundConversationKeepsItsCardAcrossMonitorResets() {
        let restored = GeminiDesktop.conversationSessionPrefix + UUID().uuidString
        var tracker = GeminiDesktop.Tracker(sessionIDsByTitle: ["A": restored])
        let first = tracker.update(["A": Chat(badge: .working), "B": Chat(badge: .working)])
        XCTAssertEqual(first.first { $0.title == "A" }?.sessionID, restored)
        XCTAssertEqual(Set(first.map(\.sessionID)).count, 2)
        _ = tracker.update(["A": Chat(badge: .ready), "B": Chat(badge: .ready)])
        _ = tracker.reset()
        XCTAssertEqual(tracker.update(["A": Chat(badge: .working)]).first?.sessionID, restored)
    }

    func testLocalizedBadgesPreservePunctuationInTheTitle() {
        var chinese = GeminiDesktop.Labels()
        chinese.addBadges(format: "“%1$@”，%2$@", labels: [("进行中", .working)])
        XCTAssertEqual(chinese.parse("“A，B”，进行中")?.0, "A，B")
        XCTAssertNil(chinese.parse("进行中"))
        // Russian puts the status first.
        var reversed = GeminiDesktop.Labels()
        reversed.addBadges(format: "%2$@, %1$@", labels: [("Готово", .ready)])
        XCTAssertEqual(reversed.parse("Готово, A, B")?.0, "A, B")
        XCTAssertEqual(reversed.parse("Готово, A, B")?.1, .ready)
    }

    // MARK: - Settings

    func testTrackingIsOffUntilTheUserTurnsItOn() {
        XCTAssertFalse(SettingsDefaults.trackGeminiDesktop)
        _ = SettingsManager.shared // registers the defaults
        XCTAssertEqual(UserDefaults.standard.object(forKey: SettingsKey.trackGeminiDesktop) as? Bool, false)
    }

    // MARK: - Polling

    /// Reads every 2 s only while Gemini is in front or a turn is running.
    /// Idle in the background it is read every 10 s, and without
    /// Accessibility access only the permission is checked.
    func testPollingSlowsDownWhileGeminiWaitsInTheBackground() {
        XCTAssertEqual(GeminiDesktop.pollInterval(trusted: true, geminiFrontmost: true, turnRunning: false), 2)
        XCTAssertEqual(GeminiDesktop.pollInterval(trusted: true, geminiFrontmost: false, turnRunning: true), 2)
        XCTAssertEqual(GeminiDesktop.pollInterval(trusted: true, geminiFrontmost: false, turnRunning: false), 10)
        XCTAssertEqual(GeminiDesktop.pollInterval(trusted: false, geminiFrontmost: true, turnRunning: true), 10)

        var tracker = GeminiDesktop.Tracker()
        XCTAssertFalse(tracker.hasRunningTurn)
        _ = tracker.update(["A": Chat(generating: true, window: 1, turn: "question")])
        XCTAssertTrue(tracker.hasRunningTurn)
        _ = tracker.update(["A": Chat(window: 1, turn: "question", reply: "answer")])
        XCTAssertFalse(tracker.hasRunningTurn)
    }

    // MARK: - Gemini's own strings

    /// Gemini 1.150's OMNICHAT_WINDOW_TITLE_WITH_SUBTITLE_FORMAT in a few of
    /// its languages. The separator is an em dash in English, a hyphen in
    /// Chinese, an en dash in German, none in Swedish, brackets in Basque.
    func testChatWindowTitlesFollowGeminisOwnFormat() {
        let cases: [(format: String, window: String, title: String)] = [
            ("%1$@ — %2$@", "Gemini — Trip plan", "Trip plan"),
            ("%1$@ - %2$@", "Gemini - 旅行计划", "旅行计划"),
            ("%1$@ – %2$@", "Gemini – Reiseplan", "Reiseplan"),
            ("%1$@–%2$@", "Gemini–Resplan", "Resplan"),
            ("%1$@ (%2$@)", "Gemini (Bidaia)", "Bidaia"),
            ("%1$@: %2$@", "Gemini: Plan: B", "Plan: B"),
        ]
        for (format, window, title) in cases {
            var labels = GeminiDesktop.Labels()
            labels.addChatWindow(name: "Gemini", format: format)
            XCTAssertEqual(labels.conversationTitle(windowTitle: window), title, format)
            // A new chat's window has no conversation title yet.
            XCTAssertEqual(labels.conversationTitle(windowTitle: "Gemini"), "Gemini", format)
            XCTAssertNil(labels.conversationTitle(windowTitle: "Gemini Mini Chat — Notes"), format)
            XCTAssertNil(labels.conversationTitle(windowTitle: "Settings"), format)
        }
    }

    /// Built from a bundle laid out like Gemini.app's Resources, with the
    /// values Gemini 1.150 ships: an English Gemini titles its chat window
    /// "Gemini — Title", which the hyphen alone never matched.
    func testLabelsReadTheBundleInGeminisLanguageAndEnglish() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("gemini-labels-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let tables = [
            "en": [
                "SIDEBAR_ROW_TASK_BADGE_ACCESSIBILITY_LABEL": "%1$@, %2$@",
                "SIDEBAR_TASK_BADGE_IN_PROGRESS": "In progress",
                "SIDEBAR_TASK_BADGE_READY": "Ready",
                "SIDEBAR_TASK_BADGE_NEEDS_ATTENTION": "Needs attention",
                "OMNICHAT_WINDOW_TITLE": "Gemini",
                "OMNICHAT_WINDOW_TITLE_WITH_SUBTITLE_FORMAT": "%1$@ — %2$@",
                "CHAT_NAVIGATION_TURN_ACCESSIBILITY_LABEL": "Turn %1$d: %2$@",
            ],
            "zh_CN": [
                "SIDEBAR_ROW_TASK_BADGE_ACCESSIBILITY_LABEL": "“%1$@”，%2$@",
                "SIDEBAR_TASK_BADGE_IN_PROGRESS": "进行中",
                "SIDEBAR_TASK_BADGE_READY": "准备就绪",
                "SIDEBAR_TASK_BADGE_NEEDS_ATTENTION": "需要注意",
                "OMNICHAT_WINDOW_TITLE": "Gemini",
                "OMNICHAT_WINDOW_TITLE_WITH_SUBTITLE_FORMAT": "%1$@ - %2$@",
                "CHAT_NAVIGATION_TURN_ACCESSIBILITY_LABEL": "第 %1$d 轮：%2$@",
            ],
        ]
        for (language, table) in tables {
            let folder = root.appendingPathComponent("\(language).lproj", isDirectory: true)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let data = try PropertyListSerialization.data(fromPropertyList: table, format: .binary, options: 0)
            try data.write(to: folder.appendingPathComponent("App.strings"))
        }
        let bundle = try XCTUnwrap(Bundle(path: root.path))

        let labels = GeminiDesktop.Labels(bundle: bundle, languages: ["zh-Hans-CN"])
        XCTAssertEqual(labels.conversationTitle(windowTitle: "Gemini - 旅行计划"), "旅行计划")
        XCTAssertEqual(labels.conversationTitle(windowTitle: "Gemini — Trip plan"), "Trip plan")
        XCTAssertEqual(labels.parse("“A，B”，需要注意")?.1, .attention)
        XCTAssertEqual(labels.parse("Trip plan, In progress")?.0, "Trip plan")
        XCTAssertEqual(labels.turnNumber("第 12 轮：你好"), 12)
        XCTAssertEqual(labels.turnNumber("Turn 3: Hello"), 3)
        XCTAssertNil(labels.turnNumber("Turn three: Hello"))

        let english = GeminiDesktop.Labels(bundle: bundle, languages: ["en-US"])
        XCTAssertEqual(english.conversationTitle(windowTitle: "Gemini — Trip plan"), "Trip plan")
        XCTAssertNil(english.parse("“A，B”，需要注意"))
    }

    /// Gemini updates itself. A format of another shape must never reach
    /// `String(format:)`, which would read arguments that were never passed.
    func testFormatsOfAnUnexpectedShapeAreRejected() {
        typealias Format = GeminiDesktop.LocalizedFormat
        let twoObjects: [Format.Kind] = [.object, .object]
        XCTAssertEqual(Format.pieces(of: "%1$@, %2$@", kinds: twoObjects),
                       [.argument(1), .text(", "), .argument(2)])
        XCTAssertEqual(Format.pieces(of: "%@ (%@) 100%%", kinds: twoObjects),
                       [.argument(1), .text(" ("), .argument(2), .text(") 100%")])
        XCTAssertEqual(Format.pieces(of: "Turn %1$ld: %2$@", kinds: [.integer, .object]),
                       [.text("Turn "), .argument(1), .text(": "), .argument(2)])
        for format in ["%1$@ %2$@ %3$@", "%1$@, %2$d", "%@", "%1$@ %1$@", "%-10@ %@",
                       "%1$@ %2$.3@", "%#@count@ %@", "%1$@ %", "%10@ %@", "plain text"] {
            XCTAssertNil(Format.pieces(of: format, kinds: twoObjects), format)
        }
        XCTAssertNil(Format.pieces(of: "%1$@: %2$d", kinds: [.integer, .object]))

        var labels = GeminiDesktop.Labels()
        labels.addBadges(format: "%1$@, %2$@, %3$@", labels: [("Ready", .ready)])
        labels.addChatWindow(name: "Gemini", format: "%1$@ — %2$d")
        labels.addNavigationLabel(format: "%1$@ %2$@")
        XCTAssertTrue(labels.badges.isEmpty)
        XCTAssertTrue(labels.chatWindows.isEmpty)
        XCTAssertNil(labels.turnNumber("Turn 3: Hello"))
    }
}
