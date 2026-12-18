import Foundation
import CodeIslandCore

/// One `SessionTitleStore` lookup: the provider's own session id, the cwd
/// a Claude transcript sits under (or the transcript path its hooks sent),
/// and the Claude app's own id for a Code-tab session.
struct ProviderTitleLookup: Sendable {
    let sessionId: String
    let provider: String
    let cwd: String?
    var transcriptPath: String? = nil
    var claudeDesktopSessionId: String? = nil
}

/// The reads AppState makes of an agent's own store for a card it already
/// shows: its provider title, its model, whether a native app finished its
/// turn, Cursor's YOLO setting, where Antigravity's open tool calls stand.
/// Each reads a file or a database, and hooks and the cleanup tick ask for
/// them, so AppState runs them off the main actor. `live` reads the machine;
/// a test process reads nothing (`inert`) unless a test installs readers
/// (`AppState.storeReaders`).
struct SessionStoreReaders: Sendable {
    /// The card's title in its provider's store (Codex's thread index, the
    /// Claude app's Code tab title, a Claude transcript's custom / AI title).
    var title: @Sendable (_ lookup: ProviderTitleLookup) -> ResolvedSessionTitle?
    /// The model the card's transcript or session store records.
    var model: @Sendable (_ sessionId: String, _ session: SessionSnapshot) -> String?
    /// When a native app's card last finished a turn, by its transcript.
    var nativeAppFinishedTurn: @Sendable (_ sessionId: String, _ session: SessionSnapshot) -> Date?
    /// Which of these MiniMax Code sessions have no turn running.
    var minimaxEndedSessions: @Sendable (_ sessionIds: Set<String>) -> Set<String>
    /// Whether Cursor's settings turn YOLO mode on.
    var cursorYoloMode: @Sendable () -> Bool
    /// The status of some steps of a Google Antigravity conversation, by its
    /// conversation database.
    var antigravitySteps: @Sendable (_ databasePath: String, _ steps: Set<Int>) -> AntigravityToolCallStore.Steps?
    /// What a read of that database depends on, from its files' metadata
    /// alone: an unchanged stamp is an unchanged answer.
    var antigravityStoreStamp: @Sendable (_ databasePath: String) -> AntigravityStepReader.Stamp?

    static let live = SessionStoreReaders(
        title: {
            SessionTitleStore.title(
                for: $0.sessionId, provider: $0.provider, cwd: $0.cwd, transcriptPath: $0.transcriptPath,
                claudeDesktopSessionId: $0.claudeDesktopSessionId)
        },
        model: { SessionDiscovery.readModelForSession(sessionId: $0, session: $1) },
        nativeAppFinishedTurn: { SessionDiscovery.nativeAppFinishedTurnTimestamp(sessionId: $0, session: $1) },
        minimaxEndedSessions: { MinimaxTurnStore.endedSessions(among: $0) },
        cursorYoloMode: { CursorDiscovery.detectCursorYoloMode() },
        antigravitySteps: { AntigravityStepReader.read(databasePath: $0, steps: $1) },
        antigravityStoreStamp: { AntigravityStepReader.stamp(databasePath: $0) }
    )

    /// Finds nothing: no title, no model, no turn end, YOLO off, no steps,
    /// no stamp.
    static let inert = SessionStoreReaders(
        title: { _ in nil },
        model: { _, _ in nil },
        nativeAppFinishedTurn: { _, _ in nil },
        minimaxEndedSessions: { _ in [] },
        cursorYoloMode: { false },
        antigravitySteps: { _, _ in nil },
        antigravityStoreStamp: { _ in nil }
    )

    /// `inert` in a test process, `live` otherwise.
    static var current: SessionStoreReaders { RuntimeEnvironment.isRunningTests ? .inert : .live }
}
