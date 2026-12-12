import Foundation

/// Which sessions keep the island on screen while "Auto-hide When No Active
/// Session" is on.
public enum AutoHideScope: String, CaseIterable, Sendable {
    /// Hide as soon as no agent is working or waiting on the user, even if
    /// idle sessions are still open. The behaviour before this setting existed.
    case activeOnly
    /// Idle sessions keep the island visible. It hides once no session is
    /// left (the session ended, or cleanup removed it) or, if an idle timeout
    /// is set, once every session has been idle that long.
    case anySession

    public static let `default`: AutoHideScope = .activeOnly

    /// Tolerates a missing or unknown stored value.
    public init(stored: String?) {
        self = stored.flatMap(AutoHideScope.init(rawValue:)) ?? .default
    }
}

/// Decides when "Auto-hide When No Active Session" takes the island off screen.
/// Pure, so the rules can be tested without a window.
public enum IslandAutoHidePolicy {
    /// The idle timeouts offered in Settings, in minutes. 0 means no timeout:
    /// idle sessions keep the island until they end.
    public static let idleTimeoutChoices = [0, 5, 10, 30, 60]

    /// Whether the island should be hidden. The caller applies this only when
    /// the master toggle is on.
    ///
    /// - Parameters:
    ///   - idleTimeoutMinutes: used by `.anySession` only; values <= 0 mean none.
    public static func shouldHide(
        scope: AutoHideScope,
        idleTimeoutMinutes: Int,
        sessions: some Collection<SessionSnapshot>,
        now: Date
    ) -> Bool {
        if sessions.isEmpty { return true }
        if sessions.contains(where: { $0.status != .idle }) { return false }
        switch scope {
        case .activeOnly:
            return true
        case .anySession:
            guard let deadline = idleDeadline(
                idleTimeoutMinutes: idleTimeoutMinutes, sessions: sessions
            ) else { return false }
            return deadline <= now
        }
    }

    /// When an island that is showing only idle sessions must hide, so the
    /// caller can schedule one re-check. Nil when no timer applies: no timeout,
    /// no sessions, or something is still working.
    public static func idleDeadline(
        idleTimeoutMinutes: Int,
        sessions: some Collection<SessionSnapshot>
    ) -> Date? {
        guard idleTimeoutMinutes > 0,
              !sessions.isEmpty,
              !sessions.contains(where: { $0.status != .idle }),
              let latest = sessions.map(Self.idleStart(of:)).max() else { return nil }
        return latest.addingTimeInterval(TimeInterval(idleTimeoutMinutes) * 60)
    }

    /// When an idle session went idle. `lastActivity` is no stand-in: every hook
    /// bumps it, an `idle_prompt` Notification included (which would postpone
    /// hiding while nothing is happening), and a session settled to idle by
    /// cleanup keeps the stale value from before its silence (which would hide
    /// the island the moment it settles).
    static func idleStart(of session: SessionSnapshot) -> Date {
        session.idleSince ?? session.lastActivity
    }
}
