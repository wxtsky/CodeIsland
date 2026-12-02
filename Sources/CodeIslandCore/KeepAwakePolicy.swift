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
/// question or approval card is on screen.
public enum KeepAwakePolicy {
    public static func isWorking(_ status: AgentStatus) -> Bool {
        switch status {
        case .running, .processing: return true
        case .idle, .waitingApproval, .waitingQuestion: return false
        }
    }

    public static func isAgentWorking(sessions: [String: SessionSnapshot]) -> Bool {
        sessions.values.contains { session in
            isWorking(session.status) || session.subagents.values.contains { isWorking($0.status) }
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
