import Combine
import Foundation
import MultipeerConnectivity
import os
import CodeIslandCore

@MainActor
final class AppleCompanionPublisher: NSObject, ObservableObject {
    static let shared = AppleCompanionPublisher()

    private static let serviceType = "codeisland"
    private static let log = Logger(subsystem: "com.codeisland", category: "apple-companion")

    @Published private(set) var enabled = false
    @Published private(set) var advertising = false
    @Published private(set) var connectedPeerNames: [String] = []
    @Published private(set) var lastError: String?

    var bluetoothPoweredOn: Bool { bluetooth.poweredOn }
    var bluetoothAdvertising: Bool { bluetooth.advertising }
    var bluetoothSubscribed: Bool { bluetooth.hasSubscribers }

    /// The phone names the session its card was showing. Passing it on keeps a
    /// tap acting on what the user actually saw rather than on whatever reached
    /// the head of the queue in the meantime (#308/#310, still live on this
    /// path). Nil only when an older companion build sends no session id.
    var onControlCommand: ((BuddyControlCommand, String?) -> Void)?
    var onFocusRequest: ((MascotID) -> Void)?
    var onQuestionAnswer: ((String, String?) -> Void)?

    private weak var appState: AppState?
    private let peerID: MCPeerID
    /// Built only once iPhone Buddy is turned on, as the Bluetooth peripheral
    /// is, and released when it is turned off: a live MCSession keeps three
    /// threads of its own polling their sockets, peer or no peer, and Buddy
    /// is off by default.
    private var session: MCSession?
    private var advertiser: MCNearbyServiceAdvertiser?
    private var heartbeatTimer: Timer?
    private var sequence: UInt64 = 0
    private let bluetooth = AppleCompanionBluetoothPeripheral()

    private let encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }()

    private let decoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }()

    override init() {
        let hostName = Host.current().localizedName ?? "Mac"
        let displayName = "CodeIsland \(hostName)"
        self.peerID = MCPeerID(displayName: String(displayName.prefix(63)))
        super.init()
    }

    @discardableResult
    func startTransport() -> (session: MCSession, advertiser: MCNearbyServiceAdvertiser) {
        if let session, let advertiser { return (session, advertiser) }
        let session = MCSession(peer: peerID, securityIdentity: nil, encryptionPreference: .required)
        let advertiser = MCNearbyServiceAdvertiser(
            peer: peerID,
            discoveryInfo: ["protocol": "1"],
            serviceType: Self.serviceType
        )
        session.delegate = self
        advertiser.delegate = self
        self.session = session
        self.advertiser = advertiser
        return (session, advertiser)
    }

    func stopTransport() {
        advertiser?.delegate = nil
        advertiser?.stopAdvertisingPeer()
        session?.delegate = nil
        session?.disconnect()
        advertiser = nil
        session = nil
    }

    /// Internal so tests can check that a disabled Buddy holds no session.
    var hasMultipeerTransport: Bool { session != nil || advertiser != nil }

    func attach(_ appState: AppState) {
        self.appState = appState
    }

    func configure(enabled: Bool, heartbeatSeconds: Double) {
        self.enabled = enabled
        heartbeatTimer?.invalidate()
        heartbeatTimer = nil

        guard enabled else {
            stopTransport()
            bluetooth.configure(enabled: false)
            advertising = false
            connectedPeerNames = []
            return
        }

        lastError = nil
        startTransport().advertiser.startAdvertisingPeer()
        bluetooth.configure(enabled: true)
        advertising = true
        heartbeatTimer = Timer.scheduledTimer(withTimeInterval: max(1.0, heartbeatSeconds), repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.flush(reason: "heartbeat")
            }
        }
        flush(reason: "enabled")
    }

    func notifyDirty() {
        flush(reason: "change")
    }

    func reconnect() {
        guard enabled else { return }
        stopTransport()
        connectedPeerNames = []
        startTransport().advertiser.startAdvertisingPeer()
        advertising = true
        bluetooth.configure(enabled: true)
        flush(reason: "reconnect")
    }

    private func flush(reason: String) {
        guard enabled, let appState else { return }
        sequence &+= 1
        let payload = appState.appleCompanionStatePayload(sequence: sequence)

        bluetooth.publish(payload)

        guard let session, !session.connectedPeers.isEmpty else { return }
        do {
            let data = try encoder.encode(payload)
            try session.send(data, toPeers: session.connectedPeers, with: .reliable)
            Self.log.debug("push(\(reason)): seq=\(payload.sequence) source=\(payload.source) status=\(payload.status.rawValue) peers=\(session.connectedPeers.count)")
        } catch {
            lastError = error.localizedDescription
            Self.log.error("push failed: \(error.localizedDescription)")
        }
    }

    /// Internal so tests can check which commands are taken.
    func handleCommand(_ command: AppleCompanionCommandPayload) {
        guard !command.type.decidesForTheUser else {
            Self.log.notice("ignored \(command.type.rawValue, privacy: .public): iPhone Buddy can't answer requests until it pairs with this Mac")
            return
        }
        switch command.type {
        case .requestCurrentState:
            flush(reason: "requested")
        case .approveCurrentPermission:
            onControlCommand?(.approveCurrentPermission, command.sessionId)
        case .denyCurrentPermission:
            onControlCommand?(.denyCurrentPermission, command.sessionId)
        case .skipCurrentQuestion:
            onControlCommand?(.skipCurrentQuestion, command.sessionId)
        case .answerQuestion:
            if let answer = command.answer?.trimmingCharacters(in: .whitespacesAndNewlines),
               !answer.isEmpty {
                onQuestionAnswer?(answer, command.sessionId)
            }
        case .focus:
            onFocusRequest?(MascotID(sourceName: command.source) ?? .claude)
        }
    }

    private func refreshConnectedPeers() {
        connectedPeerNames = session?.connectedPeers.map(\.displayName).sorted() ?? []
    }
}

