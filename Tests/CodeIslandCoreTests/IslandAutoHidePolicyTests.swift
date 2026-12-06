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
}
