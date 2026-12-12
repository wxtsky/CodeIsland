import AppKit
import SwiftUI
import XCTest
@testable import CodeIsland
import CodeIslandCore

/// Session cards skip redrawing when their own session is unchanged
/// (`.equatable()`); what they show must still follow their session, the
/// settings and the list around them.
@MainActor
final class SessionCardEquatableTests: XCTestCase {
    override func setUp() {
        super.setUp()
        _ = NSApplication.shared
        MascotAnimationGate.shared.setPanelVisible(false)
    }

    override func tearDown() {
        MascotAnimationGate.shared.setPanelVisible(true)
        super.tearDown()
    }

    func testACardRedrawsWhenItsSessionChanges() throws {
        let panel = try IsolatedPanel(sessions: 3)
        defer { panel.close() }
        panel.settle()
        let before = try panel.pixels()
        panel.state.sessions["s1"]?.toolDescription = "src/routes/orders/OrdersTable.tsx"
        panel.settle()
        XCTAssertNotEqual(try panel.pixels(), before, "the card kept its old tool")
    }

    func testTheIdentityLineRedrawsOnlyForWhatItShows() {
        // A card redraws on every update of its session; its identity line,
        // laid out three ways over, only when its name, branch or id change.
        func line(_ change: (inout SessionSnapshot) -> Void) -> SessionIdentityLine {
            var session = SessionSnapshot(startTime: Date(timeIntervalSinceReferenceDate: 0))
            session.source = "claude"
            session.cwd = "/Users/dev/code/project"
            session.gitBranch = "main"
            session.status = .running
            session.currentTool = "Read"
            change(&session)
            return SessionIdentityLine(
                session: session, sessionId: "s1", projectFontSize: 13, projectColor: .white,
                sessionFontSize: 11, sessionColor: .white, dividerColor: .white
            )
        }
        let base = line { _ in }
        XCTAssertEqual(line { $0.currentTool = "Bash"; $0.toolDescription = "swift test" }, base)
        XCTAssertEqual(line { $0.status = .processing; $0.lastActivity = Date() }, base)
        XCTAssertNotEqual(line { $0.gitBranch = "feature/x" }, base)
        XCTAssertNotEqual(line { $0.gitIsWorktree = true }, base)
        XCTAssertNotEqual(line { $0.cwd = "/Users/dev/code/other" }, base)
        XCTAssertNotEqual(line { $0.sessionTitle = "Fix the login" }, base)
        XCTAssertNotEqual(line { $0.providerSessionId = "abc123" }, base)
    }

    func testTheCollapsedBarShowsTheRunningToolAgainAfterOpening() throws {
        // Open, the header follows the shown session's tool through its row;
        // closed, the bar shows the tool running then, not the one from
        // before the panel opened.
        let panel = try IsolatedPanel(sessions: 1)
        defer { panel.close() }
        panel.state.surface = .collapsed
        panel.settle()
        panel.state.sessions["s0"]?.currentTool = "Bash"
        panel.settle()
        let bash = try panel.barPixels()

        panel.state.surface = .sessionList
        panel.settle()
        panel.state.sessions["s0"]?.currentTool = "Edit"
        panel.settle()
        panel.state.sessions["s0"]?.currentTool = "Bash"
        panel.settle()
        panel.state.surface = .collapsed
        panel.settle()
        panel.settle()
        XCTAssertEqual(try panel.barPixels(), bash, "the bar doesn't show the running tool after the panel opened")

        panel.state.surface = .sessionList
        panel.settle()
        panel.state.sessions["s0"]?.currentTool = "Edit"
        panel.settle()
        panel.state.surface = .collapsed
        panel.settle()
        panel.settle()
        XCTAssertNotEqual(try panel.barPixels(), bash, "the bar kept the tool from before the panel opened")
    }

