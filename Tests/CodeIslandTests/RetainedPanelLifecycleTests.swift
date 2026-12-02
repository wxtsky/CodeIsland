import AppKit
import Observation
import SwiftUI
import XCTest
@testable import CodeIsland
import CodeIslandCore

@MainActor
final class RetainedPanelLifecycleTests: XCTestCase {
    @Observable
    final class Model {
        var expanded = false
        var text = "Read Implementation.swift"
    }

    final class CountingHost<Content: View>: NSHostingView<Content> {
        var layouts = 0
        override func layout() {
            super.layout()
            layouts += 1
        }
    }

    private var windows: [NSWindow] = []

    override func setUp() {
        super.setUp()
        _ = NSApplication.shared
    }

    override func tearDown() {
        windows.forEach { $0.contentView = nil }
        windows = []
        super.tearDown()
    }

    func testHiddenLiveTextUpdatesDoNotRunBlurAnimations() {
        struct Scene: View {
            let model: Model
            var body: some View {
                VStack(spacing: 0) {
                    FrameClock(interval: 0.05) { now in Text("bar \(Int(now * 20))") }
                    CollapsiblePanelContent(expanded: model.expanded, width: 580) {
                        MorphText(text: model.text)
                    }
                }
            }
        }
        let model = Model()
        let host = install(Scene(model: model))
        pump(host, for: 0.4)
        host.layouts = 0
        let start = Date()
        var changes = 0
        pump(host, for: 2) {
            if Date().timeIntervalSince(start) >= Double(changes) * 0.3 {
                changes += 1
                model.text = "Update file \(changes) Implementation.swift"
            }
        }
        XCTAssertGreaterThan(changes, 5)
        XCTAssertLessThanOrEqual(host.layouts, 75, "hidden live text drives display-rate blur animations")

        model.expanded = true
        pump(host, for: 0.3)
        host.layouts = 0
        model.text = "Visible text still morphs"
        pump(host, for: 0.3)
        XCTAssertGreaterThan(host.layouts, 8, "revealed text lost its morph animation")
    }

    func testHiddenCallbackCancelsValidationBeforeQuickReopen() {
        final class Seen {
            var checks = 0
            var disappears = 0
            var outcome: JumpValidationOutcome?
            var task: Task<Void, Never>?
        }
        struct Scene: View {
            let model: Model
            let seen: Seen
            var body: some View {
                CollapsiblePanelContent(expanded: model.expanded, width: 580) {
                    Text("session")
                        .onPanelContentHidden { seen.task?.cancel() }
                        .onDisappear { seen.disappears += 1 }
                }
            }
        }
        let model = Model(), seen = Seen()
        model.expanded = true
        let host = install(Scene(model: model, seen: seen))
        pump(host, for: 0.2)
        seen.task = Task {
            seen.outcome = await evaluateJumpValidation(delays: [120_000_000]) {
                seen.checks += 1
                return true
            }
        }
        defer { seen.task?.cancel() }
        model.expanded = false
        pump(host, for: 0.03)
        model.expanded = true
        pump(host, for: 0.25)
        XCTAssertEqual(seen.disappears, 0, "the regression requires a retained view")
        XCTAssertEqual(seen.outcome, .cancelled)
        XCTAssertEqual(seen.checks, 0, "a stale validation can still affect the reopened list")
    }

    func testCancellingAnActiveShakeStopsNonzeroOffsetWrites() {
        var writes: [CGFloat] = []
        let offset = Binding<CGFloat>(get: { writes.last ?? 0 }, set: { writes.append($0) })
        let host = install(Text("shake"))
        let task = Task { await JumpAnimationHelper.runShake(offset: offset) }
        defer { task.cancel() }
        // Until the shake has started; a busy Mac can take more than 10 ms.
        let started = Date()
        while writes.isEmpty, Date().timeIntervalSince(started) < 2 { pump(host, for: 0.005) }
        XCTAssertFalse(writes.isEmpty)
        task.cancel()
        let beforeReset = writes.count
        offset.wrappedValue = 0 // SessionCard's hide cleanup.
        pump(host, for: 0.15)
        XCTAssertTrue(writes.dropFirst(beforeReset).allSatisfy { $0 == 0 },
                      "a cancelled shake still animates the retained card")
        XCTAssertEqual(offset.wrappedValue, 0)
    }

