import XCTest
@testable import CodeIslandCore

final class IslandAutoHidePolicyTests: XCTestCase {
    private let now = Date(timeIntervalSinceReferenceDate: 10_000)

    private func session(_ status: AgentStatus, idleFor seconds: TimeInterval = 0) -> SessionSnapshot {
        var snapshot = SessionSnapshot(startTime: now.addingTimeInterval(-86_400))
        snapshot.status = status
        snapshot.lastActivity = now.addingTimeInterval(-seconds)
        return snapshot
    }

    private func hides(_ scope: AutoHideScope, minutes: Int = 0, _ sessions: [SessionSnapshot]) -> Bool {
        IslandAutoHidePolicy.shouldHide(scope: scope, idleTimeoutMinutes: minutes, sessions: sessions, now: now)
    }

    func testNoSessionsAlwaysHides() {
        XCTAssertTrue(hides(.activeOnly, []))
        XCTAssertTrue(hides(.anySession, []))
        XCTAssertTrue(hides(.anySession, minutes: 10, []))
    }

    func testActiveOnlyHidesIdleSessions() {
        XCTAssertTrue(hides(.activeOnly, [session(.idle)]))
        XCTAssertTrue(hides(.activeOnly, [session(.idle), session(.idle)]))
    }

    func testAnySessionKeepsIdleSessionsVisible() {
        XCTAssertFalse(hides(.anySession, [session(.idle)]))
        XCTAssertFalse(hides(.anySession, [session(.idle, idleFor: 7 * 86_400)]))
    }

    func testAnythingNotIdleKeepsTheIslandUpInEveryScope() {
        for status in [AgentStatus.processing, .running, .waitingApproval, .waitingQuestion] {
            XCTAssertFalse(hides(.activeOnly, [session(.idle), session(status)]), "\(status)")
            XCTAssertFalse(hides(.anySession, minutes: 5, [session(.idle, idleFor: 3_600), session(status)]), "\(status)")
        }
    }

    func testIdleTimeoutHidesOnlyOnceEverySessionHasBeenIdleLongEnough() {
        // 10 minute timeout.
        XCTAssertFalse(hides(.anySession, minutes: 10, [session(.idle, idleFor: 9 * 60)]))
        XCTAssertTrue(hides(.anySession, minutes: 10, [session(.idle, idleFor: 10 * 60)]))
        XCTAssertTrue(hides(.anySession, minutes: 10, [session(.idle, idleFor: 11 * 60)]))
        // One recently idle session is enough to keep it up.
        XCTAssertFalse(hides(.anySession, minutes: 10, [session(.idle, idleFor: 3_600), session(.idle, idleFor: 60)]))
    }

    func testIdleTimeoutIsIgnoredByActiveOnly() {
        XCTAssertTrue(hides(.activeOnly, minutes: 60, [session(.idle, idleFor: 1)]))
    }

    func testNonPositiveTimeoutMeansUntilTheSessionEnds() {
        XCTAssertFalse(hides(.anySession, minutes: 0, [session(.idle, idleFor: 86_400)]))
        XCTAssertFalse(hides(.anySession, minutes: -5, [session(.idle, idleFor: 86_400)]))
    }

    func testDeadlineIsLatestActivityPlusTimeout() throws {
        let sessions = [session(.idle, idleFor: 600), session(.idle, idleFor: 120)]
        let deadline = try XCTUnwrap(IslandAutoHidePolicy.idleDeadline(idleTimeoutMinutes: 10, sessions: sessions))
        XCTAssertEqual(deadline, now.addingTimeInterval(-120 + 600))
    }

    func testNoDeadlineWhenNoTimerApplies() {
        XCTAssertNil(IslandAutoHidePolicy.idleDeadline(idleTimeoutMinutes: 0, sessions: [session(.idle)]))
        XCTAssertNil(IslandAutoHidePolicy.idleDeadline(idleTimeoutMinutes: 10, sessions: [SessionSnapshot]()))
        XCTAssertNil(IslandAutoHidePolicy.idleDeadline(idleTimeoutMinutes: 10, sessions: [session(.idle), session(.running)]))
    }

    func testScopeParsingFallsBackToTheOldBehaviour() {
        XCTAssertEqual(AutoHideScope(stored: nil), .activeOnly)
        XCTAssertEqual(AutoHideScope(stored: "nonsense"), .activeOnly)
        XCTAssertEqual(AutoHideScope(stored: "anySession"), .anySession)
        XCTAssertEqual(AutoHideScope(stored: AutoHideScope.default.rawValue), .activeOnly)
    }

    // MARK: - The idle clock is idle-entry time, not lastActivity

