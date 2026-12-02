import AppKit
import SwiftUI
import XCTest
@testable import CodeIsland
import CodeIslandCore

/// Every expanded surface has to fit the panel window: what doesn't is cut
/// off by the window's bottom edge, out of reach. Rendered offscreen on a red
/// backdrop (PanelHost) so the panel's bottom edge can be read from pixels.
@MainActor
final class PanelFitLayoutTests: XCTestCase {
    private var sandbox: DefaultsSandbox?

    override func setUp() {
        super.setUp()
        _ = NSApplication.shared
        sandbox = DefaultsSandbox(keys: DefaultsSandbox.allSettingsKeys)
        MascotAnimationGate.shared.setPanelVisible(false)
    }

    override func tearDown() {
        MascotAnimationGate.shared.setPanelVisible(true)
        sandbox?.restore()
        super.tearDown()
    }

    // MARK: - Session list

    func testListScrollsByHeightNotOnlyBySessionCount() {
        let budget = SessionListMetrics.scrollHeight(maxVisibleSessions: 5)
        XCTAssertEqual(budget, 450)
        XCTAssertFalse(SessionListMetrics.needsScroll(isCompletionCard: false, sessionCount: 4, contentHeight: 300, maxVisibleSessions: 5))
        XCTAssertTrue(SessionListMetrics.needsScroll(isCompletionCard: false, sessionCount: 4, contentHeight: 620, maxVisibleSessions: 5))
        XCTAssertTrue(SessionListMetrics.needsScroll(isCompletionCard: false, sessionCount: 6, contentHeight: 0, maxVisibleSessions: 5))
        // The completion card sizes its own reply instead.
        XCTAssertFalse(SessionListMetrics.needsScroll(isCompletionCard: true, sessionCount: 6, contentHeight: 900, maxVisibleSessions: 5))
    }

    func testTheListDecidesTheSameOnTheHeightItIsHanded() {
        // The list hears of its cards' height only up to the budget, so a
        // card growing in a list that scrolls anyway redraws nothing else.
        for maxVisible in [1, 3, 5, 99] {
            for density in [SessionListDensity.comfortable, .compact] {
                for room in [CGFloat.infinity, 800, 300, 120] {
                    for count in [1, 4, 12] {
                        for height in stride(from: CGFloat(0), through: 1_400, by: 7.5) {
                            func decides(_ contentHeight: CGFloat) -> Bool {
                                SessionListMetrics.needsScroll(
                                    isCompletionCard: false, sessionCount: count, contentHeight: contentHeight,
                                    maxVisibleSessions: maxVisible, density: density, room: room
                                )
                            }
                            let counted = SessionListMetrics.countedContentHeight(height, maxVisibleSessions: maxVisible)
                            XCTAssertEqual(decides(counted), decides(height), "\(height)pt, \(maxVisible) visible, room \(room)")
                        }
                    }
                }
            }
        }
    }

    func testTheListDecidesTheSameAfterItsBudgetChanges() {
        // The list redraws over a height counted against the budget when it
        // was measured; "Max visible sessions" changed since must not make a
        // list that runs past the new budget stop scrolling (or the reverse).
        let heights: [CGFloat] = [0, 120, 271, 300, 451, 520, 900]
        for first in heights {
            for second in heights {
                for (before, after) in [(3, 5), (5, 3), (3, 99), (99, 3), (5, 5)] {
                    // What the measurement handler keeps (SessionListView).
                    var counted = SessionListMetrics.countedContentHeight(first, maxVisibleSessions: before)
                    let measured = second
                    let recounted = SessionListMetrics.countedContentHeight(second, maxVisibleSessions: before)
                    if recounted != counted { counted = recounted }
                    for room in [CGFloat.infinity, 440] {
                        func decides(_ contentHeight: CGFloat) -> Bool {
                            SessionListMetrics.needsScroll(
                                isCompletionCard: false, sessionCount: 4, contentHeight: contentHeight,
                                maxVisibleSessions: after, density: .compact, room: room
                            )
                        }
                        let deciding = SessionListMetrics.decidingContentHeight(
                            measured: measured, counted: counted, maxVisibleSessions: after
                        )
                        XCTAssertEqual(decides(deciding), decides(measured),
                                       "\(first)→\(second)pt, \(before)→\(after) visible, room \(room)")
                    }
                }
            }
        }
    }