    func testClosedContentLeavesTheAreaUnderTheIsland() {
        // Clipped and transparent, the retained rows still answered the
        // pointer under the collapsed island (.onHover and .help ignore
        // allowsHitTesting): a browser's tabs below the notch opened it.
        final class Seen { var frame = CGRect.null }
        struct Scene: View {
            let model: Model
            let seen: Seen
            var body: some View {
                VStack(spacing: 0) {
                    Color.black.frame(height: 32)
                    CollapsiblePanelContent(expanded: model.expanded, width: 580) {
                        Color.blue
                            .frame(height: 300)
                            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { seen.frame = $0 }
                    }
                    Spacer(minLength: 0)
                }
            }
        }
        let model = Model(), seen = Seen()
        model.expanded = true
        let host = install(Scene(model: model, seen: seen))
        pump(host, for: 0.2)
        XCTAssertTrue(host.bounds.intersects(seen.frame), "open content is on screen")
        XCTAssertEqual(seen.frame.minY, 32, accuracy: 0.5)

        withAnimation(NotchAnimation.close) { model.expanded = false }
        pump(host, for: 0.05)
        XCTAssertEqual(seen.frame.minY, 32, accuracy: 0.5, "the closing panel still shows the content shrinking away")
        pump(host, for: CollapsiblePanelContent<EmptyView>.closingDuration + 0.2)
        XCTAssertFalse(seen.frame.intersects(host.bounds), "closed content still sits under the island")

        withAnimation(NotchAnimation.open) { model.expanded = true }
        host.layoutSubtreeIfNeeded()
        XCTAssertEqual(seen.frame.minY, 32, accuracy: 0.5, "the content is back in its slot when opening starts")
    }

    func testReopeningAParkedListDoesNotFlyInFromItsParkingSpot() throws {
        // Parked out of the window after closing, the list was moved back
        // under the open spring: it flew in from far away, overshot below its
        // slot and bounced back up — a black panel, then rows sliding up.
        let panel = try RealPanel(sessions: 8, notchHeight: 32)
        defer { panel.close() }
        panel.state.surface = .sessionList
        panel.settle()
        let scroll = try XCTUnwrap(panel.scrollView())
        let slot = scroll.convert(scroll.bounds, to: panel.host).minY
        withAnimation(NotchAnimation.close) { panel.state.surface = .collapsed }
        panel.settle(CollapsiblePanelContent<EmptyView>.closingDuration + 0.3)

        withAnimation(NotchAnimation.open) { panel.state.surface = .sessionList }
        var samples: [CGFloat] = []
        let end = Date().addingTimeInterval(0.6)
        while Date() < end {
            panel.host.layoutSubtreeIfNeeded()
            if let s = panel.scrollView() { samples.append(s.convert(s.bounds, to: panel.host).minY) }
            RunLoop.main.run(until: Date().addingTimeInterval(0.008))
        }
        let strays = samples.filter { abs($0 - slot) > 0.5 }
        XCTAssertTrue(strays.isEmpty, "the reopening list left its slot \(slot): \(strays.prefix(10))")
    }

    func testQuickReopenKeepsTheContentInPlace() {
        final class Seen { var frame = CGRect.null }
        struct Scene: View {
            let model: Model
            let seen: Seen
            var body: some View {
                CollapsiblePanelContent(expanded: model.expanded, width: 580) {
                    Color.blue
                        .frame(height: 300)
                        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { seen.frame = $0 }
                }
            }
        }
        let model = Model(), seen = Seen()
        model.expanded = true
        let host = install(Scene(model: model, seen: seen))
        pump(host, for: 0.2)
        model.expanded = false
        pump(host, for: 0.05)
        model.expanded = true
        // Past the moment the first close would have settled.
        pump(host, for: CollapsiblePanelContent<EmptyView>.closingDuration + 0.2)
        XCTAssertTrue(host.bounds.intersects(seen.frame), "a stale close moved the reopened content away")
    }

