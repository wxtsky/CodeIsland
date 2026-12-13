import Foundation
import CodeIslandCore

/// A tool call Google Antigravity's `PreToolUse` opened: what its card showed
/// for it.
struct AntigravityOpenToolCall: Equatable {
    var tool: String?
    var description: String?
}

/// The last read of a card's conversation store that landed: the store's
/// stamp before it, and the card it was read for.
struct AntigravityStoreRead: Equatable {
    var stamp: AntigravityStepReader.Stamp
    var lastActivity: Date
    var openSteps: Set<Int>
    var lastState: AntigravityToolCallStore.State
}

/// Google Antigravity's tool calls that no hook ever closes.
///
/// Antigravity raises its own permission prompt after `PreToolUse` and fires
/// nothing while it waits; a call the user declines or cancels there gets no
/// `PostToolUse` and its turn no `Stop` (`AntigravityToolCallStore`). The
/// card's process — the CLI back at its prompt, Antigravity.app — stays alive
/// and the card names a tool, so no timeout settles it.
///
/// For every call left open, the cleanup tick asks Antigravity's conversation
/// store where its step stands once the card has gone quiet. A call the user
/// is being asked about waits display-only (`DisplayOnlyWait`): the hook
/// cannot approve it (#339), so the card only says so. A call that was
/// declined or cancelled settles its card idle.
extension AppState {
    /// How long a card is left alone after its last hook before the store is
    /// asked: a `PostToolUse` is usually a moment behind its step ending.
    nonisolated static let antigravityToolCallSettleTime: TimeInterval = 3

    /// Keep the calls `PreToolUse` opened until a hook closes them.
    func noteAntigravityToolCall(
        _ event: HookEvent,
        normalizedEventName: String,
        sessionId: String,
        endedTurn: Bool = true,
        waitingOnBackgroundWork: Bool = false
    ) {
        switch normalizedEventName {
        case "PreToolUse":
            antigravityBackgroundPausedSessions.remove(sessionId)
            guard let step = Self.antigravityStepIndex(of: event),
                  let session = sessions[sessionId],
                  Self.isAntigravityCard(session) else { return }
            antigravityOpenToolCalls[sessionId, default: [:]][step] = AntigravityOpenToolCall(
                tool: event.activityLabel,
                description: event.toolDescription
            )
        case "PostToolUse", "PostToolUseFailure":
            antigravityBackgroundPausedSessions.remove(sessionId)
            guard let step = Self.antigravityStepIndex(of: event),
                  antigravityOpenToolCalls[sessionId]?.removeValue(forKey: step) != nil else { return }
            if antigravityOpenToolCalls[sessionId]?.isEmpty == true {
                antigravityOpenToolCalls.removeValue(forKey: sessionId)
                antigravityStoreReads.removeValue(forKey: sessionId)
            }
            if antigravityPromptSteps[sessionId] == step {
                antigravityPromptSteps.removeValue(forKey: sessionId)
            }
        case "SessionStart", "SessionEnd", "UserPromptSubmit":
            forgetAntigravityToolCalls(sessionId)
        case "Stop":
            if endedTurn {
                forgetAntigravityToolCalls(sessionId)
            } else {
                if waitingOnBackgroundWork {
                    antigravityBackgroundPausedSessions.insert(sessionId)
                }
                if sessions[sessionId]?.status == .running,
                   sessions[sessionId]?.currentTool == nil
                       || sessions[sessionId]?.currentTool == AntigravityHookContract.backgroundTaskLabel,
                   let openCall = antigravityOpenToolCalls[sessionId]?
                       .sorted(by: { $0.key > $1.key })
                       .first(where: { $0.value.tool != nil })?.value {
                    sessions[sessionId]?.currentTool = openCall.tool
                    sessions[sessionId]?.toolDescription = openCall.description
                }
            }
        default:
            break
        }
    }

    /// Whether Antigravity's prompt stays up through this hook: it is about
    /// another of the card's calls. Antigravity runs a planner step's calls
    /// side by side, so one's `PostToolUse` says nothing about a prompt for
    /// another — clearing the wait on it rang the prompt in a second time
    /// when the next read found it again.
    func antigravityPromptOutlives(_ event: HookEvent, normalizedEventName: String, sessionId: String) -> Bool {
        guard let prompt = antigravityPromptSteps[sessionId] else { return false }
        switch normalizedEventName {
        case "PreToolUse", "PostToolUse", "PostToolUseFailure":
            guard let step = Self.antigravityStepIndex(of: event) else { return false }
            return step != prompt
        case "Stop":
            return AntigravityHookContract.stopWaitsOnBackgroundWork(event)
        default:
            return false
        }
    }

    /// Cleanup-tick pass: ask the store about every quiet card with a call
    /// still open.
    func checkAntigravityOpenToolCalls(now: Date = Date()) {
        for (sessionId, openCalls) in antigravityOpenToolCalls {
            guard let session = sessions[sessionId], session.status != .idle, !openCalls.isEmpty else {
                // Settled some other way: its calls are nobody's business now.
                forgetAntigravityToolCalls(sessionId)
                continue
            }
            guard !session.isRemote,
                  now.timeIntervalSince(session.lastActivity) >= Self.antigravityToolCallSettleTime else { continue }
            checkAntigravityOpenToolCalls(sessionId: sessionId, session: session, openCalls: openCalls)
        }
    }

