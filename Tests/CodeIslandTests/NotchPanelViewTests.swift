import XCTest
@testable import CodeIsland
import CodeIslandCore

final class NotchPanelViewTests: XCTestCase {
    func testEffectiveNotchWidthAppliesCollapsedWidthScaleOnNonNotchScreens() {
        XCTAssertEqual(
            NotchWidthMetrics.effectiveNotchWidth(notchW: 200, collapsedWidthScale: 10, hasNotch: false),
            20,
            accuracy: 0.001
        )
        XCTAssertEqual(
            NotchWidthMetrics.effectiveNotchWidth(notchW: 200, collapsedWidthScale: 50, hasNotch: false),
            100,
            accuracy: 0.001
        )
        XCTAssertEqual(
            NotchWidthMetrics.effectiveNotchWidth(notchW: 200, collapsedWidthScale: 600, hasNotch: false),
            1200,
            accuracy: 0.001
        )
    }

    func testEffectiveNotchWidthAllowsNarrowingBelowPhysicalNotch() {
        XCTAssertEqual(
            NotchWidthMetrics.effectiveNotchWidth(notchW: 200, collapsedWidthScale: 10, hasNotch: true),
            20,
            accuracy: 0.001
        )
        XCTAssertEqual(
            NotchWidthMetrics.effectiveNotchWidth(notchW: 200, collapsedWidthScale: 50, hasNotch: true),
            100,
            accuracy: 0.001
        )
        XCTAssertEqual(
            NotchWidthMetrics.effectiveNotchWidth(notchW: 200, collapsedWidthScale: 100, hasNotch: true),
            200,
            accuracy: 0.001
        )
    }

    func testEffectiveNotchWidthWidensBeyondPhysicalNotchAndClampsToScreen() {
        XCTAssertEqual(
            NotchWidthMetrics.effectiveNotchWidth(notchW: 200, collapsedWidthScale: 150, hasNotch: true),
            300,
            accuracy: 0.001
        )
        XCTAssertEqual(
            NotchWidthMetrics.effectiveNotchWidth(notchW: 200, collapsedWidthScale: 600, hasNotch: true, screenWidth: 600),
            560,
            accuracy: 0.001
        )
    }

    func testEffectiveNotchWidthClampsOutOfRangeScale() {
        XCTAssertEqual(
            NotchWidthMetrics.effectiveNotchWidth(notchW: 200, collapsedWidthScale: 5, hasNotch: false),
            20,
            accuracy: 0.001
        )
        XCTAssertEqual(
            NotchWidthMetrics.effectiveNotchWidth(notchW: 200, collapsedWidthScale: 900, hasNotch: false),
            1200,
            accuracy: 0.001
        )
    }

    func testExpandedPanelWidthSupportsUnlockedRangeAndClampsToScreen() {
        XCTAssertEqual(
            PanelLayoutMetrics.expandedPanelWidth(preferredWidth: 340, screenWidth: 1440),
            340,
            accuracy: 0.001
        )
        XCTAssertEqual(
            PanelLayoutMetrics.expandedPanelWidth(preferredWidth: 200, screenWidth: 1440),
            340,
            accuracy: 0.001
        )
        XCTAssertEqual(
            PanelLayoutMetrics.expandedPanelWidth(preferredWidth: 1400, screenWidth: 1440),
            1400,
            accuracy: 0.001
        )
        XCTAssertEqual(
            PanelLayoutMetrics.expandedPanelWidth(preferredWidth: 1400, screenWidth: 1200),
            1160,
            accuracy: 0.001
        )
        XCTAssertEqual(
            PanelLayoutMetrics.expandedPanelWidth(preferredWidth: 2400, screenWidth: 2560),
            2400,
            accuracy: 0.001
        )
        XCTAssertEqual(
            PanelLayoutMetrics.expandedPanelWidth(preferredWidth: 3000, screenWidth: 2560),
            2400,
            accuracy: 0.001
        )
    }

    func testCompactToolNameKeepsShortNamesUnchanged() {
        XCTAssertEqual(ToolNameDisplay.compact("Bash"), "Bash")
        XCTAssertEqual(ToolNameDisplay.compact("  Read  "), "Read")
    }