    func testAToolThatEndedWhileOpenLingersOnTheClosedBar() throws {
        // A tool that has just ended stays on the bar for a moment (as it
        // does collapsed), whether it ended with the panel open or not, and
        // however long the panel had been open by then.
        let panel = try IsolatedPanel(sessions: 1)
        defer { panel.close() }
        panel.state.surface = .collapsed
        panel.settle()
        panel.state.sessions["s0"]?.currentTool = "Bash"
        panel.settle()
        let bash = try panel.barPixels()

        panel.state.surface = .sessionList
        // Open for longer than the linger: a bar that stopped following the
        // tool as the panel opened has let it go by the time it ends.
        for _ in 0..<5 { panel.settle() }
        panel.state.sessions["s0"]?.currentTool = nil
        panel.settle()
        panel.state.surface = .collapsed
        panel.settle()
        panel.settle()
        // Still within the tool's two-second linger.
        XCTAssertEqual(try panel.barPixels(), bash, "the ended tool left the bar at once")
    }

    func testTheOpenListDrawsWhatAListBuiltAfreshDraws() throws {
        // Cards follow their own rows, the list its order and entries, the
        // identity line only what it shows, and a closed list its snapshot:
        // after each kind of update the open list must look like a list
        // built on the sessions and settings it ends up with.
        // Every card's age tag turns over a minute from now, long after the
        // last comparison.
        let start = Date().addingTimeInterval(-1)
        func session(_ index: Int, _ status: AgentStatus, source: String = "claude") -> SessionSnapshot {
            var s = SessionSnapshot(startTime: start.addingTimeInterval(-Double(index) * 60))
            s.source = source
            s.cwd = "/Users/dev/code/project-\(index)"
            s.gitBranch = "feature/branch-\(index)"
            s.status = status
            s.lastActivity = start
            if status == .running {
                s.currentTool = "Edit"
                s.toolDescription = "src/components/Dashboard\(index).tsx"
            }
            s.addRecentMessage(ChatMessage(isUser: true, text: "Add filters to the dashboard page"))
            if status == .idle { s.lastAssistantMessage = "Done." }
            return s
        }
        var desktop = session(0, .running)
        desktop.claudeDesktopSessionId = "local_0"
        let state = AppState()
        state.sessions = ["s0": desktop, "s1": session(1, .idle), "s2": session(2, .running, source: "codex"), "s3": session(3, .processing)]
        state.activeSessionId = "s0"
        state.refreshDerivedState()
        let live = try IsolatedPanel(state: state)
        defer { live.close() }
        live.settle()

        func assertDrawsAsAFreshList(_ step: String, line: UInt = #line) throws {
            live.settle()
            live.settle()
            let fresh = try IsolatedPanel(state: {
                let state = AppState()
                state.sessions = live.state.sessions
                state.activeSessionId = live.state.activeSessionId
                state.refreshDerivedState()
                return state
            }())
            defer { fresh.close() }
            for key in [SettingsKey.sessionGroupingMode, SettingsKey.listOnlyClaudeDesktopSessions] {
                fresh.store.set(live.store.object(forKey: key), forKey: key)
            }
            fresh.settle()
            fresh.settle()
            XCTAssertEqual(try live.pixels(), try fresh.pixels(), "\(step): the open list differs from one built afresh", line: line)
        }

        live.state.sessions["s2"]?.gitBranch = "feature/a-much-longer-branch-name"
        try assertDrawsAsAFreshList("a branch renamed")

        live.store.set("status", forKey: SettingsKey.sessionGroupingMode)
        live.state.sessions["s3"]?.status = .idle
        live.state.sessions["s3"]?.lastAssistantMessage = "Finished."
        try assertDrawsAsAFreshList("a card gone idle, grouped by status")

        live.store.set(true, forKey: SettingsKey.listOnlyClaudeDesktopSessions)
        try assertDrawsAsAFreshList("only Claude Desktop sessions listed")
        live.state.sessions["s1"]?.claudeDesktopSessionId = "local_1"
        try assertDrawsAsAFreshList("a card found to run in the desktop app")

        live.state.sessions.removeValue(forKey: "s0")
        live.settle()
        var reused = session(8, .running)
        reused.claudeDesktopSessionId = "local_8"
        live.state.sessions["s0"] = reused
        try assertDrawsAsAFreshList("an id taken by another session")

        live.state.surface = .collapsed
        live.settle()
        live.state.sessions["s3"]?.status = .running
        live.state.sessions["s3"]?.currentTool = "Bash"
        live.state.sessions.removeValue(forKey: "s1")
        var added = session(9, .idle)
        added.claudeDesktopSessionId = "local_9"
        live.state.sessions["s9"] = added
        live.settle()
        live.state.surface = .sessionList
        try assertDrawsAsAFreshList("reopened after updates while closed")
    }

