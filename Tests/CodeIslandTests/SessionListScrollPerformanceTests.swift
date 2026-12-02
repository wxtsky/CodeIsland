import AppKit
import Observation
import QuartzCore
import SwiftUI
import XCTest
@testable import CodeIsland
import CodeIslandCore

/// Scrolling the open session list while its sessions keep updating: the
/// usual sight with a dozen agents at work.
@MainActor
final class SessionListScrollPerformanceTests: XCTestCase {
    private final class CountingHost<Content: View>: NSHostingView<Content> {
        var layouts = 0
        override func layout() {
            super.layout()
            layouts += 1
        }
    }

    private func findScrollView(in view: NSView) -> NSScrollView? {
        if let scroll = view as? NSScrollView { return scroll }
        for subview in view.subviews {
            if let found = findScrollView(in: subview) { return found }
        }
        return nil
    }

    private func install<V: View>(_ view: V, size: CGSize) -> (CountingHost<V>, NSWindow) {
        let host = CountingHost(rootView: view)
        host.sizingOptions = []
        host.frame = NSRect(origin: .zero, size: size)
        let window = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        return (host, window)
    }

    private func settle(_ host: NSView, seconds: TimeInterval) {
        let end = Date().addingTimeInterval(seconds)
        while Date() < end {
            host.layoutSubtreeIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(0.002))
        }
    }

    func testTheListCountsAsScrollingWhileItMoves() throws {
        _ = NSApplication.shared
        let visibility = PanelContentVisibility(isVisible: true)
        let (scrollView, _, window) = probedScrollView(visibility)
        defer { window.contentView = nil }

        // The list growing or shrinking is not a scroll.
        scrollView.contentView.setBoundsSize(NSSize(width: 400, height: 220))
        RunLoop.main.run(until: Date().addingTimeInterval(0.02))
        XCTAssertFalse(visibility.isScrolling)

        // A wheel moves the clip view only, and the list settles after it.
        scrollView.contentView.scroll(to: NSPoint(x: 0, y: 80))
        scrollView.reflectScrolledClipView(scrollView.contentView)
        RunLoop.main.run(until: Date().addingTimeInterval(0.02))
        XCTAssertTrue(visibility.isScrolling)
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        XCTAssertFalse(visibility.isScrolling, "the list kept counting as scrolling after it stopped")

        // A trackpad or a dragged scroller: from its start to its end.
        NotificationCenter.default.post(name: NSScrollView.willStartLiveScrollNotification, object: scrollView)
        scrollView.contentView.scroll(to: NSPoint(x: 0, y: 160))
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        XCTAssertTrue(visibility.isScrolling, "a live scroll ended before its end")
        NotificationCenter.default.post(name: NSScrollView.didEndLiveScrollNotification, object: scrollView)
        XCTAssertFalse(visibility.isScrolling)
    }

    /// A scroll view and its probe in a window, as ThinScrollView sets them up.
    private func probedScrollView(_ visibility: PanelContentVisibility) -> (NSScrollView, OverlayScrollerStyle.Probe, NSWindow) {
        let scrollView = NSScrollView(frame: NSRect(x: 0, y: 0, width: 400, height: 200))
        let document = NSView(frame: NSRect(x: 0, y: 0, width: 400, height: 1000))
        let probe = OverlayScrollerStyle.Probe(frame: document.bounds)
        probe.visibility = visibility
        document.addSubview(probe)
        scrollView.documentView = document
        let window = NSWindow(contentRect: scrollView.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = scrollView
        probe.configure()
        return (scrollView, probe, window)
    }

    func testAListThatStopsScrollingByGoingAwayIsNotLeftScrolling() {
        // More cards gone than the list holds: it stops being a scroll view
        // mid-scroll, before the scroll's end comes.
        _ = NSApplication.shared
        for live in [false, true] {
            let visibility = PanelContentVisibility(isVisible: true)
            let (scrollView, probe, window) = probedScrollView(visibility)
            defer { window.contentView = nil }
            if live {
                NotificationCenter.default.post(name: NSScrollView.willStartLiveScrollNotification, object: scrollView)
            }
            scrollView.contentView.scroll(to: NSPoint(x: 0, y: 80))
            RunLoop.main.run(until: Date().addingTimeInterval(0.02))
            XCTAssertTrue(visibility.isScrolling)
            probe.removeFromSuperview()
            RunLoop.main.run(until: Date().addingTimeInterval(0.3))
            XCTAssertFalse(visibility.isScrolling, "live: \(live) — the list stayed scrolling after it went")
        }
    }

    func testGoingBackToTheTopOnOpeningIsNotAScroll() {
        _ = NSApplication.shared
        let visibility = PanelContentVisibility(isVisible: true)
        let (scrollView, probe, window) = probedScrollView(visibility)
        defer { window.contentView = nil }
        scrollView.contentView.scroll(to: NSPoint(x: 0, y: 300))
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        XCTAssertFalse(visibility.isScrolling)
        probe.scrollToTop()
        XCTAssertNotEqual(scrollView.contentView.bounds.origin.y, 300, "the list didn't go back")
        RunLoop.main.run(until: Date().addingTimeInterval(0.02))
        XCTAssertFalse(visibility.isScrolling, "going back to the top counted as a scroll")
    }

    func testAMorphUnderWayWhenTheListStartsScrollingEndsAtOnce() {
        _ = NSApplication.shared
        struct Scene: View {
            let label: ScrollTestLabel
            let visibility: PanelContentVisibility
            var body: some View {
                MorphText(text: label.text).environment(\.panelContentVisibility, visibility)
            }
        }
        let label = ScrollTestLabel(), visibility = PanelContentVisibility(isVisible: true)
        let (host, window) = install(Scene(label: label, visibility: visibility), size: CGSize(width: 300, height: 40))
        defer { window.contentView = nil }
        settle(host, seconds: 0.1)

        label.text = "Read B.swift"
        settle(host, seconds: 0.01)
        visibility.isScrolling = true
        settle(host, seconds: 0.09)
        host.layouts = 0
        settle(host, seconds: 0.3)
        XCTAssertLessThanOrEqual(host.layouts, 3, "the morph went on animating while the list scrolled")
    }

    func testALabelChangedWhileTheListScrollsSwapsAtOnce() {
        // A morph is an animation: with a dozen sessions updating there is
        // nearly always one running, each frame of it laid the panel out.
        _ = NSApplication.shared
        struct Scene: View {
            let label: ScrollTestLabel
            let visibility: PanelContentVisibility
            var body: some View {
                MorphText(text: label.text).environment(\.panelContentVisibility, visibility)
            }
        }
        let label = ScrollTestLabel(), visibility = PanelContentVisibility(isVisible: true)
        let (host, window) = install(Scene(label: label, visibility: visibility), size: CGSize(width: 300, height: 40))
        defer { window.contentView = nil }
        settle(host, seconds: 0.1)

        func layoutsAfterChanging(to text: String) -> Int {
            host.layouts = 0
            label.text = text
            settle(host, seconds: 0.4)
            return host.layouts
        }
        let morphed = layoutsAfterChanging(to: "Read B.swift")
        visibility.isScrolling = true
        let swapped = layoutsAfterChanging(to: "Read C.swift")
        XCTAssertGreaterThan(morphed, 6, "the label no longer morphs")
        XCTAssertLessThanOrEqual(swapped, 3, "the label morphed while the list scrolled")
    }

    /// Opt in on a Mac with CODEISLAND_PROFILE_SCROLL=1. Twelve working
    /// sessions in the open list, three cards high; each of 60 steps scrolls
    /// the list a little further and changes one session's tool or status,
    /// as hooks do while you drag the scroller. Prints how long each step
    /// held the main thread and how often the panel was laid out.
    func testScrollWithFrequentRowUpdatesBenchmark() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["CODEISLAND_PROFILE_SCROLL"] == "1")
        _ = NSApplication.shared

        let suiteName = "SessionListScrollPerformanceTests.\(UUID().uuidString)"
        let store = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { store.removePersistentDomain(forName: suiteName) }
        store.set(3, forKey: SettingsKey.maxVisibleSessions)
        store.set(SessionListDensity.comfortable.rawValue, forKey: SettingsKey.sessionListDensity)

        let wasVisible = MascotAnimationGate.shared.isPanelVisible
        MascotAnimationGate.shared.setPanelVisible(true)
        defer { MascotAnimationGate.shared.setPanelVisible(wasVisible) }

        let state = AppState()
        let sessionCount = 12
        let baseStart = Date().addingTimeInterval(-600)
        for index in 0..<sessionCount {
            var session = SessionSnapshot(startTime: baseStart.addingTimeInterval(Double(index) * 10))
            session.source = index.isMultiple(of: 2) ? "claude" : "codex"
            session.cwd = "/Users/dev/workspace/project-\(index)"
            session.gitBranch = "feat/branch-\(index)"
            session.model = index.isMultiple(of: 2) ? "claude-opus-4-6" : "gpt-5.4"
            session.status = index < 9 ? .running : .processing
            session.currentTool = index < 9 ? "Read" : nil
            session.toolDescription = "Sources/Module\(index)/Handler.swift"
            session.lastUserPrompt = "Investigate scroll frame drops when multiple active agents update."
            session.addRecentMessage(ChatMessage(isUser: true, text: session.lastUserPrompt!))
            session.addRecentMessage(ChatMessage(isUser: false, text: "Inspecting layout passes and SwiftUI view invalidation across \(index) cards."))
            state.sessions["session-\(index)"] = session
        }
        state.activeSessionId = "session-0"
        state.refreshDerivedState()
        state.surface = .sessionList

        let view = NotchPanelView(appState: state, hasNotch: true, notchHeight: 37, notchW: 185, screenWidth: 1512)
            .defaultAppStorage(store)
        let host = CountingHost(rootView: view)
        host.sizingOptions = []
        host.frame = NSRect(x: 0, y: 0, width: 620, height: 520)
        let window = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        defer {
            window.orderOut(nil)
            window.contentView = nil
        }

        func pump(_ seconds: TimeInterval) {
            let end = CACurrentMediaTime() + seconds
            while CACurrentMediaTime() < end {
                host.layoutSubtreeIfNeeded()
                window.displayIfNeeded()
                RunLoop.main.run(until: Date().addingTimeInterval(0.001))
            }
        }

        pump(0.4)
        let scrollView = try XCTUnwrap(findScrollView(in: host), "twelve sessions three cards high scroll")
        let clipView = scrollView.contentView

        host.layouts = 0
        var stepTimesMs: [Double] = []
        let totalSteps = 60
        let maxScrollY = max(200, (scrollView.documentView?.frame.height ?? 800) - clipView.bounds.height)

        NotificationCenter.default.post(name: NSScrollView.willStartLiveScrollNotification, object: scrollView)
        for step in 0..<totalSteps {
            let stepStart = CACurrentMediaTime()

            // Down the list a step at a time, as a dragged scroller moves it.
            let targetY = (CGFloat(step + 1) / CGFloat(totalSteps)) * maxScrollY
            clipView.scroll(to: NSPoint(x: 0, y: targetY))
            scrollView.reflectScrolledClipView(clipView)

            // And one session's update: its status every third step, else its tool.
            let targetIndex = step % sessionCount
            let sid = "session-\(targetIndex)"
            if var s = state.sessions[sid] {
                if step % 3 == 0 {
                    s.status = s.status == .running ? .processing : .running
                    s.currentTool = s.status == .running ? "Bash" : nil
                    s.toolDescription = s.status == .running ? "swift test --step \(step)" : nil
                } else {
                    s.toolDescription = "Sources/Module\(targetIndex)/File_\(step).swift:L\(step * 10)"
                    s.lastActivity = Date()
                }
                state.sessions[sid] = s
                state.refreshDerivedState()
            }

            host.layoutSubtreeIfNeeded()
            window.displayIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(0.004))

            stepTimesMs.append((CACurrentMediaTime() - stepStart) * 1_000)
        }
        NotificationCenter.default.post(name: NSScrollView.didEndLiveScrollNotification, object: scrollView)
        pump(0.2)

        let sorted = stepTimesMs.sorted()
        let avgMs = stepTimesMs.reduce(0, +) / Double(stepTimesMs.count)
        let p95Ms = sorted[Int(Double(sorted.count - 1) * 0.95)]
        let maxMs = sorted.last ?? 0
        let over16ms = stepTimesMs.filter { $0 > 16.67 }.count
        print(String(
            format: "[scroll-perf] steps=%d avg_ms=%.2f p95_ms=%.2f max_ms=%.2f over_16ms=%d host_layouts=%d",
            totalSteps, avgMs, p95Ms, maxMs, over16ms, host.layouts
        ))
    }
}

@Observable
private final class ScrollTestLabel {
    var text = "Read A.swift"
}