    func testCollapsedPanelKeepsItsListOutOfTheWindow() throws {
        let panel = try RealPanel(sessions: 8, notchHeight: 32)
        defer { panel.close() }
        panel.state.surface = .sessionList
        panel.settle()
        let scroll = try XCTUnwrap(panel.scrollView())
        XCTAssertTrue(panel.host.bounds.intersects(scroll.convert(scroll.bounds, to: panel.host)))
        withAnimation(NotchAnimation.close) { panel.state.surface = .collapsed }
        panel.settle(CollapsiblePanelContent<EmptyView>.closingDuration + 0.3)
        XCTAssertTrue(panel.scrollView() === scroll, "the collapsed list was discarded")
        XCTAssertFalse(panel.host.bounds.intersects(scroll.convert(scroll.bounds, to: panel.host)),
                       "the hidden list still lies under the collapsed island")
    }

    func testScrollableHeightIsTheCardsHeight() throws {
        // A lazy stack guessed the height of the cards it had not built yet:
        // the list's scrollable height (and the measurement deciding whether
        // it scrolls at all) changed as it was scrolled through.
        let panel = try RealPanel(sessions: 8, notchHeight: 32)
        defer { panel.close() }
        panel.state.surface = .sessionList
        panel.settle()
        let scroll = try XCTUnwrap(panel.scrollView())
        let document = try XCTUnwrap(scroll.documentView)
        let before = document.frame.height
        XCTAssertGreaterThan(before, scroll.contentView.bounds.height)
        for fraction in [0.5, 1.0] {
            let y = (document.frame.height - scroll.contentView.bounds.height) * fraction
            scroll.contentView.scroll(to: NSPoint(x: 0, y: document.isFlipped ? y : document.frame.height - scroll.contentView.bounds.height - y))
            scroll.reflectScrolledClipView(scroll.contentView)
            panel.settle(0.3)
        }
        XCTAssertEqual(document.frame.height, before, accuracy: 0.5, "the scrollable height changed while scrolling")
    }

    func testReopenedListStartsAtTheTop() throws {
        // Built afresh, the list opened at its top, where the cards that need
        // you sort. Kept across openings, it reopened wherever it was left.
        let panel = try RealPanel(sessions: 8, notchHeight: 32)
        defer { panel.close() }
        panel.state.surface = .sessionList
        panel.settle()
        let scroll = try XCTUnwrap(panel.scrollView())
        let document = try XCTUnwrap(scroll.documentView)
        let clip = scroll.contentView
        func atTop() -> Bool {
            document.isFlipped ? clip.bounds.minY < 0.5 : clip.bounds.maxY > document.frame.height - 0.5
        }
        XCTAssertTrue(atTop())
        let bottom = document.isFlipped ? document.frame.height - clip.bounds.height : 0
        clip.scroll(to: NSPoint(x: 0, y: bottom))
        scroll.reflectScrolledClipView(clip)
        panel.settle(0.3)
        XCTAssertFalse(atTop(), "the list did not scroll")

        withAnimation(NotchAnimation.close) { panel.state.surface = .collapsed }
        panel.settle(CollapsiblePanelContent<EmptyView>.closingDuration + 0.3)
        withAnimation(NotchAnimation.open) { panel.state.surface = .sessionList }
        panel.settle()
        XCTAssertTrue(panel.scrollView() === scroll)
        XCTAssertTrue(atTop(), "the list reopened where it was left")
    }

    func testMinuteScheduleTurnsOverOnItsAnchorsMinuteAndStopsWhilePaused() {
        let anchor = Date(timeIntervalSinceReferenceDate: 1_000)
        let start = anchor.addingTimeInterval(125)
        var running = PanelMinuteSchedule(anchor: anchor, paused: false).entries(from: start, mode: .normal).makeIterator()
        XCTAssertEqual(running.next(), start)
        XCTAssertEqual(running.next(), anchor.addingTimeInterval(180))
        XCTAssertEqual(running.next(), anchor.addingTimeInterval(240))
        var paused = PanelMinuteSchedule(anchor: anchor, paused: true).entries(from: start, mode: .normal).makeIterator()
        XCTAssertEqual(paused.next(), start)
        XCTAssertNil(paused.next(), "a hidden list's clock still schedules updates")
    }