extension AppleCompanionPublisher: MCNearbyServiceAdvertiserDelegate {
    nonisolated func advertiser(
        _ advertiser: MCNearbyServiceAdvertiser,
        didReceiveInvitationFromPeer peerID: MCPeerID,
        withContext context: Data?,
        invitationHandler: @escaping (Bool, MCSession?) -> Void
    ) {
        Task { @MainActor in
            guard self.enabled, self.advertiser === advertiser, let session = self.session else {
                invitationHandler(false, nil)
                return
            }
            Self.log.info("accepted invitation from \(peerID.displayName)")
            invitationHandler(true, session)
        }
    }

    nonisolated func advertiser(_ advertiser: MCNearbyServiceAdvertiser, didNotStartAdvertisingPeer error: Error) {
        Task { @MainActor in
            guard self.enabled, self.advertiser === advertiser else { return }
            self.advertising = false
            self.lastError = error.localizedDescription
            Self.log.error("advertising failed: \(error.localizedDescription)")
        }
    }
}

extension AppleCompanionPublisher: MCSessionDelegate {
    nonisolated func session(_ session: MCSession, peer peerID: MCPeerID, didChange state: MCSessionState) {
        Task { @MainActor in
            guard self.enabled, self.session === session else { return }
            self.refreshConnectedPeers()
            if state == .connected {
                self.flush(reason: "peer-connected")
            }
        }
    }

    nonisolated func session(_ session: MCSession, didReceive data: Data, fromPeer peerID: MCPeerID) {
        Task { @MainActor in
            guard self.enabled, self.session === session else { return }
            do {
                let command = try self.decoder.decode(AppleCompanionCommandPayload.self, from: data)
                self.handleCommand(command)
            } catch {
                self.lastError = "Ignored command from \(peerID.displayName): \(error.localizedDescription)"
            }
        }
    }

    nonisolated func session(_ session: MCSession, didReceive stream: InputStream, withName streamName: String, fromPeer peerID: MCPeerID) {}

    nonisolated func session(
        _ session: MCSession,
        didStartReceivingResourceWithName resourceName: String,
        fromPeer peerID: MCPeerID,
        with progress: Progress
    ) {}

    nonisolated func session(
        _ session: MCSession,
        didFinishReceivingResourceWithName resourceName: String,
        fromPeer peerID: MCPeerID,
        at localURL: URL?,
        withError error: Error?
    ) {}
}
