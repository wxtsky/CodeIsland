import Observation
import XCTest
import CodeIslandCore
@testable import CodeIsland

/// With many agents at work some session updates many times a second. The
/// open list follows each session through its own row, and what the panel
/// arranges the cards by through values that change only when the
/// arrangement does, so one session's update redraws one card.
@MainActor
final class AppStateSessionRowsTests: XCTestCase {
    private final class Notified: @unchecked Sendable {
        var names: [String] = []
    }

    private func workingSessions(_ count: Int) -> AppState {
        let state = AppState()
        let start = Date().addingTimeInterval(-600)
        for index in 0..<count {
            var session = SessionSnapshot(startTime: start.addingTimeInterval(Double(index) * 10))
            session.source = index.isMultiple(of: 2) ? "claude" : "codex"
            session.cwd = "/Users/dev/project-\(index)"
            session.status = .running
            session.currentTool = "Read"
            session.toolDescription = "Sources/File\(index).swift"
            state.sessions["s\(index)"] = session
        }
        state.refreshDerivedState()
        return state
    }

    private func observe(_ name: String, _ notified: Notified, _ read: @escaping () -> Void) {
        withObservationTracking(read) { notified.names.append(name) }
    }

    func testAToolUpdateReachesOnlyItsOwnSessionsRow() throws {
        let state = workingSessions(6)
        let notified = Notified()
        for index in 0..<6 {
            let row = try XCTUnwrap(state.sessionRow(for: "s\(index)"))
            observe("row s\(index)", notified) { _ = row.snapshot }
        }
        observe("list", notified) { _ = state.liveSessionOrder; _ = state.sessionListEntries }
        observe("chrome", notified) {
            _ = state.hasSessions
            _ = state.sessionCount
            _ = state.hasRemovableIdleSessions
        }

        // In place, as hooks update a card.
        state.sessions["s2"]?.toolDescription = "Sources/Other.swift"

        XCTAssertEqual(notified.names, ["row s2"])
        XCTAssertEqual(state.sessionRow(for: "s2")?.snapshot.toolDescription, "Sources/Other.swift")
    }

    func testAnUpdateThatChangesNothingReachesNoRow() throws {
        let state = workingSessions(3)
        let notified = Notified()
        let row = try XCTUnwrap(state.sessionRow(for: "s1"))
        observe("row", notified) { _ = row.snapshot }
        observe("list", notified) { _ = state.liveSessionOrder; _ = state.sessionListEntries }

        state.sessions["s1"]?.toolDescription = "Sources/File1.swift"

        XCTAssertEqual(notified.names, [])
    }

    func testAStatusChangeRearrangesTheList() throws {
        let state = workingSessions(4)
        let notified = Notified()
        observe("list", notified) { _ = state.liveSessionOrder; _ = state.sessionListEntries }
        observe("chrome", notified) { _ = state.hasSessions; _ = state.sessionCount }

        state.sessions["s3"]?.status = .idle

        XCTAssertEqual(notified.names, ["list"])
        XCTAssertEqual(state.sessionListEntries["s3"]?.status, .idle)
        XCTAssertEqual(state.liveSessionOrder.all, state.sessionListOrder(desktopOnly: false))
        XCTAssertTrue(state.hasRemovableIdleSessions, "an idle card can be removed")
    }

    func testRowsComeAndGoWithTheirSessions() {
        let state = AppState()
        XCTAssertFalse(state.hasSessions)
        XCTAssertNil(state.sessionRow(for: "a"))

        state.sessions["a"] = SessionSnapshot()
        state.sessions["b"] = SessionSnapshot()
        XCTAssertTrue(state.hasSessions)
        XCTAssertEqual(state.sessionCount, 2)
        XCTAssertNotNil(state.sessionRow(for: "a"))
        XCTAssertEqual(Set(state.sessionListEntries.keys), ["a", "b"])

        state.sessions.removeValue(forKey: "a")
        XCTAssertNil(state.sessionRow(for: "a"))
        XCTAssertEqual(state.sessionCount, 1)
        XCTAssertEqual(state.liveSessionOrder.all, ["b"])

        state.sessions = [:]
        XCTAssertFalse(state.hasSessions)
        XCTAssertNil(state.sessionRow(for: "b"))
    }

    func testAQueuedApprovalMovesItsCardUp() async throws {
        let state = workingSessions(4)
        let last = try XCTUnwrap(state.liveSessionOrder.all.last)
        let raw: [String: Any] = [
            "hook_event_name": "PermissionRequest", "session_id": last,
            "tool_name": "Bash", "tool_input": ["command": "echo test"],
        ]
        let event = try XCTUnwrap(HookEvent(from: JSONSerialization.data(withJSONObject: raw)))
        let response = await startHookRequest { state.handlePermissionRequest(event, continuation: $0) }

        XCTAssertEqual(state.liveSessionOrder.all.first, last)
        XCTAssertEqual(state.liveSessionOrder.all, state.sessionListOrder(desktopOnly: false))
        XCTAssertEqual(state.liveSessionOrder.desktopOnly, state.sessionListOrder(desktopOnly: true))

        state.denyPermission(expectedSessionId: last)
        _ = try await awaitValue(of: response)
        XCTAssertEqual(state.liveSessionOrder.all, state.sessionListOrder(desktopOnly: false))
    }
}