    func testHiddenMinuteClockWaitsAndCatchesUpWhenShown() {
        final class Seen { var dates: [Date] = [] }
        struct Clock: View {
            let anchor: Date
            let seen: Seen
            @Environment(\.panelContentVisibility) private var visibility
            var body: some View {
                TimelineView(PanelMinuteSchedule(anchor: anchor, paused: visibility?.isVisible == false)) { context in
                    let _ = seen.dates.append(context.date)
                    Text("clock")
                }
            }
        }
        struct Scene: View {
            let model: Model
            let clock: Clock
            var body: some View {
                CollapsiblePanelContent(expanded: model.expanded, width: 300) { clock }
            }
        }
        // The clock's minute turns over while the list is hidden.
        let anchor = Date().addingTimeInterval(-59.3)
        let model = Model(), seen = Seen()
        model.expanded = true
        let host = install(Scene(model: model, clock: Clock(anchor: anchor, seen: seen)))
        pump(host, for: 0.2)
        XCTAssertFalse(seen.dates.isEmpty)
        model.expanded = false
        pump(host, for: 0.2)
        let hidden = seen.dates.count
        pump(host, for: 1.0)
        XCTAssertEqual(seen.dates.count, hidden, "a hidden clock still ticked")
        model.expanded = true
        pump(host, for: 0.3)
        XCTAssertGreaterThanOrEqual(seen.dates.last ?? .distantPast, anchor.addingTimeInterval(60),
                                    "the clock showed a stale minute when the list opened")
    }

    func testCodexLimitsLineWaitsWhileHiddenAndShowsTheCurrentMinuteWhenOpened() throws {
        // Codex's limits line kept a once-a-minute clock of its own: it ticked
        // in the list kept under the collapsed island, laying the panel out
        // for nobody, and opening the list did not wake it, so a countdown
        // that turned over while the list was closed opened on the old minute.
        // Off where AppState reads it, so opening reads no Codex logs of this
        // Mac; the panel reads it from its own store.
        let sandbox = DefaultsSandbox(keys: [SettingsKey.showCodexLimits])
        defer { sandbox.restore() }
        // "3h10m" for the first 2.5 s, "3h09m" after.
        let resetsAt = Date().addingTimeInterval(11_341 + 2.5)
        let reading = CodexRateLimits.Reading(limits: [
            ClaudeQuotaLimit(kind: .session, percent: 33, resetsAt: resetsAt),
        ], observedAt: Date(), planType: nil)
        let settings: [String: Any] = [SettingsKey.showCodexLimits: true]
        let retained = try RealPanel(sessions: 3, notchHeight: 32, settings: settings)
        defer { retained.close() }
        retained.state.codexLimits = reading
        retained.state.surface = .sessionList
        retained.settle()
        let oldMinute = try retained.pixels()
        withAnimation(NotchAnimation.close) { retained.state.surface = .collapsed }
        retained.settle(CollapsiblePanelContent<EmptyView>.closingDuration + 0.3)
        while Date() < resetsAt.addingTimeInterval(-11_341 + 1.2) { retained.settle(0.1) }
        withAnimation(NotchAnimation.open) { retained.state.surface = .sessionList }
        retained.settle()

        let fresh = try RealPanel(sessions: 3, notchHeight: 32, settings: settings)
        defer { fresh.close() }
        fresh.state.codexLimits = reading
        fresh.state.surface = .sessionList
        fresh.settle()
        let newMinute = try fresh.pixels()
        XCTAssertGreaterThan(Self.differingPixels(oldMinute, newMinute), 20, "the two minutes draw alike; the test proves nothing")
        XCTAssertEqual(Self.differingPixels(try retained.pixels(), newMinute), 0,
                       "the reopened list showed the countdown's old minute")
    }

