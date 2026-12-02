import Foundation

/// What the user asks CodeIsland to keep awake while an agent works.
public enum KeepAwakeMode: String, Sendable {
    case off
    case system
    case systemAndDisplay
}

public struct KeepAwakeActivity: Equatable, Sendable {
    public var keepsSystemAwake: Bool
    public var keepsDisplayAwake: Bool

    public static let none = KeepAwakeActivity(keepsSystemAwake: false, keepsDisplayAwake: false)

    public init(keepsSystemAwake: Bool, keepsDisplayAwake: Bool) {
        self.keepsSystemAwake = keepsSystemAwake
        self.keepsDisplayAwake = keepsDisplayAwake
    }
}

/// Decides when Mac idle sleep should be held off. "Working" means the agent is
/// thinking or executing a tool; waiting for the user is not work, even when a
/// question or approval card is on screen. Only an agent on this Mac counts.
public enum KeepAwakePolicy {
    public static func isWorking(_ status: AgentStatus) -> Bool {
        switch status {
        case .running, .processing: return true
        case .idle, .waitingApproval, .waitingQuestion: return false
        }
    }

    /// Whether an agent on this Mac is working. A remote session is never
    /// one: its agent runs on its own host, which this Mac's sleep does not
    /// stop, and its card is never settled here by a timeout — status there
    /// is whatever the host's hooks last said — so one whose agent died
    /// without a Stop, or a host that sends a prompt and nothing after it,
    /// held this Mac awake for as long as the tunnel lived.
    public static func isAgentWorking(sessions: [String: SessionSnapshot]) -> Bool {
        sessions.values.contains { session in
            !session.isRemote
                && (isWorking(session.status) || session.subagents.values.contains { isWorking($0.status) })
        }
    }

    public static func activity(isWorking: Bool, mode: KeepAwakeMode) -> KeepAwakeActivity {
        guard isWorking else { return .none }
        switch mode {
        case .off: return .none
        case .system: return KeepAwakeActivity(keepsSystemAwake: true, keepsDisplayAwake: false)
        case .systemAndDisplay: return KeepAwakeActivity(keepsSystemAwake: true, keepsDisplayAwake: true)
        }
    }
}
