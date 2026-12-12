import Foundation

/// What Google Antigravity's own conversation store says about the tool calls
/// its hooks left open.
///
/// Antigravity's hooks only report a tool call that runs to its end:
/// `PreToolUse`, then `PostToolUse`. Three things they never report
/// (https://antigravity.google/docs/hooks lists six events, none of them for
/// this; checked against `agy` 1.5.18):
///
/// - the native "Run this command?" prompt it raises after `PreToolUse` —
///   nothing fires while it waits, however long;
/// - the user declining that prompt, or pressing Esc on it — no
///   `PostToolUse`, no `PostInvocation`, no `Stop`;
/// - Esc while an approved tool is still running — the same silence.
///
/// So the card of a call the user was asked about read "running" for as long
/// as the prompt stayed up, and went on reading "running" after the call was
/// declined or cancelled: its process (the CLI at its prompt, Antigravity.app)
/// is alive and it names a tool, which is exactly the card no timeout touches.
///
/// The store does say. Each conversation is a SQLite database,
/// `<data dir>/conversations/<conversationId>.db`, whose `steps` table keeps
/// one row per trajectory step with its `status`; a hook's `stepIdx` is that
/// table's `idx`. The format is Antigravity's own and undocumented: only the
/// values that were observed and are needed here mean anything (waiting for
/// the user, cancelled, failed, done), any other is "still going", and a
/// store that cannot be read changes nothing.
public enum AntigravityToolCallStore {
    /// `steps.status` values, as `agy` 1.5.18 and Antigravity.app 2.35.2 write them.
    enum StepStatus {
        /// Cancelled: Esc on the permission prompt, or on the running tool.
        static let cancelled = 6
        /// Failed. A declined permission prompt ends its step this way.
        static let failed = 7
        /// Waiting for the user to answer Antigravity's own permission prompt.
        static let waitingForUser = 9
        /// Done.
        static let done = 3
    }

    /// The rows read for one check: the status of each step asked for that
    /// the store has, and the index of the trajectory's last step.
    public struct Steps: Equatable, Sendable {
        public var statuses: [Int: Int]
        public var lastStepIndex: Int?

        public init(statuses: [Int: Int], lastStepIndex: Int?) {
            self.statuses = statuses
            self.lastStepIndex = lastStepIndex
        }
    }

    /// Where the tool calls a card is still waiting to hear the end of stand.
    public enum State: Equatable, Sendable {
        /// Antigravity is asking the user about `step`.
        case waitingForUser(step: Int)
        /// The calls ended without a hook and nothing followed them: the turn
        /// was declined or cancelled.
        case turnCut
        /// At least one call is still going.
        case running
        /// Nothing the store says settles it.
        case unknown

        /// Whether the store explicitly confirms an open call is still live or waiting.
        public var isActive: Bool {
            switch self {
            case .running, .waitingForUser: return true
            case .turnCut, .unknown: return false
            }
        }
    }

    /// The database of conversation `conversationId`, by its transcript at
    /// `transcriptPath` — `<data dir>/brain/<conversationId>/.system_generated/
    /// logs/transcript.jsonl`, with `<data dir>` one of `~/.gemini/antigravity`
    /// (the app), `~/.gemini/antigravity-cli` and `~/.gemini/antigravity-ide`.
    ///
    /// nil when the transcript is not that conversation's: a hook's `stepIdx`
    /// only means something in its own conversation's `steps`, and the card
    /// is keyed by the hook's `conversationId`.
    public static func databasePath(transcriptPath: String?, conversationId: String) -> String? {
        guard let transcriptPath, !transcriptPath.isEmpty, !conversationId.isEmpty else { return nil }
        let components = (transcriptPath as NSString).pathComponents
        guard let brain = components.lastIndex(of: "brain"),
              brain > 0, brain + 2 < components.count,
              components[brain + 1] == conversationId,
              components[brain + 2] == ".system_generated" else { return nil }
        let dataDirectory = NSString.path(withComponents: Array(components[..<brain]))
        return (dataDirectory as NSString)
            .appendingPathComponent("conversations")
            .appending("/\(conversationId).db")
    }

    /// Reads `steps` against the calls `PreToolUse` opened and no hook closed.
    ///
    /// A cut turn is only read off a trajectory that stops at those calls: a
    /// call that failed on its own is followed by the model's next step, and
    /// its `PostToolUse` is merely on its way. Once a turn has already paused
    /// on `Stop(fullyIdle: false)` (`waitingOnBackgroundWork`), intermediate
    /// steps from before the pause may sit past `openSteps`, so a cancelled or
    /// failed open call still cuts the wait immediately.
    public static func state(
        openSteps: Set<Int>,
        steps: Steps,
        waitingOnBackgroundWork: Bool = false
    ) -> State {
        guard !openSteps.isEmpty else { return .unknown }
        if let waiting = openSteps.sorted().first(where: { steps.statuses[$0] == StepStatus.waitingForUser }) {
            return .waitingForUser(step: waiting)
        }
        let known = openSteps.compactMap { steps.statuses[$0] }
        guard known.count == openSteps.count else { return .unknown }
        let ended: Set<Int> = [StepStatus.done, StepStatus.cancelled, StepStatus.failed]
        guard known.allSatisfy(ended.contains) else { return .running }
        let cut = known.contains(StepStatus.cancelled) || known.contains(StepStatus.failed)
        if waitingOnBackgroundWork && cut {
            return .turnCut
        }
        guard cut, let last = steps.lastStepIndex, openSteps.contains(last) else { return .unknown }
        return .turnCut
    }
}