    /// Pixels that differ by more than an anti-aliasing shade (the even-pace
    /// tick moves by a fraction of a point between two renders).
    private static func differingPixels(_ a: Data, _ b: Data) -> Int {
        guard a.count == b.count else { return Int.max }
        var count = 0
        a.withUnsafeBytes { pa in
            b.withUnsafeBytes { pb in
                let x = pa.bindMemory(to: UInt8.self), y = pb.bindMemory(to: UInt8.self)
                var i = 0
                while i + 3 < x.count {
                    if abs(Int(x[i]) - Int(y[i])) > 24 || abs(Int(x[i + 1]) - Int(y[i + 1])) > 24
                        || abs(Int(x[i + 2]) - Int(y[i + 2])) > 24 { count += 1 }
                    i += 4
                }
            }
        }
        return count
    }

    func testAgeTagCountsWholeMinutesFromTheStart() {
        let start = Date(timeIntervalSinceReferenceDate: 5_000)
        XCTAssertEqual(SessionAgeTag.label(since: start, now: start.addingTimeInterval(59)), "<1m")
        XCTAssertEqual(SessionAgeTag.label(since: start, now: start.addingTimeInterval(60)), "1m")
        XCTAssertEqual(SessionAgeTag.label(since: start, now: start.addingTimeInterval(3_599)), "59m")
        XCTAssertEqual(SessionAgeTag.label(since: start, now: start.addingTimeInterval(7_200)), "2h")
        XCTAssertEqual(SessionAgeTag.label(since: start, now: start.addingTimeInterval(90_000)), "1d")
    }

    func testRetainedListTakesUpANewLanguage() throws {
        // A status chip reads its word when it is drawn, and a list kept
        // across openings is not drawn afresh on each one: switched to German
        // while collapsed, it reopened in English.
        let saved = L10n.shared.language
        defer { L10n.shared.language = saved }
        L10n.shared.language = "en"
        let retained = try RealPanel(sessions: 3, notchHeight: 32)
        defer { retained.close() }
        retained.state.surface = .sessionList
        retained.settle()
        let english = try retained.pixels()
        retained.state.surface = .collapsed
        retained.settle()

        L10n.shared.language = "de"
        retained.state.surface = .sessionList
        retained.settle()
        let fresh = try RealPanel(sessions: 3, notchHeight: 32)
        defer { fresh.close() }
        fresh.state.surface = .sessionList
        fresh.settle()
        let german = try fresh.pixels()
        XCTAssertNotEqual(english, german, "the two languages draw alike; the test proves nothing")
        XCTAssertEqual(try retained.pixels(), german, "the retained list kept the old language")
    }

    func testFourCardsInGermanStillFitTheWindow() async throws {
        // Four cards and the two-line German footer fit the window only with
        // the cards giving way: a card column that kept every row at its
        // natural height ran past the window's bottom edge.
        let saved = L10n.shared.language
        defer { L10n.shared.language = saved }
        L10n.shared.language = "de"
        let demo = try await GalleryDemo.list(count: 4, lang: .de, quota: false)
        defer { demo.release() }
        let panel = try RealPanel(state: demo.state, notchHeight: 32)
        defer { panel.close() }
        panel.settle()
        XCTAssertGreaterThan(try panel.gapUnderPanel(), 0, "the session list runs off the bottom of the window")
    }

    func testCardsComeBackAtTheirSizeAfterCollapsing() throws {
        // Adapted from #398 (@JFSAS): a list kept across openings must open
        // again exactly as it closed, and collapse to the bar.
        let panel = try RealPanel(sessions: 3, notchHeight: 32)
        defer { panel.close() }
        panel.state.surface = .sessionList
        panel.settle()
        let expandedGap = try panel.gapUnderPanel()
        XCTAssertGreaterThan(expandedGap, 0)
        panel.state.surface = .collapsed
        panel.settle()
        XCTAssertEqual(try panel.gapUnderPanel(), panel.height - 32, accuracy: 2)
        panel.state.surface = .sessionList
        panel.settle()
        XCTAssertEqual(try panel.gapUnderPanel(), expandedGap, accuracy: 1,
                       "the list came back at a different size")
    }

