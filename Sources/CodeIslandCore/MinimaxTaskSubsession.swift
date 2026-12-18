import Foundation

/// A MiniMax Code background task, which runs as a session of its own.
///
/// MiniMax hands Claude-format plugins one child's hooks under two session
/// ids: `SubagentStart` and `SubagentStop` carry the parent's, naming the
/// child as `agent_id`, while the child's tools, prompts, compactions and
/// any later Stop carry the child's own. Filed as they come, the child's
/// tools build a second card that its end never reaches, and since the
/// desktop app's process outlives every task, that card reads as running for
/// good. The parent's row (or its tombstone) names the child, so the rest of
/// the child's hooks go there too.
public enum MinimaxTaskSubsession {
    public static func link(in raw: [String: Any], context: SubsessionContext) -> SubsessionLink? {
        guard SessionSnapshot.normalizedSupportedSource(raw["_source"] as? String) == "minimax",
              let sessionId = SubsessionRouter.sessionId(in: raw) else { return nil }
        let childCardId = HookEvent.cardSessionId(forRawSessionId: sessionId, in: raw)
        let remoteHostId = SubsessionRouter.remoteHostId(in: raw)
        let host = context.cards.first { hostId, card in
            hostId != childCardId
                && card.source == "minimax"
                && SubsessionCards.isCard(hostId, onHost: remoteHostId)
                && (card.subagents[sessionId] != nil || card.hasClosedSubagentId(sessionId))
        }
        guard let host else { return nil }
        return SubsessionLink(
            kind: .minimaxTask,
            childCardId: childCardId,
            agentId: sessionId,
            parentCardId: host.key,
            agentType: host.value.subagents[sessionId]?.agentType,
            isProviderFolded: true,
            isFiledAsParentsOwn: true
        )
    }
}