    func testFewTallSessionsStayInsideTheWindow() throws {
        // Four sessions — under the five the window is sized for — but with
        // a task list, an approval row and a recap they ran ~150pt past the
        // 510pt window, footer and all.
        let state = try tallSessions(count: 4)
        defer { state.release() }
        let panel = try PanelHost(state.state, notchHeight: 32)
        defer { panel.close() }
        panel.settle()
        XCTAssertGreaterThan(try panel.gapUnderPanel(), 0, "the session list runs off the bottom of the window")
    }

    func testTallSessionsAtALargeFontStayInsideTheWindow() throws {
        UserDefaults.standard.set(16, forKey: SettingsKey.contentFontSize)
        let state = try tallSessions(count: 4)
        defer { state.release() }
        let panel = try PanelHost(state.state, notchHeight: 37)
        defer { panel.close() }
        panel.settle()
        XCTAssertGreaterThan(try panel.gapUnderPanel(), 0, "the session list runs off the bottom of the window")
    }

    func testBudgetCountsForNoMoreThanTheWindowsRoom() {
        // "Unlimited" budgets 99 cards (8,910pt); the window had 800pt.
        XCTAssertTrue(SessionListMetrics.needsScroll(isCompletionCard: false, sessionCount: 12, contentHeight: 1_070, maxVisibleSessions: 99, room: 800))
        XCTAssertFalse(SessionListMetrics.needsScroll(isCompletionCard: false, sessionCount: 8, contentHeight: 760, maxVisibleSessions: 99, room: 800))
        XCTAssertTrue(SessionListMetrics.needsScroll(isCompletionCard: false, sessionCount: 30, contentHeight: 1_115, maxVisibleSessions: 99, density: .compact, room: 800))
        // The budget still counts where it is the smaller.
        XCTAssertTrue(SessionListMetrics.needsScroll(isCompletionCard: false, sessionCount: 4, contentHeight: 620, maxVisibleSessions: 5, room: 800))
    }

    func testUnlimitedListScrollsInsideAShortScreen() throws {
        // "Unlimited" budgets 99 cards and the window stops at the bottom of
        // the screen: with 875pt under the menu bar (a 13" display at
        // 1440×900), twelve cards ran past the window, footer and all, and
        // the list never scrolled to reach them.
        let panel = try shortScreenPanel(sessions: 12, height: 875, maxVisibleSessions: 99)
        defer { panel.close() }
        try assertListScrollsInsideTheWindow(panel)

        // On a taller display every card fits again, and the list stops
        // scrolling rather than keep a scroll area the window's height.
        panel.window.setContentSize(NSSize(width: 620, height: 1400))
        panel.settle()
        XCTAssertNil(panel.scrollView(), "the list still scrolls with room for every card")
    }

    func testLargeSettingScrollsInsideAShortScreen() throws {
        // Ten cards budget 900pt; with 775pt under the menu bar (1280×800),
        // nine of them ran past the window.
        let panel = try shortScreenPanel(sessions: 9, height: 775, maxVisibleSessions: 10)
        defer { panel.close() }
        try assertListScrollsInsideTheWindow(panel)
    }

    func testCompactUnlimitedListScrollsInsideAShortScreen() throws {
        let panel = try shortScreenPanel(sessions: 30, height: 875, maxVisibleSessions: 99, density: .compact)
        defer { panel.close() }
        try assertListScrollsInsideTheWindow(panel)
    }

    // MARK: - Question card

    func testQuestionWithManyOptionsKeepsItsButtonsInsideTheWindow() async throws {
        // Ten options with descriptions used to push option 10, "Other" and
        // the Dismiss / Skip row past the bottom of the 510pt window.
        let state = AppState()
        var s = SessionSnapshot()
        s.source = "claude"
        s.cwd = "/Users/dev/code/web-app"
        s.status = .waitingQuestion
        state.sessions = ["q": s]
        state.activeSessionId = "q"
        let regions = (1...10).map { ("region-\($0)", Optional("Latency to the team: medium")) }
        let release = try await DemoRequests.enqueueQuestion(state, sessionId: "q", cwd: "/Users/dev/code/web-app", items: [
            ("Which region should the staging stack deploy to?", "Region", regions, false),
        ])
        defer { release() }
        state.refreshDerivedState()
        state.surface = .questionCard(sessionId: "q")
        let panel = try PanelHost(state, notchHeight: 32)
        defer { panel.close() }
        panel.settle()
        XCTAssertGreaterThan(try panel.gapUnderPanel(), 0, "the question card runs off the bottom of the window")
    }

    // MARK: - Approval card