    func testHiddenListWaitsForItsOpeningToTakeSessionUpdates() throws {
        // Kept across openings, the hidden list redrew and laid itself out on
        // every session update while nobody could see it. It now holds what
        // it showed and takes the updates when it opens.
        let panel = try RealPanel(sessions: 8, notchHeight: 32)
        defer { panel.close() }
        panel.state.surface = .sessionList
        panel.settle()
        let scroll = try XCTUnwrap(panel.scrollView())
        let document = try XCTUnwrap(scroll.documentView)
        withAnimation(NotchAnimation.close) { panel.state.surface = .collapsed }
        panel.settle(CollapsiblePanelContent<EmptyView>.closingDuration + 0.3)
        let before = document.frame.height

        let reply = String(repeating: "A longer reply that wraps onto more lines of the card. ", count: 6)
        panel.state.sessions["s6"]?.addRecentMessage(ChatMessage(isUser: false, text: reply))
        panel.settle(0.4)
        XCTAssertEqual(document.frame.height, before, accuracy: 0.5, "the hidden list laid out an update")

        withAnimation(NotchAnimation.open) { panel.state.surface = .sessionList }
        panel.settle()
        XCTAssertTrue(panel.scrollView() === scroll)
        XCTAssertGreaterThan(document.frame.height, before + 10, "the opened list doesn't show the update")
    }

    // MARK: - The real panel

    func testRetainedListStillFitsAWindowShorterThanItsBudget() throws {
        // A 38pt menu bar leaves the five-card budget (450pt) no room for the
        // footer in the 510pt window. Held at its natural height, the
        // retained list ran past the window's bottom edge; laid out in the
        // room the panel offers, its scroll area gives way, as a fresh one did.
        let panel = try RealPanel(sessions: 8, notchHeight: 38)
        defer { panel.close() }
        panel.state.surface = .sessionList
        panel.settle()
        XCTAssertGreaterThan(try panel.gapUnderPanel(), 0, "the session list runs off the bottom of the window")
    }

    func testRetainedListIsLaidOutOnceWhetherShownOrNot() throws {
        // Revealing must not lay the cards out again: the scroll area keeps
        // the height it was given while the panel was closed.
        let panel = try RealPanel(sessions: 8, notchHeight: 32)
        defer { panel.close() }
        panel.settle()
        let scroll = try XCTUnwrap(panel.scrollView(), "the collapsed list was discarded")
        let hiddenHeight = scroll.frame.height
        XCTAssertGreaterThan(hiddenHeight, 100)
        panel.state.surface = .sessionList
        panel.settle()
        XCTAssertTrue(panel.scrollView() === scroll)
        XCTAssertEqual(scroll.frame.height, hiddenHeight, accuracy: 0.5)
        panel.state.surface = .collapsed
        panel.settle()
        XCTAssertEqual(scroll.frame.height, hiddenHeight, accuracy: 0.5)
    }

    /// NotchPanelView hosted as PanelWindowController hosts it, on a red
    /// backdrop, reading its settings from a store of its own: every xctest
    /// process on the Mac shares UserDefaults.standard, and other runs write
    /// it while a test looks.
    @MainActor
    struct RealPanel {
        let state: AppState
        let host: NSHostingView<AnyView>
        let window: NSWindow
        let store: UserDefaults
        let suiteName = "RetainedPanelLifecycleTests.\(UUID().uuidString)"
        let height: CGFloat

        init(sessions count: Int, notchHeight: CGFloat, height: CGFloat = 510, settings: [String: Any] = [:]) throws {
            let state = AppState()
            Self.addSessions(count, to: state)
            state.surface = .collapsed
            try self.init(state: state, notchHeight: notchHeight, height: height, settings: settings)
        }

        init(state: AppState, notchHeight: CGFloat, height: CGFloat = 510, settings: [String: Any] = [:]) throws {
            MascotAnimationGate.shared.setPanelVisible(false)
            self.state = state
            store = try XCTUnwrap(UserDefaults(suiteName: suiteName))
            for (key, value) in settings { store.set(value, forKey: key) }
            self.height = height
            let view = NotchPanelView(appState: state, hasNotch: true, notchHeight: notchHeight, notchW: 185, screenWidth: 1512)
                .environment(\.mascotStaticTime, 5.2)
                .defaultAppStorage(store)
                .background(Color(red: 1, green: 0, blue: 0))
            host = NSHostingView(rootView: AnyView(view))
            host.sizingOptions = []
            host.frame = NSRect(x: 0, y: 0, width: 620, height: height)
            window = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.contentView = host
        }

