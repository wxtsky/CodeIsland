import AppKit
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