    func testCompactToolNameTruncatesLongNamesWithoutLosingSuffix() {
        let compact = ToolNameDisplay.compact("mcp__very_long_server_name__fetch_document_page", maxCharacters: 24)

        XCTAssertLessThanOrEqual(compact.count, 24)
        XCTAssertTrue(compact.hasPrefix("mcp"))
        XCTAssertTrue(compact.hasSuffix("document_page"))
        XCTAssertTrue(compact.contains("..."))
    }

    func testCodexLiveOutputSummaryNormalizesAndTruncatesPublicText() {
        var session = SessionSnapshot()
        session.source = "codex"
        session.status = .processing
        session.liveCodexOutput = "  Checking\n  the affected call sites now.  "

        XCTAssertEqual(
            SessionLiveOutputDisplay.summary(for: session, maxCharacters: 24),
            "Checking the affected c\u{2026}"
        )
    }

    func testCodexLiveOutputSummaryDoesNotFallBackToStaleHistory() {
        var session = SessionSnapshot()
        session.source = "codex"
        session.status = .processing
        session.recentMessages = [
            ChatMessage(isUser: false, text: "Old answer"),
            ChatMessage(isUser: true, text: "New task")
        ]

        XCTAssertNil(SessionLiveOutputDisplay.summary(for: session))
    }

    func testLiveOutputSummaryIsLimitedToActiveCodexSessions() {
        var session = SessionSnapshot()
        session.source = "claude"
        session.status = .processing
        session.liveCodexOutput = "Claude output"
        XCTAssertNil(SessionLiveOutputDisplay.summary(for: session))

        session.source = "codex"
        session.status = .idle
        XCTAssertNil(SessionLiveOutputDisplay.summary(for: session))
    }

    func testShouldTriggerJumpFailureFeedbackWhenAllAttemptsFail() {
        XCTAssertTrue(shouldTriggerJumpFailureFeedback([false, false, false]))
    }

    func testShouldNotTriggerJumpFailureFeedbackWhenAnyAttemptSucceeds() {
        XCTAssertFalse(shouldTriggerJumpFailureFeedback([false, true, false]))
    }

    func testJumpFailureShakeSequenceUsesFastAlternatingOffsets() {
        XCTAssertEqual(JumpAnimationHelper.shakeSequence, [8, -8, 6, -6, 3, -3, 0])
    }

    func testEvaluateJumpValidationReturnsSuccessWhenCheckSucceeds() async {
        var callCount = 0
        let outcome = await evaluateJumpValidation(
            delays: [1, 1, 1],
            isCancelled: { false },
            sleep: { _ in },
            checkSucceeded: {
                callCount += 1
                return callCount == 2
            }
        )

        XCTAssertEqual(outcome, .success)
    }

    func testEvaluateJumpValidationReturnsFailedWhenAllChecksFail() async {
        let outcome = await evaluateJumpValidation(
            delays: [1, 1, 1],
            isCancelled: { false },
            sleep: { _ in },
            checkSucceeded: { false }
        )

        XCTAssertEqual(outcome, .failed)
    }

    func testEvaluateJumpValidationReturnsCancelledBeforeCheckRuns() async {
        var checksRan = 0
        let outcome = await evaluateJumpValidation(
            delays: [1, 1, 1],
            isCancelled: { true },
            sleep: { _ in },
            checkSucceeded: {
                checksRan += 1
                return false
            }
        )

        XCTAssertEqual(outcome, .cancelled)
        XCTAssertEqual(checksRan, 0)
    }

    func testClickJumpCollapseTimelineShowsClickRingWhenCursorReachesClickPoint() {
        let timeline = clickJumpCollapsePreviewTimeline(progress: 0.26)

        XCTAssertGreaterThan(timeline.expand, 0.95)
        XCTAssertTrue(timeline.showClickRing)
        XCTAssertEqual(timeline.cursorX, 0, accuracy: 0.001)
        XCTAssertEqual(timeline.cursorY, 0, accuracy: 0.001)
    }

