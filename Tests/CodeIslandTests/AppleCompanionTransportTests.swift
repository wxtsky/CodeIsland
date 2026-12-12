import MultipeerConnectivity
import XCTest
import CodeIslandCore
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

    func testStopTransportReleasesLiveSessionAndAdvertiser() {
        let publisher = AppleCompanionPublisher()
        XCTAssertFalse(publisher.hasMultipeerTransport)

        let first = publisher.startTransport()
        XCTAssertTrue(publisher.hasMultipeerTransport)
        XCTAssertNotNil(first.session.delegate)
        XCTAssertNotNil(first.advertiser.delegate)

        publisher.stopTransport()
        XCTAssertFalse(publisher.hasMultipeerTransport)
        XCTAssertNil(first.session.delegate)
        XCTAssertNil(first.advertiser.delegate)
    }

    func testStaleDelegateCallbacksFromTornDownTransportAreIgnored() async throws {
        let publisher = AppleCompanionPublisher()
        let stale = publisher.startTransport()
        publisher.stopTransport()

        var focused: [MascotID] = []
        publisher.onFocusRequest = { focused.append($0) }

        let remotePeer = MCPeerID(displayName: "Test iPhone")
        let inviteExp = expectation(description: "stale invitation declined")
        var accepted: Bool?
        var handedSession: MCSession?
        publisher.advertiser(
            stale.advertiser,
            didReceiveInvitationFromPeer: remotePeer,
            withContext: nil
        ) { allow, session in
            accepted = allow
            handedSession = session
            inviteExp.fulfill()
        }
        await fulfillment(of: [inviteExp], timeout: 2)
        XCTAssertEqual(accepted, false)
        XCTAssertNil(handedSession)

        // Late error and late command from the torn-down transport must not mutate state.
        publisher.advertiser(
            stale.advertiser,
            didNotStartAdvertisingPeer: NSError(domain: "test", code: 1)
        )
        let focusPayload = try JSONEncoder().encode(
            AppleCompanionCommandPayload(type: .focus, source: "claude")
        )
        publisher.session(stale.session, didReceive: focusPayload, fromPeer: remotePeer)
        try await Task.sleep(nanoseconds: 50_000_000)

        XCTAssertNil(publisher.lastError)
        XCTAssertTrue(focused.isEmpty)
    }
}