    /// Cleanup settles a silent session to idle without touching `lastActivity`,
    /// so a session whose last hook came 6 minutes ago has only just gone idle.
    func testASessionSettledToIdleByCleanupStartsItsTimeoutThen() throws {
        var settled = session(.running, idleFor: 6 * 60)   // last hook 6 min ago
        let before = Date()
        settled.status = .idle                              // what cleanupIdleSessions does
        let after = Date()

        let since = try XCTUnwrap(settled.idleSince)
        XCTAssertTrue(since >= before && since <= after)
        XCTAssertFalse(
            IslandAutoHidePolicy.shouldHide(
                scope: .anySession, idleTimeoutMinutes: 5, sessions: [settled], now: after),
            "a 5 minute timeout must not hide the island the moment cleanup settles a session")
        XCTAssertTrue(
            IslandAutoHidePolicy.shouldHide(
                scope: .anySession, idleTimeoutMinutes: 5, sessions: [settled],
                now: after.addingTimeInterval(5 * 60 + 1)))
    }

    /// An `idle_prompt` Notification re-sets idle and bumps `lastActivity`
    /// while nothing is happening; it must not push the deadline out.
    func testAnIdlePromptDoesNotPostponeHiding() throws {
        var idle = session(.idle)
        idle.idleSince = now.addingTimeInterval(-9 * 60)    // went idle 9 min ago
        idle.lastActivity = now                             // idle_prompt just bumped it
        idle.status = .idle                                 // ... and re-asserted idle

        XCTAssertEqual(idle.idleSince, now.addingTimeInterval(-9 * 60), "idle -> idle keeps the clock")
        XCTAssertFalse(hides(.anySession, minutes: 10, [idle]))
        let deadline = try XCTUnwrap(IslandAutoHidePolicy.idleDeadline(idleTimeoutMinutes: 10, sessions: [idle]))
        XCTAssertEqual(deadline, now.addingTimeInterval(60), "deadline counts from going idle, not from the notification")
        XCTAssertTrue(
            IslandAutoHidePolicy.shouldHide(
                scope: .anySession, idleTimeoutMinutes: 10, sessions: [idle],
                now: now.addingTimeInterval(61)))
    }

    func testIdleSinceFollowsTheStatus() throws {
        var s = session(.idle)
        XCTAssertNil(s.idleSince, "idle since creation has no entry time; lastActivity stands in")

        s.status = .running
        XCTAssertNil(s.idleSince)
        s.status = .waitingApproval      // active -> active: still nothing
        XCTAssertNil(s.idleSince)

        let before = Date()
        s.status = .idle
        let first = try XCTUnwrap(s.idleSince)
        XCTAssertGreaterThanOrEqual(first, before)

        s.status = .idle
        XCTAssertEqual(s.idleSince, first)
        s.status = .processing
        XCTAssertNil(s.idleSince, "work resuming clears it")
    }

    func testTheNewestIdleEntryDecidesTheDeadline() throws {
        var older = session(.idle); older.idleSince = now.addingTimeInterval(-600)
        var newer = session(.idle); newer.idleSince = now.addingTimeInterval(-60)
        let deadline = try XCTUnwrap(IslandAutoHidePolicy.idleDeadline(idleTimeoutMinutes: 10, sessions: [older, newer]))
        XCTAssertEqual(deadline, now.addingTimeInterval(-60 + 600))
    }

    func testIdlePromptAfterSessionStartDoesNotPostponeHiding() throws {
        var sessions: [String: SessionSnapshot] = [:]
        let startEvent = try XCTUnwrap(HookEvent(json: [
            "hook_event_name": "SessionStart",
            "session_id": "fresh-idle",
            "_source": "claude",
            "cwd": "/tmp/project",
        ]))
        _ = reduceHookEvent(sessions: &sessions, event: startEvent, maxHistory: 20)
        let createdAt = Date().addingTimeInterval(-9 * 60)
        sessions["fresh-idle"]?.lastActivity = createdAt

        let idlePrompt = try XCTUnwrap(HookEvent(json: [
            "hook_event_name": "Notification",
            "notification_type": "idle_prompt",
            "session_id": "fresh-idle",
            "_source": "claude",
        ]))
        _ = reduceHookEvent(sessions: &sessions, event: idlePrompt, maxHistory: 20)

        let card = try XCTUnwrap(sessions["fresh-idle"])
        XCTAssertEqual(card.status, .idle)
        XCTAssertEqual(card.idleSince, createdAt, "idle_prompt must lock the original idle start before bumping lastActivity")
        XCTAssertGreaterThan(card.lastActivity, createdAt)
    }
}