    func testClickJumpCollapseTimelineMovesCursorToClickPointFaster() {
        let timeline = clickJumpCollapsePreviewTimeline(progress: 0.08)

        XCTAssertEqual(timeline.cursorX, 0, accuracy: 0.001)
        XCTAssertEqual(timeline.cursorY, 0, accuracy: 0.001)
    }

    func testClickJumpCollapseTimelineMovesCursorFullyOffscreenBeforeExpandStarts() {
        let timeline = clickJumpCollapsePreviewTimeline(progress: 0.80)

        XCTAssertEqual(timeline.cursorX, 34, accuracy: 0.001)
        XCTAssertEqual(timeline.cursorY, 28, accuracy: 0.001)
        XCTAssertLessThanOrEqual(timeline.expand, 0.001)
    }

    func testClickJumpCollapseTimelineStartsExpandAfterCursorIsAlreadyOffscreen() {
        let timeline = clickJumpCollapsePreviewTimeline(progress: 0.85)

        XCTAssertGreaterThan(timeline.expand, 0.3)
        XCTAssertEqual(timeline.cursorX, 34, accuracy: 0.001)
        XCTAssertEqual(timeline.cursorY, 28, accuracy: 0.001)
    }

    func testClickJumpCollapseTimelineUsesMouseLeaveLikeCollapseSpeed() {
        let timeline = clickJumpCollapsePreviewTimeline(progress: 0.38)

        XCTAssertGreaterThan(timeline.expand, 0.5)
        XCTAssertLessThan(timeline.expand, 0.7)
    }

    func testClickJumpCollapseTimelineUsesMouseLeaveLikeExpandSpeed() {
        let timeline = clickJumpCollapsePreviewTimeline(progress: 0.93)

        XCTAssertGreaterThanOrEqual(timeline.expand, 0.999)
    }

    func testClickJumpCollapseTimelineHoldsCollapsedStateForMiddleWindow() {
        let timeline = clickJumpCollapsePreviewTimeline(progress: 0.60)

        XCTAssertLessThanOrEqual(timeline.expand, 0.001)
        XCTAssertEqual(timeline.cursorX, 0, accuracy: 0.001)
        XCTAssertEqual(timeline.cursorY, 0, accuracy: 0.001)
    }

    func testClickJumpCollapseTimelineLoopSeamIsSmooth() {
        let start = clickJumpCollapsePreviewTimeline(progress: 0)
        let end = clickJumpCollapsePreviewTimeline(progress: 1)

        XCTAssertEqual(start.expand, end.expand, accuracy: 0.001)
        XCTAssertEqual(start.cursorX, end.cursorX, accuracy: 0.001)
        XCTAssertEqual(start.cursorY, end.cursorY, accuracy: 0.001)
    }

    func testClickJumpCollapseTimelineLowersClickPoint() {
        let timeline = clickJumpCollapsePreviewTimeline(progress: 0.26)
        XCTAssertEqual(timeline.clickPointY, 16.0, accuracy: 0.1)
    }

}

// MARK: - Hover phase state machine (PR #208)

final class NotchHoverInteractionTests: XCTestCase {
    func testQuickPassThroughReversesPrehoverWithoutExpanding() {
        var phase = NotchHoverInteraction.nextPhase(from: .collapsed, event: .mouseEntered)
        XCTAssertEqual(phase, .prehover)

        phase = NotchHoverInteraction.nextPhase(from: phase, event: .mouseExited)
        XCTAssertEqual(phase, .collapsed)

        // The stale expand timer firing after the mouse left must not expand.
        phase = NotchHoverInteraction.nextPhase(from: phase, event: .expandDelayElapsed)
        XCTAssertEqual(phase, .collapsed)
    }

    func testDwellExpandsThenCollapsesAfterLeaveDelay() {
        var phase = NotchHoverInteraction.nextPhase(from: .collapsed, event: .mouseEntered)
        phase = NotchHoverInteraction.nextPhase(from: phase, event: .expandDelayElapsed)
        XCTAssertEqual(phase, .expanded)

        // Leaving alone doesn't collapse an expanded panel — the delay does.
        phase = NotchHoverInteraction.nextPhase(from: phase, event: .mouseExited)
        XCTAssertEqual(phase, .expanded)

        phase = NotchHoverInteraction.nextPhase(from: phase, event: .collapseDelayElapsed)
        XCTAssertEqual(phase, .collapsed)
    }

