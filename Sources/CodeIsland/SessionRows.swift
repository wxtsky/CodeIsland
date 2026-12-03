import Observation
import CodeIslandCore

/// One session, observed on its own. A view that reads its session from here
/// redraws when that session changes; read from `AppState.sessions`, it
/// redrew on every update of every session — with a dozen agents at work,
/// many times a second, the whole open list while it was being scrolled.
@MainActor
@Observable
final class SessionRow {
    /// Written by `AppState` when `sessions` changes.
    var snapshot: SessionSnapshot

    init(_ snapshot: SessionSnapshot) {
        self.snapshot = snapshot
    }
}

/// The open session list's live order (`AppState.sessionListOrder`), kept
/// apart from the sessions so the list redraws when a card moves, not when
/// one of them updates.
struct LiveSessionOrder: Equatable {
    var all: [String] = []
    /// With "Only list Claude Desktop sessions" on.
    var desktopOnly: [String] = []
}

/// What a card's place in a status or agent section, its compact column and
/// the remove-idle button go by. It changes when a session changes state or
/// is renamed, not when its tool or reply does.
struct SessionListEntry: Equatable {
    let status: AgentStatus
    let source: String
    /// The card's headline with the project name shown, and without it.
    let projectHeadline: String
    let titleHeadline: String
    /// What else decides whether the card can be removed as idle
    /// (`IdleSessionRemovalPolicy`) and whether "Only list Claude Desktop
    /// sessions" lists it (`SessionListOrdering.isShown`).
    let parentSessionId: String?
    let isIdleOnItsOwn: Bool
    let isListedOnDesktop: Bool

    init(_ session: SessionSnapshot) {
        status = session.status
        source = session.source
        projectHeadline = session.headline(showProjectName: true).text
        titleHeadline = session.headline(showProjectName: false).text
        parentSessionId = session.parentSessionId
        isIdleOnItsOwn = IdleSessionRemovalPolicy.isIdleOnItsOwn(session)
        isListedOnDesktop = SessionListOrdering.isListed(session, desktopOnly: true)
    }
}

/// Whether the header's remove-idle button has cards to take, with "Only
/// list Claude Desktop sessions" off and on: the switch is read where the
/// button is drawn, and flipping it changes nothing in `AppState`.
struct RemovableIdleSessions: Equatable {
    var inFullList = false
    var inDesktopList = false

    func any(desktopOnly: Bool) -> Bool {
        desktopOnly ? inDesktopList : inFullList
    }
}
