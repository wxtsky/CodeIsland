import XCTest
@testable import CodeIsland

/// iPhone Buddy is off by default, and a Multipeer session runs threads of its
/// own from the moment it exists: none may exist until Buddy is turned on.
@MainActor
final class AppleCompanionTransportTests: XCTestCase {
    func testDisabledBuddyHoldsNoMultipeerTransport() {
        let publisher = AppleCompanionPublisher.shared
        XCTAssertFalse(publisher.hasMultipeerTransport, "the Multipeer session was built before Buddy was turned on")

        publisher.configure(enabled: false, heartbeatSeconds: SettingsDefaults.appleCompanionHeartbeatSeconds)
        XCTAssertFalse(publisher.hasMultipeerTransport, "turning Buddy off left a Multipeer session behind")
    }
}