    func testCollapseDelayWhileNotExpandedIsANoOp() {
        XCTAssertEqual(NotchHoverInteraction.nextPhase(from: .collapsed, event: .collapseDelayElapsed), .collapsed)
        XCTAssertEqual(NotchHoverInteraction.nextPhase(from: .prehover, event: .collapseDelayElapsed), .prehover)
    }

    func testWidthScaleSliderUsesOnePercentSteps() {
        XCTAssertEqual(NotchWidthScale.min, 10)
        XCTAssertEqual(NotchWidthScale.max, 600)
        XCTAssertEqual(NotchWidthScale.step, 1)
    }

    func testEffectiveNotchWidthClampsToSharedBounds() {
        // Both physical-notch and simulated-notch displays scale freely and clamp to NotchWidthScale bounds.
        XCTAssertEqual(NotchWidthMetrics.effectiveNotchWidth(notchW: 200, collapsedWidthScale: 80, hasNotch: true), 160)
        XCTAssertEqual(NotchWidthMetrics.effectiveNotchWidth(notchW: 200, collapsedWidthScale: 75, hasNotch: false), 150)
        XCTAssertEqual(NotchWidthMetrics.effectiveNotchWidth(notchW: 200, collapsedWidthScale: 5, hasNotch: false), 20)
        XCTAssertEqual(NotchWidthMetrics.effectiveNotchWidth(notchW: 200, collapsedWidthScale: 900, hasNotch: false), 1200)
    }

    // MARK: - Click-to-jump card ownership

    func testApprovalJumpOnlyCollapsesAnApprovalSurface() {
        XCTAssertTrue(NotchCardKind.approval.matches(.approvalCard(sessionId: "s-1")))
        XCTAssertFalse(NotchCardKind.approval.matches(.questionCard(sessionId: "s-1")))
        XCTAssertFalse(NotchCardKind.approval.matches(.completionCard(sessionId: "s-1")))
        XCTAssertFalse(NotchCardKind.approval.matches(.sessionList))
        XCTAssertFalse(NotchCardKind.approval.matches(.collapsed))
    }

    func testQuestionJumpOnlyCollapsesAQuestionSurface() {
        XCTAssertTrue(NotchCardKind.question.matches(.questionCard(sessionId: "s-1")))
        XCTAssertFalse(NotchCardKind.question.matches(.approvalCard(sessionId: "s-1")))
        XCTAssertFalse(NotchCardKind.question.matches(.completionCard(sessionId: "s-1")))
        XCTAssertFalse(NotchCardKind.question.matches(.sessionList))
        XCTAssertFalse(NotchCardKind.question.matches(.collapsed))
    }

    /// Jump validation is async: by the time it lands, the panel may already be
    /// showing the other kind of card. Collapsing then would discard a live
    /// request the user never touched — the #308 failure mode.
    func testJumpDoesNotCollapseACardThatReplacedItsOwn() {
        XCTAssertFalse(NotchCardKind.question.matches(.approvalCard(sessionId: "s-2")))
        XCTAssertFalse(NotchCardKind.approval.matches(.questionCard(sessionId: "s-2")))
    }

    func testSessionJumpValidationUsesThreeIncreasingDelays() {
        XCTAssertEqual(sessionJumpValidationDelays, [120_000_000, 320_000_000, 640_000_000])
    }

    /// #297 — a question card popping up (or opening under a passing mouse)
    /// must not pull the caret out of the editor the user is typing in.
    func testQuestionFieldDoesNotTakeFocusWhileTheUserIsElsewhere() {
        XCTAssertFalse(NotchCardFocusPolicy.shouldFocusQuestionFieldOnAppear(panelIsKeyWindow: false))
    }

    /// Once the user has clicked into the island it already holds the keyboard,
    /// so landing the caret in the answer field only saves them a second click.
    func testQuestionFieldTakesFocusWhenTheUserIsAlreadyInThePanel() {
        XCTAssertTrue(NotchCardFocusPolicy.shouldFocusQuestionFieldOnAppear(panelIsKeyWindow: true))
    }
}
