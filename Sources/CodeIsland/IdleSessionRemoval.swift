import Foundation
import CodeIslandCore

struct IdleSessionRemovalSelection: Equatable {
    let groups: [Set<String>]

    static let empty = IdleSessionRemovalSelection(groups: [])

    var sessionIDs: Set<String> {
        groups.reduce(into: Set<String>()) { $0.formUnion($1) }
    }

    var cardCount: Int { sessionIDs.count }
    var isEmpty: Bool { groups.isEmpty }
}

enum IdleSessionRemovalPolicy {
    /// The session and every subagent of it are idle — what a card itself
    /// must be for its group to be removed, requests aside.
    static func isIdleOnItsOwn(_ session: SessionSnapshot) -> Bool {
        session.status == .idle && !session.subagents.values.contains { $0.status != .idle }
    }

    static func selection(
        sessions: [String: SessionSnapshot],
        blockedSessionIDs: Set<String>
    ) -> IdleSessionRemovalSelection {
        // Treat parent links as an undirected graph so every connected family is evaluated as one
        // unit, including malformed cycles or children observed before their parent relationship settles.
        var adjacency = Dictionary(uniqueKeysWithValues: sessions.keys.map { ($0, Set<String>()) })
        for (id, session) in sessions {
            guard let parent = session.parentSessionId, sessions[parent] != nil else { continue }
            adjacency[id, default: []].insert(parent)
            adjacency[parent, default: []].insert(id)
        }

        var visited = Set<String>()
        var groups: [Set<String>] = []
        for root in sessions.keys.sorted() where !visited.contains(root) {
            var group = Set<String>()
            var pending = [root]
            visited.insert(root)
            while let id = pending.popLast() {
                group.insert(id)
                for neighbor in adjacency[id, default: []] where visited.insert(neighbor).inserted {
                    pending.append(neighbor)
                }
            }

            let removable = group.allSatisfy { id in
                guard let session = sessions[id] else { return false }
                return isIdleOnItsOwn(session) && !blockedSessionIDs.contains(id)
            }
            if removable { groups.append(group) }
        }

        groups.sort { ($0.min() ?? "") < ($1.min() ?? "") }
        return IdleSessionRemovalSelection(groups: groups)
    }
}

/// Passive snapshots may be stale and cannot undo an explicit removal. Runtime work and requests
/// are user-visible evidence that the conversation is active again and may restore its whole group.
enum RemovedSessionRevivalEvidence {
    case activeWork
    case blockingRequest
    case passive

    /// Hooks that start something are work: a turn, a tool, a subagent (Gemini's
    /// BeforeAgent included), a compaction. The rest trail a finished turn —
    /// Stop, the idle_prompt Notification a minute later, SessionEnd — or
    /// report on work an earlier hook started.
    static let workStartingHooks: Set<String> = [
        "SessionStart", "UserPromptSubmit", "PreToolUse", "SubagentStart", "PreCompact",
    ]

    /// What a hook that reaches `AppState.handleEvent` says about a removed card.
    /// A terminal permission prompt (`Notification(permission_prompt)`, or a
    /// PermissionRequest that only reports one) blocks the agent on the user
    /// like a queued request does, so it always surfaces.
    static func forHookEvent(_ event: HookEvent, normalizedEventName: String) -> Self {
        if workStartingHooks.contains(normalizedEventName) { return .activeWork }
        if AppState.displayOnlyWaitAsk(forHookEvent: event, normalizedEventName: normalizedEventName) != nil {
            return .blockingRequest
        }
        if normalizedEventName == "Notification", QuestionPayload.from(event: event) != nil {
            return .blockingRequest
        }
        return .passive
    }
}