    func testUnchangedCardsTakeUpANewFontSize() throws {
        let panel = try IsolatedPanel(sessions: 3)
        defer { panel.close() }
        panel.settle()
        let before = try panel.pixels()
        panel.store.set(15, forKey: SettingsKey.contentFontSize)
        panel.settle()
        let larger = try panel.pixels()
        XCTAssertNotEqual(larger, before, "the cards kept the old text size")
        // And back: nothing in the sessions changed in between.
        panel.store.removeObject(forKey: SettingsKey.contentFontSize)
        panel.settle()
        XCTAssertEqual(try panel.pixels(), before)
    }

    func testFourCardsInGermanFitTheWindow() async throws {
        // Four cards and the two-line German footer fit the 510pt window
        // only with the cards giving way (the idle card's recap gives up its
        // second line). A card stack held at its natural height ran past the
        // window's bottom edge (the UI gallery's list/4-de: OVERFLOW).
        let saved = L10n.shared.language
        defer { L10n.shared.language = saved }
        L10n.shared.language = "de"
        let demo = try await GalleryDemo.list(count: 4, lang: .de, quota: false)
        defer { demo.release() }
        let panel = try IsolatedPanel(state: demo.state)
        defer { panel.close() }
        panel.settle()
        XCTAssertGreaterThan(try panel.gapUnderPanel(), 0, "the session list runs off the bottom of the window")
    }

    /// The open session list as PanelWindowController hosts it, on a red
    /// backdrop, reading its settings from a store of its own (every xctest
    /// process on the Mac shares UserDefaults.standard).
    @MainActor
    struct IsolatedPanel {
        let state: AppState
        let host: NSHostingView<AnyView>
        let window: NSWindow
        let store: UserDefaults
        let suiteName = "SessionCardEquatableTests.\(UUID().uuidString)"
        let height: CGFloat = 510

        init(sessions count: Int) throws {
            let state = AppState()
            for index in 0..<count {
                var s = SessionSnapshot(startTime: Date().addingTimeInterval(-600 - Double(index) * 60))
                s.source = "claude"
                s.cwd = "/Users/dev/code/project-\(index)"
                s.status = .running
                s.currentTool = "Edit"
                s.toolDescription = "src/components/Dashboard\(index).tsx"
                s.addRecentMessage(ChatMessage(isUser: true, text: "Add filters to the dashboard page"))
                s.addRecentMessage(ChatMessage(isUser: false, text: "Adding a date-range filter bar."))
                state.sessions["s\(index)"] = s
            }
            state.activeSessionId = "s0"
            state.refreshDerivedState()
            try self.init(state: state)
        }

        init(state: AppState) throws {
            self.state = state
            state.surface = .sessionList
            store = try XCTUnwrap(UserDefaults(suiteName: suiteName))
            // Tests without a synthetic usage snapshot must not depend on the
            // host machine's ~/.claude scan finishing between live and fresh renders.
            if state.claudeUsage == nil {
                store.set(false, forKey: SettingsKey.showUsageStats)
            }
            let view = NotchPanelView(appState: state, hasNotch: true, notchHeight: 32, notchW: 185, screenWidth: 1512)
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

        func close() {
            window.orderOut(nil)
            window.contentView = nil
            store.removePersistentDomain(forName: suiteName)
        }

        func settle() {
            for _ in 0..<6 {
                host.layoutSubtreeIfNeeded()
                RunLoop.main.run(until: Date().addingTimeInterval(0.08))
            }
        }

        /// The collapsed bar: the window's top rows.
        func barPixels() throws -> Data {
            let rect = NSRect(x: 0, y: host.isFlipped ? 0 : host.bounds.height - 40, width: host.bounds.width, height: 40)
            let rep = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: rect))
            host.cacheDisplay(in: rect, to: rep)
            return try XCTUnwrap(rep.representation(using: .png, properties: [:]))
        }

        func pixels() throws -> Data {
            let rep = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
            host.cacheDisplay(in: host.bounds, to: rep)
            return Data(bytes: try XCTUnwrap(rep.bitmapData), count: rep.bytesPerRow * rep.pixelsHigh)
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
}