    func testApprovalCardHeadsItselfWithTheSessionAsking() async throws {
        // With several sessions queued, the card said only "! Bash" — not
        // which project's command it was about to allow. It now opens with
        // the same context row as a question card (agent icon + project),
        // which only a card whose session is gone goes without.
        func cardHeight(sessionKnown: Bool) async throws -> CGFloat {
            let state = AppState()
            var s = SessionSnapshot()
            s.source = "codex"
            s.cwd = "/Users/dev/code/api-server"
            s.status = .waitingApproval
            if sessionKnown { state.sessions = ["c": s] }
            state.activeSessionId = "c"
            let release = await DemoRequests.enqueuePermission(state, event: try DemoRequests.hookEvent([
                "hook_event_name": "PermissionRequest", "session_id": "c", "cwd": "/Users/dev/code/api-server",
                "_source": "codex", "tool_name": "Bash", "tool_input": ["command": "cargo test"],
            ]))
            defer { release() }
            state.refreshDerivedState()
            state.surface = .approvalCard(sessionId: "c")
            let panel = try PanelHost(state, notchHeight: 32)
            defer { panel.close() }
            panel.settle()
            return panel.height - (try panel.gapUnderPanel())
        }
        let withRow = try await cardHeight(sessionKnown: true)
        let withoutRow = try await cardHeight(sessionKnown: false)
        XCTAssertGreaterThan(withRow - withoutRow, 14, "the approval card has no session context row")
    }

    // MARK: - Fixtures

    private struct Demo {
        let state: AppState
        let release: () -> Void
    }

    private func tallSessions(count: Int) throws -> Demo {
        let state = AppState()
        var usage = ClaudeUsageTotals()
        usage.outputTokens = 96_000
        state.claudeUsage = ClaudeUsageScanner.Snapshot(last5h: usage, today: usage, hourlyOutputTokens: [1, 2, 3], scannedAt: Date())
        for index in 0..<count {
            var s = SessionSnapshot(startTime: Date().addingTimeInterval(-600))
            s.source = "claude"
            s.cwd = "/Users/dev/code/project-\(index)"
            s.gitBranch = "feat/branch-\(index)"
            s.status = .running
            s.currentTool = "Edit"
            s.toolDescription = "src/components/Dashboard.tsx"
            s.lastUserPrompt = "Add filters to the dashboard page"
            s.addRecentMessage(ChatMessage(isUser: true, text: "Add filters to the dashboard page"))
            s.addRecentMessage(ChatMessage(isUser: false, text: "Adding a date-range and status filter bar above the orders table."))
            s.agentTasks = AgentTaskList(items: (1...5).map {
                AgentTaskItem(id: "t\($0)", title: "Task \($0)", status: $0 < 3 ? .completed : ($0 == 3 ? .inProgress : .pending))
            })
            state.sessions["s\(index)"] = s
        }
        state.activeSessionId = "s0"
        state.refreshDerivedState()
        state.surface = .sessionList
        return Demo(state: state, release: {})
    }

    /// The session list open in a window as short as `height`, the screen's
    /// room under the menu bar.
    private func shortScreenPanel(
        sessions: Int,
        height: CGFloat,
        maxVisibleSessions: Int,
        density: SessionListDensity = .comfortable
    ) throws -> RetainedPanelLifecycleTests.RealPanel {
        // In the panel's own store: other test runs write the shared defaults.
        let panel = try RetainedPanelLifecycleTests.RealPanel(sessions: sessions, notchHeight: 32, height: height, settings: [
            SettingsKey.maxVisibleSessions: maxVisibleSessions,
            SettingsKey.sessionListDensity: density.rawValue,
            SettingsKey.sessionGroupingMode: "all",
            SettingsKey.listOnlyClaudeDesktopSessions: false,
            SettingsKey.contentFontSize: SettingsDefaults.contentFontSize,
            SettingsKey.showUsageStats: true,
        ])
        panel.state.surface = .sessionList
        panel.settle()
        return panel
    }

    private func assertListScrollsInsideTheWindow(
        _ panel: RetainedPanelLifecycleTests.RealPanel,
        file: StaticString = #filePath,
        line: UInt = #line
    ) throws {
        let scroll = try XCTUnwrap(panel.scrollView(), "the list runs past the window without scrolling", file: file, line: line)
        let document = try XCTUnwrap(scroll.documentView, file: file, line: line)
        XCTAssertGreaterThan(document.frame.height, scroll.contentView.bounds.height + 10,
                             "the cards fit; the test proves nothing", file: file, line: line)
        XCTAssertGreaterThan(try panel.gapUnderPanel(), 0,
                             "the list and its footer run off the bottom of the window", file: file, line: line)
    }
}