    /// Read the store off the main actor; what it says is applied when the
    /// read lands, if no hook reached the card in between.
    ///
    /// The tick asks every 3 s for as long as a call stays open — a prompt
    /// left up, a long build — so a store nothing was written to since the
    /// last read that landed, for a card no hook reached since, is not opened
    /// again: only its stamp is taken. It still says what that read said, and
    /// that has been applied.
    func checkAntigravityOpenToolCalls(
        sessionId: String,
        session: SessionSnapshot,
        openCalls: [Int: AntigravityOpenToolCall]
    ) {
        guard let databasePath = AntigravityToolCallStore.databasePath(
                transcriptPath: session.transcriptPath,
                conversationId: sessionId
              ),
              antigravityStepReadsInFlight.insert(sessionId).inserted else { return }
        let readers = storeReaders
        let openSteps = Set(openCalls.keys)
        let lastActivity = session.lastActivity
        let lastRead = antigravityStoreReads[sessionId]
        let readStamp = lastRead?.lastActivity == lastActivity && lastRead?.openSteps == openSteps
            ? lastRead?.stamp
            : nil
        Task.detached(priority: .utility) { [weak self] in
            // Taken before the read: a write during it moves the next stamp.
            let stamp = readers.antigravityStoreStamp(databasePath)
            let unchanged = stamp != nil && stamp == readStamp
            let steps = unchanged ? nil : readers.antigravitySteps(databasePath, openSteps)
            await MainActor.run { [weak self] in
                guard let self else { return }
                self.antigravityStepReadsInFlight.remove(sessionId)
                guard let steps,
                      self.sessions[sessionId]?.lastActivity == lastActivity,
                      self.antigravityOpenToolCalls[sessionId] == openCalls else { return }
                let state = AntigravityToolCallStore.state(
                    openSteps: openSteps,
                    steps: steps,
                    waitingOnBackgroundWork: self.antigravityBackgroundPausedSessions.contains(sessionId)
                )
                self.antigravityStoreReads[sessionId] = stamp.map {
                    AntigravityStoreRead(
                        stamp: $0,
                        lastActivity: lastActivity,
                        openSteps: openSteps,
                        lastState: state
                    )
                }
                self.applyAntigravityToolCallState(state, sessionId: sessionId)
            }
        }
    }

    func applyAntigravityToolCallState(_ state: AntigravityToolCallStore.State, sessionId: String) {
        guard var snapshot = sessions[sessionId], snapshot.status != .idle else { return }
        let waitBefore = displayOnlyWaitKind(forSession: sessionId)
        switch state {
        case .waitingForUser(let step):
            // Antigravity uses the same waiting state for tool approvals and
            // its built-in question. Only the latter needs an answer in observer mode.
            let call = antigravityOpenToolCalls[sessionId]?[step]
            let isQuestion = Self.observerOnlyMode() && call?.tool == "ask_question"
            let kind: FollowUpReminderKind = isQuestion ? .question : .approval
            let showsThisPrompt = waitBefore == kind && antigravityPromptSteps[sessionId] == step
            let mayShowIt = snapshot.status == .running || snapshot.status == .processing
                || waitBefore == .approval || (waitBefore == .question && antigravityPromptSteps[sessionId] != nil)
            guard mayShowIt, !showsThisPrompt else { return }
            // With several calls open the card shows the newest; the prompt
            // is about this one. A prompt answered while another call still
            // has to be asked about hands the card on to that one.
            snapshot.status = isQuestion ? .waitingQuestion : .waitingApproval
            if let call {
                snapshot.currentTool = call.tool
                snapshot.toolDescription = call.description
            }
            sessions[sessionId] = snapshot
            antigravityPromptSteps[sessionId] = step
            noteDisplayOnlyWait(
                sessionId: sessionId,
                was: waitBefore,
                asking: isQuestion ? .question(items: [], isSecret: false)
                    : .permission(tool: call?.tool, detail: call?.description),
                announce: true
            )
            if waitBefore != kind {
                attend(.requestRaisedElsewhere(kind), sessionId: sessionId)
            }
        case .running:
            // Allowed in Antigravity, and the tool is at work: its
            // `PostToolUse` only comes when it is done.
            guard waitBefore != nil, antigravityPromptSteps[sessionId] != nil else { return }
            snapshot.status = .running
            sessions[sessionId] = snapshot
            antigravityPromptSteps.removeValue(forKey: sessionId)
            noteDisplayOnlyWait(sessionId: sessionId, was: waitBefore)
        case .turnCut:
            // Declined or cancelled by the user: the card reads stopped, as
            // after Esc in any other agent, not done.
            snapshot.status = .idle
            snapshot.interrupted = true
            snapshot.currentTool = nil
            snapshot.toolDescription = nil
            sessions[sessionId] = snapshot
            forgetAntigravityToolCalls(sessionId)
            noteDisplayOnlyWait(sessionId: sessionId, was: waitBefore)
        case .unknown:
            return
        }
        scheduleSave()
        refreshDerivedState()
    }

    func forgetAntigravityToolCalls(_ sessionId: String) {
        antigravityOpenToolCalls.removeValue(forKey: sessionId)
        antigravityPromptSteps.removeValue(forKey: sessionId)
        antigravityStoreReads.removeValue(forKey: sessionId)
        antigravityBackgroundPausedSessions.remove(sessionId)
    }

    /// Antigravity's own hooks, or `agy` reading hooks wired with
    /// `--source gemini` (#233).
    nonisolated static func isAntigravityCard(_ session: SessionSnapshot) -> Bool {
        switch SessionSnapshot.normalizedSupportedSource(session.source) {
        case "google-antigravity", "gemini": return true
        default: return false
        }
    }

    /// A tool hook's `stepIdx`: its step's `idx` in the conversation store.
    nonisolated static func antigravityStepIndex(of event: HookEvent) -> Int? {
        switch event.rawJSON["stepIdx"] {
        case let value as Int: return value
        case let value as NSNumber: return value.intValue
        case let value as String: return Int(value)
        default: return nil
        }
    }
}