        private static func addSessions(_ count: Int, to state: AppState) {
            // The footer's token line, as on a Mac with Claude Code in use.
            var usage = ClaudeUsageTotals()
            usage.inputTokens = 148_000
            usage.outputTokens = 96_000
            usage.messageCount = 131
            state.claudeUsage = ClaudeUsageScanner.Snapshot(last5h: usage, today: usage, hourlyOutputTokens: [1, 2, 3], scannedAt: Date())
            for index in 0..<count {
                var s = SessionSnapshot(startTime: Date().addingTimeInterval(-600 - Double(index) * 60))
                s.source = index.isMultiple(of: 2) ? "claude" : "codex"
                s.cwd = "/Users/dev/code/project-\(index)"
                s.gitBranch = "feat/branch-\(index)"
                s.status = index < count / 2 ? .running : .idle
                s.currentTool = index < count / 2 ? "Edit" : nil
                s.toolDescription = "src/components/Dashboard\(index).tsx"
                s.lastUserPrompt = "Add filters to the dashboard page"
                s.addRecentMessage(ChatMessage(isUser: true, text: "Add filters to the dashboard page"))
                s.addRecentMessage(ChatMessage(isUser: false, text: "Adding a date-range and status filter bar above the orders table."))
                state.sessions["s\(index)"] = s
            }
            state.activeSessionId = "s0"
            state.refreshDerivedState()
        }

        func close() {
            window.orderOut(nil)
            window.contentView = nil
            store.removePersistentDomain(forName: suiteName)
            MascotAnimationGate.shared.setPanelVisible(true)
        }

        func settle(_ seconds: TimeInterval = 0.8) {
            let end = Date().addingTimeInterval(seconds)
            while Date() < end {
                host.layoutSubtreeIfNeeded()
                RunLoop.main.run(until: Date().addingTimeInterval(0.02))
            }
        }

        /// The panel as drawn, RGBA bytes.
        func pixels() throws -> Data {
            let rep = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
            host.cacheDisplay(in: host.bounds, to: rep)
            return Data(bytes: try XCTUnwrap(rep.bitmapData), count: rep.bytesPerRow * rep.pixelsHigh)
        }

        func scrollView() -> NSScrollView? {
            func find(_ view: NSView) -> NSScrollView? {
                if let scroll = view as? NSScrollView { return scroll }
                return view.subviews.lazy.compactMap(find).first
            }
            return find(host)
        }

        /// Points of backdrop under the panel's bottom edge; 0 when the panel
        /// runs into the window's last row.
        func gapUnderPanel() throws -> CGFloat {
            let rep = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
            host.cacheDisplay(in: host.bounds, to: rep)
            let image = try XCTUnwrap(rep.cgImage)
            let context = try XCTUnwrap(CGContext(
                data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: image.width * 4,
                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ))
            context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
            let pixels = try XCTUnwrap(context.data).assumingMemoryBound(to: UInt8.self)
            let x = image.width / 2
            func isBackdrop(_ row: Int) -> Bool {
                let pixel = pixels + (row * image.width + x) * 4
                return pixel[0] > 200 && pixel[1] < 60 && pixel[2] < 60
            }
            var row = image.height - 1
            while row > 0, isBackdrop(row) { row -= 1 }
            return CGFloat(image.height - 1 - row) * height / CGFloat(image.height)
        }
    }

    private func install<V: View>(_ view: V) -> CountingHost<V> {
        let host = CountingHost(rootView: view)
        host.sizingOptions = []
        host.frame = NSRect(x: 0, y: 0, width: 620, height: 510)
        let window = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        windows.append(window)
        return host
    }

    private func pump(_ host: NSView, for seconds: TimeInterval, step: () -> Void = {}) {
        let end = Date().addingTimeInterval(seconds)
        while Date() < end {
            step()
            host.layoutSubtreeIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(0.001))
        }
    }
}
