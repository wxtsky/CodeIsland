import XCTest
@testable import CodeIsland

final class ScheduledPowerEventsTests: XCTestCase {
    private func withSchedule(_ text: String?, _ check: () -> Void) {
        let original = ScheduledPowerEvents.readSchedule
        defer { ScheduledPowerEvents.readSchedule = original }
        ScheduledPowerEvents.readSchedule = { text }
        check()
    }

    func testShutdownOrSleepEventIsDetected() {
        withSchedule("""
        Scheduled power events:
         [0]  wake at 11/27/2026 12:00:00 by 'com.apple.alarm'
         [1]  shutdown at 11/28/2026 02:00:00 by 'root'
        """) {
            XCTAssertTrue(ScheduledPowerEvents.hasShutdownOrSleep)
        }

        withSchedule("""
        Scheduled power events:
         [0]  sleep at 11/28/2026 01:00:00 by 'root'
        """) {
            XCTAssertTrue(ScheduledPowerEvents.hasShutdownOrSleep)
        }
    }

    func testWakeOnlyOrUnreadableScheduleIsNotAWarning() {
        withSchedule("""
        Scheduled power events:
         [0]  wake at 11/27/2026 12:00:00 by 'com.apple.alarm'
        """) {
            XCTAssertFalse(ScheduledPowerEvents.hasShutdownOrSleep)
        }
        withSchedule(nil) {
            XCTAssertFalse(ScheduledPowerEvents.hasShutdownOrSleep)
        }
    }
}
