import SwiftUI
import CodeIslandCore

/// Shared bounds for the collapsed-width scale setting — keeps the settings
/// slider and the width math in lockstep. Percent of the (simulated) notch width.
enum NotchWidthScale {
    static let min = 50
    static let max = 150
    static let step = 1
}

enum NotchWidthMetrics {
    /// On notched displays the island can grow beyond the physical notch but never
    /// shrink under it — narrower would expose the bare hardware cutout (#268).
    static func effectiveNotchWidth(notchW: CGFloat, collapsedWidthScale: Int, hasNotch: Bool) -> CGFloat {
        let clampedScale = Swift.max(NotchWidthScale.min, Swift.min(collapsedWidthScale, NotchWidthScale.max))
        let scaled = notchW * CGFloat(clampedScale) / 100.0
        if hasNotch { return Swift.max(notchW, scaled) }
        return scaled
    }
}

// MARK: - Hover interaction state machine

/// Where the island is in its hover interaction. `prehover` is the immediate
/// lightweight acknowledgement (slight widen + scale) shown while the expand
/// delay is still running — a quick mouse pass-through only ever plays this
/// first stage and reverses, instead of popping the full panel open.
enum NotchHoverPhase {
    case collapsed
    case prehover
    case expanded
}

enum NotchHoverEvent {
    case mouseEntered
    case mouseExited
    case expandDelayElapsed
    case collapseDelayElapsed
}

enum NotchHoverInteraction {
    static let prehoverAnimationDuration: TimeInterval = 0.21
    static let expandDelay: TimeInterval = 0.5
    static let collapseDelay: TimeInterval = 0.5
    static let prehoverWidthDelta: CGFloat = 7
    static let prehoverScale: CGFloat = 1.004

    /// User-tunable range for `expandDelay` (Settings → Behavior). 0 opens the
    /// list as the pointer arrives, for those who want that; every pass of
    /// the pointer toward the menu bar then opens it too, which is why the
    /// default waits. Past 1s the island stops feeling like it responds to
    /// hover at all.
    static let expandDelayRange: ClosedRange<TimeInterval> = 0...1.0
    static let expandDelayStep: TimeInterval = 0.05

    /// The stored preference, clamped into `expandDelayRange`. A value written
    /// by hand (`defaults write`) or a corrupt one must never yield a negative
    /// timer interval (0 means no timer: the list opens on entry), so
    /// non-finite input falls back to the default.
    static func expandDelay(forSetting raw: Double) -> TimeInterval {
        guard raw.isFinite else { return expandDelay }
        return min(max(raw, expandDelayRange.lowerBound), expandDelayRange.upperBound)
    }

    /// Whether an elapsed hover delay may still open the session list. A card
    /// the island opened during the delay (an approval, or a question the user
    /// just clicked open) is waiting on the user; swapping it for the list
    /// would hide the one thing that needs an answer.
    static func hoverExpansionMayReplace(_ surface: IslandSurface) -> Bool {
        switch surface {
        case .approvalCard, .questionCard: return false
        default: return true
        }
    }

    static func nextPhase(from phase: NotchHoverPhase, event: NotchHoverEvent) -> NotchHoverPhase {
        switch (phase, event) {
        case (.collapsed, .mouseEntered):
            return .prehover
        case (.prehover, .mouseExited):
            return .collapsed
        case (.prehover, .expandDelayElapsed):
            return .expanded
        case (.expanded, .collapseDelayElapsed):
            return .collapsed
        default:
            return phase
        }
    }
}

enum ToolNameDisplay {
    static let compactMaxCharacters = 24
    static let compactMaxWidth: CGFloat = 120

    static func compact(_ tool: String, maxCharacters: Int = compactMaxCharacters) -> String {
        let trimmed = tool.trimmingCharacters(in: .whitespacesAndNewlines)
        guard maxCharacters > 3, trimmed.count > maxCharacters else { return trimmed }

        let components = trimmed.components(separatedBy: "__")
        let meaningfulSuffix: String?
        if components.count > 1, let last = components.last, !last.isEmpty {
            meaningfulSuffix = last
        } else {
            meaningfulSuffix = nil
        }
        let minimumPrefixCount = max(1, min(4, maxCharacters - 4))
        let suffixBudget = max(1, maxCharacters - minimumPrefixCount - 3)
        let suffixCount = meaningfulSuffix.map { min($0.count, suffixBudget) } ?? max(4, maxCharacters / 2)
        let prefixCount = max(1, maxCharacters - suffixCount - 3)
        return "\(trimmed.prefix(prefixCount))...\(trimmed.suffix(suffixCount))"
    }
}

struct NotchPanelView: View {
    var appState: AppState
    let hasNotch: Bool
    let notchHeight: CGFloat
    let notchW: CGFloat
    let screenWidth: CGFloat
    var screenFrame: CGRect = .zero
    var visibleFrame: CGRect = .zero
    var panelWindowHeight: CGFloat = 510

    @AppStorage(SettingsKey.dockEdge) private var dockEdgeRaw = SettingsDefaults.dockEdge
    @AppStorage(SettingsKey.sideVerticalPosition) private var sideVerticalPosition = SettingsDefaults.sideVerticalPosition
    @AppStorage(SettingsKey.sidePanelWidth) private var sidePanelWidth = SettingsDefaults.sidePanelWidth
    @AppStorage(SettingsKey.sidePanelHeight) private var sidePanelHeight = SettingsDefaults.sidePanelHeight
    @AppStorage(SettingsKey.contentFontSize) private var contentFontSize = SettingsDefaults.contentFontSize
    @AppStorage(SettingsKey.showAgentDetails) private var showAgentDetails = SettingsDefaults.showAgentDetails
    @AppStorage(SettingsKey.smartSuppress) private var smartSuppress = SettingsDefaults.smartSuppress
    @AppStorage(SettingsKey.hideWhenNoSession) private var hideWhenNoSession = SettingsDefaults.hideWhenNoSession
    @AppStorage(SettingsKey.islandTheme) private var islandTheme = SettingsDefaults.islandTheme
    @AppStorage(SettingsKey.showToolStatus) private var showToolStatus = SettingsDefaults.showToolStatus
    @AppStorage(SettingsKey.collapsedWidthScale) private var collapsedWidthScale = SettingsDefaults.collapsedWidthScale
    @AppStorage(SettingsKey.showClaudeQuota) private var showClaudeQuota = SettingsDefaults.showClaudeQuota
    @AppStorage(SettingsKey.claudeQuotaChip) private var claudeQuotaChip = SettingsDefaults.claudeQuotaChip
    @AppStorage(SettingsKey.hapticOnHover) private var hapticOnHover = SettingsDefaults.hapticOnHover
    @AppStorage(SettingsKey.hapticIntensity) private var hapticIntensity = SettingsDefaults.hapticIntensity
    @AppStorage(SettingsKey.showSessionRecap) private var showSessionRecap = SettingsDefaults.showSessionRecap
    @AppStorage(SettingsKey.hoverExpandDelay) private var hoverExpandDelay = SettingsDefaults.hoverExpandDelay
    @AppStorage(SettingsKey.showProjectName) private var showProjectName = SettingsDefaults.showProjectName
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// The retained session list is built again in a new language.
    @ObservedObject private var l10n = L10n.shared

    /// Delayed hover: prevents accidental expansion when mouse passes through
    @State private var hoverTimer: Timer?
    @State private var isHovered = false
    @State private var idleHovered = false
    /// The remove-idle banner's height while it is up, which the session list
    /// gives up (its estimate until the first layout measures it).
    @State private var removalBannerHeight: CGFloat = 50
    /// Three-stage hover: collapsed → prehover (immediate ack) → expanded (after delay)
    @State private var hoverPhase: NotchHoverPhase = .collapsed
    /// Curtain animation for tool status toggle
    @State private var curtainOffset: CGFloat = 0
    @State private var curtainOpacity: Double = 1
    @State private var displayedToolStatus: Bool = SettingsDefaults.showToolStatus
    /// Window height and card chrome for the completion card's reply area.
    @State private var cardSpace = CompletionCardSpace()
    /// Measured width of the plan-limit chip (0 until first laid out) — the
    /// bar reserves exactly this instead of guessing from the label length.
    @State private var quotaChipWidth: CGFloat = 0
    /// Measured width of the collapsed right wing (0 until first laid out).
    @State private var rightWingWidth: CGFloat = 0
    /// Measured height of the side-docked card so expansion covers the collapsed pill.
    @State private var measuredSideCardHeight: CGFloat = SideDockLayout.collapsedPillEstimatedHeight
    /// Live window height so interactive vertical resize re-anchors immediately.
    @State private var measuredWindowHeight: CGFloat = 0
    @State private var isResizingSidePanel = false
    @State private var resizeHUDText: String? = nil

    private var dockEdge: DockEdge { DockEdge(rawValue: dockEdgeRaw) ?? .top }
    private var isSideDocked: Bool {
        dockEdge.isSide && screenFrame.width > 0 && screenFrame.height > 0
    }
    private var effectiveHasNotch: Bool { isSideDocked ? false : hasNotch }
    private var sideHeaderHeight: CGFloat { max(notchHeight, 40) }
    private var effectiveWindowHeight: CGFloat {
        measuredWindowHeight > 0 ? measuredWindowHeight : panelWindowHeight
    }
    private var sidePlacement: SideDockLayout.PanelPlacement {
        SideDockLayout.panelPlacement(
            edge: dockEdge,
            panelSize: CGSize(width: maxPanelWidth, height: effectiveWindowHeight),
            screenFrame: screenFrame,
            visibleFrame: visibleFrame.width > 0 ? visibleFrame : screenFrame,
            verticalPosition: sideVerticalPosition
        )
    }
    private var sideDrawerHeight: CGFloat {
        SideDockLayout.clampedSideHeight(
            CGFloat(sidePanelHeight),
            maxHeight: effectiveWindowHeight
        )
    }
    private var sideTopSpacerHeight: CGFloat {
        guard isSideDocked else { return 0 }
        if !shouldShowExpanded {
            return sidePlacement.collapsedPillTopOffset
        }
        let targetCardHeight = appState.surface == .sessionList
            ? sideDrawerHeight
            : min(measuredSideCardHeight, sideDrawerHeight)
        return SideDockLayout.expandedCardTopOffset(
            collapsedPillTopOffset: sidePlacement.collapsedPillTopOffset,
            panelHeight: effectiveWindowHeight,
            measuredCardHeight: targetCardHeight
        )
    }

    private var isActive: Bool { appState.hasSessions }
    /// First launch / no-session state should still render a visible marker so the app
    /// doesn't disappear completely behind the physical notch.
    private var showIdleIndicator: Bool {
        !isActive && !hideWhenNoSession
    }
    /// Whether the bar content should be visible (respects hideWhenNoSession)
    private var showBar: Bool {
        isActive && !(hideWhenNoSession && appState.activeSessionCount == 0)
    }
    private var shouldShowExpanded: Bool {
        showBar && appState.surface.isExpanded
    }
    /// Prehover acknowledgement is only rendered on the collapsed active bar —
    /// once the surface expands (from hover or any other path) it disappears.
    private var shouldShowPrehover: Bool {
        showBar && !shouldShowExpanded && hoverPhase == .prehover
    }

    private var collapsedRecapTooltip: String {
        guard showSessionRecap, !shouldShowExpanded else { return "" }
        let sid = appState.rotatingSessionId ?? appState.activeSessionId ?? appState.sessions.keys.sorted().first
        return SessionMetadataStyle.collapsedRecapTooltip(
            for: sid.flatMap { appState.sessions[$0] },
            showProjectName: showProjectName
        )
    }

    /// Mascot size — fits within the menu bar height
    private var mascotSize: CGFloat { min(27, notchHeight - 6) }

    /// Minimum wing width needed to display compact bar content
    private var compactWingWidth: CGFloat { mascotSize + 14 }

    /// Effective island width — on notched screens the scale can only widen past the notch.
    private var effectiveNotchW: CGFloat {
        NotchWidthMetrics.effectiveNotchWidth(
            notchW: notchW,
            collapsedWidthScale: collapsedWidthScale,
            hasNotch: effectiveHasNotch
        )
    }

    private var sideExpandedWidth: CGFloat {
        SideDockLayout.clampedSideWidth(CGFloat(sidePanelWidth), maxWidth: maxPanelWidth)
    }

    private var expandedPanelWidth: CGFloat {
        if isSideDocked { return sideExpandedWidth }
        return min(max(effectiveNotchW + 200, 580), maxPanelWidth)
    }

    /// Total panel width — adapts based on state and screen geometry
    private var panelWidth: CGFloat {
        if isSideDocked {
            if shouldShowExpanded { return expandedPanelWidth }
            if showBar {
                return SideDockLayout.collapsedPillWidth + (shouldShowPrehover ? SideDockLayout.prehoverWidthDelta : 0)
            }
            if showIdleIndicator {
                return idleHovered ? 160 : SideDockLayout.collapsedPillWidth
            }
            return 0
        }
        let nw = effectiveNotchW
        if showIdleIndicator { return idleHovered ? nw + compactWingWidth * 2 + 80 : nw + compactWingWidth * 2 }
        if !isActive { return hasNotch ? nw - 20 : nw }
        if shouldShowExpanded { return expandedPanelWidth }
        return collapsedBarWidth + quotaReserve.extraWidth + rightWingReserve
    }

    /// Room the collapsed right wing lacks to clear the notch; 0 whenever it fits.
    private var rightWingReserve: CGFloat {
        guard !isSideDocked, showBar, !shouldShowExpanded else { return 0 }
        return CompactRightWingLayout.missing(
            contentWidth: rightWingWidth,
            wing: compactWingWidth,
            statusExtra: collapsedStatusExtra,
            hasNotch: hasNotch
        )
    }

    /// The panel window's width (PanelWindowController.panelSize).
    private var maxPanelWidth: CGFloat { min(620, screenWidth - 40) }

    /// The collapsed active bar, before any room for the plan-limit chip.
    private var collapsedBarWidth: CGFloat {
        // Immediate hover acknowledgement: a slight widen while the expand delay runs
        let prehoverExtra: CGFloat = shouldShowPrehover ? NotchHoverInteraction.prehoverWidthDelta : 0
        return effectiveNotchW + compactWingWidth * 2 + collapsedStatusExtra + prehoverExtra
    }

    /// Status and tool-status reserves, split evenly between the two wings.
    private var collapsedStatusExtra: CGFloat {
        let extra: CGFloat = appState.status == .idle ? 0 : 20
        // Reserve space for tool status — proportional to screen width
        let toolExtra: CGFloat = displayedToolStatus ? (hasNotch ? screenWidth * 0.03 : screenWidth * 0.04) : 0
        return extra + toolExtra
    }

    /// Room for the plan-limit chip in the collapsed bar; `.none` whenever the
    /// chip isn't shown, which leaves the bar exactly as it is without it.
    private var quotaReserve: QuotaChipLayout.Reserve {
        guard showBar, !shouldShowExpanded,
              let limit = QuotaChip.limit(appState: appState, enabled: showClaudeQuota, modeRaw: claudeQuotaChip)
        else { return .none }
        // Measured once laid out; the label-length estimate covers the first frame.
        let chipWidth = quotaChipWidth > 0 ? quotaChipWidth : QuotaChip.estimatedWidth(for: limit)
        return QuotaChipLayout.reserve(
            chipWidth: chipWidth,
            mascotSize: mascotSize,
            wing: compactWingWidth,
            statusExtra: collapsedStatusExtra,
            hasNotch: hasNotch,
            spareWidth: maxPanelWidth - collapsedBarWidth
        )
    }

    /// Opens the session list from a hover: once the delay has run, or as
    /// the pointer arrives at 0.00 s.
    private func expandOnHover() {
        // Guard: mouse may have left during the delay
        guard isHovered else { return }
        guard NotchHoverInteraction.hoverExpansionMayReplace(appState.surface) else { return }
        if hapticOnHover {
            let performer = NSHapticFeedbackManager.defaultPerformer
            switch hapticIntensity {
            case 3: // strong: two taps
                performer.perform(.levelChange, performanceTime: .now)
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
                    performer.perform(.levelChange, performanceTime: .now)
                }
            case 2: // medium
                performer.perform(.levelChange, performanceTime: .default)
            default: // light
                performer.perform(.alignment, performanceTime: .default)
            }
        }
        withAnimation(NotchAnimation.open) {
            // In the open spring's transaction: set before it, the prehover
            // widening and scale were dropped without animation, and the
            // island stepped inward for a moment before the spring widened it.
            hoverPhase = NotchHoverInteraction.nextPhase(from: hoverPhase, event: .expandDelayElapsed)
            appState.surface = .sessionList
            appState.cancelCompletionQueue()
            if appState.activeSessionId == nil {
                appState.activeSessionId = appState.sessions.keys.sorted().first
            }
        }
    }

    /// Keep the list's view graph and text measurements across hover cycles.
    /// Only its revealed height animates; its internal clocks pause collapsed.
    private var retainedSessionList: some View {
        CollapsiblePanelContent(expanded: appState.surface == .sessionList, width: expandedPanelWidth) {
            Line()
                .stroke(Palette.ink(0.15), style: StrokeStyle(lineWidth: 0.5, dash: [4, 3]))
                .frame(height: 0.5)
                .padding(.horizontal, 12)

            VStack(spacing: 0) {
                // The pending removal follows the cards that are still removable.
                let pending = appState.pendingIdleSessionRemoval
                if let pending {
                    IdleSessionRemovalBanner(
                        count: pending.cardCount,
                        onCancel: appState.cancelIdleSessionRemoval,
                        onRemove: appState.confirmIdleSessionRemoval
                    )
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { removalBannerHeight = $0 }
                    .transition(.opacity.combined(with: .move(edge: .top)))
                }
                SessionListView(
                    appState: appState,
                    onlySessionId: nil,
                    reservedHeight: pending == nil ? 0 : removalBannerHeight,
                    heightAbove: (isSideDocked ? sideHeaderHeight : notchHeight) + 0.5
                )
                .equatable()
            }
            .animation(reduceMotion ? nil : NotchAnimation.micro, value: appState.pendingIdleSessionRemoval != nil)
        }
        // Its words are read when its views are drawn, and a list kept across
        // openings is not drawn afresh on each one: a status chip kept the old
        // language until its session changed state.
        .id(l10n.language)
    }

    var body: some View {
        VStack(
            alignment: isSideDocked ? (dockEdge == .right ? .trailing : .leading) : .center,
            spacing: 0
        ) {
            if isSideDocked && sideTopSpacerHeight > 0 {
                Color.clear
                    .frame(width: 1, height: sideTopSpacerHeight)
                    .allowsHitTesting(false)
            }

            VStack(spacing: 0) {
                if isSideDocked && !shouldShowExpanded {
                    if showBar {
                        SideCollapsedPill(appState: appState, edge: dockEdge)
                            .help(collapsedRecapTooltip)
                            .contentShape(Rectangle())
                            .gesture(
                                TapGesture().onEnded {
                                    hoverTimer?.invalidate()
                                    hoverTimer = nil
                                    appState.openPendingQuestionCard()
                                },
                                including: appState.hiddenPendingQuestionSessionId != nil ? .all : .subviews
                            )
                    } else if showIdleIndicator {
                        SideIdlePill(hovered: idleHovered)
                    } else {
                        EmptyView()
                    }
                } else if showBar {
                    // Active: compact bar — wider version when expanded
                    HStack(spacing: 0) {
                        CompactLeftWing(appState: appState, expanded: shouldShowExpanded, mascotSize: mascotSize, hasNotch: effectiveHasNotch, showToolStatus: showToolStatus)
                        if effectiveHasNotch && !shouldShowExpanded {
                            Spacer(minLength: effectiveNotchW)
                        } else if !shouldShowExpanded && showToolStatus {
                            CompactToolStatus(appState: appState)
                            Spacer(minLength: 0)
                        } else {
                            Spacer(minLength: 0)
                        }
                        CompactRightWing(appState: appState, expanded: shouldShowExpanded, hasNotch: effectiveHasNotch)
                    }
                    .frame(height: isSideDocked ? sideHeaderHeight : notchHeight)
                    // Recap on hover while collapsed — shows whenever hover
                    // doesn't expand the panel (smart suppress with the
                    // terminal frontmost); expanded cards show it inline.
                    .help(collapsedRecapTooltip)
                    // With a question waiting off-screen, a click on the collapsed
                    // bar opens its card. Otherwise the gesture is off entirely so
                    // the bar keeps behaving exactly as before.
                    .contentShape(Rectangle())
                    .gesture(
                        TapGesture().onEnded {
                            hoverTimer?.invalidate()
                            hoverTimer = nil
                            appState.openPendingQuestionCard()
                        },
                        including: !shouldShowExpanded && appState.hiddenPendingQuestionSessionId != nil
                            ? .all : .subviews
                    )
                    // 0 means the chip isn't drawn right now (a tool name holds
                    // the slot) — keep the last width so the bar doesn't twitch.
                    .onPreferenceChange(QuotaChipWidthKey.self) { if $0 > 0 { quotaChipWidth = $0 } }
                    // 0 while expanded (only the collapsed wing reports) — keep
                    // the last width for the next collapse.
                    .onPreferenceChange(CompactRightWingWidthKey.self) { if $0 > 0 { rightWingWidth = $0 } }
                } else if showIdleIndicator {
                    IdleIndicatorBar(
                        mascotSize: mascotSize,
                        compactWingWidth: compactWingWidth,
                        notchW: effectiveNotchW,
                        notchHeight: notchHeight,
                        hasNotch: effectiveHasNotch,
                        hovered: idleHovered
                    )
                } else {
                    // Idle: just the notch shell
                    Spacer()
                        .frame(height: notchHeight)
                }

                // Retain rows across list/collapsed transitions; request cards
                // and the completion surface keep their existing lifecycle.
                if showBar && (appState.surface == .collapsed || appState.surface == .sessionList) {
                    retainedSessionList
                }

                // Request and completion cards are mounted when addressed.
                if shouldShowExpanded && appState.surface != .sessionList {
                    Line()
                        .stroke(Palette.ink(0.15), style: StrokeStyle(lineWidth: 0.5, dash: [4, 3]))
                        .frame(height: 0.5)
                        .padding(.horizontal, 12)

                    switch appState.surface {
                    case .approvalCard(let sid):
                        // Card is addressed by session — render that session's
                        // request, not whatever is at the head of the queue. (#308)
                        if let pending = appState.pendingPermission(forSession: sid) {
                            let session = appState.sessions[sid]
                            ApprovalBar(
                                tool: pending.event.toolName ?? "Unknown",
                                toolInput: pending.event.toolInput,
                                queuePosition: appState.permissionQueuePosition(forSession: sid),
                                queueTotal: appState.permissionQueue.count,
                                session: session,
                                sessionId: sid,
                                appState: appState,
                                alwaysScope: pending.alwaysScope,
                                onAllow: { appState.approvePermission(always: false, expectedSessionId: sid) },
                                onAlwaysAllow: { appState.approvePermission(always: true, expectedSessionId: sid) },
                                onDeny: { appState.denyPermission(expectedSessionId: sid) },
                                onDismiss: { appState.dismissPermissionPrompt(expectedSessionId: sid) }
                            )
                            .transition(.blurFade.combined(with: .scale(scale: 0.96, anchor: .top)))
                        }
                    case .questionCard(let sid):
                        let session = appState.sessions[sid]
                        if let q = appState.pendingQuestion(forSession: sid) {
                            QuestionBar(
                                question: q.question.question,
                                options: q.question.options,
                                descriptions: q.question.descriptions,
                                allQuestions: q.askUserQuestionState?.items ?? [],
                                requestId: q.id,
                                sessionSource: session?.source,
                                sessionContext: session?.cwd,
                                session: session,
                                sessionId: sid,
                                appState: appState,
                                queuePosition: appState.questionQueuePosition(forSession: sid),
                                queueTotal: appState.questionQueue.count,
                                onAnswer: { appState.answerQuestion($0, expectedSessionId: sid) },
                                onAnswerMulti: { appState.answerQuestionMulti($0, expectedSessionId: sid) },
                                onSkip: { appState.skipQuestion(expectedSessionId: sid) },
                                onDismiss: { appState.dismissQuestion(expectedSessionId: sid) }
                            )
                            // One view per request. Answering a card promotes the
                            // next session's request into this same slot, and
                            // without a new identity SwiftUI hands it the previous
                            // card's @State — answers, selection and typed text
                            // included. (#333)
                            .id(q.id)
                            .transition(.blurFade.combined(with: .scale(scale: 0.96, anchor: .top)))
                        } else if let preview = appState.previewQuestionPayload {
                            QuestionBar(
                                question: preview.question,
                                options: preview.options,
                                descriptions: preview.descriptions,
                                allQuestions: [],
                                requestId: nil,
                                sessionSource: session?.source,
                                sessionContext: session?.cwd,
                                session: session,
                                sessionId: sid,
                                appState: appState,
                                queuePosition: 1,
                                queueTotal: 1,
                                onAnswer: { _ in },
                                onAnswerMulti: { _ in },
                                onSkip: { },
                                onDismiss: { }
                            )
                            .transition(.blurFade.combined(with: .scale(scale: 0.96, anchor: .top)))
                        }
                    case .completionCard:
                        SessionListView(appState: appState, onlySessionId: appState.justCompletedSessionId)
                            .transition(.blurFade.combined(with: .move(edge: .top)))
                    case .sessionList, .collapsed:
                        EmptyView()
                    }
                }
            }
            .recordsCompletionCardChrome(in: cardSpace)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: {
                if isSideDocked { measuredSideCardHeight = $0 }
            }
            .frame(
                width: panelWidth,
                height: (isSideDocked && shouldShowExpanded && appState.surface == .sessionList) ? sideDrawerHeight : nil,
                alignment: .top
            )
            .frame(
                maxHeight: (isSideDocked && shouldShowExpanded && appState.surface != .sessionList) ? sideDrawerHeight : nil,
                alignment: .top
            )
            .clipped()
            // Colours are read from the theme as views draw; a theme change
            // rebuilds the tree so every one of them reads the new palette.
            .id(islandTheme)
            .background {
                if isSideDocked {
                    SidePanelShape(edge: dockEdge, cornerRadius: shouldShowExpanded ? 18 : 14)
                        .fill(IslandTheme(storedValue: islandTheme).palette.panel)
                        .overlay(
                            SidePanelShape(edge: dockEdge, cornerRadius: shouldShowExpanded ? 18 : 14)
                                .stroke(Palette.ink(0.14), lineWidth: 0.5)
                        )
                        .shadow(
                            color: .black.opacity(shouldShowExpanded ? 0.30 : 0.18),
                            radius: shouldShowExpanded ? 12 : 6,
                            x: dockEdge == .right ? -2 : 2,
                            y: 1
                        )
                } else {
                    NotchPanelShape(
                        topExtension: shouldShowExpanded ? 14 : 3,
                        bottomRadius: shouldShowExpanded ? 24 : 12,
                        minHeight: notchHeight
                    )
                    .fill(IslandTheme(storedValue: islandTheme).palette.panel)
                }
            }
            .overlay {
                if isSideDocked && shouldShowExpanded {
                    SidePanelResizeHandles(
                        edge: dockEdge,
                        maxWidth: maxPanelWidth,
                        maxScreenHeight: effectiveWindowHeight,
                        sidePanelWidth: $sidePanelWidth,
                        sidePanelHeight: $sidePanelHeight,
                        isResizing: $isResizingSidePanel,
                        resizeHUDText: $resizeHUDText
                    )
                }
            }
            .offset(y: isSideDocked ? 0 : curtainOffset)
            .opacity(isSideDocked ? 1 : curtainOpacity)
            .onChange(of: showToolStatus) { _, newValue in
                guard !isSideDocked else {
                    displayedToolStatus = newValue
                    return
                }
                // Phase 1: entire bar slides up and fades out
                withAnimation(.easeIn(duration: 0.2)) {
                    curtainOffset = -notchHeight
                    curtainOpacity = 0
                }
                // Phase 2: switch width while hidden
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
                    displayedToolStatus = newValue
                }
                // Phase 3: entire bar slides back down
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                    withAnimation(.easeOut(duration: 0.25)) {
                        curtainOffset = 0
                        curtainOpacity = 1
                    }
                }
            }
            .onAppear { displayedToolStatus = showToolStatus }
            .scaleEffect(
                shouldShowPrehover ? NotchHoverInteraction.prehoverScale : 1,
                anchor: isSideDocked ? (dockEdge == .right ? .trailing : .leading) : .top
            )
            .contentShape(Rectangle())
            .onHover { hovering in
                // Keep the expanded drawer pinned while dragging an edge resize handle.
                if !hovering && isResizingSidePanel { return }
                // The pointer is on the island itself — what follow-up
                // reminders count as "reading this card" — whatever the
                // hover then does to the surface below.
                appState.followUps.pointerOverIsland = hovering
                // Idle indicator hover — delay un-hover to prevent oscillation when
                // the animated width change crosses the mouse position (#52).
                if showIdleIndicator {
                    if hovering {
                        hoverTimer?.invalidate()
                        hoverTimer = nil
                        withAnimation(NotchAnimation.micro) { idleHovered = true }
                    } else {
                        hoverTimer?.invalidate()
                        hoverTimer = Timer.scheduledTimer(withTimeInterval: 0.3, repeats: false) { _ in
                            Task { @MainActor in
                                withAnimation(NotchAnimation.micro) { idleHovered = false }
                            }
                        }
                    }
                    return
                }
                switch appState.surface {
                case .approvalCard, .questionCard: return
                case .completionCard:
                    // Completion card: mark entered on hover-in, block collapse until entered
                    if hovering {
                        appState.completionHasBeenEntered = true
                    } else if appState.completionHasBeenEntered || appState.deferCollapseOnMouseLeave {
                        // Mouse entered then left — allow collapse (immediate or deferred)
                        hoverTimer?.invalidate()
                        hoverTimer = nil
                        appState.deferCollapseOnMouseLeave = false
                        appState.cancelCompletionQueue()
                        withAnimation(NotchAnimation.close) {
                            appState.surface = .collapsed
                        }
                    }
                    return
                default: break
                }
                // Respect collapseOnMouseLeave setting
                if !hovering && !SettingsManager.shared.collapseOnMouseLeave { return }
                // Smart suppress: don't auto-expand when active session's terminal is foreground
                if hovering && smartSuppress {
                    if let delegate = NSApp.delegate as? AppDelegate,
                       let pc = delegate.panelController,
                       pc.isActiveTerminalForeground() {
                        return
                    }
                }

                isHovered = hovering
                if hovering {
                    hoverTimer?.invalidate()
                    let delay = NotchHoverInteraction.expandDelay(forSetting: hoverExpandDelay)
                    if delay == 0 {
                        // 0.00 s: the list opens as the pointer arrives, so there
                        // is no wait to acknowledge. It still opens the usual way.
                        hoverTimer = nil
                        hoverPhase = NotchHoverInteraction.nextPhase(from: hoverPhase, event: .mouseEntered)
                        expandOnHover()
                    } else {
                        // Immediate lightweight acknowledgement; a quick pass-through
                        // only ever plays this first stage and reverses.
                        withAnimation(NotchAnimation.hoverPrehover) {
                            hoverPhase = NotchHoverInteraction.nextPhase(from: hoverPhase, event: .mouseEntered)
                        }
                        // Delay full expansion to avoid accidental triggers
                        hoverTimer = Timer.scheduledTimer(withTimeInterval: delay, repeats: false) { _ in
                            Task { @MainActor in expandOnHover() }
                        }
                    }
                } else {
                    // Reverse the prehover acknowledgement right away…
                    withAnimation(NotchAnimation.hoverPrehover) {
                        hoverPhase = NotchHoverInteraction.nextPhase(from: hoverPhase, event: .mouseExited)
                    }
                    // …and collapse an expanded panel after a grace delay so an
                    // accidental mouse-out doesn't flicker it shut.
                    hoverTimer?.invalidate()
                    hoverTimer = Timer.scheduledTimer(withTimeInterval: NotchHoverInteraction.collapseDelay, repeats: false) { _ in
                        Task { @MainActor in
                            guard !isHovered else { return }
                            hoverPhase = NotchHoverInteraction.nextPhase(from: hoverPhase, event: .collapseDelayElapsed)
                            withAnimation(NotchAnimation.close) {
                                appState.surface = .collapsed
                            }
                        }
                    }
                }
            }
            .onChange(of: appState.surface) { _, newSurface in
                // The surface can change from outside the hover flow (auto-expand
                // cards, click-to-close, …) — keep the phase from going stale.
                if newSurface == .collapsed && !isHovered {
                    hoverPhase = .collapsed
                } else if newSurface.isExpanded && hoverPhase != .expanded {
                    hoverPhase = .expanded
                }
            }
            // Outside onHover on purpose: the hover region moves with the bar.
            .offset(x: isSideDocked ? 0 : (quotaReserve.shift + rightWingReserve / 2))

            Spacer(minLength: 0)
                .frame(width: 1)
                .allowsHitTesting(false)
        }
        // minHeight 0: the frame is the window's height even when the content
        // runs taller (without it the frame grows with its content), so the
        // measurement below is the window, and any overflow runs off the
        // bottom instead of pushing the notch bar off the top.
        .frame(
            maxWidth: .infinity,
            minHeight: 0,
            maxHeight: .infinity,
            alignment: isSideDocked ? (dockEdge == .right ? .topTrailing : .topLeading) : .top
        )
        // The hosting view fills the panel window, whose height is already
        // clamped to the screen.
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: {
            measuredWindowHeight = $0
            cardSpace.recordWindowHeight($0)
        }
        .environment(cardSpace)
        .environment(\.isSideDocked, isSideDocked)
        .environment(\.sideDrawerHeight, isSideDocked ? sideDrawerHeight : nil)
        // The expanded header's grouping tabs stay clear of the physical notch.
        .environment(\.sessionGroupingTabsRoom, SessionGroupingTabsLayout.room(
            panelWidth: panelWidth, notchWidth: notchW, hasNotch: effectiveHasNotch
        ))
        .animation(NotchAnimation.open, value: appState.surface)
    }
}


// MARK: - Compact Wings (notch-level, 32px height)

/// Left side: pixel character + status info
private struct CompactLeftWing: View {
    var appState: AppState
    let expanded: Bool
    let mascotSize: CGFloat
    let hasNotch: Bool
    let showToolStatus: Bool
    @AppStorage(SettingsKey.sessionGroupingMode) private var groupingMode = SettingsDefaults.sessionGroupingMode
    // Bound via @AppStorage so flipping the default mascot in Settings rerenders this view
    // even when AppState.primarySource wasn't recomputed (no session mutations in flight).
    @AppStorage(SettingsKey.defaultSource) private var settingsDefaultSource = SettingsDefaults.defaultSource
    @AppStorage(SettingsKey.showClaudeQuota) private var showClaudeQuota = SettingsDefaults.showClaudeQuota
    @AppStorage(SettingsKey.claudeQuotaChip) private var claudeQuotaChip = SettingsDefaults.claudeQuotaChip
    @AppStorage(SettingsKey.mascotStyle) private var mascotStyle = SettingsDefaults.mascotStyle

    private var displaySession: SessionSnapshot? {
        let sid = appState.rotatingSessionId ?? appState.activeSessionId ?? appState.sessions.keys.sorted().first
        guard let sid else { return nil }
        return appState.sessions[sid]
    }
    private var displaySource: String {
        // Honor user's configured default mascot whenever nothing is actively
        // happening. Covers no-session and all-idle equally (#149) — without
        // this, an idle session's source overrides the user preference.
        if displayStatus == .idle { return settingsDefaultSource }
        // Prefer mascotSource so a Cursor/Codex session with empty hook source
        // still resolves via termBundleId instead of falling through to Clawd.
        if let s = displaySession {
            let resolved = s.mascotSource
            if !resolved.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                return resolved
            }
        }
        return appState.primarySource
    }
    private var displayStatus: AgentStatus { displaySession?.status ?? .idle }
    /// The shown session's tool, read from that session's own row: open,
    /// the header keeps following it (a tool that ends lingers on the bar
    /// it closes to), without redrawing on every other session's update.
    private var liveTool: String? {
        let sid = appState.rotatingSessionId ?? appState.activeSessionId
            ?? appState.sessionListEntries.keys.sorted().first
        // A row comes and goes with its session.
        _ = appState.totalSessionCount
        return sid.flatMap { appState.sessionRow(for: $0)?.snapshot.currentTool }
    }
    /// The Pixel critter's done / error poses (`MascotOutcome.collapsed`):
    /// error while the shown session sits idle after a failed turn, done
    /// while the completion glance shows and nothing is running or waiting.
    /// Classic reads neither, so it doesn't redraw on them.
    private var displayOutcome: MascotOutcome? {
        guard MascotStyle(setting: mascotStyle) == .critter else { return nil }
        return MascotOutcome.collapsed(
            status: displayStatus,
            lastTurnFailed: displaySession?.lastTurnFailed == true,
            completionGlance: appState.glanceCompletionActive
        )
    }
    @State private var shownTool: String?
    @State private var lingerTimer: Timer?

    var body: some View {
        HStack(spacing: 6) {
            if expanded {
                AppLogoView(size: 36, showBackground: false)
                if appState.totalSessionCount > 1 {
                    SessionGroupingTabs(mode: $groupingMode)
                }
            } else {
                MascotView(source: displaySource, status: displayStatus, size: mascotSize, outcome: displayOutcome)
                    .id(displaySource)
                    .transition(.opacity)
                    .animation(.easeInOut(duration: 0.3), value: displaySource)

                // On notch screens, show tool name only (no description, space is tight)
                if hasNotch, showToolStatus, let tool = shownTool {
                    Text(ToolNameDisplay.compact(tool))
                        .font(.system(size: 10, weight: .medium, design: .monospaced))
                        .foregroundStyle(toolStatusColor(tool))
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .frame(maxWidth: ToolNameDisplay.compactMaxWidth, alignment: .leading)
                        .transition(.opacity)
                        .help(tool)
                } else if let limit = QuotaChip.limit(appState: appState, enabled: showClaudeQuota, modeRaw: claudeQuotaChip),
                          let snapshot = appState.claudeQuota.snapshot {
                    // Plan-limit chip takes the tool slot while no tool is
                    // running: window label + ring + percent, all windows in
                    // the tooltip.
                    QuotaChip(
                        limit: limit,
                        snapshot: snapshot,
                        stale: appState.claudeQuota.lastError != nil,
                        showsPace: QuotaChip.paceFits(mascotSize: mascotSize)
                    )
                        .fixedSize()
                        .background(GeometryReader { geo in
                            Color.clear.preference(key: QuotaChipWidthKey.self, value: geo.size.width)
                        })
                        .transition(.opacity)
                }
            }
        }
        .padding(.leading, 6)
        .clipped()
        .onChange(of: liveTool) { _, newTool in
            lingerTimer?.invalidate()
            if let newTool {
                withAnimation(.easeInOut(duration: 0.2)) { shownTool = newTool }
            } else {
                lingerTimer = Timer.scheduledTimer(withTimeInterval: 2.0, repeats: false) { _ in
                    DispatchQueue.main.async {
                        withAnimation(.easeOut(duration: 0.3)) { shownTool = nil }
                    }
                }
            }
        }
        // Session rotation: immediately sync tool to avoid stale linger from previous session
        .onChange(of: appState.rotatingSessionId) { _, _ in
            lingerTimer?.invalidate()
            let newTool = liveTool
            withAnimation(.easeInOut(duration: 0.2)) { shownTool = newTool }
        }
    }
}

/// The expanded header's session grouping tabs.
struct SessionGroupingTab {
    /// SettingsKey.sessionGroupingMode value.
    let tag: String
    /// Drawn in the 5×7 pixel font, which has Latin capitals only — so the
    /// tabs read the same in every language; the tooltip names them.
    let pixelLabel: String
    /// For a header too narrow for the words (SessionGroupingTabsLayout).
    let shortPixelLabel: String
    /// L10n key of the spelled-out name (tooltip, VoiceOver).
    let nameKey: String

    static let all = [
        SessionGroupingTab(tag: "all", pixelLabel: "ALL", shortPixelLabel: "ALL", nameKey: "group_all"),
        SessionGroupingTab(tag: "status", pixelLabel: "STATUS", shortPixelLabel: "STA", nameKey: "group_status"),
        SessionGroupingTab(tag: "cli", pixelLabel: "AGENT", shortPixelLabel: "AGT", nameKey: "group_cli"),
    ]
}

/// Size of the grouping tabs, and when the header is too narrow for them.
///
/// The expanded header sits in the menu bar: on a notched screen its left
/// wing ends where the notch begins, and the spelled-out tabs (≈40pt wider
/// than the old ALL / STA / CLI) fit beside a notch of up to 200pt on the
/// narrowest (580pt) panel — MacBook notches are ≈185pt. Past that they fall
/// back to three-letter labels rather than run under the notch.
enum SessionGroupingTabsLayout {
    static let pixelSize: CGFloat = 1.3
    static let horizontalPadding: CGFloat = 5
    static let spacing: CGFloat = 1
    /// The drawn strip, and the taller hit target each tab gets around it.
    static let stripHeight: CGFloat = 17
    static let hitHeight: CGFloat = 24

    /// What the expanded header's left wing puts before the tabs: its leading
    /// padding, the 36pt logo and the spacing after it (CompactLeftWing).
    static let leadingChrome: CGFloat = 6 + 36 + 6
    /// Clearance kept between the tabs and the notch.
    static let notchGap: CGFloat = 4

    /// PixelText's width for `text`: 5 dots and a gap per glyph, no trailing gap.
    static func labelWidth(_ text: String, pixelSize: CGFloat = pixelSize) -> CGFloat {
        guard !text.isEmpty else { return 0 }
        return CGFloat(text.count) * 6 * pixelSize - pixelSize
    }

    /// Width of the whole tab strip.
    static func width(short: Bool) -> CGFloat {
        let tabs = SessionGroupingTab.all
        let labels = tabs.reduce(CGFloat(0)) { $0 + labelWidth(short ? $1.shortPixelLabel : $1.pixelLabel) }
        return labels + CGFloat(tabs.count) * horizontalPadding * 2 + CGFloat(tabs.count - 1) * spacing
    }

    /// Room the expanded header leaves the tabs. On a notched screen that is
    /// the wing beside the notch; elsewhere the left half of the panel (the
    /// right half holds the buttons).
    static func room(panelWidth: CGFloat, notchWidth: CGFloat, hasNotch: Bool) -> CGFloat {
        let wing = hasNotch ? (panelWidth - notchWidth) / 2 : panelWidth / 2
        return wing - leadingChrome - notchGap
    }

    static func usesShortLabels(room: CGFloat) -> Bool {
        width(short: false) > room
    }
}

private struct SessionGroupingTabsRoomKey: EnvironmentKey {
    static let defaultValue: CGFloat = .infinity
}

private struct IsSideDockedKey: EnvironmentKey {
    static let defaultValue = false
}

private struct SideDrawerHeightKey: EnvironmentKey {
    static let defaultValue: CGFloat? = nil
}

extension EnvironmentValues {
    /// Width the expanded header leaves the grouping tabs
    /// (SessionGroupingTabsLayout.room), set by NotchPanelView.
    var sessionGroupingTabsRoom: CGFloat {
        get { self[SessionGroupingTabsRoomKey.self] }
        set { self[SessionGroupingTabsRoomKey.self] = newValue }
    }

    var isSideDocked: Bool {
        get { self[IsSideDockedKey.self] }
        set { self[IsSideDockedKey.self] = newValue }
    }

    var sideDrawerHeight: CGFloat? {
        get { self[SideDrawerHeightKey.self] }
        set { self[SideDrawerHeightKey.self] = newValue }
    }
}

/// Right side: project name + session count (detailed) or just count (simple)
private struct CompactRightWing: View {
    var appState: AppState
    let expanded: Bool
    let hasNotch: Bool
    @ObservedObject private var l10n = L10n.shared
    @AppStorage(SettingsKey.soundEnabled) private var soundEnabled = SettingsDefaults.soundEnabled
    @AppStorage(SettingsKey.showToolStatus) private var showToolStatus = SettingsDefaults.showToolStatus
    @AppStorage(SettingsKey.showSessionDots) private var showSessionDots = SettingsDefaults.showSessionDots
    @AppStorage(SettingsKey.quietHoursEnabled) private var quietHoursEnabled = SettingsDefaults.quietHoursEnabled
    @AppStorage(SettingsKey.quietHoursStart) private var quietHoursStart = SettingsDefaults.quietHoursStart
    @AppStorage(SettingsKey.quietHoursEnd) private var quietHoursEnd = SettingsDefaults.quietHoursEnd

    /// Re-evaluated on every re-render; the compact bar redraws often enough
    /// that the moon appears/disappears close to the window edges.
    private var inQuietHours: Bool {
        guard soundEnabled, quietHoursEnabled else { return false }
        let c = Calendar.current.dateComponents([.hour, .minute], from: Date())
        return SoundManager.isInQuietHours(
            minutesSinceMidnight: (c.hour ?? 0) * 60 + (c.minute ?? 0),
            start: quietHoursStart,
            end: quietHoursEnd
        )
    }

    private var displaySessionId: String? {
        appState.rotatingSessionId ?? appState.activeSessionId ?? appState.sessions.keys.sorted().first
    }
    private var projectName: String? {
        guard let sid = displaySessionId, let cwd = appState.sessions[sid]?.cwd, !cwd.isEmpty else { return nil }
        return (cwd as NSString).lastPathComponent
    }

    var body: some View {
        HStack(spacing: 6) {
            if expanded {
                ExpandedHeaderControls(appState: appState, soundEnabled: $soundEnabled)
            } else {
                // Quiet hours active — explains why event sounds are silent.
                if inQuietHours {
                    Image(systemName: "moon.fill")
                        .font(.system(size: 8, weight: .bold))
                        .foregroundStyle(Palette.ink(0.5))
                        .help(l10n["quiet_hours"])
                }

                // Glance completion dot — an agent finished while collapsed;
                // cleared as soon as the panel expands.
                if appState.glanceCompletionActive {
                    Circle()
                        .fill(Palette.current.workingBright)
                        .frame(width: 7, height: 7)
                        .shadow(color: Palette.current.workingBright.opacity(0.7), radius: 3)
                }

                // A question the island is not showing (auto-expand off, or
                // Smart Suppress) gets its own badge: clicking the collapsed bar
                // opens that card. A follow-up reminder bounces it like the bell.
                if appState.hiddenPendingQuestionSessionId != nil {
                    Image(systemName: "questionmark.bubble.fill")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(Palette.current.caution)
                        .modifier(WaitingBadgePulse())
                        .symbolEffect(.bounce, value: appState.followUps.hintPulse)
                        .help(l10n["question_waiting_hint"])
                } else if appState.followUps.hintActive {
                    // Follow-up reminder fired while collapsed (auto-expand off, or
                    // an unseen completion): badge the bell and bounce it on each
                    // reminder, until the island is opened or the item resolves.
                    Image(systemName: "bell.badge.fill")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(Palette.current.caution)
                        .symbolEffect(.bounce, value: appState.followUps.hintPulse)
                        .help(l10n["follow_up_hint"])
                } else if appState.status == .waitingApproval || appState.status == .waitingQuestion {
                    // Pending approval/question badge
                    Image(systemName: "bell.fill")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(Palette.current.caution)
                        .modifier(WaitingBadgePulse())
                }

                if showSessionDots {
                    // One dot per session in its status colour, in place of the count.
                    CompactSessionDots(appState: appState)
                } else if showToolStatus {
                    // Detailed mode: session count (project name is shown in center on non-notch)
                    HStack(spacing: 1) {
                        let active = appState.activeSessionCount
                        let total = appState.totalSessionCount
                        if active > 0 {
                            Text("\(active)")
                                .foregroundStyle(Palette.current.workingBright)
                            Text("/")
                                .foregroundStyle(Palette.ink(0.5))
                        }
                        Text("\(total)")
                            .foregroundStyle(Palette.ink(0.9))
                    }
                    .font(.system(size: 12, weight: .semibold, design: .monospaced))
                } else {
                    // Simple mode: original session count only
                    HStack(spacing: 1) {
                        let active = appState.activeSessionCount
                        let total = appState.totalSessionCount
                        if active > 0 {
                            Text("\(active)")
                                .foregroundStyle(Palette.current.workingBright)
                            Text("/")
                                .foregroundStyle(Palette.ink(0.5))
                        }
                        Text("\(total)")
                            .foregroundStyle(Palette.ink(0.9))
                    }
                    .font(.system(size: 13, weight: .bold, design: .monospaced))
                }
            }
        }
        .padding(.trailing, 6)
        // Its natural width, reported so the collapsed bar can make room for
        // it clear of the notch (CompactRightWingLayout).
        .fixedSize(horizontal: true, vertical: false)
        .background(GeometryReader { geo in
            Color.clear.preference(key: CompactRightWingWidthKey.self, value: expanded ? 0 : geo.size.width)
        })
    }
}

/// The pulse on a waiting badge, for as long as an approval or a question
/// waits behind the collapsed bar. It runs on the island's clock (FrameClock):
/// `symbolEffect(.pulse, options: .repeating)` updated on every display frame
/// and laid the island out each time. With Reduce Motion, or while the
/// island's animations are held, the badge holds still (a one-off follow-up
/// bounce still marks a reminder).
private struct WaitingBadgePulse: ViewModifier {
    @ObservedObject private var animationGate = MascotAnimationGate.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        if animationGate.animationsActive && !reduceMotion {
            FrameClock(interval: FrameTicker.step) { now in
                content.opacity(0.45 + 0.55 * MascotMotion.glowPulse(now))
            }
        } else {
            content
        }
    }
}

// MARK: - Tool Status Helpers

/// Accent color for each tool category — shared between notch and non-notch views
private func toolStatusColor(_ tool: String) -> Color {
    switch tool.lowercased() {
    case "bash", "running command": return Palette.current.workingBright
    case "edit", "write", "editing": return Color(red: 0.5, green: 0.7, blue: 1.0)
    case "read", "reading": return Color(red: 0.9, green: 0.8, blue: 0.4)
    case "grep", "glob", "searching", "calling mcp": return Color(red: 0.8, green: 0.6, blue: 1.0)
    case "agent", "delegating": return Color(red: 1.0, green: 0.6, blue: 0.4)
    case "compacting": return Color(red: 0.4, green: 0.85, blue: 0.9)
    default: return Palette.ink(0.7)
    }
}

enum SessionLiveOutputDisplay {
    static func summary(for session: SessionSnapshot?, maxCharacters: Int = 160) -> String? {
        guard maxCharacters > 0,
              let session,
              session.status != .idle,
              SessionSnapshot.normalizedSupportedSource(session.source) == "codex",
              let liveOutput = session.liveCodexOutput else { return nil }

        // Streamed replies are Markdown; flatten it so the one-line bar shows
        // words, not `##`, `**` or table pipes. Cached: the bar re-renders
        // far more often than the output changes.
        let flattened = ChatMessageTextFormatter.markdownPreview(liveOutput, singleLine: true)
        let normalized = String(flattened.characters)
            .components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
        guard !normalized.isEmpty else { return nil }
        guard normalized.count > maxCharacters else { return normalized }
        if maxCharacters == 1 { return "\u{2026}" }
        return String(normalized.prefix(maxCharacters - 1)) + "\u{2026}"
    }
}

// MARK: - Compact Tool Status (non-notch center area)

/// What the collapsed bar's centre leads with: the project folder, or the
/// session title when "Show project name" is off. Capped in width — an
/// AI-generated title runs to dozens of characters and would otherwise push
/// the tool and its description out of the bar. A short label still hugs its
/// text, and gives way when the bar is narrower still.
struct CompactContextLabel: View {
    let text: String

    static let fontSize: CGFloat = 11
    static let maxWidth: CGFloat = 120

    var body: some View {
        Text(text)
            .font(.system(size: Self.fontSize, weight: .medium, design: .monospaced))
            .foregroundStyle(Palette.ink(0.8))
            .lineLimit(1)
            .truncationMode(.tail)
            .huggingWidth(upTo: Self.maxWidth)
    }
}

/// Shows the current tool activity in the center of the bar on non-notch screens.
/// Keeps the last tool visible for a short linger period to avoid flashing.
private struct CompactToolStatus: View {
    var appState: AppState

    /// Single source of truth: all fields derive from the same session.
    private var displaySessionId: String? {
        appState.rotatingSessionId ?? appState.activeSessionId ?? appState.sessions.keys.sorted().first
    }
    private var displaySession: SessionSnapshot? {
        guard let sid = displaySessionId else { return nil }
        return appState.sessions[sid]
    }
    private var liveTool: String? { displaySession?.currentTool }
    private var liveDesc: String? { displaySession?.toolDescription }
    private var liveOutput: String? { SessionLiveOutputDisplay.summary(for: displaySession) }
    private var displayStatus: AgentStatus { displaySession?.status ?? .idle }
    @AppStorage(SettingsKey.showProjectName) private var showProjectName = SettingsDefaults.showProjectName
    private var projectName: String? {
        let folder = displaySession?.cwd.flatMap { $0.isEmpty ? nil : ($0 as NSString).lastPathComponent }
        return SessionHeadline.contextLabel(
            projectName: folder,
            session: displaySession,
            showProjectName: showProjectName
        )
    }

    @State private var shownTool: String?
    @State private var shownDesc: String?
    @State private var lingerTimer: Timer?

    /// Extract meaningful part of description — file paths show last component
    private func shortDesc(_ desc: String) -> String {
        let trimmed = desc.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.contains("/") {
            return (trimmed as NSString).lastPathComponent
        }
        return trimmed
    }

    /// Whether the current session is doing any work (not idle)
    private var isWorking: Bool { displayStatus != .idle }

    var body: some View {
        HStack(spacing: 5) {
            // Project name — shown whenever the session is not idle
            if isWorking, let project = projectName {
                CompactContextLabel(text: project)
                    .id("center-project-\(displaySessionId ?? "")")
                    .transition(.opacity)
            }

            // Tool status or thinking indicator
            if let tool = shownTool {
                TypingIndicator(fontSize: 11, label: ToolNameDisplay.compact(tool, maxCharacters: 32), bright: true, color: toolStatusColor(tool))
                    .id("tool-\(tool)-\(appState.rotatingSessionId ?? "")")
                    .help(tool)
                if let desc = shownDesc {
                    MorphText(
                        text: shortDesc(desc),
                        font: .system(size: 11, weight: .medium, design: .monospaced),
                        color: Palette.ink(0.7),
                        streamsRapidly: displaySession.map {
                            SessionSnapshot.rapidStreamingSources.contains($0.source)
                        } ?? false
                    )
                    .truncationMode(.tail)
                }
            } else if let liveOutput {
                Text("$")
                    .fontWeight(.bold)
                    .foregroundStyle(Palette.current.accent)
                MorphText(
                    text: liveOutput,
                    font: .system(size: 11, weight: .medium, design: .monospaced),
                    color: Palette.ink(0.78)
                )
                .truncationMode(.tail)
                .help(liveOutput)
            } else if displayStatus == .processing {
                TypingIndicator(fontSize: 11, label: L10n.shared["typing_thinking"], bright: true)
                    .id("thinking-\(appState.rotatingSessionId ?? "")")
            }
        }
        .font(.system(size: 11, weight: .medium, design: .monospaced))
        .lineLimit(1)
        .padding(.leading, 6)
        .animation(.easeInOut(duration: 0.25), value: shownTool)
        .animation(.easeInOut(duration: 0.15), value: shownDesc)
        .animation(.easeInOut(duration: 0.3), value: appState.rotatingSessionId)
        .onChange(of: liveTool) { _, newTool in
            lingerTimer?.invalidate()
            if let newTool {
                shownTool = newTool
                shownDesc = liveDesc
            } else {
                lingerTimer = Timer.scheduledTimer(withTimeInterval: 2.0, repeats: false) { _ in
                    DispatchQueue.main.async {
                        withAnimation(.easeOut(duration: 0.3)) {
                            shownTool = nil
                            shownDesc = nil
                        }
                    }
                }
            }
        }
        .onChange(of: liveDesc) { _, newDesc in
            if liveTool != nil { shownDesc = newDesc }
        }
        // Session rotation: immediately sync to avoid stale linger from previous session
        .onChange(of: appState.rotatingSessionId) { _, _ in
            lingerTimer?.invalidate()
            withAnimation(.easeInOut(duration: 0.2)) {
                shownTool = liveTool
                shownDesc = liveDesc
            }
        }
    }
}

struct NotchIconButton: View {
    let icon: String
    var tint: Color = Palette.ink(1)
    var tooltip: String? = nil
    var accessibilityTitle: String? = nil
    let action: () -> Void
    @State private var hovering = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.isEnabled) private var isEnabled

    /// The drawn circle, and the hit target around it.
    static let circleSize: CGFloat = 22
    static let hitSize: CGFloat = 24

    var body: some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(tint.opacity(isEnabled ? (hovering ? 1.0 : 0.85) : 0.3))
                .frame(width: Self.circleSize, height: Self.circleSize)
                .background(
                    Circle()
                        .fill(tint.opacity(isEnabled && hovering ? 0.2 : 0.08))
                )
                .scaleEffect(isEnabled && hovering && !reduceMotion ? 1.1 : 1.0)
                .frame(width: Self.hitSize, height: Self.hitSize)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { h in withAnimation(NotchAnimation.micro) { hovering = h } }
        .help(tooltip ?? "")
        // Icon-only: VoiceOver would otherwise read the symbol name
        // ("gearshape"), in English, instead of what the button does.
        .accessibilityLabel(accessibilityTitle ?? tooltip ?? icon)
    }
}

/// The expanded header's buttons: remove idle cards (on the session list,
/// while it has some), sound, Settings, and Quit, which asks once.
private struct ExpandedHeaderControls: View {
    var appState: AppState
    @Binding var soundEnabled: Bool
    @AppStorage(SettingsKey.listOnlyClaudeDesktopSessions) private var desktopOnly = SettingsDefaults.listOnlyClaudeDesktopSessions
    @StateObject private var quit = QuitConfirmation()
    @ObservedObject private var l10n = L10n.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// Only where it can act: an approval, question or completion card has
    /// nothing to remove, and a greyed-out trash can there only raised the
    /// question why. It leads the row, so coming and going moves nothing else.
    /// (The banner's cards are a subset of these, so it never outlives the button.)
    private var showsRemoveIdle: Bool {
        appState.surface == .sessionList && appState.removableIdleSessions.any(desktopOnly: desktopOnly)
    }

    var body: some View {
        // 4pt between 24pt hit targets keeps the 6pt gap between the circles.
        HStack(spacing: 4) {
            if showsRemoveIdle {
                // Tinted like the banner while it is up; a second click puts it away.
                NotchIconButton(icon: "trash",
                                tint: appState.pendingIdleSessionRemoval != nil ? IdleSessionRemovalBanner.tint : Palette.ink(1),
                                tooltip: l10n["remove_idle_sessions_help"],
                                accessibilityTitle: l10n["remove_idle_sessions"]) {
                    appState.toggleIdleSessionRemovalRequest()
                    // A confirmation Esc cancels: the island takes the
                    // keyboard for it, or the Esc goes to the app in front
                    // (in a terminal, it stops the agent's turn).
                    if appState.pendingIdleSessionRemoval != nil { PanelKeyboard.take() }
                }
                .accessibilityIdentifier("removeIdleSessions")
                .transition(.opacity)
            }
            NotchIconButton(icon: soundEnabled ? "speaker.wave.2" : "speaker.slash", tooltip: soundEnabled ? l10n["mute"] : l10n["enable_sound_tooltip"]) {
                soundEnabled.toggle()
            }
            NotchIconButton(icon: "gearshape", tooltip: l10n["settings"]) {
                SettingsWindowController.shared.show()
            }
            QuitConfirmButton(confirmation: quit)
        }
        // The pill is wider than the icon: the other buttons slide over to
        // make room, or with Reduce Motion simply move.
        .animation(reduceMotion ? nil : NotchAnimation.micro, value: quit.isArmed)
        .animation(reduceMotion ? nil : NotchAnimation.micro, value: showsRemoveIdle)
    }
}

/// The power button, which asks once (QuitConfirmation): the first click
/// turns it into a red "QUIT?" pill, a second click within three seconds
/// quits. The pill grows to the left, so the pointer that armed it stays on
/// it; leaving it reverts the button. The row it sits in owns the
/// confirmation, so it can animate (and make room for) the wider pill.
struct QuitConfirmButton: View {
    @ObservedObject var confirmation: QuitConfirmation
    @ObservedObject private var l10n = L10n.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hovering = false

    static var tint: Color { Palette.current.alert }
    /// The pill's text: lighter than `tint`, for contrast on its red fill.
    static let pillText = Color(red: 1.0, green: 0.55, blue: 0.55)
    static let pillFontSize: CGFloat = 10
    static let pillPadding: CGFloat = 7

    /// The armed pill's width for its (localized) text — kept short enough
    /// to fit beside the notch (see PanelChromeTests).
    static func pillWidth(for text: String) -> CGFloat {
        MonospacedTextMetrics.width(of: text, fontSize: pillFontSize).rounded(.up) + pillPadding * 2
    }

    init(confirmation: QuitConfirmation) {
        self.confirmation = confirmation
    }

    var body: some View {
        let armed = confirmation.isArmed
        Button {
            confirmation.press()
        } label: {
            ZStack(alignment: .trailing) {
                if armed {
                    Text(l10n["quit_confirm"])
                        .font(.system(size: Self.pillFontSize, weight: .bold, design: .monospaced))
                        .foregroundStyle(Self.pillText)
                        .lineLimit(1)
                        .fixedSize()
                        .padding(.horizontal, Self.pillPadding)
                        .frame(height: NotchIconButton.circleSize)
                        .background(Capsule().fill(Self.tint.opacity(hovering ? 0.26 : 0.18)))
                        .transition(.opacity)
                } else {
                    Image(systemName: "power")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(Self.tint.opacity(hovering ? 1.0 : 0.85))
                        .frame(width: NotchIconButton.circleSize, height: NotchIconButton.circleSize)
                        .background(Circle().fill(Self.tint.opacity(hovering ? 0.2 : 0.08)))
                        .scaleEffect(hovering && !reduceMotion ? 1.1 : 1.0)
                        .transition(.opacity)
                }
            }
            .frame(minWidth: NotchIconButton.hitSize, minHeight: NotchIconButton.hitSize, alignment: .trailing)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { h in
            withAnimation(NotchAnimation.micro) { hovering = h }
            if !h { confirmation.cancel() }
        }
        .onDisappear { confirmation.cancel() }
        .onChange(of: armed) { _, isArmed in
            // The label changes under VoiceOver's cursor without being read.
            if isArmed { AccessibilityNotification.Announcement(l10n["quit_confirm_hint"]).post() }
        }
        .help(armed ? l10n["quit_confirm_hint"] : l10n["quit"])
        .accessibilityLabel(armed ? l10n["quit_confirm_hint"] : l10n["quit"])
    }
}

/// The grouping tabs in the 5×7 pixel font, spelled out (ALL · STATUS ·
/// AGENT) where the header has room for them.
private struct SessionGroupingTabs: View {
    @Binding var mode: String
    @Environment(\.sessionGroupingTabsRoom) private var room
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ObservedObject private var l10n = L10n.shared
    @State private var hoveredTag: String?

    static var selectedColor: Color { Palette.current.working }
    /// ≈7:1 on black — the thin pixel strokes need more than the AA minimum.
    static var inactiveColor: Color { Palette.ink(0.62) }

    var body: some View {
        let layout = SessionGroupingTabsLayout.self
        let short = layout.usesShortLabels(room: room)
        HStack(spacing: layout.spacing) {
            ForEach(SessionGroupingTab.all, id: \.tag) { tab in
                let selected = mode == tab.tag
                Button {
                    withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.15)) { mode = tab.tag }
                } label: {
                    PixelText(
                        text: short ? tab.shortPixelLabel : tab.pixelLabel,
                        color: selected ? Self.selectedColor
                            : (hoveredTag == tab.tag ? Palette.ink(0.9) : Self.inactiveColor),
                        pixelSize: layout.pixelSize
                    )
                    .padding(.horizontal, layout.horizontalPadding)
                    .frame(height: layout.stripHeight)
                    .background(Rectangle().fill(selected ? Palette.ink(0.1) : .clear))
                    // Taller than the strip it draws: a 24pt target.
                    .frame(height: layout.hitHeight)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .onHover { hoveredTag = $0 ? tab.tag : (hoveredTag == tab.tag ? nil : hoveredTag) }
                // The pixel glyphs are drawn, not text: without a label
                // VoiceOver reads nothing.
                .help(l10n[tab.nameKey])
                .accessibilityLabel(l10n[tab.nameKey])
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
        .background(Rectangle().fill(Palette.ink(0.05)).frame(height: layout.stripHeight))
        .overlay(Rectangle().stroke(Palette.ink(0.1), lineWidth: 1).frame(height: layout.stripHeight))
    }
}

// MARK: - Idle Indicator Bar

private struct IdleIndicatorBar: View {
    let mascotSize: CGFloat
    let compactWingWidth: CGFloat
    let notchW: CGFloat
    let notchHeight: CGFloat
    let hasNotch: Bool
    let hovered: Bool
    @ObservedObject private var l10n = L10n.shared
    @AppStorage(SettingsKey.soundEnabled) private var soundEnabled = SettingsDefaults.soundEnabled
    @AppStorage(SettingsKey.defaultSource) private var defaultSource = SettingsDefaults.defaultSource
    @StateObject private var quit = QuitConfirmation()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 0) {
            // Left: mascot
            HStack(spacing: 6) {
                MascotView(source: defaultSource, status: .idle, size: mascotSize)
                    .opacity(hovered ? 0.9 : 0.5)
            }
            .padding(.leading, 6)

            Spacer(minLength: hasNotch ? notchW : 0)

            // Right: expanded shows text + buttons, collapsed shows nothing
            if hovered {
                HStack(spacing: 8) {
                    // Gives way to the quit pill: the hovered bar is only a
                    // little wider than its buttons.
                    if !quit.isArmed {
                        Text("0")
                            .font(.system(size: 13, weight: .bold, design: .monospaced))
                            .foregroundStyle(Palette.ink(0.5))
                    }

                    HStack(spacing: 4) {
                        NotchIconButton(icon: soundEnabled ? "speaker.wave.2" : "speaker.slash", tooltip: soundEnabled ? l10n["mute"] : l10n["enable_sound_tooltip"]) {
                            soundEnabled.toggle()
                        }
                        NotchIconButton(icon: "gearshape", tooltip: l10n["settings"]) {
                            SettingsWindowController.shared.show()
                        }
                        QuitConfirmButton(confirmation: quit)
                    }
                }
                .padding(.trailing, 6)
                .transition(.opacity)
            }
        }
        .frame(height: notchHeight)
        .animation(NotchAnimation.micro, value: hovered)
        // The buttons go with the hover, and an armed pill with them
        // (QuitConfirmButton cancels when it disappears).
        .animation(reduceMotion ? nil : NotchAnimation.micro, value: quit.isArmed)
    }
}

// MARK: - Approval Bar (below notch, auto-expanded)

private struct ApprovalToolDetailView: View {
    let tool: String
    let toolInput: [String: Any]?
    var maxLines: Int? = nil
    @AppStorage(SettingsKey.contentFontSize) private var contentFontSize = SettingsDefaults.contentFontSize

    /// Follows Content Font Size, like the rest of the card (and the session
    /// list, which shows this view under "Details").
    private var type: NotchCardTypography { NotchCardTypography(contentFontSize: contentFontSize) }

    private var filePath: String? {
        toolInput?["file_path"] as? String
    }

    var body: some View {
        Group {
            switch tool {
            // "bash" is how DeepSeek Harness, OpenCode and pi name it.
            case "Bash", "bash":
                VStack(alignment: .leading, spacing: 2) {
                    if let cmd = toolInput?["command"] as? String {
                        HStack(alignment: .top, spacing: 4) {
                            Text("$")
                                .font(.system(size: type.body, weight: .bold, design: .monospaced))
                                .foregroundStyle(Palette.current.working)
                            Text(cmd)
                                .font(.system(size: type.body, design: .monospaced))
                                .foregroundStyle(Palette.ink(0.85))
                                .lineLimit(maxLines)
                        }
                    }
                    if let desc = toolInput?["description"] as? String, !desc.isEmpty {
                        Text(desc)
                            .font(.system(size: type.secondary, design: .monospaced))
                            .foregroundStyle(Palette.ink(0.55))
                            .lineLimit(maxLines)
                    }
                }

            case "Edit":
                VStack(alignment: .leading, spacing: 3) {
                    if let fp = filePath {
                        Text(fp)
                            .font(.system(size: type.caption, design: .monospaced))
                            .foregroundStyle(Palette.ink(0.5))
                            .lineLimit(1)
                            .truncationMode(.head)
                    }
                    if let old = toolInput?["old_string"] as? String {
                        HStack(alignment: .top, spacing: 4) {
                            Text("−")
                                .font(.system(size: type.body, weight: .bold, design: .monospaced))
                                .foregroundStyle(Palette.current.alert)
                            Text(old.prefix(120))
                                .font(.system(size: type.secondary, design: .monospaced))
                                .foregroundStyle(Palette.current.alert.opacity(0.85))
                                .lineLimit(maxLines ?? 2)
                        }
                    }
                    if let new = toolInput?["new_string"] as? String {
                        HStack(alignment: .top, spacing: 4) {
                            Text("+")
                                .font(.system(size: type.body, weight: .bold, design: .monospaced))
                                .foregroundStyle(Palette.current.working)
                            Text(new.prefix(120))
                                .font(.system(size: type.secondary, design: .monospaced))
                                .foregroundStyle(Palette.current.working.opacity(0.7))
                                .lineLimit(maxLines ?? 2)
                        }
                    }
                }

            case "Write":
                VStack(alignment: .leading, spacing: 3) {
                    if let fp = filePath {
                        Text(fp)
                            .font(.system(size: type.caption, design: .monospaced))
                            .foregroundStyle(Palette.ink(0.5))
                            .lineLimit(1)
                            .truncationMode(.head)
                    }
                    if let content = toolInput?["content"] as? String {
                        Text(content.prefix(200))
                            .font(.system(size: type.secondary, design: .monospaced))
                            .foregroundStyle(Palette.ink(0.6))
                            .lineLimit(maxLines ?? 4)
                    }
                }

            case "Read":
                VStack(alignment: .leading, spacing: 2) {
                    if let fp = filePath {
                        Text(fp)
                            .font(.system(size: type.secondary, design: .monospaced))
                            .foregroundStyle(Palette.ink(0.7))
                            .lineLimit(1)
                            .truncationMode(.head)
                    }
                    if let offset = toolInput?["offset"] as? Int,
                       let limit = toolInput?["limit"] as? Int {
                        Text("\(L10n.shared["lines"]) \(offset + 1)–\(offset + limit)")
                            .font(.system(size: type.caption, design: .monospaced))
                            .foregroundStyle(Palette.ink(0.5))
                            .lineLimit(1)
                    }
                }

            case "Grep":
                VStack(alignment: .leading, spacing: 2) {
                    if let pattern = toolInput?["pattern"] as? String {
                        HStack(alignment: .top, spacing: 4) {
                            Text("/")
                                .font(.system(size: type.body, weight: .bold, design: .monospaced))
                                .foregroundStyle(Color(red: 0.9, green: 0.6, blue: 0.9))
                            Text(pattern)
                                .font(.system(size: type.body, design: .monospaced))
                                .foregroundStyle(Color(red: 0.9, green: 0.6, blue: 0.9).opacity(0.8))
                                .lineLimit(maxLines ?? 2)
                        }
                    }
                    if let path = toolInput?["path"] as? String {
                        Text(path)
                            .font(.system(size: type.caption, design: .monospaced))
                            .foregroundStyle(Palette.ink(0.5))
                            .lineLimit(1)
                            .truncationMode(.head)
                    }
                }

            case "Glob":
                VStack(alignment: .leading, spacing: 2) {
                    if let pattern = toolInput?["pattern"] as? String {
                        Text(pattern)
                            .font(.system(size: type.body, design: .monospaced))
                            .foregroundStyle(Color(red: 0.6, green: 0.8, blue: 1.0))
                            .lineLimit(maxLines ?? 2)
                    }
                    if let path = toolInput?["path"] as? String {
                        Text(path)
                            .font(.system(size: type.caption, design: .monospaced))
                            .foregroundStyle(Palette.ink(0.5))
                            .lineLimit(1)
                            .truncationMode(.head)
                    }
                }

            default:
                VStack(alignment: .leading, spacing: 2) {
                    if let input = toolInput {
                        ForEach(Array(input.keys.sorted().prefix(4)), id: \.self) { key in
                            let val = input[key].map { "\($0)" } ?? ""
                            HStack(alignment: .top, spacing: 4) {
                                Text(key)
                                    .font(.system(size: type.caption, weight: .semibold, design: .monospaced))
                                    .foregroundStyle(Color(red: 0.6, green: 0.7, blue: 0.9))
                                Text(String(val.prefix(160)))
                                    .font(.system(size: type.secondary, design: .monospaced))
                                    .foregroundStyle(Palette.ink(0.6))
                                    .lineLimit(maxLines ?? 2)
                            }
                        }
                    }
                }
            }
        }
    }
}

/// Tooltips for the approval buttons, shared by the card and the session
/// list's inline row.
enum ApprovalHints {
    /// What "Always" commits to differs by agent: Claude-style hooks add a
    /// rule for the rest of the session, Codex gets a rule saved to disk
    /// (CodexPermissionRules) for the sessions it starts from now on — for
    /// the commands that start with the words it names or, for an MCP tool,
    /// an approval in config.toml — and the island holds it for this one,
    /// which never reads it. Where Codex saves none (a remote Codex, a
    /// request no rule can describe), "Always" lasts the session
    /// (CodexPermissionRules.alwaysSavesRule).
    static func always(scope: ApprovalAlwaysScope) -> String {
        switch scope {
        case .session: return L10n.shared["always_hint_session"]
        case .codexRules(let patterns):
            return String(format: L10n.shared["always_hint_saved"], ApprovalCopy.commandWords(anyOf: patterns))
        case .codexMCPConfig: return L10n.shared["always_hint_saved_mcp"]
        }
    }
}

/// Where "Always allow" puts its rule — what the approval card's link says.
/// Worked out once, when the request is queued (``PermissionRequest``): the
/// card's words and what the click does come from the same value.
enum ApprovalAlwaysScope: Equatable {
    /// This tool, for the rest of the session. Claude Code keeps the rule
    /// itself; for an agent that keeps none, the island does
    /// (AppState.approvePermission) — a remote Codex (its rules are on its
    /// own host), a local Codex request no rule can describe.
    case session
    /// Codex: prefix rules in ~/.codex/rules for the commands that start
    /// with one of `patterns` — the words the link names are the words saved
    /// (CodexPermissionRules.prefixPatterns). Codex reads them in the
    /// sessions it starts from now on; the island holds them for this one.
    case codexRules(patterns: [[String]])
    /// Codex MCP tool: an approval in ~/.codex/config.toml
    /// (CodexPermissionRules.persistAlwaysAllowRule), for the sessions Codex
    /// starts from now on; the island holds it for this one.
    case codexMCPConfig

    /// Where "Always" puts the rule for `event`.
    init(for event: HookEvent) {
        guard CodexPermissionRules.alwaysSavesRule(for: event) else {
            self = .session
            return
        }
        if CodexPermissionRules.mcpToolApprovalTarget(for: event) != nil {
            self = .codexMCPConfig
        } else if let patterns = CodexPermissionRules.prefixPatterns(for: event) {
            self = .codexRules(patterns: patterns)
        } else {
            self = .session
        }
    }

    /// The file the rule is saved to, as the link shows it; nil for a
    /// session rule.
    var savedPath: String? {
        switch self {
        case .session: return nil
        case .codexRules: return "~/.codex/rules"
        case .codexMCPConfig: return "~/.codex/config.toml"
        }
    }
}

/// The approval card's words: its title ("Bash wants to run a command") and
/// the scope its "Always" link spells out.
enum ApprovalCopy {
    /// What a tool does, for the title's verb.
    enum Action: Equatable {
        case command, change, read, search, web, mcp, agent, other
    }

    /// `mcp__server__tool`, split; nil for anything else.
    static func mcpParts(_ tool: String) -> (server: String, tool: String)? {
        guard tool.hasPrefix("mcp__") else { return nil }
        let rest = tool.dropFirst("mcp__".count)
        guard let separator = rest.range(of: "__") else { return nil }
        let server = String(rest[..<separator.lowerBound])
        let name = String(rest[separator.upperBound...])
        guard !server.isEmpty, !name.isEmpty else { return nil }
        return (server, name)
    }

    static func action(for tool: String) -> Action {
        if mcpParts(tool) != nil { return .mcp }
        let name = tool.lowercased().replacingOccurrences(of: "-", with: "_")
        if name == "task" || name == "agent" || name.contains("subagent") || name.contains("spawn_agent") {
            return .agent
        }
        if name.contains("webfetch") || name.contains("websearch") || name.contains("web_fetch")
            || name.contains("web_search") || name.contains("fetch_url") {
            return .web
        }
        // Before "change": Codex's write_stdin feeds a running command.
        if name == "bash" || name == "command" || name.contains("shell") || name.contains("exec_command")
            || name.contains("write_stdin") || name.contains("run_command") || name.contains("execute_command")
            || name.contains("terminal") {
            return .command
        }
        if name.contains("edit") || name.contains("write") || name.contains("apply_patch")
            || name.contains("replace") || name.contains("create_file") || name.contains("delete_file")
            || name.contains("move_file") {
            return .change
        }
        if name == "read" || name.contains("read_file") || name.contains("view_file") || name.contains("list_dir") {
            return .read
        }
        if name == "grep" || name == "glob" || name == "find" || name.contains("search") {
            return .search
        }
        return .other
    }

    /// The tool as the card names it: an MCP tool by its own name, without
    /// the `mcp__server__` prefix.
    static func displayName(_ tool: String) -> String {
        if let mcp = mcpParts(tool) { return mcp.tool }
        return ToolNameDisplay.compact(tool, maxCharacters: 32)
    }

    /// The file a change or read is about, by name.
    static func fileName(_ toolInput: [String: Any]?) -> String? {
        for key in ["file_path", "notebook_path", "path"] {
            if let path = toolInput?[key] as? String {
                let name = (path as NSString).lastPathComponent
                if !name.isEmpty { return name }
            }
        }
        return nil
    }

    static func title(tool: String, toolInput: [String: Any]?) -> String {
        let l10n = L10n.shared
        let name = displayName(tool)
        switch action(for: tool) {
        case .command:
            return String(format: l10n["approval_title_command"], name)
        case .change:
            if let file = fileName(toolInput) {
                return String(format: l10n["approval_title_change_file"], name, file)
            }
            return String(format: l10n["approval_title_change"], name)
        case .read:
            if let file = fileName(toolInput) {
                return String(format: l10n["approval_title_read_file"], name, file)
            }
            return String(format: l10n["approval_title_read"], name)
        case .search:
            return String(format: l10n["approval_title_search"], name)
        case .web:
            return String(format: l10n["approval_title_web"], name)
        case .mcp:
            let parts = mcpParts(tool) ?? (server: tool, tool: tool)
            return String(format: l10n["approval_title_mcp"], parts.server, parts.tool)
        case .agent:
            return String(format: l10n["approval_title_agent"], name)
        case .other:
            return String(format: l10n["approval_title_generic"], name)
        }
    }

    /// "Always allow Bash this session", or where Codex saves the rule — and
    /// for a command's rules, the words they cover.
    static func alwaysLink(tool: String, scope: ApprovalAlwaysScope) -> String {
        if case .codexRules(let patterns) = scope, let path = scope.savedPath {
            return String(format: L10n.shared["card_always_saved_prefix"], commandWords(anyOf: patterns), path)
        }
        if let path = scope.savedPath {
            return String(format: L10n.shared["card_always_saved"], path)
        }
        return String(format: L10n.shared["card_always_session"], displayName(tool))
    }

    /// The session list's "Always" button: the tool, or the words Codex
    /// rules cover.
    static func inlineAlwaysTitle(tool: String, scope: ApprovalAlwaysScope) -> String {
        if case .codexRules(let patterns) = scope {
            // "git add -A … or git commit -m …": the format ends the last one.
            let words = patterns.map(commandWords)
                .joined(separator: " …" + L10n.shared["always_patterns_joiner"])
            return String(format: L10n.shared["session_inline_always_prefix"], words)
        }
        return String(format: L10n.shared["session_inline_always"], ToolNameDisplay.compact(tool))
    }

    /// A rule's pattern as the card spells it: the command's words, each one a
    /// shell would split or expand quoted, and control characters made
    /// visible — so the words shown are the words saved.
    static func commandWords(_ pattern: [String]) -> String {
        pattern.map(shellWord).joined(separator: " ")
    }

    /// Several rules' patterns, as the card names them: "git add -A or git
    /// commit -m".
    static func commandWords(anyOf patterns: [[String]]) -> String {
        patterns.map(commandWords).joined(separator: L10n.shared["always_patterns_joiner"])
    }

    private static let plainShellWordCharacters = CharacterSet(
        charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789@%+=:,./_-"
    )

    private static func shellWord(_ word: String) -> String {
        if !word.isEmpty, word.unicodeScalars.allSatisfy(plainShellWordCharacters.contains) {
            return word
        }
        let visible = word
            .replacingOccurrences(of: "\n", with: "\\n")
            .replacingOccurrences(of: "\r", with: "\\r")
            .replacingOccurrences(of: "\t", with: "\\t")
            .replacingOccurrences(of: "'", with: #"'\''"#)
        return "'" + visible + "'"
    }
}

/// Badge text for a global shortcut on a card's button, shown only when the
/// user has turned that shortcut on in Settings (they are all off but the
/// panel toggle by default) — the shortcut existed but nothing surfaced it
/// (#12 UX).
enum CardShortcutHint {
    static func text(for action: ShortcutAction) -> String? {
        guard action.isEnabled else { return nil }
        return action.binding.displayString
    }
}

/// Text sizes on the approval and question cards. They follow Settings ›
/// Content Font Size like the session list, from the setting clamped to the
/// sizes Settings offers: a hand-edited 40 would otherwise push the buttons
/// out of the window, and a 4 would be unreadable.
struct NotchCardTypography: Equatable {
    /// The clamped Content Font Size.
    let base: CGFloat

    init(contentFontSize: Int) {
        let smallest = ContentFontSize.choices.min() ?? 10
        let largest = ContentFontSize.choices.max() ?? 16
        base = CGFloat(min(max(contentFontSize, smallest), largest))
    }

    /// Card title and the question itself.
    var title: CGFloat { base + 1 }
    /// Command, option labels, the project in the context row.
    var body: CGFloat { base }
    /// Command description, diff lines, the branch, the queue position.
    var secondary: CGFloat { base - 1 }
    /// File paths, option descriptions, MCP argument names.
    var caption: CGFloat { max(9, base - 2) }
    /// The PERMISSION tag and shortcut badges.
    var badge: CGFloat { max(8.5, base - 2) }
    /// Button labels. Held back at the largest sizes so the decision row
    /// keeps to one line in the 580pt panel.
    var button: CGFloat { min(base + 1, 15) }
    /// The "Always allow …" link and the answer field.
    var link: CGFloat { base - 0.5 }
    /// Agent icon in the context row.
    var icon: CGFloat { base + 2 }
}

/// How much a card's action is worth, which sets how loud its button is:
/// one filled primary per card, outlined alternatives, a quiet way out.
enum NotchCardButtonRole {
    /// The answer most often given — "Allow once", "Confirm". Filled green.
    case primary
    /// Refuses the request — "Deny". Outlined red.
    case destructive
    /// Another answer — "Skip". Outlined grey.
    case secondary
    /// Leaves the decision for later — "Hide", "Back". Text only.
    case quiet
}

/// Colours of the card buttons. Shared with nothing else on purpose: the
/// session list's inline approval row mirrors these values.
enum NotchCardPalette {
    /// White on it is 5:1 (WCAG AA); the prototype's brighter green was 3.4:1.
    static var allowFill: Color { Palette.current.allowFill }
    /// Still 4.5:1 under white text.
    static var allowFillHover: Color { Palette.current.allowFillHover }
    static var deny: Color { Palette.current.deny }
    static var link: Color { Palette.current.link }
    static var permission: Color { Palette.current.needsYou }
}

private struct NotchCardButton: View {
    let label: String
    let role: NotchCardButtonRole
    let fontSize: CGFloat
    /// Keyboard-shortcut badge (e.g. "⌘⇧A"), only when the shortcut is on.
    var hint: String? = nil
    /// Tooltip spelling out what the short label does.
    var help: String? = nil
    var isEnabled = true
    /// Share a narrow row equally instead of hugging the label.
    var expands = false
    var systemImage: String? = nil
    let action: () -> Void
    @State private var hovering = false

    private var foreground: Color {
        switch role {
        case .primary: return Palette.ink(isEnabled ? 1 : 0.6)
        case .destructive: return NotchCardPalette.deny
        case .secondary: return Palette.ink(0.85)
        case .quiet: return Palette.ink(hovering ? 0.85 : 0.6)
        }
    }

    private var fill: Color {
        switch role {
        case .primary:
            guard isEnabled else { return NotchCardPalette.allowFill.opacity(0.35) }
            return hovering ? NotchCardPalette.allowFillHover : NotchCardPalette.allowFill
        case .destructive: return NotchCardPalette.deny.opacity(hovering ? 0.14 : 0)
        case .secondary: return Palette.ink(hovering ? 0.10 : 0.03)
        case .quiet: return Palette.ink(hovering ? 0.07 : 0)
        }
    }

    private var stroke: Color {
        switch role {
        case .primary: return .clear
        case .destructive: return NotchCardPalette.deny.opacity(hovering ? 0.9 : 0.7)
        case .secondary: return Palette.ink(hovering ? 0.4 : 0.28)
        case .quiet: return .clear
        }
    }

    /// The badge stays at AA contrast on the button's own fill.
    private var hintOpacity: Double {
        switch role {
        case .primary: return 0.9
        case .destructive: return 0.85
        case .secondary, .quiet: return 0.75
        }
    }

    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                if let systemImage {
                    Image(systemName: systemImage)
                        .font(.system(size: fontSize - 2, weight: .semibold))
                }
                Text(label)
                    .font(.system(size: fontSize, weight: role == .quiet ? .medium : .semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(expands ? 0.8 : 1)
                if let hint {
                    Text(hint)
                        .font(.system(size: max(8.5, fontSize - 3), weight: .medium, design: .monospaced))
                        .opacity(hintOpacity)
                        .fixedSize()
                }
            }
            .foregroundStyle(foreground)
            .padding(.horizontal, role == .quiet ? 8 : (role == .primary ? 14 : 11))
            .padding(.vertical, 6)
            .frame(minHeight: 26)
            .frame(maxWidth: expands ? .infinity : nil)
            .background(RoundedRectangle(cornerRadius: 6).fill(fill))
            .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(stroke, lineWidth: 1))
            .contentShape(RoundedRectangle(cornerRadius: 6))
        }
        .buttonStyle(.plain)
        .disabled(!isEnabled)
        .onHover { h in withAnimation(NotchAnimation.micro) { hovering = h && isEnabled } }
        .help(help ?? "")
        .accessibilityLabel(label)
        .accessibilityHint(help ?? "")
    }
}

/// "Always allow Bash this session" — the approval card's leading link. A
/// link rather than a fourth button: it is the one answer that outlives the
/// request, so it says what it commits to and doesn't sit where a hand
/// reaching for Allow lands.
private struct NotchCardTextLink: View {
    let label: String
    let fontSize: CGFloat
    var hint: String? = nil
    var help: String? = nil
    var lineLimit = 1
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(alignment: .firstTextBaseline, spacing: 5) {
                Text(label)
                    .font(.system(size: fontSize, weight: .medium))
                    .underline()
                    .lineLimit(lineLimit)
                    .truncationMode(.middle)
                    .multilineTextAlignment(.leading)
                if let hint {
                    Text(hint)
                        .font(.system(size: max(8.5, fontSize - 2), weight: .medium, design: .monospaced))
                        .opacity(0.8)
                        .fixedSize()
                }
            }
            .foregroundStyle(NotchCardPalette.link.opacity(hovering ? 1 : 0.9))
            .padding(.vertical, 4)
            .frame(minHeight: 26)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { h in withAnimation(NotchAnimation.micro) { hovering = h } }
        .help(help ?? "")
        .accessibilityLabel(label)
        .accessibilityHint(help ?? "")
    }
}

/// Small coloured caps tag ahead of a card title — "PERMISSION".
private struct NotchCardTag: View {
    let text: String
    let color: Color
    let fontSize: CGFloat

    var body: some View {
        Text(text)
            .font(.system(size: fontSize, weight: .bold, design: .monospaced))
            .foregroundStyle(color)
            .lineLimit(1)
            .fixedSize()
            .padding(.horizontal, 5)
            .padding(.vertical, 2)
            .background(color.opacity(0.14), in: RoundedRectangle(cornerRadius: 4))
    }
}

/// A card's place among the requests waiting ("1 of 3"); nil when it is the
/// only one.
enum NotchCardQueueLabel {
    static func text(position: Int, total: Int) -> String? {
        guard total > 1 else { return nil }
        return String(format: L10n.shared["card_queue_position"], position, total)
    }
}

/// CLI icon + project folder (or session title) + branch heading an approval
/// or question card, so a card always says which session is asking — with
/// several agents queued, "! Bash" alone gave no clue whose command it was.
/// Clicking it focuses that session's terminal, where the full transcript is.
/// With more than one request waiting it ends in the card's place in the
/// queue ("1 of 3").
private struct NotchCardContextRow: View {
    let source: String?
    let cwd: String?
    let session: SessionSnapshot?
    let canJump: Bool
    var queuePosition = 1
    var queueTotal = 1
    let type: NotchCardTypography
    let onJump: () -> Void
    @AppStorage(SettingsKey.showProjectName) private var showProjectName = SettingsDefaults.showProjectName
    @AppStorage(SettingsKey.showGitBranch) private var showGitBranch = SettingsDefaults.showGitBranch
    @State private var hovering = false

    static func isShown(source: String?, cwd: String?, canJump: Bool, queueTotal: Int = 1) -> Bool {
        source != nil || cwd != nil || canJump || queueTotal > 1
    }

    private var branchLabel: String? {
        guard showGitBranch, let branch = session?.gitBranch, !branch.isEmpty else { return nil }
        return session?.gitIsWorktree == true ? "\(branch) ⧉" : branch
    }

    var body: some View {
        HStack(spacing: 6) {
            if let src = source, let icon = cliIcon(source: src, size: type.icon) {
                Image(nsImage: icon)
                    .resizable()
                    .frame(width: type.icon, height: type.icon)
                    .help(session?.sourceLabel ?? src)
                    .accessibilityLabel(session?.sourceLabel ?? src)
            }
            if let label = SessionHeadline.contextLabel(
                projectName: cwd.map { ($0 as NSString).lastPathComponent },
                session: session,
                showProjectName: showProjectName
            ) {
                Text(label)
                    .font(.system(size: type.body, weight: .bold, design: .monospaced))
                    .foregroundStyle(Palette.ink(0.9))
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .layoutPriority(2)
            }
            if let branch = branchLabel {
                HStack(spacing: 2) {
                    Image(systemName: "arrow.triangle.branch")
                        .font(.system(size: type.secondary - 1, weight: .semibold))
                        .accessibilityHidden(true)
                    Text(branch)
                        .font(.system(size: type.secondary, design: .monospaced))
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .branchFloor(fontSize: type.secondary)
                }
                .foregroundStyle(Palette.ink(0.6))
                .help(branch)
                .layoutPriority(1)
            }
            if canJump {
                Image(systemName: "arrow.up.forward.app")
                    .font(.system(size: type.secondary))
                    .foregroundStyle(Palette.ink(hovering ? 0.85 : 0.55))
                    .accessibilityHidden(true)
            }
            Spacer(minLength: 8)
            if let queue = NotchCardQueueLabel.text(position: queuePosition, total: queueTotal) {
                Text(queue)
                    .font(.system(size: type.secondary, weight: .semibold, design: .monospaced))
                    .foregroundStyle(Palette.ink(0.6))
                    .lineLimit(1)
                    .fixedSize()
            }
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 3)
        .background(
            RoundedRectangle(cornerRadius: 5)
                .fill(hovering ? Palette.ink(0.09) : Color.clear)
        )
        // The hover wash reaches past the column; the text lines up with it.
        .padding(.horizontal, -6)
        .contentShape(Rectangle())
        .onTapGesture { onJump() }
        .onHover { h in
            guard canJump else { return }
            withAnimation(NotchAnimation.micro) { hovering = h }
        }
        .help(canJump ? L10n.shared["card_jump_hint"] : "")
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(canJump ? .isButton : [])
        .accessibilityHint(canJump ? L10n.shared["card_jump_hint"] : "")
        .accessibilityAction { if canJump { onJump() } }
    }
}

private struct ApprovalBar: View {
    let tool: String
    let toolInput: [String: Any]?
    let queuePosition: Int
    let queueTotal: Int
    let session: SessionSnapshot?
    let sessionId: String
    let appState: AppState
    /// Where "Always" puts its rule: a session one, or a Codex rule saved
    /// for the commands its link names.
    var alwaysScope: ApprovalAlwaysScope = .session
    let onAllow: () -> Void
    let onAlwaysAllow: () -> Void
    let onDeny: () -> Void
    let onDismiss: () -> Void

    // Jump validation state for click-to-jump functionality
    @State private var failureShakeOffset: CGFloat = 0
    @State private var jumpValidationTask: Task<Void, Never>?
    @AppStorage(SettingsKey.autoCollapseAfterSessionJump) private var autoCollapseAfterSessionJump = SettingsDefaults.autoCollapseAfterSessionJump
    @AppStorage(SettingsKey.contentFontSize) private var contentFontSize = SettingsDefaults.contentFontSize

    private var serverName: String? {
        toolInput?["server_name"] as? String
    }

    /// Same rule as QuestionBar: no local terminal (remote, unknown harness)
    /// means no jump affordance.
    private var canJumpToTerminal: Bool { session?.canJumpFromNotch ?? false }

    var body: some View {
        let type = NotchCardTypography(contentFontSize: contentFontSize)
        VStack(alignment: .leading, spacing: 8) {
            // Which session is asking — doubles as the click-to-jump target
            if NotchCardContextRow.isShown(source: session?.source, cwd: session?.cwd,
                                           canJump: canJumpToTerminal, queueTotal: queueTotal) {
                NotchCardContextRow(
                    source: session?.source,
                    cwd: session?.cwd,
                    session: session,
                    canJump: canJumpToTerminal,
                    queuePosition: queuePosition,
                    queueTotal: queueTotal,
                    type: type,
                    onJump: handleCardClick
                )
            }

            // What is being asked
            HStack(alignment: .firstTextBaseline, spacing: 7) {
                NotchCardTag(text: L10n.shared["card_permission_tag"], color: NotchCardPalette.permission, fontSize: type.badge)
                let title = ApprovalCopy.title(tool: tool, toolInput: toolInput)
                Text(title)
                    .font(.system(size: type.title, weight: .semibold))
                    .foregroundStyle(Palette.ink(0.92))
                    .lineLimit(2)
                    .truncationMode(.middle)
                    .fixedSize(horizontal: false, vertical: true)
                    .help(tool == title ? title : "\(title)\n\(tool)")
                if let server = serverName {
                    Text("(\(server))")
                        .font(.system(size: type.secondary))
                        .foregroundStyle(Color(red: 0.6, green: 0.7, blue: 0.9))
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            .contentShape(Rectangle())
            .onTapGesture { handleCardClick() }

            // Tool-specific detail view. A long command scrolls inside the
            // window rather than pushing the buttons off its bottom edge.
            if toolInput != nil {
                PanelFittedScrollArea(minimumHeight: Self.detailMinimumHeight(type)) {
                    ApprovalToolDetailView(tool: tool, toolInput: toolInput)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 8)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .background(RoundedRectangle(cornerRadius: 6).fill(Palette.ink(0.06)))
                .contentShape(Rectangle())
                .onTapGesture { handleCardClick() }
            }

            actionRow(type)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .offset(x: failureShakeOffset)
        .onDisappear {
            jumpValidationTask?.cancel()
            jumpValidationTask = nil
        }
    }

    /// Three lines of command, so a scrolled detail never shrinks to a sliver.
    static func detailMinimumHeight(_ type: NotchCardTypography) -> CGFloat {
        (type.body * 1.25 * 3 + 16).rounded(.up)
    }

    // MARK: - Actions

    /// Always (a link stating its scope) on the leading edge; Hide, Deny and
    /// the one filled button, Allow once, on the trailing edge — the slot a
    /// macOS dialog keeps for its default. Where the row can't hold them all
    /// (a long tool name, German labels, a large font) the link takes its own
    /// line above, and in a very narrow panel the buttons share the width.
    private func actionRow(_ type: NotchCardTypography) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) {
                alwaysLink(type, lineLimit: 1)
                Spacer(minLength: 12)
                decisionButtons(type, expands: false)
            }
            VStack(alignment: .leading, spacing: 4) {
                alwaysLink(type, lineLimit: 2)
                    .frame(minWidth: 0, idealWidth: 0, maxWidth: .infinity, alignment: .leading)
                HStack(spacing: 8) {
                    Spacer(minLength: 0)
                    decisionButtons(type, expands: false)
                }
            }
            VStack(alignment: .leading, spacing: 4) {
                alwaysLink(type, lineLimit: 2)
                    .frame(minWidth: 0, idealWidth: 0, maxWidth: .infinity, alignment: .leading)
                HStack(spacing: 6) {
                    decisionButtons(type, expands: true)
                }
                .frame(minWidth: 0, idealWidth: 0, maxWidth: .infinity)
            }
        }
    }

    private func alwaysLink(_ type: NotchCardTypography, lineLimit: Int) -> some View {
        NotchCardTextLink(
            label: ApprovalCopy.alwaysLink(tool: tool, scope: alwaysScope),
            fontSize: type.link,
            hint: CardShortcutHint.text(for: .approveAlways),
            help: ApprovalHints.always(scope: alwaysScope),
            lineLimit: lineLimit,
            action: onAlwaysAllow
        )
    }

    @ViewBuilder
    private func decisionButtons(_ type: NotchCardTypography, expands: Bool) -> some View {
        NotchCardButton(label: L10n.shared["card_hide"], role: .quiet, fontSize: type.button,
                        help: L10n.shared["dismiss_card_hint"], action: onDismiss)
        NotchCardButton(label: L10n.shared["card_deny"], role: .destructive, fontSize: type.button,
                        hint: CardShortcutHint.text(for: .deny), expands: expands, action: onDeny)
        NotchCardButton(label: L10n.shared["card_allow_once"], role: .primary, fontSize: type.button,
                        hint: CardShortcutHint.text(for: .approve), expands: expands, action: onAllow)
    }

    // MARK: - Click-to-jump handling

    /// Handle click on the approval card to jump to the owning terminal.
    /// Behaviour lives in `startNotchCardJump`, shared with QuestionBar:
    /// - nil session: play error sound + shake animation
    /// - remote session: skip (no terminal to jump to)
    /// - valid local session: activate terminal + optionally auto-collapse
    private func handleCardClick() {
        jumpValidationTask?.cancel()
        jumpValidationTask = startNotchCardJump(
            kind: .approval,
            session: session,
            sessionId: sessionId,
            appState: appState,
            autoCollapseAfterJump: autoCollapseAfterSessionJump,
            shakeOffset: $failureShakeOffset
        )
    }
}

// MARK: - Question Bar (below notch, auto-expanded)

func makeQuestionBarFreeTextAnswer(
    question: String,
    text: String
) -> AskUserQuestionAnswer? {
    guard !text.isEmpty else { return nil }
    return AskUserQuestionAnswer(
        question: question,
        answer: text,
        selectedOptions: [],
        customInput: text
    )
}

/// Answer state of one question card: which question of the wizard is up,
/// the answers given so far, and the in-progress selection or text.
///
/// It belongs to one `QuestionRequest`. SwiftUI keeps a view's `@State` for
/// as long as the view keeps its identity, and the card slot keeps its
/// identity when one request replaces another in place — answering session
/// A's card promotes session B's straight into the same `QuestionBar`. The
/// answers collected for A then led B's submission, and since answers are
/// mapped onto questions by position, B's question was sent A's answer.
/// Recording against a different request therefore starts over. (#333)
struct QuestionWizardState: Equatable {
    private(set) var requestId: UUID?
    private(set) var currentQuestionIndex = 0
    private(set) var collectedAnswers: [AskUserQuestionAnswer] = []
    var selectedIndex: Int?
    var selectedIndices: Set<Int> = []
    var showOtherInput = false
    var otherText = ""
    var textInput = ""

    init(requestId: UUID? = nil) {
        self.requestId = requestId
    }

    /// Drop everything collected for any other request.
    mutating func bind(to requestId: UUID?) {
        guard self.requestId != requestId else { return }
        self = QuestionWizardState(requestId: requestId)
    }

    /// Record the answer to the current question of the request `requestId`,
    /// which asks `questionCount` questions. Returns the submission — one
    /// answer per question, all given on that request — once the last one is
    /// answered, and nil while more remain.
    ///
    /// The final answer is not kept: if the submission is refused, answering
    /// again must not append a second copy.
    mutating func record(
        _ answer: AskUserQuestionAnswer,
        for requestId: UUID?,
        questionCount: Int
    ) -> [AskUserQuestionAnswer]? {
        bind(to: requestId)
        guard currentQuestionIndex + 1 < questionCount else {
            return collectedAnswers + [answer]
        }
        collectedAnswers.append(answer)
        currentQuestionIndex += 1
        resetInput()
        return nil
    }

    mutating func goBack() {
        guard currentQuestionIndex > 0, !collectedAnswers.isEmpty else { return }
        collectedAnswers.removeLast()
        currentQuestionIndex -= 1
        resetInput()
    }

    mutating func resetInput() {
        selectedIndex = nil
        selectedIndices = []
        showOtherInput = false
        otherText = ""
        textInput = ""
    }

    // What the card's primary button would send. While it would send
    // nothing, the button shows as unavailable instead of doing nothing.

    /// Submit on a question answered by typing.
    var canSubmitText: Bool { !textInput.isEmpty }
    /// Submit under "Other" on a single-choice question.
    var canSubmitOther: Bool { !otherText.isEmpty }
    /// Confirm on a multiple-choice question: something ticked, or an
    /// "Other" answer typed.
    var canConfirmMultiSelect: Bool {
        !selectedIndices.isEmpty || (showOtherInput && !otherText.isEmpty)
    }
}

enum QuestionTextMetrics {
    /// Lines the question itself may take. At three, a question that sets out
    /// its options first lost the actual ask ("Which approach should I
    /// take?") to the ellipsis. The options scroll now, so the question gets
    /// the room; the tooltip has anything past this.
    static let lineLimit = 8
}

/// When a notch card may pull keyboard focus into its own text field (#297).
enum NotchCardFocusPolicy {
    /// The island is a non-activating overlay: a question card usually appears
    /// while the user is typing in their editor, or opens under a mouse that is
    /// only passing over to read it. Focusing the answer field then took the
    /// keystrokes meant for the editor. Only do it when the user is already
    /// working in the panel (it is key because they clicked into it); otherwise
    /// the field takes focus when clicked, like any text field.
    static func shouldFocusQuestionFieldOnAppear(panelIsKeyWindow: Bool) -> Bool {
        panelIsKeyWindow
    }
}

private struct QuestionBar: View {
    let question: String
    let options: [String]?
    let descriptions: [String]?
    /// All AskUserQuestion items (1-4). Empty for legacy Notification questions.
    let allQuestions: [AskUserQuestionItem]
    /// The `QuestionRequest` this card answers; nil for the debug preview.
    let requestId: UUID?
    let sessionSource: String?
    let sessionContext: String?
    /// Owning session, so the card can focus its terminal on click the same way
    /// ApprovalBar does. Optional: the session may be gone while the card is
    /// still on screen.
    let session: SessionSnapshot?
    let sessionId: String
    let appState: AppState
    let queuePosition: Int
    let queueTotal: Int
    let onAnswer: (String) -> Void
    let onAnswerMulti: ([AskUserQuestionAnswer]) -> Void
    let onSkip: () -> Void
    /// Close the card without answering; the request keeps waiting.
    let onDismiss: () -> Void

    @FocusState private var isFocused: Bool

    // Click-to-jump state, mirroring ApprovalBar
    @State private var failureShakeOffset: CGFloat = 0
    @State private var jumpValidationTask: Task<Void, Never>?
    @AppStorage(SettingsKey.autoCollapseAfterSessionJump) private var autoCollapseAfterSessionJump = SettingsDefaults.autoCollapseAfterSessionJump
    @AppStorage(SettingsKey.contentFontSize) private var contentFontSize = SettingsDefaults.contentFontSize

    // Multi-question wizard state, bound to `requestId` (#333)
    @State private var wizard = QuestionWizardState()
    @FocusState private var otherFocused: Bool

    private let cyan = Color(red: 0.4, green: 0.7, blue: 1.0)
    /// The options never shrink below about two rows.
    static let optionsMinimumHeight: CGFloat = 72

    private var type: NotchCardTypography { NotchCardTypography(contentFontSize: contentFontSize) }

    private var currentItem: AskUserQuestionItem? {
        guard !allQuestions.isEmpty, wizard.currentQuestionIndex < allQuestions.count else { return nil }
        return allQuestions[wizard.currentQuestionIndex]
    }

    /// Remote sessions run on another machine — there is no local terminal to
    /// focus, so the affordance stays hidden rather than dead. Same for a
    /// harness-hosted session (T3 Code) whose harness URL is unknown (#321).
    private var canJumpToTerminal: Bool {
        guard let session else { return false }
        return session.canJumpFromNotch
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            // Session context — doubles as the click-to-jump target
            if NotchCardContextRow.isShown(source: sessionSource, cwd: sessionContext,
                                           canJump: canJumpToTerminal, queueTotal: queueTotal) {
                sessionContextRow
            }

            if let item = currentItem {
                multiQuestionContent(item)
            } else {
                legacyQuestionContent
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .offset(x: failureShakeOffset)
        .onAppear {
            let panelIsKey = (NSApp.delegate as? AppDelegate)?.panelController?.isPanelKeyWindow ?? false
            if NotchCardFocusPolicy.shouldFocusQuestionFieldOnAppear(panelIsKeyWindow: panelIsKey) {
                isFocused = true
            }
        }
        .onChange(of: requestId, initial: true) { _, newId in
            // The caller keys this view by request, so a new request normally
            // gets a fresh view; this keeps the wizard honest if it does not.
            // A view rebuilt under the same request — the island moving to
            // another display, the displays changing — takes up what the user
            // had typed and picked there.
            if let newId, let draft = appState.questionDraft(for: newId) {
                wizard = draft
            } else {
                wizard.bind(to: newId)
            }
        }
        .onChange(of: wizard) { _, draft in
            appState.saveQuestionDraft(draft)
        }
        .onDisappear {
            jumpValidationTask?.cancel()
            jumpValidationTask = nil
        }
    }

    private var sessionContextRow: some View {
        NotchCardContextRow(
            source: sessionSource,
            cwd: sessionContext,
            session: session,
            canJump: canJumpToTerminal,
            queuePosition: queuePosition,
            queueTotal: queueTotal,
            type: type,
            onJump: handleCardClick
        )
    }

    // MARK: - Click-to-jump handling

    /// Focus the terminal that asked the question. Same contract as
    /// ApprovalBar.handleCardClick(): the question stays queued, so collapsing
    /// after a successful jump never discards it — unlike Skip, which denies.
    private func handleCardClick() {
        jumpValidationTask?.cancel()
        jumpValidationTask = startNotchCardJump(
            kind: .question,
            session: session,
            sessionId: sessionId,
            appState: appState,
            autoCollapseAfterJump: autoCollapseAfterSessionJump,
            shakeOffset: $failureShakeOffset
        )
    }

    // MARK: - Shared pieces

    /// "?" + optional header chip + the whole question (up to
    /// QuestionTextMetrics.lineLimit lines; the tooltip has the rest).
    private func questionHeader(_ text: String, header: String?, progress: String?) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text("?")
                .font(.system(size: type.title, weight: .bold))
                .foregroundStyle(cyan)
                .accessibilityHidden(true)
            if let header, !header.isEmpty {
                NotchCardTag(text: header, color: cyan, fontSize: type.badge)
            }
            Text(text)
                .font(.system(size: type.title, weight: .medium))
                .foregroundStyle(Palette.ink(0.92))
                .lineLimit(QuestionTextMetrics.lineLimit)
                .fixedSize(horizontal: false, vertical: true)
                .help(text)
            Spacer(minLength: 0)
            if let progress {
                Text(progress)
                    .font(.system(size: type.badge, weight: .bold, design: .monospaced))
                    .foregroundStyle(Palette.ink(0.6))
                    .fixedSize()
                    .padding(.horizontal, 4)
                    .padding(.vertical, 1)
                    .background(Palette.ink(0.1))
                    .clipShape(RoundedRectangle(cornerRadius: 3))
            }
        }
    }

    private func answerField(_ text: Binding<String>, focus: FocusState<Bool>.Binding, onSubmit: @escaping () -> Void) -> some View {
        HStack(spacing: 6) {
            Text(">")
                .font(.system(size: type.secondary, weight: .bold, design: .monospaced))
                .foregroundStyle(Palette.current.working)
                .accessibilityHidden(true)
            TextField(L10n.shared["type_answer"], text: text)
                .textFieldStyle(.plain)
                .font(.system(size: type.link))
                .foregroundStyle(Palette.ink(1))
                .focused(focus)
                .onSubmit(onSubmit)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(Palette.ink(0.05))
        .cornerRadius(4)
        .overlay(
            RoundedRectangle(cornerRadius: 4)
                .strokeBorder(Palette.ink(0.1), lineWidth: 1)
        )
    }

    /// The card's one filled button, when the question needs one: a tap on
    /// a single-choice option already answers it.
    private struct PrimaryAction {
        let label: String
        let isEnabled: Bool
        let action: () -> Void
    }

    /// Back (later wizard steps) leading; Hide, Skip and the primary trailing
    /// — the approval card's order, Skip standing where Deny does.
    private func actionRow(showsBack: Bool, primary: PrimaryAction?) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) {
                if showsBack { backButton(expands: false) }
                Spacer(minLength: 12)
                trailingButtons(primary: primary, expands: false)
            }
            HStack(spacing: 6) {
                if showsBack { backButton(expands: false) }
                trailingButtons(primary: primary, expands: true)
            }
            .frame(minWidth: 0, idealWidth: 0, maxWidth: .infinity)
        }
    }

    private func backButton(expands: Bool) -> some View {
        NotchCardButton(label: L10n.shared["card_back"], role: .quiet, fontSize: type.button,
                        expands: expands, systemImage: "chevron.left", action: goBack)
    }

    @ViewBuilder
    private func trailingButtons(primary: PrimaryAction?, expands: Bool) -> some View {
        NotchCardButton(label: L10n.shared["card_hide"], role: .quiet, fontSize: type.button,
                        help: L10n.shared["dismiss_card_hint"], action: onDismiss)
        NotchCardButton(label: L10n.shared["card_skip"], role: .secondary, fontSize: type.button,
                        hint: CardShortcutHint.text(for: .skipQuestion),
                        help: L10n.shared["skip_question_hint"], expands: expands, action: onSkip)
        if let primary {
            NotchCardButton(label: primary.label, role: .primary, fontSize: type.button,
                            isEnabled: primary.isEnabled, expands: expands, action: primary.action)
        }
    }

    // MARK: - Multi-question content (AskUserQuestion)

    @ViewBuilder
    private func multiQuestionContent(_ item: AskUserQuestionItem) -> some View {
        // Header with the wizard's progress. Top-aligned: the question may wrap.
        questionHeader(
            item.payload.question,
            header: item.payload.header,
            progress: allQuestions.count > 1 ? "\(wizard.currentQuestionIndex + 1)/\(allQuestions.count)" : nil
        )

        // Options — scroll past what the window holds, so a long list never
        // pushes "Other" and the buttons out of reach.
        if let opts = item.payload.options, !opts.isEmpty {
            PanelFittedScrollArea(minimumHeight: Self.optionsMinimumHeight) {
                VStack(spacing: 4) {
                    ForEach(Array(opts.enumerated()), id: \.offset) { idx, option in
                        let desc = item.payload.descriptions?.indices.contains(idx) == true ? item.payload.descriptions?[idx] : nil
                        if item.multiSelect {
                            MultiSelectRow(index: idx + 1, label: option, description: desc,
                                           isChecked: wizard.selectedIndices.contains(idx), accent: cyan, type: type) {
                                if wizard.selectedIndices.contains(idx) {
                                    wizard.selectedIndices.remove(idx)
                                } else {
                                    wizard.selectedIndices.insert(idx)
                                }
                            }
                        } else {
                            OptionRow(index: idx + 1, label: option, description: desc,
                                      isSelected: wizard.selectedIndex == idx, accent: cyan, type: type) {
                                wizard.selectedIndex = idx
                                wizard.showOtherInput = false
                                advanceWithAnswer(option, selectedOptions: [option])
                            }
                        }
                    }

                    // "Other" option
                    otherOptionRow(isMultiSelect: item.multiSelect)

                    // "Other" text input, indented under its row
                    if wizard.showOtherInput {
                        answerField($wizard.otherText, focus: $otherFocused) {
                            if !item.multiSelect && wizard.canSubmitOther {
                                advanceWithAnswer(wizard.otherText, customInput: wizard.otherText)
                            }
                        }
                        .padding(.horizontal, 14)
                        .onAppear {
                            // Same rule as the card's own field (#297). Picking
                            // "Other" handed the island the keyboard; a card
                            // rebuilt with "Other" open doesn't take it back.
                            let panelIsKey = (NSApp.delegate as? AppDelegate)?.panelController?.isPanelKeyWindow ?? false
                            if NotchCardFocusPolicy.shouldFocusQuestionFieldOnAppear(panelIsKeyWindow: panelIsKey) {
                                otherFocused = true
                            }
                        }
                    }
                }
                .padding(.horizontal, 14)
            }
            // The scroller runs along the panel's edge, not over the rows.
            .padding(.horizontal, -14)
        } else {
            // No options — text input only
            answerField($wizard.textInput, focus: $isFocused, onSubmit: submitFreeText)
        }

        actionRow(showsBack: wizard.currentQuestionIndex > 0, primary: primaryAction(for: item))
    }

    private func primaryAction(for item: AskUserQuestionItem) -> PrimaryAction? {
        if item.payload.options?.isEmpty != false {
            return PrimaryAction(label: L10n.shared["card_submit"], isEnabled: wizard.canSubmitText, action: submitFreeText)
        }
        if item.multiSelect {
            return PrimaryAction(label: L10n.shared["card_confirm"], isEnabled: wizard.canConfirmMultiSelect,
                                 action: confirmMultiSelect)
        }
        if wizard.showOtherInput {
            return PrimaryAction(label: L10n.shared["card_submit"], isEnabled: wizard.canSubmitOther) {
                if wizard.canSubmitOther { advanceWithAnswer(wizard.otherText, customInput: wizard.otherText) }
            }
        }
        return nil
    }

    // MARK: - "Other" option row

    @ViewBuilder
    private func otherOptionRow(isMultiSelect: Bool) -> some View {
        if isMultiSelect {
            MultiSelectRow(index: -1, label: L10n.shared["other"], description: nil,
                           isChecked: wizard.showOtherInput, accent: cyan, type: type) {
                wizard.showOtherInput.toggle()
                if wizard.showOtherInput {
                    takeKeyboardForOther()
                } else {
                    wizard.otherText = ""
                }
            }
        } else {
            OptionRow(index: -1, label: L10n.shared["other"], description: nil,
                      isSelected: wizard.showOtherInput, accent: cyan, type: type) {
                wizard.showOtherInput = true
                wizard.selectedIndex = nil
                takeKeyboardForOther()
            }
        }
    }

    /// Picking "Other" is asking to type: the island takes the keyboard and
    /// the field the caret (a field just shown takes it as it appears).
    private func takeKeyboardForOther() {
        PanelKeyboard.take()
        otherFocused = true
    }

    // MARK: - Navigation

    private func submitFreeText() {
        guard let item = currentItem,
              let answer = makeQuestionBarFreeTextAnswer(
                  question: item.payload.question,
                  text: wizard.textInput
              ) else { return }
        advance(with: answer)
    }

    private func advanceWithAnswer(
        _ answer: String,
        selectedOptions: [String] = [],
        customInput: String? = nil
    ) {
        guard let item = currentItem else { return }
        advance(with: AskUserQuestionAnswer(
            question: item.payload.question,
            answer: answer,
            selectedOptions: selectedOptions,
            customInput: customInput
        ))
    }

    private func advance(with answer: AskUserQuestionAnswer) {
        var next = wizard
        if let submission = next.record(answer, for: requestId, questionCount: allQuestions.count) {
            wizard = next
            onAnswerMulti(submission)
        } else {
            withAnimation(NotchAnimation.micro) {
                wizard = next
            }
        }
    }

    private func confirmMultiSelect() {
        guard let item = currentItem, let opts = item.payload.options else { return }
        let selectedOptions = wizard.selectedIndices.sorted().compactMap { idx in
            opts.indices.contains(idx) ? opts[idx] : nil
        }
        let customInput = wizard.showOtherInput && !wizard.otherText.isEmpty ? wizard.otherText : nil
        let parts = selectedOptions + (customInput.map { [$0] } ?? [])
        guard !parts.isEmpty else { return }
        advanceWithAnswer(
            parts.joined(separator: ", "),
            selectedOptions: selectedOptions,
            customInput: customInput
        )
    }

    private func goBack() {
        withAnimation(NotchAnimation.micro) {
            wizard.goBack()
        }
    }

    // MARK: - Legacy single-question content (Notification-based)

    @ViewBuilder
    private var legacyQuestionContent: some View {
        questionHeader(question, header: nil, progress: nil)

        if let options = options, !options.isEmpty {
            PanelFittedScrollArea(minimumHeight: Self.optionsMinimumHeight) {
                VStack(spacing: 4) {
                    ForEach(Array(options.enumerated()), id: \.offset) { idx, option in
                        let desc = descriptions?.indices.contains(idx) == true ? descriptions?[idx] : nil
                        OptionRow(index: idx + 1, label: option, description: desc,
                                  isSelected: wizard.selectedIndex == idx, accent: cyan, type: type) {
                            wizard.selectedIndex = idx
                            onAnswer(option)
                        }
                    }
                }
                .padding(.horizontal, 14)
            }
            .padding(.horizontal, -14)
            actionRow(showsBack: false, primary: nil)
        } else {
            answerField($wizard.textInput, focus: $isFocused) {
                if wizard.canSubmitText { onAnswer(wizard.textInput) }
            }
            actionRow(showsBack: false, primary: PrimaryAction(
                label: L10n.shared["card_submit"], isEnabled: wizard.canSubmitText
            ) {
                if wizard.canSubmitText { onAnswer(wizard.textInput) }
            })
        }
    }
}

// MARK: - Multi-Select Row (checkbox style)

private struct MultiSelectRow: View {
    let index: Int
    let label: String
    let description: String?
    let isChecked: Bool
    let accent: Color
    let type: NotchCardTypography
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Image(systemName: isChecked ? "checkmark.square.fill" : "square")
                    .font(.system(size: type.body))
                    .foregroundStyle(isChecked ? accent : Palette.ink(0.55))
                    .frame(width: type.body + 3)
                VStack(alignment: .leading, spacing: 2) {
                    Text(label)
                        .font(.system(size: type.body, weight: hovering || isChecked ? .semibold : .regular))
                        .foregroundStyle(Palette.ink(hovering || isChecked ? 1 : 0.8))
                    if let description, !description.isEmpty {
                        Text(description)
                            .font(.system(size: type.caption))
                            .foregroundStyle(Palette.ink(0.58))
                            .lineLimit(2)
                    }
                }
                Spacer()
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(
                RoundedRectangle(cornerRadius: 4)
                    .fill(isChecked ? accent.opacity(0.08) : (hovering ? Palette.ink(0.08) : Palette.ink(0.03)))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 4)
                    .strokeBorder(isChecked ? accent.opacity(0.4) : (hovering ? accent.opacity(0.2) : Color.clear), lineWidth: 1)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { h in withAnimation(NotchAnimation.micro) { hovering = h } }
        .accessibilityAddTraits(isChecked ? .isSelected : [])
    }
}

// MARK: - Option Row

private struct OptionRow: View {
    let index: Int
    let label: String
    let description: String?
    let isSelected: Bool
    let accent: Color
    let type: NotchCardTypography
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                // Selector arrow
                Text(hovering ? "▸" : " ")
                    .font(.system(size: type.caption, weight: .bold))
                    .foregroundStyle(accent)
                    .frame(width: 10)
                    .accessibilityHidden(true)
                // Number (or ellipsis for "Other"), in a fixed column so the
                // labels line up whatever the digit ("1." is narrower than
                // "2.", "10." wider still).
                Text(index > 0 ? "\(index)." : "…")
                    .font(.system(size: type.secondary, weight: .semibold))
                    .foregroundStyle(accent.opacity(hovering ? 1 : 0.8))
                    .frame(minWidth: (type.secondary * 1.8).rounded(), alignment: .trailing)
                // Label + Description
                VStack(alignment: .leading, spacing: 2) {
                    Text(label)
                        .font(.system(size: type.body, weight: hovering ? .semibold : .regular))
                        .foregroundStyle(Palette.ink(hovering ? 1 : 0.8))
                    if let description, !description.isEmpty {
                        Text(description)
                            .font(.system(size: type.caption))
                            .foregroundStyle(Palette.ink(0.58))
                            .lineLimit(2)
                    }
                }
                Spacer()
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(
                RoundedRectangle(cornerRadius: 4)
                    .fill(hovering ? Palette.ink(0.08) : Palette.ink(0.03))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 4)
                    .strokeBorder(hovering ? accent.opacity(0.4) : Color.clear, lineWidth: 1)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { h in withAnimation(NotchAnimation.micro) { hovering = h } }
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

// MARK: - Session List

/// When the expanded session list scrolls, and how tall it may get.
enum SessionListMetrics {
    /// The window budgets this much per visible session
    /// (PanelHeightMetrics.desiredHeight).
    static let heightPerSession: CGFloat = 90

    static func scrollHeight(maxVisibleSessions: Int) -> CGFloat {
        CGFloat(maxVisibleSessions) * heightPerSession
    }

    /// The cards' height as far as `needsScroll` can tell heights apart:
    /// any height past the budget scrolls, whatever the room.
    static func countedContentHeight(_ height: CGFloat, maxVisibleSessions: Int) -> CGFloat {
        min(height, scrollHeight(maxVisibleSessions: maxVisibleSessions) + 1)
    }

    /// The height the list decides by: what it last redrew over (`counted`,
    /// perhaps against a budget since changed), or the height last measured
    /// counted against the budget now, whichever is taller.
    static func decidingContentHeight(measured: CGFloat, counted: CGFloat, maxVisibleSessions: Int) -> CGFloat {
        max(counted, countedContentHeight(measured, maxVisibleSessions: maxVisibleSessions))
    }

    /// Scroll once there are more sessions than the setting shows — or fewer,
    /// but taller than the room budgeted for them: cards with a task list, an
    /// approval row or a recap run well past 90pt each, and four of them used
    /// to push the list and its footer off the bottom of the window with no
    /// way to reach them.
    ///
    /// The budget counts for no more than `room`, what the window has for the
    /// list (counted like `contentHeight`). The window stops at the bottom of
    /// the screen and "Unlimited" budgets 99 cards: on a 13" display a dozen
    /// cards ran past the window, footer and all, and the list never scrolled.
    ///
    /// Compact rows go by height alone: the window is still sized for
    /// `maxVisibleSessions` cards, and one-line rows fill that room — eight
    /// fit where five cards did — before the list scrolls.
    static func needsScroll(
        isCompletionCard: Bool,
        sessionCount: Int,
        contentHeight: CGFloat,
        maxVisibleSessions: Int,
        density: SessionListDensity = .comfortable,
        room: CGFloat = .infinity
    ) -> Bool {
        guard !isCompletionCard else { return false }
        let tooTall = contentHeight > min(scrollHeight(maxVisibleSessions: maxVisibleSessions), room) + 0.5
        switch density {
        case .comfortable: return sessionCount > maxVisibleSessions || tooTall
        case .compact: return tooTall
        }
    }
}

private struct SessionListView: View, Equatable {
    var appState: AppState
    /// When set, only show this session (auto-expand on completion)
    var onlySessionId: String? = nil
    /// Height the panel shows above the list inside the window's budget (the
    /// remove-idle banner): the list scrolls that much sooner, so its footer
    /// and the panel's bottom stay in the window.
    var reservedHeight: CGFloat = 0
    /// What the panel stacks above the list in the window, the banner aside:
    /// the notch bar and the divider.
    var heightAbove: CGFloat = 0
    @AppStorage(SettingsKey.sessionGroupingMode) private var groupingMode = SettingsDefaults.sessionGroupingMode
    @AppStorage(SettingsKey.maxVisibleSessions) private var maxVisibleSessions = SettingsDefaults.maxVisibleSessions
    @AppStorage(SettingsKey.showUsageStats) private var showUsageStats = SettingsDefaults.showUsageStats
    @AppStorage(SettingsKey.showClaudeQuota) private var showClaudeQuota = SettingsDefaults.showClaudeQuota
    @AppStorage(SettingsKey.showCodexLimits) private var showCodexLimits = SettingsDefaults.showCodexLimits
    @AppStorage(SettingsKey.sessionListDensity) private var densityRaw = SettingsDefaults.sessionListDensity
    @AppStorage(SettingsKey.contentFontSize) private var contentFontSize = SettingsDefaults.contentFontSize
    @AppStorage(SettingsKey.showProjectName) private var showProjectName = SettingsDefaults.showProjectName
    @AppStorage(SettingsKey.listOnlyClaudeDesktopSessions) private var desktopOnly = SettingsDefaults.listOnlyClaudeDesktopSessions
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Natural height of the session cards, scrolling or not, as last
    /// measured. Past the budget a card growing or shrinking changes nothing
    /// the list decides, so that is kept out of its state.
    @State private var measuredHeight = MeasuredHeight()
    /// The measured height up to the budget it was measured against
    /// (`countedContentHeight`): what redraws the list when it changes.
    @Environment(\.isSideDocked) private var isSideDocked
    @Environment(\.sideDrawerHeight) private var sideDrawerHeight
    @State private var contentHeight: CGFloat = 0

    private final class MeasuredHeight {
        var value: CGFloat = 0
    }
    /// The footer's height, all its lines.
    @State private var footerHeight: CGFloat = 0
    /// The order on screen is held while the pointer is over the list.
    @State private var orderFreeze = SessionOrderFreeze()
    @State private var thawTask: Task<Void, Never>?
    @Environment(\.panelContentVisibility) private var visibility
    /// The panel window's height, which stops at the bottom of the screen.
    @Environment(CompletionCardSpace.self) private var space: CompletionCardSpace?
    /// What the list showed when it was hidden. A list kept across openings
    /// draws from this until it opens again: reading the live sessions, any
    /// session's update redrew and laid out a list nobody could see.
    @State private var hiddenSnapshot: HiddenSnapshot?

    private struct HiddenSnapshot {
        let groups: [(header: String, source: String?, ids: [String])]
        let sessions: [String: SessionSnapshot]
        let entries: [String: SessionListEntry]
        let markedForRemoval: Set<String>
    }

    private var isHidden: Bool { visibility?.isVisible == false }

    /// The panel redraws on every session update; the list itself follows
    /// what it reads (nothing, while hidden), not the panel redrawing.
    nonisolated static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.appState === rhs.appState && lhs.onlySessionId == rhs.onlySessionId
            && lhs.reservedHeight == rhs.reservedHeight && lhs.heightAbove == rhs.heightAbove
    }

    private var liveMarkedForRemoval: Set<String> {
        onlySessionId == nil ? appState.pendingIdleSessionRemoval?.sessionIDs ?? [] : []
    }

    /// Footer lines past the first (`SessionListFooterContent.extraHeight`).
    /// Only Codex's line adds one, so nothing else is read while it's off.
    private var footerExtraHeight: CGFloat {
        guard onlySessionId == nil, showCodexLimits, appState.codexLimits != nil else { return 0 }
        return SessionListFooterContent.resolve(
            showClaudeQuota: showClaudeQuota,
            hasSnapshot: appState.claudeQuota.snapshot != nil,
            hasError: appState.claudeQuota.lastError != nil,
            hasUsage: UsageFooterText.shownUsage(appState.claudeUsage, enabled: showUsageStats) != nil,
            showCodexLimits: true,
            hasCodexLimits: true
        ).extraHeight
    }

    /// The room the window has for the cards: its height (clamped to the
    /// screen) less what sits above them and the footer. Unbounded until the
    /// window is measured, and for the completion card, which sizes its reply.
    private var cardRoom: CGFloat {
        guard onlySessionId == nil else { return .infinity }
        let budgetHeight = isSideDocked ? (sideDrawerHeight ?? space?.windowHeight) : space?.windowHeight
        guard let budgetHeight, budgetHeight > 0 else { return .infinity }
        return max(0, budgetHeight - heightAbove - reservedHeight - footerHeight)
    }

    private var density: SessionListDensity {
        // The completion card is one full card whatever the setting.
        onlySessionId == nil ? SessionListDensity(storedValue: densityRaw) : .comfortable
    }

    /// Needs-you first, then working, then the rest by recent activity —
    /// held in place while the pointer is over the list.
    private var orderedSessionIds: [String] {
        let order = appState.liveSessionOrder
        return orderFreeze.apply(desktopOnly ? order.desktopOnly : order.all)
    }

    private var groupedSessions: [(header: String, source: String?, ids: [String])] {
        if let only = onlySessionId {
            // A card whose session is gone shows nothing (the AiWork
            // watchers drop sessions without moving the surface). Falling
            // through would render every session as a completion card, and
            // their replies size against each other without settling (#357).
            return appState.sessionListEntries[only] != nil ? [("", nil, [only])] : []
        }

        let sorted = orderedSessionIds

        switch groupingMode {
        case "status":
            // What waits on you heads the list here too (SessionListGrouping);
            // while the order is held, so is each card's section.
            let freeze = orderFreeze
            let entries = appState.sessionListEntries
            return SessionListGrouping.byStatus(sorted) { id in
                freeze.status(of: id, live: entries[id]?.status)
            }.map { group in
                ("\(L10n.shared[group.labelKey]) (\(group.ids.count))", nil, group.ids)
            }

        case "cli":
            let cliOrder = SessionListGrouping.cliSections
            let entries = appState.sessionListEntries
            var result: [(String, String?, [String])] = []
            var seen = Set<String>()
            for cli in cliOrder {
                let ids = sorted.filter { id in
                    guard let source = entries[id]?.source else { return false }
                    if source == cli.source { return true }
                    // Bundle promoted -cli variants with their IDE group (#248).
                    if cli.source == "cursor", source == "cursor-cli" { return true }
                    if cli.source == "qoder", source == "qoder-cli" { return true }
                    return false
                }
                ids.forEach { seen.insert($0) }
                if !ids.isEmpty {
                    result.append(("\(cli.name) (\(ids.count))", cli.source, ids))
                }
            }
            let remaining = sorted.filter { !seen.contains($0) }
            if !remaining.isEmpty {
                result.append(("\(L10n.shared["other"]) (\(remaining.count))", nil, remaining))
            }
            return result

        default: // "all"
            return [("", nil, sorted)]
        }
    }

    var body: some View {
        // Hidden, the list reads nothing live, so no session update reaches it.
        let snapshot = isHidden ? hiddenSnapshot : nil
        // Compute once per render — groupedSessions, totalCount, needsScroll
        let groups = snapshot?.groups ?? groupedSessions
        // Each card follows its own session (SessionCardSlot): the list
        // itself redraws when the cards move, not when one of them updates.
        let totalSessionCount = groups.reduce(0) { $0 + $1.ids.count }
        let density = self.density
        // A second footer line comes out of the list's room, like the banner.
        let reserved = reservedHeight + footerExtraHeight
        let cardRoom = self.cardRoom
        let effectiveMaxVisible = isSideDocked ? max(maxVisibleSessions, 99) : maxVisibleSessions
        let needsScroll = SessionListMetrics.needsScroll(
            isCompletionCard: onlySessionId != nil,
            sessionCount: totalSessionCount,
            // Counted again against the budget now: one that has since grown
            // can't make a list that runs past it stop scrolling.
            contentHeight: SessionListMetrics.decidingContentHeight(
                measured: measuredHeight.value, counted: contentHeight, maxVisibleSessions: effectiveMaxVisible
            ) + reserved,
            maxVisibleSessions: effectiveMaxVisible,
            density: density,
            room: cardRoom + reserved
        )
        // Compact rows share their column widths so the status words line up.
        let fontSize = CGFloat(contentFontSize)
        let compactColumns: (project: CGFloat, status: CGFloat) = density == .compact
            ? (
                CompactSessionRowMetrics.projectColumnWidth(
                    names: {
                        let entries = snapshot?.entries ?? appState.sessionListEntries
                        return groups.flatMap(\.ids).compactMap {
                            entries[$0].map { showProjectName ? $0.projectHeadline : $0.titleHeadline }
                        }
                    }(),
                    fontSize: fontSize,
                    cap: CompactSessionRowMetrics.projectColumnCap(fontSize: fontSize)
                ),
                CompactSessionRowMetrics.statusColumnWidth(fontSize: CompactSessionRowMetrics.statusFontSize(fontSize))
            )
            : (0, 0)
        // While the remove-idle banner asks, the cards it would take are marked.
        let markedForRemoval = snapshot?.markedForRemoval ?? liveMarkedForRemoval
        let content = VStack(spacing: density == .compact ? CompactSessionRowMetrics.spacing : 6) {
            ForEach(groups, id: \.header) { group in
                if !group.header.isEmpty {
                    HStack(spacing: 6) {
                        if let src = group.source, let icon = cliIcon(source: src) {
                            Image(nsImage: icon)
                                .resizable()
                                .frame(width: 14, height: 14)
                        }
                        Text(group.header)
                            .font(.system(size: 11, weight: .medium, design: .monospaced))
                            .foregroundStyle(Palette.ink(0.5))
                        Spacer()
                    }
                    .padding(.horizontal, 12)
                    .padding(.top, 6)
                    .padding(.bottom, 2)
                }

                ForEach(group.ids, id: \.self) { sessionId in
                    let marked = markedForRemoval.contains(sessionId)
                    SessionCardSlot(
                        appState: appState,
                        sessionId: sessionId,
                        row: appState.sessionRow(for: sessionId),
                        held: snapshot?.sessions[sessionId],
                        isCompletion: onlySessionId != nil,
                        density: density,
                        compactProjectWidth: compactColumns.project,
                        compactStatusWidth: compactColumns.status,
                        markedForRemoval: marked
                    )
                    .equatable()
                    .opacity(marked ? 0.6 : 1)
                    .accessibilityHint(marked ? Text(L10n.shared["remove_idle_sessions_marked"]) : Text(""))
                }
            }

            // "Show all sessions" — hover with delay to expand. It counts
            // what the list will show ("Only list Claude Desktop sessions").
            if let only = onlySessionId {
                let listed = appState.listedSessionIds(desktopOnly: desktopOnly)
                if !listed.subtracting([only]).isEmpty {
                    SessionsExpandLink(count: listed.count) {
                        withAnimation(NotchAnimation.open) {
                            appState.surface = .sessionList
                            appState.cancelCompletionQueue()
                        }
                    }
                }
            }
        }
        .padding(.vertical, 4)
        // The same in both branches: inside the scroll view the content still
        // lays out at its natural height, so switching never flips it back.
        // Past the budget, a card growing or shrinking changes nothing the
        // list decides: it isn't handed the new height to redraw over.
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height in
            measuredHeight.value = height
            let counted = SessionListMetrics.countedContentHeight(height, maxVisibleSessions: effectiveMaxVisible)
            if contentHeight != counted { contentHeight = counted }
        }
        // Cards needing you sort to the top — but not while the pointer is on
        // the list, where a card moving would put another under the cursor
        // just as it clicks. The list re-sorts once the pointer leaves. The
        // whole area counts (gaps between cards included), and a brief exit
        // past the edge doesn't release the hold.
        .contentShape(Rectangle())
        .onHover { inside in
            guard onlySessionId == nil else { return }
            thawTask?.cancel()
            thawTask = nil
            if inside {
                orderFreeze.freeze(
                    appState.sessionListOrder(desktopOnly: desktopOnly),
                    statuses: appState.sessions.mapValues(\.status)
                )
            } else {
                thawTask = Task { @MainActor in
                    try? await Task.sleep(nanoseconds: SessionOrderFreeze.releaseDelay)
                    guard !Task.isCancelled else { return }
                    withAnimation(reduceMotion ? nil : NotchAnimation.micro) { orderFreeze.thaw() }
                }
            }
        }

        let sideListTargetHeight: CGFloat? = (isSideDocked && onlySessionId == nil && sideDrawerHeight != nil)
            ? max(0, (sideDrawerHeight ?? 0) - heightAbove - reservedHeight)
            : nil

        VStack(spacing: 0) {
            if needsScroll {
                let scrollMaxH = isSideDocked
                    ? cardRoom
                    : min(SessionListMetrics.scrollHeight(maxVisibleSessions: maxVisibleSessions) - reserved, cardRoom)
                ThinScrollView(maxHeight: scrollMaxH) {
                    content
                }
                .clipShape(
                    UnevenRoundedRectangle(
                        topLeadingRadius: 0,
                        bottomLeadingRadius: isSideDocked ? 16 : 20,
                        bottomTrailingRadius: isSideDocked ? 16 : 20,
                        topTrailingRadius: 0,
                        style: .continuous
                    )
                )
            } else {
                content
            }

            if sideListTargetHeight != nil {
                Spacer(minLength: 0)
            }

            // Full session list only — the completion card stays focused on
            // the finished session.
            if onlySessionId == nil {
                // Measured as one: on the footer itself, the measurement would
                // reach each of its lines on its own.
                VStack(spacing: 0) {
                    SessionListFooter(
                        appState: appState,
                        showUsageStats: showUsageStats,
                        showClaudeQuota: showClaudeQuota,
                        showCodexLimits: showCodexLimits
                    )
                }
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { footerHeight = $0 }
            }
        }
        .frame(height: sideListTargetHeight, alignment: .top)
        .onChange(of: isHidden, initial: true) { _, hidden in
            hiddenSnapshot = hidden
                ? HiddenSnapshot(
                    groups: groupedSessions,
                    sessions: appState.sessions,
                    entries: appState.sessionListEntries,
                    markedForRemoval: liveMarkedForRemoval
                )
                : nil
        }
    }
}

/// A card in the session list, reading its session from the session's own
/// row: an update of another session leaves it alone. A hidden list hands it
/// the session it showed as it closed (`held`), and it reads nothing live.
private struct SessionCardSlot: View, Equatable {
    var appState: AppState
    let sessionId: String
    let row: SessionRow?
    let held: SessionSnapshot?
    let isCompletion: Bool
    let density: SessionListDensity
    let compactProjectWidth: CGFloat
    let compactStatusWidth: CGFloat
    let markedForRemoval: Bool

    nonisolated static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.appState === rhs.appState && lhs.sessionId == rhs.sessionId
            && lhs.row === rhs.row && lhs.held == rhs.held
            && lhs.isCompletion == rhs.isCompletion && lhs.density == rhs.density
            && lhs.compactProjectWidth == rhs.compactProjectWidth && lhs.compactStatusWidth == rhs.compactStatusWidth
            && lhs.markedForRemoval == rhs.markedForRemoval
    }

    var body: some View {
        if let session = held ?? row?.snapshot {
            SessionCard(
                appState: appState,
                sessionId: sessionId,
                session: session,
                isCompletion: isCompletion,
                density: density,
                compactProjectWidth: compactProjectWidth,
                compactStatusWidth: compactStatusWidth,
                markedForRemoval: markedForRemoval
            )
            .equatable()
        }
    }
}

// MARK: - Plan limits (Anthropic subscription windows)

private enum QuotaStyle {
    static var normal: Color { Palette.ink(0.85) }
    static var warning: Color { Palette.current.caution }
    static var critical: Color { Palette.current.alert }
    /// A weekly window in surplus — budget worth burning before it resets.
    static let surplus = Color(red: 0.42, green: 0.85, blue: 0.58)

    static func color(_ level: ClaudeQuotaLimit.Level) -> Color {
        switch level {
        case .normal: return normal
        case .warning: return warning
        case .critical: return critical
        }
    }

    /// Chip colour for the picked window: green for a weekly in surplus,
    /// otherwise the severity colour.
    static func color(_ limit: ClaudeQuotaLimit) -> Color {
        if limit.level == .normal, ClaudeQuotaSelector.isSurplus(limit) { return surplus }
        return color(limit.level)
    }

    /// Pace mark colour: amber when spending faster than even pace, green
    /// when behind it, dim within the neutral band.
    static func color(_ tone: ClaudeQuotaLimit.Pace.Tone) -> Color {
        switch tone {
        case .ahead: return warning
        case .behind: return surplus
        case .neutral: return Palette.ink(0.4)
        }
    }

    /// "32 pts ahead of pace (≈1h36m) · runs out in 47m at this rate".
    static func paceSentence(_ pace: ClaudeQuotaLimit.Pace, l10n: L10n) -> String {
        let points = "\(abs(Int(pace.points.rounded())))"
        let span = ClaudeQuotaFormat.duration(pace.duration)
        var parts: [String]
        switch pace.tone {
        case .ahead: parts = [String(format: l10n["quota_pace_ahead"], points, span)]
        case .behind: parts = [String(format: l10n["quota_pace_behind"], points, span)]
        case .neutral: parts = [l10n["quota_pace_even"]]
        }
        if let exhaustsIn = pace.exhaustsIn {
            parts.append(String(format: l10n["quota_pace_exhausts"], ClaudeQuotaFormat.duration(exhaustsIn)))
        } else {
            parts.append(String(format: l10n["quota_pace_projected"], ClaudeQuotaFormat.percent(pace.projectedPercent)))
        }
        return parts.joined(separator: " · ")
    }

    static func label(_ limit: ClaudeQuotaLimit, l10n: L10n) -> String {
        switch limit.kind {
        case .session: return "5h"
        case .weeklyAll: return l10n["quota_week"]
        case .weeklyScoped: return limit.scopeLabel ?? l10n["quota_week"]
        }
    }

    /// One line per window for tooltips: "5h 3% · resets in 1h20m".
    static func tooltip(_ snapshot: ClaudeQuotaSnapshot, stale: Bool, l10n: L10n, now: Date = Date()) -> String {
        var lines = snapshot.ordered.map { limit -> String in
            var line = "\(label(limit, l10n: l10n)) \(ClaudeQuotaFormat.percent(limit.percent))"
            if let resetsAt = limit.resetsAt, let cd = ClaudeQuotaFormat.countdown(until: resetsAt, now: now) {
                line += " · ↻ \(cd)"
            }
            if let pace = limit.pace(now: now) {
                line += " · " + paceSentence(pace, l10n: l10n)
            }
            return line
        }
        if stale { lines.append(l10n["quota_stale"]) }
        return lines.joined(separator: "\n")
    }
}

/// How the collapsed bar makes room for the plan-limit chip.
///
/// The bar is centred on the notch, so extra width added to it is split
/// evenly: the chip, which sits in the left wing, would only get half and
/// its tail would slide under the notch. On notched screens the bar instead
/// grows by exactly what the left wing lacks and shifts left by half of it,
/// so the right wing stays put and the gap between the wings still lands on
/// the notch. Nothing is spent on the right: menu-bar space on a MacBook is
/// too scarce to pad for symmetry.
enum QuotaChipLayout {
    struct Reserve: Equatable {
        /// Added to the collapsed bar's width.
        let extraWidth: CGFloat
        /// Horizontal offset of the whole bar (negative = left).
        let shift: CGFloat

        static let none = Reserve(extraWidth: 0, shift: 0)
    }

    /// Left wing padding before the mascot, and the spacing after it.
    static let wingLeading: CGFloat = 6
    static let wingSpacing: CGFloat = 6
    /// Clearance between the chip's tail and the notch edge.
    static let notchGap: CGFloat = 4

    /// - Parameters:
    ///   - wing: base width of each wing (`compactWingWidth`).
    ///   - statusExtra: the status / tool-status reserves the bar already
    ///     splits between both wings; half of it is left-wing room.
    ///   - spareWidth: how much wider the bar can get before it runs past
    ///     the panel window (window width minus the bar without the chip).
    static func reserve(
        chipWidth: CGFloat,
        mascotSize: CGFloat,
        wing: CGFloat,
        statusExtra: CGFloat,
        hasNotch: Bool,
        spareWidth: CGFloat = .infinity
    ) -> Reserve {
        // No notch to clear: the flexible row just needs the chip's width.
        // On a wide external display at a large width scale with tool status
        // on, that can run past the window; capped, the centre tool status
        // (or the spacer) gives up the difference instead.
        guard hasNotch else {
            return Reserve(extraWidth: Swift.min(chipWidth + wingSpacing, Swift.max(0, spareWidth)), shift: 0)
        }
        let needed = wingLeading + mascotSize + wingSpacing + chipWidth + notchGap
        let room = wing + statusExtra / 2
        let missing = Swift.max(0, needed - room)
        return Reserve(extraWidth: missing, shift: -missing / 2)
    }
}

/// Reports the collapsed chip's laid-out width up to the bar for its reserve.
struct QuotaChipWidthKey: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = Swift.max(value, nextValue())
    }
}

/// How the collapsed bar makes room for its right wing on a notched screen.
///
/// The right wing (quiet-hours moon, completion dot, question badge, session
/// count or session dots) sits at the bar's right end, and whatever it is wider than its room
/// reaches back under the notch. Its room is a wing plus half the status
/// reserve — enough for the count and one badge. With tool status in simple
/// mode nothing else pads it, so a waiting question's badge slid under the
/// notch and the completion dot beside it vanished behind it. The bar grows by
/// what the wing lacks and shifts right by half of it, so the left end and the
/// gap over the notch stay put — the mirror of `QuotaChipLayout`.
enum CompactRightWingLayout {
    /// - Parameter contentWidth: the right wing's laid-out width, trailing
    ///   padding included; 0 until it has been measured.
    static func missing(contentWidth: CGFloat, wing: CGFloat, statusExtra: CGFloat, hasNotch: Bool) -> CGFloat {
        guard hasNotch, contentWidth > 0 else { return 0 }
        return Swift.max(0, contentWidth + QuotaChipLayout.notchGap - (wing + statusExtra / 2))
    }
}

/// Reports the collapsed right wing's laid-out width up to the bar.
struct CompactRightWingWidthKey: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = Swift.max(value, nextValue())
    }
}

/// What the collapsed right wing draws for its sessions when session dots are
/// on: one dot each, in the session list's order, up to `maxDots`, then a
/// `+N` for the rest. A dot is filled in the session's status colour while
/// the session is doing something or wants something — needs you, working,
/// thinking, failed — and a grey ring while it rests (idle, done, or stopped
/// by you), so a row of finished sessions stays quiet and the ones that
/// matter stand out.
enum CompactSessionDotsLayout {
    static let maxDots = 8

    struct Dot: Equatable, Identifiable {
        let id: String
        let status: SessionCardStatus

        var isFilled: Bool { CompactSessionDotsLayout.isFilled(status) }
    }

    struct Model: Equatable {
        let dots: [Dot]
        /// Sessions past `maxDots`, shown as `+N`; 0 draws no label.
        let overflow: Int
    }

    /// A turn you interrupted rests like a finished one: its coral is a
    /// shade off the needs-you orange, and at 6pt the two read as one.
    static func isFilled(_ status: SessionCardStatus) -> Bool {
        switch status {
        case .idle, .done, .stopped: return false
        case .needsYou, .working, .thinking, .error: return true
        }
    }

    /// The tooltip and VoiceOver label: a line per session in the dots'
    /// order, with the word its card shows. The colour alone doesn't say
    /// which dot is which session, or what a dot means to someone who can't
    /// tell the hues apart.
    static func summary(_ sessions: [(name: String, status: SessionCardStatus)]) -> String {
        sessions.map { "\($0.name) · \($0.status.label)" }.joined(separator: "\n")
    }

    /// The sessions the dots stand for, in the list's order: every one, as
    /// the active/total count they replace counts every one. "Only list
    /// Claude Desktop sessions" shortens the expanded list, not the notch
    /// (it says so: the notch still counts them). Read through the list's
    /// own filter, the dots dropped a working terminal session the mascot
    /// beside them still showed as working.
    @MainActor
    static func sessionIds(in appState: AppState) -> [String] {
        appState.sessionListOrder(desktopOnly: false)
    }

    /// - Parameter sessions: session ids and statuses in the list's order.
    static func model(_ sessions: [(id: String, status: SessionCardStatus)], maxDots: Int = maxDots) -> Model {
        let shown = sessions.prefix(Swift.max(0, maxDots)).map { Dot(id: $0.id, status: $0.status) }
        return Model(dots: shown, overflow: sessions.count - shown.count)
    }
}

/// The collapsed right wing's session dots (`CompactSessionDotsLayout`). It
/// sits inside the wing, so the wing's measured width
/// (`CompactRightWingWidthKey`) covers it and the bar makes room for a long
/// row the same way it does for a badge.
private struct CompactSessionDots: View {
    var appState: AppState
    /// The summary spells out each status in the island's language.
    @ObservedObject private var l10n = L10n.shared

    private static let dotSize: CGFloat = 6

    var body: some View {
        let sessions = CompactSessionDotsLayout.sessionIds(in: appState).compactMap { id in
            appState.sessions[id].map { (id: id, session: $0, status: SessionCardStatus($0)) }
        }
        let model = CompactSessionDotsLayout.model(sessions.map { (id: $0.id, status: $0.status) })
        let summary = CompactSessionDotsLayout.summary(sessions.map {
            (name: $0.session.headline(showProjectName: true).text, status: $0.status)
        })
        HStack(spacing: 3) {
            ForEach(model.dots) { dot in
                if dot.isFilled {
                    Circle()
                        .fill(dot.status.color)
                        .frame(width: Self.dotSize, height: Self.dotSize)
                } else {
                    Circle()
                        .strokeBorder(Palette.ink(0.45), lineWidth: 1)
                        .frame(width: Self.dotSize, height: Self.dotSize)
                }
            }
            if model.overflow > 0 {
                Text("+\(model.overflow)")
                    .font(.system(size: 9, weight: .semibold, design: .monospaced))
                    .foregroundStyle(Palette.ink(0.6))
            }
        }
        .help(summary)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(summary)
    }
}

/// Signed pace points hung under a percent like a subscript: drawn as an
/// overlay so it never moves or widens what it annotates.
private struct QuotaPaceMark: ViewModifier {
    let pace: ClaudeQuotaLimit.Pace?

    func body(content: Content) -> some View {
        content.overlay(alignment: .bottom) {
            if let pace {
                Text(ClaudeQuotaFormat.paceDelta(pace.points))
                    .font(.system(size: 7, weight: .medium, design: .monospaced))
                    .foregroundStyle(QuotaStyle.color(pace.tone))
                    .fixedSize()
                    // Bottom-aligned, then pushed down by about its own line
                    // height so it hangs just under the percent.
                    .offset(y: 7.5)
                    .allowsHitTesting(false)
            }
        }
    }
}

/// Collapsed-island chip: window label, a 9pt ring, and percent with its
/// pace mark hung underneath.
struct QuotaChip: View {
    let limit: ClaudeQuotaLimit
    let snapshot: ClaudeQuotaSnapshot
    let stale: Bool
    /// Whether the pace mark has room under the percent (see `paceFits`).
    let showsPace: Bool
    @ObservedObject private var l10n = L10n.shared

    /// Longest window label the chip shows. A model-scoped window is named by
    /// the server, and a long display name would push the bar past the panel
    /// window; the tooltip still shows it in full.
    static let maxLabelLength = 8

    /// The pace mark hangs under the percent, inside a wing as tall as the
    /// mascot. Below this mascot size (a menu-bar-height bar, ≈25pt) there is
    /// no room for it and it would be cut in half; the tooltip still has it.
    static func paceFits(mascotSize: CGFloat) -> Bool { mascotSize >= 24 }

    static func label(for limit: ClaudeQuotaLimit, l10n: L10n) -> String {
        let full = QuotaStyle.label(limit, l10n: l10n)
        guard full.count > maxLabelLength else { return full }
        return full.prefix(maxLabelLength - 1).trimmingCharacters(in: .whitespaces) + "…"
    }

    /// First-frame guess at the chip's width before it is measured: ring and
    /// percent plus the window label (10pt monospaced ≈ 6.2pt per glyph).
    static func estimatedWidth(for limit: ClaudeQuotaLimit) -> CGFloat {
        38 + CGFloat(label(for: limit, l10n: L10n.shared).count) * 6.2
    }

    init(limit: ClaudeQuotaLimit, snapshot: ClaudeQuotaSnapshot, stale: Bool, showsPace: Bool) {
        self.limit = limit
        self.snapshot = snapshot
        self.stale = stale
        self.showsPace = showsPace
    }

    /// Shared resolution for the chip's limit so the bar width and the wing
    /// agree on whether it is shown.
    static func limit(appState: AppState, enabled: Bool, modeRaw: String) -> ClaudeQuotaLimit? {
        guard enabled, let mode = ClaudeQuotaChipMode(rawValue: modeRaw), mode != .off,
              let snapshot = appState.claudeQuota.snapshot else { return nil }
        return ClaudeQuotaSelector.pick(from: snapshot, mode: mode)
    }

    var body: some View {
        TimelineView(.periodic(from: .now, by: 60)) { context in
            chip(now: context.date)
        }
    }

    private func chip(now: Date) -> some View {
        let color = QuotaStyle.color(limit)
        return HStack(spacing: 3) {
            // Which window this is: 5h / week / model name.
            Text(Self.label(for: limit, l10n: l10n))
                .font(.system(size: 10, weight: .medium, design: .monospaced))
                .foregroundStyle(Palette.ink(0.5))
                .lineLimit(1)
            ZStack {
                Circle().stroke(Palette.ink(0.18), lineWidth: 2)
                Circle()
                    .trim(from: 0, to: min(limit.percent / 100, 1))
                    .stroke(color, style: StrokeStyle(lineWidth: 2, lineCap: .round))
                    .rotationEffect(.degrees(-90))
            }
            .frame(width: 9, height: 9)
            Text(ClaudeQuotaFormat.percent(limit.percent))
                .font(.system(size: 10, weight: .semibold, design: .monospaced))
                .foregroundStyle(color)
                .modifier(QuotaPaceMark(pace: showsPace ? limit.pace(now: now) : nil))
        }
        .opacity(stale ? 0.55 : 1)
        .help(QuotaStyle.tooltip(snapshot, stale: stale, l10n: l10n, now: now))
    }
}

// MARK: - Session list footer (plan limits, token usage)

/// Which lines the session list's footer shows.
struct SessionListFooterContent: Equatable {
    /// Plan limits on one line, the token totals in its tooltip.
    var limits = false
    /// The token totals in words, on a line of their own.
    var tokens = false
    /// "Plan limits: could not reach Anthropic" — limits on, nothing fetched.
    var quotaMessage = false
    /// Codex's limits on a line of their own, last.
    var codexLimits = false

    /// Both providers' limits on screen: each line names its provider.
    var namesProviders: Bool { limits && codexLimits }

    /// With plan limits on and fetched, they lead and the tokens fold into
    /// their line; otherwise (setting off, first fetch pending or failed) the
    /// token line shows as before, with the fetch error under it.
    /// Codex's limits come from its local logs and are independent of all
    /// that: a line of their own once Codex has logged some in the last week.
    static func resolve(
        showClaudeQuota: Bool,
        hasSnapshot: Bool,
        hasError: Bool,
        hasUsage: Bool,
        showCodexLimits: Bool = false,
        hasCodexLimits: Bool = false
    ) -> Self {
        var content = showClaudeQuota && hasSnapshot
            ? Self(limits: true)
            : Self(tokens: hasUsage, quotaMessage: showClaudeQuota && hasError)
        content.codexLimits = showCodexLimits && hasCodexLimits
        return content
    }

    /// Whether any line shows above Codex's.
    var hasLineAboveCodex: Bool { limits || tokens || quotaMessage }

    /// The Codex line's height under another footer line (its 10pt text and
    /// padding, less the 7pt the line above gives up).
    static let stackedCodexLineHeight: CGFloat = 24

    /// Room the session list leaves for footer lines past the first. The
    /// window budgets one (PanelHeightMetrics.desiredHeight); without this a
    /// list just short of scrolling pushed the second line and the panel's
    /// rounded bottom past the bottom of the window.
    var extraHeight: CGFloat { codexLimits && hasLineAboveCodex ? Self.stackedCodexLineHeight : 0 }
}

/// The footer's words: token totals ("last 5h: 422K in · 96K out") and the
/// plan-limit tooltip ("5h 64% · resets in 2h20m · …").
enum UsageFooterText {
    /// A model-scoped window is named by the server; past this many
    /// characters the line shows it cut, the tooltip in full.
    static let maxWindowLabelLength = 10

    /// Token usage worth a footer: the setting is on and there is some.
    static func shownUsage(_ usage: ClaudeUsageScanner.Snapshot?, enabled: Bool) -> ClaudeUsageScanner.Snapshot? {
        guard enabled, let usage, !(usage.last5h.isEmpty && usage.today.isEmpty) else { return nil }
        return usage
    }

    /// "422K in · 96K out". In is billed input: new input plus cache writes.
    static func inOut(_ totals: ClaudeUsageTotals, l10n: L10n) -> String {
        String(
            format: l10n["usage_in_out"],
            ClaudeUsageScanner.formatTokens(totals.inputTokens + totals.cacheCreationTokens),
            ClaudeUsageScanner.formatTokens(totals.outputTokens)
        )
    }

    /// "last 5h: 422K in · 96K out"
    static func last5h(_ usage: ClaudeUsageScanner.Snapshot, l10n: L10n) -> String {
        String(format: l10n["usage_span"], l10n["usage_last_5h"], inOut(usage.last5h, l10n: l10n))
    }

    /// "Today: 922K in · 233K out"
    static func today(_ usage: ClaudeUsageScanner.Snapshot, l10n: L10n) -> String {
        String(format: l10n["usage_span"], l10n["usage_today"], inOut(usage.today, l10n: l10n))
    }

    /// Capitalises a span that starts a line ("last 5h" → "Last 5h").
    static func leading(_ text: String) -> String {
        text.prefix(1).uppercased() + text.dropFirst()
    }

    /// Token totals for a tooltip: where they come from, then each window
    /// with what its "in" is made of.
    static func usageTooltip(_ usage: ClaudeUsageScanner.Snapshot, l10n: L10n) -> String {
        func breakdown(_ t: ClaudeUsageTotals) -> String {
            "  " + String(
                format: l10n["usage_tooltip_breakdown"],
                ClaudeUsageScanner.formatTokens(t.inputTokens),
                ClaudeUsageScanner.formatTokens(t.cacheCreationTokens),
                ClaudeUsageScanner.formatTokens(t.cacheReadTokens)
            )
        }
        return [
            l10n["usage_tooltip_title"],
            leading(last5h(usage, l10n: l10n)), breakdown(usage.last5h),
            today(usage, l10n: l10n), breakdown(usage.today),
        ].joined(separator: "\n")
    }

    /// The footer's name for a window: "5h", "Week", or the model's name, cut
    /// to `maxWindowLabelLength`.
    static func windowLabel(_ limit: ClaudeQuotaLimit, l10n: L10n) -> String {
        let full = QuotaStyle.label(limit, l10n: l10n)
        guard full.count > maxWindowLabelLength else { return full }
        return full.prefix(maxWindowLabelLength - 1).trimmingCharacters(in: .whitespaces) + "…"
    }

    /// Colour level in the footer: the server's severity, raised to a warning
    /// near the cap (the alert threshold the chip's Auto mode uses) in case
    /// the server still calls it normal there.
    static func level(_ limit: ClaudeQuotaLimit) -> ClaudeQuotaLimit.Level {
        if limit.level == .normal, limit.percent >= ClaudeQuotaSelector.alertPercent { return .warning }
        return limit.level
    }

    /// "5h 64% · resets in 2h20m · 11 pts ahead of even pace (≈33m) · runs
    /// out in 1h40m at this rate".
    static func limitLine(_ limit: ClaudeQuotaLimit, l10n: L10n, now: Date) -> String {
        var parts = ["\(QuotaStyle.label(limit, l10n: l10n)) \(ClaudeQuotaFormat.percent(limit.percent))"]
        if let resetsAt = limit.resetsAt, let countdown = ClaudeQuotaFormat.countdown(until: resetsAt, now: now) {
            parts.append(String(format: l10n["quota_resets_in"], countdown))
        }
        if let pace = limit.pace(now: now) {
            parts.append(QuotaStyle.paceSentence(pace, l10n: l10n))
        }
        return parts.joined(separator: " · ")
    }

    /// The limit line's tooltip: every window with its reset and pace, a
    /// stale note, then the token totals the line no longer shows.
    static func limitsTooltip(
        _ snapshot: ClaudeQuotaSnapshot,
        stale: Bool,
        usage: ClaudeUsageScanner.Snapshot?,
        l10n: L10n,
        now: Date
    ) -> String {
        var lines = snapshot.ordered.map { limitLine($0, l10n: l10n, now: now) }
        if stale { lines.append(l10n["quota_stale"]) }
        if let usage { lines += ["", usageTooltip(usage, l10n: l10n)] }
        return lines.joined(separator: "\n")
    }

    /// Codex's line tooltip: "Codex", each window with its reset and pace,
    /// then when Codex logged them ("As of 14:05, from Codex's session logs").
    static func codexLimitsTooltip(_ reading: CodexRateLimits.Reading, l10n: L10n, now: Date) -> String {
        var lines = ["Codex" + (reading.planType.map { " · \($0.capitalized)" } ?? "")]
        lines += reading.snapshot(now: now).ordered.map { limitLine($0, l10n: l10n, now: now) }
        // A reading from an earlier day (no Codex turn since) names the day.
        let today = Calendar.current.isDate(reading.observedAt, inSameDayAs: now)
        let time = reading.observedAt.formatted(date: today ? .omitted : .abbreviated, time: .shortened)
        lines.append(String(format: l10n["codex_limits_as_of"], time))
        return lines.joined(separator: "\n")
    }
}

/// The session list's footer (SessionListFooterContent): plan limits first
/// when they're on, otherwise the token totals in words.
private struct SessionListFooter: View {
    var appState: AppState
    let showUsageStats: Bool
    let showClaudeQuota: Bool
    let showCodexLimits: Bool

    var body: some View {
        let usage = UsageFooterText.shownUsage(appState.claudeUsage, enabled: showUsageStats)
        let snapshot = appState.claudeQuota.snapshot
        let error = appState.claudeQuota.lastError
        let codex = appState.codexLimits
        let content = SessionListFooterContent.resolve(
            showClaudeQuota: showClaudeQuota,
            hasSnapshot: snapshot != nil,
            hasError: error != nil,
            hasUsage: usage != nil,
            showCodexLimits: showCodexLimits,
            hasCodexLimits: codex != nil
        )
        if content.limits, let snapshot {
            QuotaFooterLine(
                snapshot: snapshot, error: error, usage: usage,
                title: content.namesProviders ? "Claude" : nil,
                followedByLine: content.codexLimits
            )
        }
        if content.tokens, let usage {
            UsageFooterLine(usage: usage)
        }
        if content.quotaMessage, let error {
            QuotaFooterMessage(error: error)
        }
        if content.codexLimits, let codex {
            CodexLimitsFooterLine(reading: codex, followsLine: content.hasLineAboveCodex)
        }
    }
}

/// The provider's name leading a limits line, when both providers show.
private struct QuotaFooterTitle: View {
    let title: String

    var body: some View {
        Text(title)
            .fontWeight(.semibold)
            .foregroundStyle(Palette.ink(0.75))
            .frame(width: QuotaFooterTitle.width, alignment: .leading)
            .lineLimit(1)
    }

    /// Fits "Claude" / "Codex" in the footer's monospaced font, so the two
    /// lines' bars start in one column.
    static let width: CGFloat = 40
}

/// Plan limits on one line, what can stop you first: each window's bar,
/// percent (warning colours near the cap) and reset countdown, then the
/// token sparkline. Token totals and pace numbers are in the tooltip.
private struct QuotaFooterLine: View {
    let snapshot: ClaudeQuotaSnapshot
    let error: ClaudeQuotaClientError?
    let usage: ClaudeUsageScanner.Snapshot?
    /// "Claude" when Codex's line shows too.
    var title: String? = nil
    /// Another limits line follows: less space below this one.
    var followedByLine = false
    @ObservedObject private var l10n = L10n.shared
    @Environment(\.panelContentVisibility) private var visibility

    static let barWidth: CGFloat = 46

    var body: some View {
        // Countdowns tick once a minute while the list is open, and not at
        // all while it waits, collapsed.
        TimelineView(PanelMinuteSchedule(paused: visibility?.isVisible == false)) { context in
            let now = context.date
            let tooltip = UsageFooterText.limitsTooltip(
                snapshot, stale: error != nil, usage: usage, l10n: l10n, now: now
            )
            HStack(spacing: 8) {
                if let title { QuotaFooterTitle(title: title) }
                // Too narrow for every window with its countdown (long
                // model name, large text): the countdowns go first, to the
                // tooltip.
                ViewThatFits(in: .horizontal) {
                    QuotaFooterWindows(limits: snapshot.ordered, now: now, countdowns: true)
                    QuotaFooterWindows(limits: snapshot.ordered, now: now, countdowns: false)
                }
                Spacer(minLength: 0)
                if error != nil {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 9))
                        .foregroundStyle(QuotaStyle.warning)
                        .help(l10n["quota_stale"])
                }
                if let usage {
                    UsageSparkline(buckets: usage.hourlyOutputTokens)
                }
            }
            .font(.system(size: 10, weight: .medium, design: .monospaced))
            .padding(.horizontal, 14)
            .padding(.top, 7)
            .padding(.bottom, followedByLine ? 2 : 9)
            .contentShape(Rectangle())
            .help(tooltip)
            // The tooltip is the whole story, tokens included.
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(tooltip)
        }
    }
}

/// Codex's limits, drawn like Claude's: a bar, percent and countdown per
/// window. A window past its reset reads 0% (`CodexRateLimits.Reading`);
/// when Codex logged the numbers is in the tooltip.
private struct CodexLimitsFooterLine: View {
    let reading: CodexRateLimits.Reading
    /// Another footer line sits above: less space on top.
    let followsLine: Bool
    @ObservedObject private var l10n = L10n.shared
    @Environment(\.panelContentVisibility) private var visibility

    var body: some View {
        // Like Claude's line: once a minute while the list is open, not at all
        // while it waits under the collapsed island, and on the current
        // minute as soon as it opens.
        TimelineView(PanelMinuteSchedule(paused: visibility?.isVisible == false)) { context in
            let now = context.date
            let limits = reading.snapshot(now: now).ordered
            let tooltip = UsageFooterText.codexLimitsTooltip(reading, l10n: l10n, now: now)
            HStack(spacing: 8) {
                QuotaFooterTitle(title: "Codex")
                ViewThatFits(in: .horizontal) {
                    QuotaFooterWindows(limits: limits, now: now, countdowns: true)
                    QuotaFooterWindows(limits: limits, now: now, countdowns: false)
                }
                Spacer(minLength: 0)
            }
            .font(.system(size: 10, weight: .medium, design: .monospaced))
            .padding(.horizontal, 14)
            .padding(.top, followsLine ? 2 : 7)
            .padding(.bottom, 9)
            .contentShape(Rectangle())
            .help(tooltip)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(tooltip)
        }
    }
}

/// A limits line's windows side by side: label, bar with the even-pace
/// tick, percent and, when there is room, the reset countdown.
private struct QuotaFooterWindows: View {
    let limits: [ClaudeQuotaLimit]
    let now: Date
    let countdowns: Bool
    @ObservedObject private var l10n = L10n.shared

    private static let barWidth = QuotaFooterLine.barWidth

    var body: some View {
        HStack(spacing: 12) {
            ForEach(Array(limits.enumerated()), id: \.offset) { _, limit in
                segment(limit, now: now, countdown: countdowns)
            }
        }
        .lineLimit(1)
    }

    private func segment(_ limit: ClaudeQuotaLimit, now: Date, countdown: Bool) -> some View {
        let color = QuotaStyle.color(UsageFooterText.level(limit))
        return HStack(spacing: 5) {
            Text(UsageFooterText.windowLabel(limit, l10n: l10n))
                .foregroundStyle(Palette.ink(0.6))
            ZStack(alignment: .leading) {
                Capsule().fill(Palette.ink(0.14))
                Capsule().fill(color)
                    .frame(width: Self.barWidth * min(limit.percent / 100, 1))
                // Even-pace tick: where usage would be if spread evenly.
                if let elapsed = limit.elapsedFraction(now: now) {
                    Rectangle()
                        .fill(Palette.ink(0.6))
                        .frame(width: 1, height: 8)
                        .offset(x: Self.barWidth * elapsed - 0.5)
                }
            }
            .frame(width: Self.barWidth, height: 5)
            Text(ClaudeQuotaFormat.percent(limit.percent))
                .fontWeight(.semibold)
                .foregroundStyle(color)
            if countdown, let resetsAt = limit.resetsAt,
               let left = ClaudeQuotaFormat.countdown(until: resetsAt, now: now) {
                Text(left)
                    .font(.system(size: 9.5, weight: .regular, design: .monospaced))
                    .foregroundStyle(Palette.ink(0.5))
            }
        }
        .fixedSize()
    }
}

/// Footer fallback when there is no snapshot yet but the fetch failed.
private struct QuotaFooterMessage: View {
    let error: ClaudeQuotaClientError
    @ObservedObject private var l10n = L10n.shared

    private var text: String {
        switch error {
        case .unauthorized, .noCredential: return l10n["quota_login_needed"]
        default: return l10n["quota_unreachable"]
        }
    }

    var body: some View {
        HStack(spacing: 5) {
            Image(systemName: "clock.arrow.circlepath")
                .font(.system(size: 9, weight: .semibold))
            Text(text)
                .lineLimit(1)
                .truncationMode(.tail)
            Spacer(minLength: 0)
        }
        .font(.system(size: 10, weight: .medium, design: .monospaced))
        .foregroundStyle(Palette.ink(0.55))
        .padding(.horizontal, 14)
        .padding(.top, 5)
        .padding(.bottom, 8)
        .help(text)
    }
}

/// Token totals from the local Claude transcripts, in words: "Claude · last
/// 5h: 422K in · 96K out   Today: 922K in · 233K out". "In" is billed input
/// (new input + cache writes); the tooltip breaks it down.
private struct UsageFooterLine: View {
    let usage: ClaudeUsageScanner.Snapshot
    @ObservedObject private var l10n = L10n.shared

    var body: some View {
        let last5h = UsageFooterText.last5h(usage, l10n: l10n)
        let today = UsageFooterText.today(usage, l10n: l10n)
        let tooltip = UsageFooterText.usageTooltip(usage, l10n: l10n)
        HStack(alignment: .firstTextBaseline, spacing: 5) {
            Image(systemName: "gauge.with.needle")
                .font(.system(size: 9, weight: .semibold))
            // A long translation ("Eingabe" / "Ausgabe") sheds the "Claude ·"
            // lead, then takes a second line rather than cut a number off.
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 14) {
                    span5h(last5h, brand: true)
                    Text(today)
                }
                .fixedSize()
                HStack(spacing: 14) {
                    span5h(last5h, brand: false)
                    Text(today)
                }
                .fixedSize()
                VStack(alignment: .leading, spacing: 3) {
                    span5h(last5h, brand: true)
                    Text(today)
                }
            }
            .lineLimit(1)
            .truncationMode(.tail)
            Spacer(minLength: 8)
            UsageSparkline(buckets: usage.hourlyOutputTokens)
                .alignmentGuide(.firstTextBaseline) { $0[.bottom] - 1 }
        }
        .font(.system(size: 10, weight: .medium, design: .monospaced))
        .foregroundStyle(Palette.ink(0.6))
        .padding(.horizontal, 14)
        .padding(.top, 5)
        .padding(.bottom, 8)
        .contentShape(Rectangle())
        .help(tooltip)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(tooltip)
    }

    /// "Claude · last 5h: 422K in · 96K out", or without the lead
    /// ("Last 5h: …").
    private func span5h(_ last5h: String, brand: Bool) -> some View {
        HStack(spacing: 5) {
            if brand {
                Text("Claude").fontWeight(.semibold)
                Text("·").foregroundStyle(Palette.ink(0.5))
                Text(last5h)
            } else {
                Text(UsageFooterText.leading(last5h))
            }
        }
    }
}

/// Trailing-hours output-token activity, one 2.5pt bar per hour (right = now).
private struct UsageSparkline: View {
    let buckets: [Int]

    var body: some View {
        let peak = max(buckets.max() ?? 0, 1)
        HStack(alignment: .bottom, spacing: 1.5) {
            ForEach(Array(buckets.enumerated()), id: \.offset) { _, value in
                RoundedRectangle(cornerRadius: 0.75)
                    .fill(Palette.ink(value == 0 ? 0.12 : 0.45))
                    .frame(width: 2.5, height: max(1.5, CGFloat(value) / CGFloat(peak) * 10))
            }
        }
        .frame(height: 10, alignment: .bottom)
        // Decorative: the tooltip and the line's label carry the numbers.
        .accessibilityHidden(true)
    }
}

/// Keep the cards in the panel's SwiftUI graph. A second NSHostingView
/// document rebuilt its layout during the outer panel's animated layout.
private struct ThinScrollView<Content: View>: View {
    let maxHeight: CGFloat
    @ViewBuilder let content: Content
    @Environment(\.panelContentVisibility) private var visibility
    /// Counts the list's openings. A list built afresh on each opening
    /// started at the top, where the cards that need you sort; one kept
    /// across openings has to go back there.
    @State private var openings = 0

    var body: some View {
        ScrollView(.vertical) {
            content.background(OverlayScrollerStyle(openings: openings, visibility: visibility))
        }
        .frame(maxHeight: maxHeight)
        .onChange(of: visibility?.isVisible ?? true) { _, visible in
            if visible { openings += 1 }
        }
    }
}

/// Preserve the thin overlay scrollbar even when the system prefers legacy
/// scrollers. This view configures the enclosing native scroll view only;
/// the cards and their observation stay in the existing SwiftUI hierarchy.
/// It also tells the panel's content when the list is being scrolled
/// (`PanelContentVisibility.isScrolling`).
struct OverlayScrollerStyle: NSViewRepresentable {
    /// A change scrolls the list back to its top.
    var openings = 0
    var visibility: PanelContentVisibility?

    final class Coordinator {
        var openings: Int
        init(openings: Int) { self.openings = openings }
    }

    func makeCoordinator() -> Coordinator { Coordinator(openings: openings) }

    final class Probe: NSView {
        /// How long the list counts as scrolling after its last move outside
        /// a live scroll: a wheel's clicks come with no start or end.
        static let settleDelay: Duration = .milliseconds(150)

        weak var visibility: PanelContentVisibility?
        /// This probe is what last marked the list as scrolling.
        private var marksScrolling = false
        private weak var configuredScrollView: NSScrollView?
        private var styleObservation: NSKeyValueObservation?
        private var scrollObservers: [NSObjectProtocol] = []
        private var applyingStyle = false
        private var inLiveScroll = false
        private var lastOrigin: NSPoint?
        private var settleTask: Task<Void, Never>?

        deinit {
            settleTask?.cancel()
            scrollObservers.forEach(NotificationCenter.default.removeObserver)
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if window == nil {
                detach()
            } else {
                configure()
            }
        }

        /// The list stopped being a scroll view, or went away: perhaps
        /// mid-scroll, before the scroll's end or the settle came.
        func detach() {
            stopObserving()
            configuredScrollView = nil
        }

        override func viewDidMoveToSuperview() {
            super.viewDidMoveToSuperview()
            configure()
        }

        /// SwiftUI calls this on every update of the list, which is every
        /// session update: it only writes what differs.
        func configure() {
            guard let scroll = enclosingScrollView else { return }
            if configuredScrollView !== scroll {
                stopObserving()
                configuredScrollView = scroll
                styleObservation = scroll.observe(\.scrollerStyle, options: [.new]) { [weak self] scroll, _ in
                    // NSScrollView mutations, including the system's preferred
                    // style changes, run on the main thread.
                    MainActor.assumeIsolated {
                        self?.applyStyle(to: scroll)
                    }
                }
                observeScrolling(of: scroll)
            }
            applyStyle(to: scroll)
            if let scroller = scroll.verticalScroller, scroller.controlSize != .mini {
                scroller.controlSize = .mini
            }
            if scroll.scrollerKnobStyle != .light {
                scroll.scrollerKnobStyle = .light
            }
        }

        private func applyStyle(to scroll: NSScrollView) {
            guard !applyingStyle, scroll.scrollerStyle != .overlay else { return }
            applyingStyle = true
            defer { applyingStyle = false }
            scroll.scrollerStyle = .overlay
        }

        private func observeScrolling(of scroll: NSScrollView) {
            let center = NotificationCenter.default
            let clip = scroll.contentView
            lastOrigin = clip.bounds.origin
            // A trackpad scroll and a dragged scroller are live scrolls.
            let started = center.addObserver(forName: NSScrollView.willStartLiveScrollNotification, object: scroll, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.liveScrollChanged(true) }
            }
            let ended = center.addObserver(forName: NSScrollView.didEndLiveScrollNotification, object: scroll, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.liveScrollChanged(false) }
            }
            // A mouse wheel only moves the clip view.
            clip.postsBoundsChangedNotifications = true
            let moved = center.addObserver(forName: NSView.boundsDidChangeNotification, object: clip, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.clipBoundsChanged() }
            }
            scrollObservers = [started, ended, moved]
        }

        private func stopObserving() {
            styleObservation?.invalidate()
            styleObservation = nil
            scrollObservers.forEach(NotificationCenter.default.removeObserver)
            scrollObservers = []
            settleTask?.cancel()
            settleTask = nil
            inLiveScroll = false
            if marksScrolling { setScrolling(false) }
        }

        private func liveScrollChanged(_ live: Bool) {
            inLiveScroll = live
            settleTask?.cancel()
            settleTask = nil
            setScrolling(live)
        }

        private func clipBoundsChanged() {
            guard let origin = configuredScrollView?.contentView.bounds.origin else { return }
            // The list growing or shrinking changes the bounds' size alone.
            guard origin != lastOrigin else { return }
            lastOrigin = origin
            guard !inLiveScroll else { return }
            setScrolling(true)
            settleTask?.cancel()
            settleTask = Task { @MainActor [weak self] in
                try? await Task.sleep(for: Self.settleDelay)
                guard let self, !Task.isCancelled, !self.inLiveScroll else { return }
                self.setScrolling(false)
            }
        }

        private func setScrolling(_ scrolling: Bool) {
            marksScrolling = scrolling
            if visibility?.isScrolling != scrolling { visibility?.isScrolling = scrolling }
        }

        func scrollToTop() {
            guard let scroll = enclosingScrollView, let document = scroll.documentView else { return }
            let clip = scroll.contentView
            let top = document.isFlipped ? 0 : max(0, document.frame.height - clip.bounds.height)
            guard clip.bounds.origin.y != top else { return }
            // Not a scroll: nothing moves the list under the pointer.
            lastOrigin = NSPoint(x: clip.bounds.origin.x, y: top)
            clip.scroll(to: NSPoint(x: clip.bounds.origin.x, y: top))
            scroll.reflectScrolledClipView(clip)
            lastOrigin = clip.bounds.origin
        }
    }

    static func dismantleNSView(_ view: Probe, coordinator: Coordinator) {
        view.detach()
    }

    func makeNSView(context: Context) -> Probe {
        let probe = Probe()
        probe.visibility = visibility
        return probe
    }

    func updateNSView(_ view: Probe, context: Context) {
        view.visibility = visibility
        view.configure()
        if context.coordinator.openings != openings {
            context.coordinator.openings = openings
            view.scrollToTop()
        }
    }
}

/// The card header's git branch next to a long project name.
enum BranchLabelMetrics {
    /// Characters a squeezed branch keeps. The project name outranks it,
    /// and with no floor a long name left the branch an icon and "…".
    static let minimumCharacters = 12

    /// Room for `minimumCharacters` (middle-truncated), plus a point of
    /// slack: a label given exactly its measured width truncates. A shorter
    /// branch keeps its whole width instead (`branchFloor(fontSize:)`).
    static func floorWidth(fontSize: CGFloat) -> CGFloat {
        (MonospacedTextMetrics.advance(fontSize) * CGFloat(minimumCharacters) + 1).rounded(.up)
    }
}

struct SessionIdentityLine: View, Equatable {
    let session: SessionSnapshot
    let sessionId: String
    let projectFontSize: CGFloat
    let projectColor: Color
    let sessionFontSize: CGFloat
    let sessionColor: Color
    let dividerColor: Color
    @AppStorage(SettingsKey.showGitBranch) private var showGitBranch = SettingsDefaults.showGitBranch
    @AppStorage(SettingsKey.showProjectName) private var showProjectName = SettingsDefaults.showProjectName

    private var displaySessionId: String { session.displaySessionId(sessionId: sessionId) }

    /// The card redraws on each update of its session, a new tool or a new
    /// reply; the line, laid out up to three times over (ViewThatFits), is
    /// left as it was unless something it shows changed.
    nonisolated static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.sessionId == rhs.sessionId
            && lhs.projectFontSize == rhs.projectFontSize && lhs.projectColor == rhs.projectColor
            && lhs.sessionFontSize == rhs.sessionFontSize && lhs.sessionColor == rhs.sessionColor
            && lhs.dividerColor == rhs.dividerColor
            && Shown(lhs.session, sessionId: lhs.sessionId) == Shown(rhs.session, sessionId: rhs.sessionId)
    }

    /// What the line shows of its session, whichever way the settings read.
    private struct Shown: Equatable {
        let project: SessionHeadline
        let title: SessionHeadline
        let cwd: String?
        let isRemote: Bool
        let gitBranch: String?
        let gitIsWorktree: Bool
        let displaySessionId: String

        nonisolated init(_ session: SessionSnapshot, sessionId: String) {
            project = session.headline(showProjectName: true)
            title = session.headline(showProjectName: false)
            cwd = session.cwd
            isRemote = session.isRemote
            gitBranch = session.gitBranch
            gitIsWorktree = session.gitIsWorktree
            displaySessionId = session.displaySessionId(sessionId: sessionId)
        }
    }

    var body: some View {
        // With the status chip beside it the row can run out of room at large
        // text sizes. The short id goes first then: a name read whole beats an
        // id. A name too long either way keeps the id and truncates, as before.
        // Measured once per offer while the line stays as it is: the card's
        // header measures it again whenever its session updates.
        SizeCachingLayout {
            ViewThatFits(in: .horizontal) {
                line(showsShortId: true)
                line(showsShortId: false)
                line(showsShortId: true)
            }
        }
    }

    private func line(showsShortId: Bool) -> some View {
        let headline = session.headline(showProjectName: showProjectName)
        let branch = showGitBranch ? session.gitBranch : nil
        return HStack(spacing: 4) {
            if headline.kind == .project {
                ProjectNameLink(
                    name: headline.text,
                    cwd: session.cwd,
                    isInteractive: !session.isRemote,
                    fontSize: projectFontSize,
                    color: projectColor
                )
                .layoutPriority(2)
            } else {
                // Project name hidden: no folder link and no path tooltip either,
                // or hovering the card would still reveal it.
                Text(headline.text)
                    .font(.system(size: projectFontSize, weight: .bold, design: .monospaced))
                    .foregroundStyle(projectColor)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .layoutPriority(2)
            }

            // The branch and the session title share what the project name
            // leaves them. As two views of one priority in this HStack they
            // could take the line past its slot: HStack gave a long title its
            // half without holding back the dozen characters the branch
            // keeps, and the card ran ~55pt past the panel (#395).
            if branch != nil || headline.trailingSessionLabel != nil {
                FairShareHStack(spacing: 4) {
                    if let branch {
                        let label = session.gitIsWorktree ? "\(branch) ⧉" : branch
                        HStack(spacing: 2) {
                            Image(systemName: "arrow.triangle.branch")
                                .font(.system(size: max(sessionFontSize - 1, 8), weight: .semibold))
                            Text(label)
                                .font(.system(size: sessionFontSize, weight: .medium, design: .monospaced))
                                .lineLimit(1)
                                .truncationMode(.middle)
                                .branchFloor(fontSize: sessionFontSize)
                        }
                        .help(label)
                        .foregroundStyle(sessionColor.opacity(0.85))
                    }

                    if let sessionLabel = headline.trailingSessionLabel {
                        Text("#\(sessionLabel)")
                            .font(.system(size: sessionFontSize, weight: .medium, design: .monospaced))
                            .foregroundStyle(sessionColor)
                            .lineLimit(1)
                            .truncationMode(.tail)
                    }
                }
                .layoutPriority(1)
            }

            if showsShortId {
                if headline.trailingSessionLabel != nil {
                    Text("·")
                        .font(.system(size: sessionFontSize, weight: .semibold, design: .monospaced))
                        .foregroundStyle(dividerColor)
                }

                Text("#\(shortSessionId(displaySessionId))")
                    .font(.system(size: sessionFontSize, weight: .medium, design: .monospaced))
                    .foregroundStyle(sessionColor.opacity(0.6))
                    .fixedSize()
            }
        }
    }
}

private struct ProjectNameLink: View {
    let name: String
    let cwd: String?
    let isInteractive: Bool
    let fontSize: CGFloat
    let color: Color

    var body: some View {
        Text(name)
            .font(.system(size: fontSize, weight: .bold, design: .monospaced))
            .foregroundStyle(color)
            .lineLimit(1)
            .truncationMode(.tail)
            .onTapGesture {
                if isInteractive, let cwd, let folder = HookFolder.openableURL(cwd) {
                    NSWorkspace.shared.open(folder)
                }
            }
            .help(isInteractive && cwd != nil ? "\(L10n.shared["open_path"]) \(cwd ?? "")" : "")
    }
}

/// A folder a hook named (the session's cwd), as something safe to hand to
/// Finder.
enum HookFolder {
    /// `path` when it is a folder Finder shows — nil for a file, an app or
    /// other package, or nothing at all. The path arrives in a hook payload,
    /// and opening an app bundle or a script launches it.
    static func openableURL(_ path: String, fileManager: FileManager = .default) -> URL? {
        guard path.hasPrefix("/") else { return nil }
        let resolved = (path as NSString).resolvingSymlinksInPath
        var isDirectory: ObjCBool = false
        guard fileManager.fileExists(atPath: resolved, isDirectory: &isDirectory),
              isDirectory.boolValue,
              !NSWorkspace.shared.isFilePackage(atPath: resolved) else { return nil }
        return URL(fileURLWithPath: path)
    }
}

private struct SessionsExpandLink: View {
    let count: Int
    let action: () -> Void
    @State private var hovering = false
    @State private var hoverTimer: Timer?

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Rectangle().fill(Palette.ink(0.15)).frame(height: 1)
                Text("\(count) \(L10n.shared["n_sessions"])")
                    .font(.system(size: 11, weight: .medium, design: .monospaced))
                    .foregroundStyle(Palette.ink(hovering ? 0.75 : 0.55))
                Image(systemName: "chevron.down")
                    .font(.system(size: 8, weight: .bold))
                    .foregroundStyle(Palette.ink(hovering ? 0.5 : 0.3))
                Rectangle().fill(Palette.ink(0.15)).frame(height: 1)
            }
            .padding(.vertical, 8)
            .padding(.horizontal, 12)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { h in
            withAnimation(NotchAnimation.micro) { hovering = h }
            hoverTimer?.invalidate()
            hoverTimer = nil
            if h {
                hoverTimer = Timer.scheduledTimer(withTimeInterval: 0.6, repeats: false) { _ in
                    Task { @MainActor in action() }
                }
            }
        }
    }
}

func shouldTriggerJumpFailureFeedback(_ jumpChecks: [Bool]) -> Bool {
    !jumpChecks.contains(true)
}

/// Namespace for jump animation utilities shared between ApprovalBar and SessionCard
enum JumpAnimationHelper {
    static let shakeSequence = [8, -8, 6, -6, 3, -3, 0]
    static let shakeStepDuration: UInt64 = 35_000_000

    @MainActor
    static func runShake(offset: Binding<CGFloat>) async {
        defer {
            if Task.isCancelled {
                var transaction = Transaction(animation: nil)
                transaction.disablesAnimations = true
                withTransaction(transaction) { offset.wrappedValue = 0 }
            }
        }
        for value in shakeSequence {
            guard !Task.isCancelled else { return }
            withAnimation(.easeInOut(duration: 0.035)) {
                offset.wrappedValue = CGFloat(value)
            }
            do {
                try await Task.sleep(nanoseconds: shakeStepDuration)
            } catch {
                return
            }
        }
    }
}

enum JumpValidationOutcome: Equatable {
    case success
    case failed
    case cancelled
}

func evaluateJumpValidation(
    delays: [UInt64],
    isCancelled: () -> Bool = { Task.isCancelled },
    sleep: (UInt64) async -> Void = { try? await Task.sleep(nanoseconds: $0) },
    checkSucceeded: () async -> Bool
) async -> JumpValidationOutcome {
    for delay in delays {
        await sleep(delay)
        if isCancelled() { return .cancelled }
        if await checkSucceeded() { return .success }
    }

    return isCancelled() ? .cancelled : .failed
}

/// Which notch card a click-to-jump was started from.
///
/// The jump validation runs asynchronously, so by the time it lands the panel
/// may already be showing a different card. Collapsing on a surface the jump
/// did not originate from would discard a live card the user never touched —
/// the same class of cross-card mix-up as #308.
enum NotchCardKind: Equatable {
    case approval
    case question

    /// Is `surface` still the card this jump started from?
    func matches(_ surface: IslandSurface) -> Bool {
        switch (self, surface) {
        case (.approval, .approvalCard), (.question, .questionCard):
            return true
        default:
            return false
        }
    }
}

/// Retry schedule for checking whether a click-to-jump actually landed.
let sessionJumpValidationDelays: [UInt64] = [120_000_000, 320_000_000, 640_000_000]

/// Did the terminal owning `session` come to the front, onto the session?
func sessionJumpSucceeded(_ session: SessionSnapshot) async -> Bool {
    await withCheckedContinuation { continuation in
        DispatchQueue.global(qos: .userInitiated).async {
            continuation.resume(returning: TerminalVisibilityDetector.didJumpLand(session))
        }
    }
}

/// Shared click-to-jump driver for the notch cards (approval + question).
///
/// Both cards behave identically on click: activate the owning terminal, then
/// poll a few times to see whether the jump landed — collapsing the notch on
/// success, error sound + shake on failure. Only the surface allowed to
/// collapse differs, which is what `kind` selects.
///
/// Returns the validation task so the caller can cancel it on disappear, or
/// nil when there is nothing to validate.
func startNotchCardJump(
    kind: NotchCardKind,
    session: SessionSnapshot?,
    sessionId: String,
    appState: AppState,
    autoCollapseAfterJump: Bool,
    shakeOffset: Binding<CGFloat>,
    delays: [UInt64] = sessionJumpValidationDelays
) -> Task<Void, Never>? {
    // Session may be nil if it was removed while the card is still visible
    guard let session else {
        return Task { @MainActor in
            SoundManager.shared.preview("8bit_error")
            await JumpAnimationHelper.runShake(offset: shakeOffset)
        }
    }

    // Remote sessions have no local terminal to focus; an unverified harness
    // (T3 Code server whose URL is unknown) has nowhere to go either.
    guard session.canJumpFromNotch else { return nil }

    TerminalActivator.activate(session: session, sessionId: sessionId)

    guard autoCollapseAfterJump else { return nil }

    // Validate jump: retry 3x with increasing delays (120ms, 320ms, 640ms)
    // Collapse on success; play error sound + shake on failure
    return Task {
        let outcome = await evaluateJumpValidation(
            delays: delays,
            checkSucceeded: { await sessionJumpSucceeded(session) }
        )

        switch outcome {
        case .success:
            guard !Task.isCancelled else { return }
            // Auto-collapse to collapsed surface on successful jump
            await MainActor.run {
                guard kind.matches(appState.surface) else { return }
                withAnimation(NotchAnimation.close) {
                    appState.surface = .collapsed
                }
            }
        case .failed:
            guard !Task.isCancelled else { return }
            await MainActor.run {
                SoundManager.shared.preview("8bit_error")
            }
            guard !Task.isCancelled else { return }
            await JumpAnimationHelper.runShake(offset: shakeOffset)
        case .cancelled:
            return
        }
    }
}

enum ApprovalInlineSummary: Equatable {
    case text(String)
    case bashCommand(String)
}

func approvalInlineSummary(tool: String, toolDescription: String?, toolInput: [String: Any]?) -> ApprovalInlineSummary? {
    let desc = toolDescription?.trimmingCharacters(in: .whitespacesAndNewlines)
    if let desc, !desc.isEmpty {
        return .text(desc)
    }
    if tool == "Bash" || tool == "bash", let cmd = toolInput?["command"] as? String {
        let trimmed = cmd.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty {
            return .bashCommand(trimmed)
        }
    }
    return nil
}

private struct SessionCard: View, Equatable {
    var appState: AppState
    let sessionId: String
    let session: SessionSnapshot
    var isCompletion: Bool = false
    var density: SessionListDensity = .comfortable
    /// Compact rows: column widths every row shares, so the words line up.
    var compactProjectWidth: CGFloat = 150
    var compactStatusWidth: CGFloat = 64
    /// The remove-idle banner is up and would take this card.
    var markedForRemoval = false
    @Environment(\.panelContentVisibility) private var visibility
    @State private var hovering = false
    @State private var failureShakeOffset: CGFloat = 0
    @State private var jumpValidationTask: Task<Void, Never>?
    @State private var showApprovalDetails = false
    @AppStorage(SettingsKey.contentFontSize) private var contentFontSize = SettingsDefaults.contentFontSize
    @AppStorage(SettingsKey.aiMessageLines) private var aiMessageLines = SettingsDefaults.aiMessageLines
    @AppStorage(SettingsKey.showAgentDetails) private var showAgentDetails = SettingsDefaults.showAgentDetails
    @AppStorage(SettingsKey.autoCollapseAfterSessionJump) private var autoCollapseAfterSessionJump = SettingsDefaults.autoCollapseAfterSessionJump
    @AppStorage(SettingsKey.showTaskProgress) private var showTaskProgress = SettingsDefaults.showTaskProgress
    @AppStorage(SettingsKey.showSessionRecap) private var showSessionRecap = SettingsDefaults.showSessionRecap
    @AppStorage(SettingsKey.showModelLabel) private var showModelLabel = SettingsDefaults.showModelLabel
    @AppStorage(SettingsKey.showProjectName) private var showProjectName = SettingsDefaults.showProjectName
    @Environment(\.isSideDocked) private var isSideDocked
    private var fontSize: CGFloat { CGFloat(contentFontSize) }
    private var aiLineLimit: Int? { aiMessageLines > 0 ? aiMessageLines : nil }
    private var approvalQueueIndex: Int? {
        appState.permissionQueue.firstIndex { ($0.event.sessionId ?? "default") == sessionId }
    }
    private var isActiveApproval: Bool { approvalQueueIndex == 0 }
    /// Cursor is blocked on a question answered inside its own UI (#265) —
    /// a display-only wait with no in-panel answer flow.
    private var showsExternalCursorQuestion: Bool {
        session.status == .waitingQuestion && session.cursorPendingQuestion != nil
    }
    /// A Claude Desktop Code-tab turn ended on a question in the app's
    /// next-step box (#418): answered there, never here.
    private var showsNextStepQuestion: Bool { session.waitsOnNextStepQuestion }
    /// A question the user answers in another app, shown on the card itself.
    private var showsExternalQuestion: Bool { showsExternalCursorQuestion || showsNextStepQuestion }
    /// A question waiting on this session that is not on screen (auto-expand
    /// off, Smart Suppress, or queued behind another card): the card itself
    /// cannot answer it, so it offers the way to its card rather than only a
    /// jump to the terminal.
    private var showsQuestionWaitingRow: Bool {
        session.status == .waitingQuestion
            && !showsExternalQuestion
            && appState.pendingQuestion(forSession: sessionId) != nil
            && appState.surface.questionSessionId != sessionId
    }
    /// What a wait only its own app can answer asks, when the card names no
    /// tool to show it by: Gemini Desktop's "needs your input — answer in
    /// Gemini", a terminal's permission prompt before any tool step. Only the
    /// words the wait itself came with (`displayOnlyWaitAsks`), never an
    /// older step's description.
    private var waitElsewhereDetail: String? {
        guard session.status == .waitingApproval, approvalQueueIndex == nil, session.currentTool == nil,
              case .permission(_, let detail?)? = appState.displayOnlyWaitAsks[sessionId] else { return nil }
        let text = detail.trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? nil : text
    }
    private var cardStatus: SessionCardStatus { SessionCardStatus(session) }
    /// The completion card is a full card whatever the density.
    private var isCompactRow: Bool { density == .compact && !isCompletion }
    private var chipFontSize: CGFloat { SessionStatusChip.fontSize(content: fontSize) }
    private var buttonFontSize: CGFloat { max(10, fontSize) }

    nonisolated static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.appState === rhs.appState && lhs.sessionId == rhs.sessionId && lhs.session == rhs.session
            && lhs.isCompletion == rhs.isCompletion && lhs.density == rhs.density
            && lhs.compactProjectWidth == rhs.compactProjectWidth && lhs.compactStatusWidth == rhs.compactStatusWidth
            && lhs.markedForRemoval == rhs.markedForRemoval
    }

    /// What the card's live row shows: the running tool, or that the model is
    /// thinking. A card waiting on you shows its request instead, so only a
    /// tool that is not already on an approval row appears there.
    private enum LiveRow: Equatable {
        case tool(String)
        case thinking
    }

    private var liveRow: LiveRow? {
        switch cardStatus {
        case .working, .thinking:
            return session.currentTool.map(LiveRow.tool) ?? .thinking
        case .needsYou:
            guard !showsExternalQuestion,
                  !(session.status == .waitingApproval && approvalQueueIndex != nil),
                  let tool = session.currentTool else { return nil }
            return .tool(tool)
        case .done, .idle, .stopped, .error:
            return nil
        }
    }

    var body: some View {
        Group {
            if isCompactRow {
                compactBody
            } else {
                comfortableBody
            }
        }
        .modifier(ReplyLinks())
        .offset(x: failureShakeOffset)
        .contentShape(Rectangle())
        .onTapGesture { handleSessionClick() }
        .onHover { h in
            // Cards pass under a still pointer as the list scrolls: their
            // highlight follows without animating every one of them.
            if visibility?.isScrolling == true {
                hovering = h
            } else {
                withAnimation(NotchAnimation.micro) { hovering = h }
            }
        }
        .onPanelContentHidden {
            if let task = jumpValidationTask {
                task.cancel()
                jumpValidationTask = nil
            }
            var transaction = Transaction(animation: nil)
            transaction.disablesAnimations = true
            withTransaction(transaction) {
                if failureShakeOffset != 0 { failureShakeOffset = 0 }
                if hovering { hovering = false }
                if showApprovalDetails { showApprovalDetails = false }
            }
        }
        .onDisappear {
            jumpValidationTask?.cancel()
            jumpValidationTask = nil
        }
    }

    // MARK: Comfortable card

    private var comfortableBody: some View {
        HStack(alignment: .top, spacing: isSideDocked ? 8 : 10) {
            mascotColumn

            VStack(alignment: .leading, spacing: 5) {
                comfortableHeader

                // Inline approval controls (when user keeps panel in session list)
                if session.status == .waitingApproval, let idx = approvalQueueIndex {
                    approvalBlock(queueIndex: idx)
                }

                if let detail = waitElsewhereDetail {
                    waitElsewhereRow(detail)
                }

                if showsExternalCursorQuestion {
                    cursorQuestionBlock
                } else if showsNextStepQuestion {
                    nextStepQuestionBlock
                }

                // Agent checklist progress (TaskCreate / TodoWrite / update_plan).
                if showTaskProgress && !session.agentTasks.isEmpty {
                    AgentTaskProgressView(tasks: session.agentTasks, fontSize: fontSize, agentIsIdle: session.status == .idle)
                }

                if showsQuestionWaitingRow {
                    questionWaitingRow
                }

                // Session title: first user prompt (hide when detailed mode shows chat history)
                if let prompt = session.lastUserPrompt, session.recentMessages.isEmpty {
                    SessionGlyphLine(kind: .prompt, text: prompt, fontSize: fontSize, promptLineLimit: isSideDocked ? 2 : 1)
                }

                chatAndLiveRows

                // Claude Code's idle recap — the newest thing in an idle session,
                // so it sits under the chat rows. visibleRecap is nil while working.
                if showSessionRecap, let recap = session.visibleRecap {
                    SessionRecapRow(
                        text: recap.text,
                        fontSize: fontSize,
                        lineLimit: isCompletion
                            ? CompletionReplyMetrics.recapLineLimit
                            : aiLineLimit.map { max($0, isSideDocked ? 3 : 2) }
                    )
                    .equatable()
                    // On the completion card the reply's scroll area is sized
                    // around this row; squeezed to one line it would be measured
                    // short and never get its second line back.
                    .fixedSize(horizontal: false, vertical: isCompletion)
                }
            }
        }
        .padding(.leading, isSideDocked ? 10 : 14)
        .padding(.trailing, isSideDocked ? 10 : 14)
        .padding(.vertical, isSideDocked ? 9 : 10)
        .background(cardBackground(cornerRadius: 10))
        .padding(.horizontal, isSideDocked ? 5 : 6)
    }

    /// Character + subagent icons.
    private var mascotColumn: some View {
        VStack(spacing: 3) {
            MascotView(source: session.mascotSource, status: session.status, size: isSideDocked ? 26 : 32)
            if showAgentDetails && !session.subagents.isEmpty {
                let sorted = session.subagents.values.sorted { $0.startTime < $1.startTime }
                // Grid: 4 per row, 8px icons
                let rows = stride(from: 0, to: sorted.count, by: 4).map {
                    Array(sorted[$0..<min($0 + 4, sorted.count)])
                }
                VStack(spacing: 1) {
                    ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                        HStack(spacing: 1) {
                            ForEach(row, id: \.agentId) { sub in
                                MiniAgentIcon(active: sub.status != .idle, size: 8)
                                    .help(subagentTooltipText(sub, showModel: showModelLabel))
                            }
                        }
                    }
                }
            }
        }
        .frame(width: isSideDocked ? 28 : 36)
    }

    /// Status word, project name + optional session label + short ID, tags.
    /// Shared out as an HStack shares a row, except that no part is offered
    /// so much that the rest get less than they need: with long names and
    /// every tag up, an HStack ran the card past the panel (#395). The
    /// status word can't shrink, so it is always placed first.
    @ViewBuilder
    private var comfortableHeader: some View {
        if isSideDocked {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 5) {
                    SessionStatusChip(status: cardStatus, fontSize: chipFontSize)
                    SessionIdentityLine(
                        session: session,
                        sessionId: sessionId,
                        projectFontSize: fontSize + 1.5,
                        projectColor: Palette.ink(0.95),
                        sessionFontSize: fontSize,
                        sessionColor: Palette.ink(0.76),
                        dividerColor: Palette.ink(0.28)
                    )
                    .equatable()
                    .frame(maxWidth: .infinity, alignment: .leading)
                }

                HStack(spacing: 4) {
                    if let remote = session.remoteDisplayName {
                        SessionTag("@\(remote)", color: Palette.current.link, maxWidth: 96)
                            .help("@\(remote)")
                    }
                    if !session.subagents.isEmpty {
                        SessionTag("+\(session.subagents.count) Sub", color: Color(red: 0.65, green: 0.55, blue: 0.95))
                    }
                    if session.isYoloMode == true {
                        SessionTag("YOLO", color: Color(red: 1.0, green: 0.35, blue: 0.35))
                    }
                    if showModelLabel, let modelLabel = session.modelLabel {
                        SessionTag(modelLabel, color: SessionMetadataStyle.modelTagColor, maxWidth: 96)
                            .help(session.model ?? modelLabel)
                    }
                    SessionAgeTag(start: session.startTime)
                    TerminalBadge(session: session)
                    Spacer(minLength: 0)
                }
            }
        } else {
            FairShareHStack(spacing: 6) {
                SessionStatusChip(status: cardStatus, fontSize: chipFontSize)
                SessionIdentityLine(
                    session: session,
                    sessionId: sessionId,
                    projectFontSize: fontSize + 2,
                    projectColor: Palette.ink(0.95),
                    sessionFontSize: fontSize,
                    sessionColor: Palette.ink(0.76),
                    dividerColor: Palette.ink(0.28)
                )
                .equatable()
                // The line itself fills the gap up to the tags: a Spacer here took
                // a share of the row and truncated a short name beside blank space.
                .frame(maxWidth: .infinity, alignment: .leading)

                FairShareHStack(spacing: 4) {
                    if let remote = session.remoteDisplayName {
                        SessionTag("@\(remote)", color: Palette.current.link, maxWidth: 110)
                            .help("@\(remote)")
                    }
                    if !session.subagents.isEmpty {
                        SessionTag("+\(session.subagents.count) Sub", color: Color(red: 0.65, green: 0.55, blue: 0.95))
                    }
                    if session.isYoloMode == true {
                        SessionTag("YOLO", color: Color(red: 1.0, green: 0.35, blue: 0.35))
                    }
                    if showModelLabel, let modelLabel = session.modelLabel {
                        SessionTag(modelLabel, color: SessionMetadataStyle.modelTagColor, maxWidth: 120)
                            .help(session.model ?? modelLabel)
                    }
                    SessionAgeTag(start: session.startTime)
                    TerminalBadge(session: session)
                }
            }
        }
    }

    /// Chat history + live status.
    @ViewBuilder
    private var chatAndLiveRows: some View {
        let live = liveRow
        if !session.recentMessages.isEmpty || live != nil {
            VStack(alignment: .leading, spacing: 3) {
                // Chat messages (detailed mode only)
                let visibleMessages = session.status != .idle
                    ? Array(session.recentMessages.suffix(2))
                    : session.recentMessages
                let fullReplyId = CompletionReplyMetrics.fullReplyId(in: visibleMessages, isCompletionCard: isCompletion)
                let sideAiLimit = aiLineLimit.map { isSideDocked ? max($0, 3) : $0 }
                let olderReplyLimit = isCompletion
                    ? CompletionReplyMetrics.olderReplyLineLimit(sideAiLimit)
                    : sideAiLimit
                ForEach(visibleMessages) { msg in
                    // Extracted to separate view so SwiftUI skips re-rendering
                    // when only the parent's hover state changes (#52 perf).
                    ChatMessageRow(
                        text: msg.text,
                        isUser: msg.isUser,
                        fontSize: fontSize,
                        aiLineLimit: olderReplyLimit,
                        promptLineLimit: isSideDocked ? 2 : 1,
                        isCompletionReply: msg.id == fullReplyId,
                        pinsHeight: isCompletion
                    )
                    .equatable()
                }

                // What the agent is doing right now.
                if let live {
                    liveRowView(live)
                }
            }
        }
    }

    @ViewBuilder
    private func liveRowView(_ row: LiveRow) -> some View {
        switch row {
        case .tool(let tool):
            HStack(alignment: .center, spacing: 6) {
                SessionToolChip(tool: tool, color: cardStatus.color, fontSize: fontSize)
                if let detail = session.toolDescription, !detail.isEmpty {
                    MorphText(
                        text: detail,
                        font: .system(size: fontSize, design: .monospaced),
                        color: Palette.ink(0.75),
                        streamsRapidly: SessionSnapshot.rapidStreamingSources
                            .contains(session.source)
                    )
                    .truncationMode(.tail)
                }
            }
        case .thinking:
            TypingIndicator(fontSize: fontSize, label: L10n.shared["typing_thinking"])
        }
    }

    // MARK: Requests (approval, questions)

    /// The waiting approval: what it wants to run, and the actions — in the
    /// approval card's order, so a hand that learned one finds the same
    /// button in the same place on the other.
    @ViewBuilder
    private func approvalBlock(queueIndex idx: Int) -> some View {
        // Approval details require the provider's raw tool name; the
        // session itself may hold a friendly Codex activity label.
        let request = appState.permissionQueue[idx]
        let event = request.event
        let tool = event.toolName ?? session.currentTool ?? "Unknown"
        let input = event.toolInput
        approvalRequestLine(tool: tool, input: input, position: idx + 1, total: appState.permissionQueue.count)
        inlineApprovalActions(tool: tool, alwaysScope: request.alwaysScope)

        // Expanded detail view
        if showApprovalDetails {
            ApprovalToolDetailView(tool: tool, toolInput: input, maxLines: 6)
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    RoundedRectangle(cornerRadius: 8)
                        .fill(Palette.ink(0.05))
                        .overlay(
                            RoundedRectangle(cornerRadius: 8)
                                .strokeBorder(Palette.ink(0.10), lineWidth: 1)
                        )
                )
        }
    }

    /// `▸ Bash  python scripts/backfill.py …   2/3` — always one line, so
    /// the list keeps the approval's context without opening Details.
    private func approvalRequestLine(tool: String, input: [String: Any]?, position: Int, total: Int) -> some View {
        let summary = Self.summaryText(approvalInlineSummary(tool: tool, toolDescription: session.toolDescription, toolInput: input))
        return HStack(alignment: .center, spacing: 6) {
            SessionToolChip(tool: tool, color: SessionCardStatus.needsYou.color, fontSize: fontSize)
            if let summary {
                Text(summary)
                    .font(.system(size: fontSize, design: .monospaced))
                    .foregroundStyle(Palette.ink(0.82))
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            Spacer(minLength: 4)
            if total > 1 {
                Text("\(position)/\(total)")
                    .font(.system(size: max(9, fontSize - 2), weight: .bold, design: .monospaced))
                    .foregroundStyle(Palette.ink(0.62))
                    .padding(.horizontal, 4)
                    .padding(.vertical, 1)
                    .background(RoundedRectangle(cornerRadius: 3).fill(Palette.ink(0.1)))
                    .fixedSize()
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(
            String(format: L10n.shared["approval_queue_label"], position, total, tool)
                + (summary.map { ", \($0)" } ?? "")
        )
    }

    private static func summaryText(_ summary: ApprovalInlineSummary?) -> String? {
        switch summary {
        case .text(let text): return text
        case .bashCommand(let command): return command
        case nil: return nil
        }
    }

    /// Always (a link that names its scope) … Details · Deny · Allow once.
    /// Allow once is the only filled button. Only the head of the queue can
    /// be answered from here; the others say why their buttons are dim.
    private func inlineApprovalActions(tool: String, alwaysScope: ApprovalAlwaysScope) -> some View {
        let enabled = isActiveApproval
        let queuedHint = enabled ? nil : L10n.shared["session_inline_queued_hint"]
        let alwaysButton = SessionInlineButton(
            title: ApprovalCopy.inlineAlwaysTitle(tool: tool, scope: alwaysScope),
            style: .link,
            fontSize: buttonFontSize,
            enabled: enabled,
            help: queuedHint ?? ApprovalHints.always(scope: alwaysScope),
            action: { appState.approvePermission(always: true, expectedSessionId: sessionId) }
        )
        let trailingButtons = HStack(spacing: 8) {
            SessionInlineButton(
                title: showApprovalDetails ? L10n.shared["approval_details_collapse"] : L10n.shared["approval_details_expand"],
                style: .quiet,
                fontSize: buttonFontSize,
                action: { withAnimation(NotchAnimation.micro) { showApprovalDetails.toggle() } }
            )
            SessionInlineButton(
                title: L10n.shared["session_inline_deny"],
                style: .destructive,
                fontSize: buttonFontSize,
                enabled: enabled,
                help: queuedHint,
                action: { appState.denyPermission(expectedSessionId: sessionId) }
            )
            SessionInlineButton(
                title: L10n.shared["session_inline_allow_once"],
                style: .primary,
                fontSize: buttonFontSize,
                enabled: enabled,
                help: queuedHint,
                action: { appState.approvePermission(always: false, expectedSessionId: sessionId) }
            )
        }
        return ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) {
                alwaysButton
                Spacer(minLength: 8)
                trailingButtons
            }
            VStack(alignment: .leading, spacing: 4) {
                alwaysButton
                HStack(spacing: 8) {
                    Spacer(minLength: 0)
                    trailingButtons
                }
            }
        }
    }

    /// Cursor asked a question in its own UI (#265). There is no hook
    /// channel to answer from here, so show the question plus a hint
    /// instead of an endless "thinking" indicator. The hint names where to
    /// answer: Grok Build (Cursor)'s app, or Cursor CLI.
    private var cursorQuestionBlock: some View {
        VStack(alignment: .leading, spacing: 3) {
            if let question = session.cursorPendingQuestion, !question.isEmpty {
                HStack(alignment: .top, spacing: 5) {
                    Text("?")
                        .font(.system(size: fontSize, weight: .bold, design: .monospaced))
                        .foregroundStyle(SessionCardStatus.needsYou.color)
                    Text(question)
                        .font(.system(size: fontSize, weight: .medium, design: .monospaced))
                        .foregroundStyle(Palette.ink(0.85))
                        .lineLimit(2)
                        .truncationMode(.tail)
                }
            }
            Text(L10n.shared[CursorQuestionHint.l10nKey(forSource: session.source)])
                .font(.system(size: max(10, fontSize - 1), design: .monospaced))
                .foregroundStyle(SessionCardStatus.needsYou.color.opacity(0.85))
        }
    }

    /// A Claude Desktop Code-tab turn ended on a question in the app's
    /// next-step box (#418). Only Claude Desktop takes the answer (its
    /// buttons send it as the next prompt), so the card shows the question
    /// and the buttons' labels, and says where to answer.
    private var nextStepQuestionBlock: some View {
        VStack(alignment: .leading, spacing: 3) {
            if let asked = session.nextStepQuestion {
                HStack(alignment: .top, spacing: 5) {
                    Text("?")
                        .font(.system(size: fontSize, weight: .bold, design: .monospaced))
                        .foregroundStyle(SessionCardStatus.needsYou.color)
                    Text(asked.text)
                        .font(.system(size: fontSize, weight: .medium, design: .monospaced))
                        .foregroundStyle(Palette.ink(0.85))
                        .lineLimit(2)
                        .truncationMode(.tail)
                }
                if !asked.options.isEmpty {
                    // Under the question, not under its mark.
                    HStack(alignment: .top, spacing: 5) {
                        Text("?")
                            .font(.system(size: fontSize, weight: .bold, design: .monospaced))
                            .hidden()
                        Text(asked.options.joined(separator: " · "))
                            .font(.system(size: max(10, fontSize - 1), design: .monospaced))
                            .foregroundStyle(Palette.ink(0.6))
                            .lineLimit(1)
                            .truncationMode(.tail)
                    }
                    .accessibilityElement(children: .combine)
                }
            }
            Text(L10n.shared["next_step_answer_hint"])
                .font(.system(size: max(10, fontSize - 1), design: .monospaced))
                .foregroundStyle(SessionCardStatus.needsYou.color.opacity(0.85))
        }
    }

    /// `waitElsewhereDetail`, in the colour of the other "answer it there" hints.
    private func waitElsewhereRow(_ detail: String) -> some View {
        Text(detail)
            .font(.system(size: max(10, fontSize - 1), design: .monospaced))
            .foregroundStyle(SessionCardStatus.needsYou.color.opacity(0.85))
            .lineLimit(2)
            .truncationMode(.tail)
    }

    private var questionWaitingRow: some View {
        HStack(spacing: 8) {
            Text(L10n.shared["question_waiting_inline"])
                .font(.system(size: fontSize, weight: .medium, design: .monospaced))
                .foregroundStyle(SessionCardStatus.needsYou.color.opacity(0.85))
                .lineLimit(1)
            Spacer(minLength: 8)
            SessionInlineButton(
                title: L10n.shared["question_answer"],
                style: .primary,
                fontSize: buttonFontSize,
                action: { appState.openPendingQuestionCard(sessionId: sessionId) }
            )
        }
    }

    // MARK: Compact row

    /// Opens up under the row only for a session that needs you, and only
    /// when there is something to show there.
    private var compactExpands: Bool {
        guard cardStatus == .needsYou else { return false }
        return (session.status == .waitingApproval && approvalQueueIndex != nil)
            || showsExternalQuestion
            || showsQuestionWaitingRow
            || session.currentTool != nil
            || waitElsewhereDetail != nil
    }

    private var compactBody: some View {
        let status = cardStatus
        let expands = compactExpands
        return VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                MascotView(source: session.mascotSource, status: session.status, size: 18)
                    .frame(width: 22)
                Text(session.headline(showProjectName: showProjectName).text)
                    .font(.system(size: fontSize, weight: .bold, design: .monospaced))
                    .foregroundStyle(Palette.ink(0.92))
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .frame(width: compactProjectWidth, alignment: .leading)
                Text(status.label)
                    .font(.system(size: CompactSessionRowMetrics.statusFontSize(fontSize), weight: .bold, design: .monospaced))
                    .foregroundStyle(status.color)
                    .lineLimit(1)
                    .frame(width: compactStatusWidth, alignment: .leading)
                // In a stack of its own: with nothing to show yet (no prompt,
                // reply or recap) the column was no view at all, its frame
                // went with it, and the row shrank to its content and sat in
                // the middle of the list.
                HStack(spacing: 0) { compactActivity }
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(minHeight: CompactSessionRowMetrics.rowHeight)

            if expands {
                VStack(alignment: .leading, spacing: 5) {
                    compactRequest
                }
                // Under the project name, clear of the mascot column.
                .padding(.leading, 30)
                .padding(.bottom, 8)
            }
        }
        .padding(.horizontal, 10)
        .background(cardBackground(
            cornerRadius: 8,
            tint: expands ? SessionCardStatus.needsYou.color.opacity(0.08) : nil
        ))
        .help(compactTooltip)
        .padding(.horizontal, 6)
    }

    /// One line. A session that needs you shows its prompt here and its
    /// request below; a working one its tool; a resting one the newest of
    /// recap / reply / prompt.
    @ViewBuilder
    private var compactActivity: some View {
        if cardStatus == .needsYou {
            if let prompt = session.lastUserPrompt {
                SessionGlyphLine(kind: .prompt, text: prompt, fontSize: max(10, fontSize - 1))
            }
        } else if case .tool(let tool)? = liveRow {
            HStack(spacing: 6) {
                SessionToolChip(tool: tool, color: cardStatus.color, fontSize: fontSize)
                if let detail = session.toolDescription, !detail.isEmpty {
                    Text(detail)
                        .font(.system(size: max(10, fontSize - 1), design: .monospaced))
                        .foregroundStyle(Palette.ink(0.72))
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
            }
        } else if cardStatus == .working || cardStatus == .thinking {
            if let prompt = session.lastUserPrompt {
                SessionGlyphLine(kind: .prompt, text: prompt, fontSize: max(10, fontSize - 1))
            } else if liveRow == .thinking {
                TypingIndicator(fontSize: max(10, fontSize - 1), label: L10n.shared["typing_thinking"])
            }
        } else if showSessionRecap, let recap = session.visibleRecap {
            // Written after the reply, as a summary of where things stand.
            SessionGlyphLine(kind: .recap, text: recap.text, fontSize: max(10, fontSize - 1))
        } else if let reply = session.lastAssistantMessage {
            SessionGlyphLine(kind: .reply, text: reply, fontSize: max(10, fontSize - 1))
        } else if let prompt = session.lastUserPrompt {
            SessionGlyphLine(kind: .prompt, text: prompt, fontSize: max(10, fontSize - 1))
        }
    }

    @ViewBuilder
    private var compactRequest: some View {
        if session.status == .waitingApproval, let idx = approvalQueueIndex {
            approvalBlock(queueIndex: idx)
        } else if showsExternalCursorQuestion {
            cursorQuestionBlock
        } else if showsNextStepQuestion {
            nextStepQuestionBlock
        } else if showsQuestionWaitingRow {
            questionWaitingRow
        } else if let detail = waitElsewhereDetail {
            waitElsewhereRow(detail)
        } else if let tool = session.currentTool {
            HStack(spacing: 6) {
                SessionToolChip(tool: tool, color: SessionCardStatus.needsYou.color, fontSize: fontSize)
                if let detail = session.toolDescription, !detail.isEmpty {
                    Text(detail)
                        .font(.system(size: fontSize, design: .monospaced))
                        .foregroundStyle(Palette.ink(0.82))
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
            }
        }
    }

    /// The row keeps one line; the hover shows who it is and the latest reply.
    private var compactTooltip: String {
        CompactSessionRowMetrics.tooltip(
            name: session.headline(showProjectName: showProjectName).text,
            latest: session.lastAssistantMessage.map(stripDirectives)
                ?? session.visibleRecap?.text
                ?? session.lastUserPrompt
        )
    }

    // MARK: Shared

    /// Card fill with the status rail down its leading edge.
    private func cardBackground(cornerRadius: CGFloat, tint: Color? = nil) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius)
        return ZStack(alignment: .leading) {
            shape.fill(hovering ? Palette.ink(0.10) : Palette.ink(0.05))
            if let tint {
                shape.fill(tint)
            }
            Rectangle()
                .fill(cardStatus.railColor)
                .frame(width: 3)
        }
        .clipShape(shape)
        .overlay {
            if markedForRemoval {
                shape.strokeBorder(IdleSessionRemovalBanner.tint.opacity(0.8),
                                   style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
            }
        }
        .accessibilityHidden(true)
    }

    private func handleSessionClick() {
        TerminalActivator.activate(session: session, sessionId: sessionId)

        guard autoCollapseAfterSessionJump, session.canJumpFromNotch else { return }

        jumpValidationTask?.cancel()
        jumpValidationTask = Task {
            let delays: [UInt64] = [120_000_000, 320_000_000, 640_000_000]
            let outcome = await evaluateJumpValidation(
                delays: delays,
                checkSucceeded: { await checkJumpSucceeded() }
            )

            switch outcome {
            case .success:
                guard !Task.isCancelled else { return }
                await MainActor.run {
                    switch appState.surface {
                    case .sessionList, .completionCard:
                        withAnimation(NotchAnimation.close) {
                            appState.surface = .collapsed
                        }
                    default:
                        break
                    }
                }
            case .failed:
                guard !Task.isCancelled else { return }
                await MainActor.run {
                    SoundManager.shared.preview("8bit_error")
                }
                guard !Task.isCancelled else { return }
                await runJumpFailureShakeAnimation()
            case .cancelled:
                return
            }
        }
    }

    private func checkJumpSucceeded() async -> Bool {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                continuation.resume(returning: TerminalVisibilityDetector.didJumpLand(session))
            }
        }
    }

    @MainActor
    private func runJumpFailureShakeAnimation() async {
        await JumpAnimationHelper.runShake(offset: $failureShakeOffset)
    }

}

// MARK: - Session card parts

/// The card's status word: NEEDS YOU, WORKING, DONE … in its status colour.
/// Also drawn by the Appearance settings preview.
struct SessionStatusChip: View {
    let status: SessionCardStatus
    let fontSize: CGFloat

    /// The word stays small at large text sizes — the header row has the
    /// project, branch and tags to fit too.
    static func fontSize(content: CGFloat) -> CGFloat {
        min(10, max(9, content - 2))
    }

    var body: some View {
        Text(status.label)
            .font(.system(size: fontSize, weight: .bold, design: .monospaced))
            .foregroundStyle(status.color)
            .lineLimit(1)
            .fixedSize()
            .padding(.horizontal, 5)
            .padding(.vertical, 2)
            .background(
                RoundedRectangle(cornerRadius: 4)
                    .fill(status.color.opacity(0.15))
            )
    }
}

/// `▸ Bash` — the running (or requested) tool, set apart from the chat lines.
struct SessionToolChip: View {
    let tool: String
    let color: Color
    let fontSize: CGFloat

    var body: some View {
        Text("▸ \(ToolNameDisplay.compact(tool))")
            .font(.system(size: max(9, fontSize - 1), weight: .bold, design: .monospaced))
            .foregroundStyle(color)
            .lineLimit(1)
            .fixedSize()
            .padding(.horizontal, 4)
            .padding(.vertical, 1)
            .background(
                RoundedRectangle(cornerRadius: 3)
                    .fill(color.opacity(0.12))
            )
            // VoiceOver would read the triangle's Unicode name.
            .accessibilityLabel(String(format: L10n.shared["session_a11y_running_tool"], ToolNameDisplay.compact(tool)))
    }
}

/// The glyphs that tell chat lines apart: `›` your prompt, `●` the agent's
/// reply, `↻` a recap. Each sits in a box one monospaced character wide, so
/// the text after it starts at the same x whatever the glyph.
enum SessionGlyph {
    static let prompt = "›"
    static let reply = "●"
    static let recap = "↻"
    static var promptColor: Color { Palette.ink(0.5) }
    static var replyColor: Color { Palette.current.accent }
    /// Your own words, a step quieter than the agent's.
    static var promptTextColor: Color { Palette.ink(0.62) }
    /// The dot is drawn smaller than a letter, but laid out at full size so
    /// it centres on the first line.
    static let replyScale: CGFloat = 0.72

    /// One monospaced character: the glyph column's width. `↻` has no glyph
    /// in SF Mono and falls back to a narrower font.
    static func columnWidth(_ fontSize: CGFloat) -> CGFloat {
        MonospacedTextMetrics.advance(fontSize).rounded(.up)
    }

    /// What VoiceOver says for each glyph instead of its Unicode name.
    static var promptSpoken: String { L10n.shared["session_a11y_prompt"] }
    static var replySpoken: String { L10n.shared["session_a11y_reply"] }
    static var recapSpoken: String { L10n.shared["session_recap"] }
}

/// One line led by a glyph — the prompt line on a full card, and the latest
/// activity on a compact row.
private struct SessionGlyphLine: View {
    enum Kind { case prompt, reply, recap }
    let kind: Kind
    let text: String
    let fontSize: CGFloat
    var promptLineLimit: Int = 1

    var body: some View {
        HStack(alignment: .top, spacing: 5) {
            glyph
            switch kind {
            case .prompt:
                Text(ChatMessageTextFormatter.literalText(text))
                    .font(.system(size: fontSize, design: .monospaced))
                    .foregroundStyle(SessionGlyph.promptTextColor)
                    .lineLimit(promptLineLimit)
                    .truncationMode(.tail)
            case .reply:
                AssistantReplyText(text: stripDirectives(text), fontSize: fontSize, lineLimit: 1)
            case .recap:
                Text(text)
                    .font(.system(size: fontSize, design: .monospaced))
                    .foregroundStyle(Palette.ink(0.55))
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
        }
    }

    private var glyph: some View {
        let font = Font.system(size: fontSize, weight: .bold, design: .monospaced)
        return Group {
            switch kind {
            case .prompt:
                Text(SessionGlyph.prompt).font(font).foregroundStyle(SessionGlyph.promptColor)
                    .accessibilityLabel(SessionGlyph.promptSpoken)
            case .reply:
                Text(SessionGlyph.reply).font(font).foregroundStyle(SessionGlyph.replyColor)
                    .scaleEffect(SessionGlyph.replyScale)
                    .accessibilityLabel(SessionGlyph.replySpoken)
            case .recap:
                Text(SessionGlyph.recap).font(font).foregroundStyle(SessionMetadataStyle.recapAccent)
                    .accessibilityLabel(SessionGlyph.recapSpoken)
            }
        }
        .frame(width: SessionGlyph.columnWidth(fontSize))
    }
}

/// The session card's inline buttons, in the approval card's hierarchy:
/// one filled primary, an outlined destructive, quiet secondaries and a
/// link. At least 24pt tall.
private struct SessionInlineButton: View {
    enum Style {
        /// Filled green — the one action the row leads with.
        case primary
        /// Outlined red.
        case destructive
        /// Low-key fill (Details).
        case quiet
        /// Underlined text (Always allow …): gives way first when the row is tight.
        case link
    }

    // The approval card's colours (white on either green ≥ 4.5:1).
    static var primaryFill: Color { Palette.current.allowFill }
    static var primaryHover: Color { Palette.current.allowFillHover }
    static var destructive: Color { Palette.current.deny }
    static var link: Color { Palette.current.link }
    /// A little under the card's 26pt — the row sits inside a list.
    static let minHeight: CGFloat = 24

    let title: String
    let style: Style
    let fontSize: CGFloat
    var enabled = true
    var help: String? = nil
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) { label }
            .buttonStyle(.plain)
            .disabled(!enabled)
            .help(help ?? "")
            .onHover { hovering = $0 }
    }

    @ViewBuilder
    private var label: some View {
        let text = Text(title)
            .font(.system(size: fontSize, weight: .semibold))
            .lineLimit(1)
        let shape = RoundedRectangle(cornerRadius: 6)
        let lit = hovering && enabled
        switch style {
        case .primary:
            text
                .foregroundStyle(Palette.ink(enabled ? 1 : 0.6))
                .fixedSize()
                .padding(.horizontal, 12)
                .frame(minHeight: Self.minHeight)
                .background(shape.fill((lit ? Self.primaryHover : Self.primaryFill).opacity(enabled ? 1 : 0.4)))
        case .destructive:
            text
                .foregroundStyle(Self.destructive.opacity(enabled ? 1 : 0.5))
                .fixedSize()
                .padding(.horizontal, 10)
                .frame(minHeight: Self.minHeight)
                .background(shape.fill(Self.destructive.opacity(lit ? 0.14 : 0)))
                .overlay(shape.strokeBorder(Self.destructive.opacity(enabled ? (lit ? 0.9 : 0.7) : 0.3), lineWidth: 1))
        case .quiet:
            text
                .foregroundStyle(Palette.ink(enabled ? 0.85 : 0.5))
                .fixedSize()
                .padding(.horizontal, 10)
                .frame(minHeight: Self.minHeight)
                .background(shape.fill(Palette.ink(lit ? 0.14 : 0.08)))
        case .link:
            Text(title)
                .font(.system(size: fontSize - 0.5, weight: .medium))
                .underline()
                .lineLimit(1)
                .truncationMode(.tail)
                .foregroundStyle(Self.link.opacity(enabled ? (lit ? 1 : 0.9) : 0.5))
                .frame(minHeight: Self.minHeight)
                .contentShape(Rectangle())
        }
    }
}

// MARK: - Claude Logo (official sunburst from simple-icons, viewBox 0 0 24 24)

private struct ClaudeLogo: View {
    var size: CGFloat = 22
    private static let color = Color(red: 0.85, green: 0.47, blue: 0.34) // #D97757

    // Official Claude logo SVG path (source: simple-icons)
    fileprivate static let svgPath = "m4.7144 15.9555 4.7174-2.6471.079-.2307-.079-.1275h-.2307l-.7893-.0486-2.6956-.0729-2.3375-.0971-2.2646-.1214-.5707-.1215-.5343-.7042.0546-.3522.4797-.3218.686.0608 1.5179.1032 2.2767.1578 1.6514.0972 2.4468.255h.3886l.0546-.1579-.1336-.0971-.1032-.0972L6.973 9.8356l-2.55-1.6879-1.3356-.9714-.7225-.4918-.3643-.4614-.1578-1.0078.6557-.7225.8803.0607.2246.0607.8925.686 1.9064 1.4754 2.4893 1.8336.3643.3035.1457-.1032.0182-.0728-.164-.2733-1.3539-2.4467-1.445-2.4893-.6435-1.032-.17-.6194c-.0607-.255-.1032-.4674-.1032-.7285L6.287.1335 6.6997 0l.9957.1336.419.3642.6192 1.4147 1.0018 2.2282 1.5543 3.0296.4553.8985.2429.8318.091.255h.1579v-.1457l.1275-1.706.2368-2.0947.2307-2.6957.0789-.7589.3764-.9107.7468-.4918.5828.2793.4797.686-.0668.4433-.2853 1.8517-.5586 2.9021-.3643 1.9429h.2125l.2429-.2429.9835-1.3053 1.6514-2.0643.7286-.8196.85-.9046.5464-.4311h1.0321l.759 1.1293-.34 1.1657-1.0625 1.3478-.8804 1.1414-1.2628 1.7-.7893 1.36.0729.1093.1882-.0183 2.8535-.607 1.5421-.2794 1.8396-.3157.8318.3886.091.3946-.3278.8075-1.967.4857-2.3072.4614-3.4364.8136-.0425.0304.0486.0607 1.5482.1457.6618.0364h1.621l3.0175.2247.7892.522.4736.6376-.079.4857-1.2142.6193-1.6393-.3886-3.825-.9107-1.3113-.3279h-.1822v.1093l1.0929 1.0686 2.0035 1.8092 2.5075 2.3314.1275.5768-.3218.4554-.34-.0486-2.2039-1.6575-.85-.7468-1.9246-1.621h-.1275v.17l.4432.6496 2.3436 3.5214.1214 1.0807-.17.3521-.6071.2125-.6679-.1214-1.3721-1.9246L14.38 17.959l-1.1414-1.9428-.1397.079-.674 7.2552-.3156.3703-.7286.2793-.6071-.4614-.3218-.7468.3218-1.4753.3886-1.9246.3157-1.53.2853-1.9004.17-.6314-.0121-.0425-.1397.0182-1.4328 1.9672-2.1796 2.9446-1.7243 1.8456-.4128.164-.7164-.3704.0667-.6618.4008-.5889 2.386-3.0357 1.4389-1.882.929-1.0868-.0062-.1579h-.0546l-6.3385 4.1164-1.1293.1457-.4857-.4554.0608-.7467.2307-.2429 1.9064-1.3114Z"

    var body: some View {
        ClaudeLogoShape()
            .fill(Self.color)
            .frame(width: size, height: size)
    }
}

private struct ClaudeLogoShape: Shape {
    private static let basePath: Path = ClaudeLogoShape.parseSVGPath(ClaudeLogo.svgPath)

    func path(in rect: CGRect) -> Path {
        let scale = min(rect.width, rect.height) / 24.0
        let transform = CGAffineTransform(scaleX: scale, y: scale)
            .concatenating(CGAffineTransform(translationX: rect.minX, y: rect.minY))
        return Self.basePath.applying(transform)
    }

    // Minimal SVG path parser for m/l/h/v/c/z commands
    private static func parseSVGPath(_ d: String) -> Path {
        var path = Path()
        var x: CGFloat = 0, y: CGFloat = 0
        var i = d.startIndex
        var cmd: Character = "m"

        func skipWS() {
            while i < d.endIndex && (d[i] == " " || d[i] == ",") { i = d.index(after: i) }
        }

        func peekNum() -> Bool {
            guard i < d.endIndex else { return false }
            let c = d[i]
            return c == "-" || c == "." || c.isNumber
        }

        func num() -> CGFloat {
            skipWS()
            var s = ""
            if i < d.endIndex && d[i] == "-" { s.append(d[i]); i = d.index(after: i) }
            var hasDot = false
            while i < d.endIndex {
                let c = d[i]
                if c == "." {
                    if hasDot { break }
                    hasDot = true; s.append(c); i = d.index(after: i)
                } else if c.isNumber {
                    s.append(c); i = d.index(after: i)
                } else { break }
            }
            return CGFloat(Double(s) ?? 0)
        }

        while i < d.endIndex {
            skipWS()
            guard i < d.endIndex else { break }
            let c = d[i]
            if c.isLetter {
                cmd = c; i = d.index(after: i)
            }

            switch cmd {
            case "m":
                let dx = num(), dy = num(); x += dx; y += dy
                path.move(to: CGPoint(x: x, y: y))
                cmd = "l" // subsequent coords are implicit lineTo
            case "M":
                x = num(); y = num()
                path.move(to: CGPoint(x: x, y: y))
                cmd = "L"
            case "l":
                let dx = num(), dy = num(); x += dx; y += dy
                path.addLine(to: CGPoint(x: x, y: y))
            case "L":
                x = num(); y = num()
                path.addLine(to: CGPoint(x: x, y: y))
            case "h":
                x += num(); path.addLine(to: CGPoint(x: x, y: y))
            case "H":
                x = num(); path.addLine(to: CGPoint(x: x, y: y))
            case "v":
                y += num(); path.addLine(to: CGPoint(x: x, y: y))
            case "V":
                y = num(); path.addLine(to: CGPoint(x: x, y: y))
            case "c":
                let dx1 = num(), dy1 = num(), dx2 = num(), dy2 = num(), dx = num(), dy = num()
                path.addCurve(to: CGPoint(x: x+dx, y: y+dy),
                              control1: CGPoint(x: x+dx1, y: y+dy1),
                              control2: CGPoint(x: x+dx2, y: y+dy2))
                x += dx; y += dy
            case "C":
                let x1 = num(), y1 = num(), x2 = num(), y2 = num()
                x = num(); y = num()
                path.addCurve(to: CGPoint(x: x, y: y),
                              control1: CGPoint(x: x1, y: y1),
                              control2: CGPoint(x: x2, y: y2))
            case "Z", "z":
                path.closeSubpath()
            default:
                i = d.index(after: i)
            }

            // Handle repeated implicit commands
            skipWS()
            if i < d.endIndex && peekNum() && "mlhvcMLHVC".contains(cmd) {
                continue
            }
        }
        return path
    }
}

// MARK: - Notch Panel Shape (inverse radius at top, regular radius at bottom)

private struct NotchPanelShape: Shape {
    var topExtension: CGFloat
    var bottomRadius: CGFloat
    /// Fixed minimum height — NOT animated, prevents spring overshoot from exposing the notch
    var minHeight: CGFloat = 0

    var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { AnimatablePair(topExtension, bottomRadius) }
        set {
            topExtension = newValue.first
            bottomRadius = newValue.second
        }
    }

    func path(in rect: CGRect) -> Path {
        let ext = topExtension
        let maxY = max(rect.maxY, rect.minY + minHeight)
        let br = min(bottomRadius, rect.width / 4, (maxY - rect.minY) / 2)
        // Smoothness factor for continuous-curvature corners (superellipse approximation).
        // 0.5523 = perfect circle; higher values tighten the curve for an Apple squircle feel.
        let k: CGFloat = 0.62

        var p = Path()
        // Top edge (extends into notch area via wings)
        p.move(to: CGPoint(x: rect.minX - ext, y: rect.minY))
        p.addLine(to: CGPoint(x: rect.maxX + ext, y: rect.minY))
        // Right shoulder: cubic bezier tangent to top line (horizontal) and right side (vertical)
        p.addCurve(
            to: CGPoint(x: rect.maxX, y: rect.minY + ext),
            control1: CGPoint(x: rect.maxX + ext * 0.35, y: rect.minY),
            control2: CGPoint(x: rect.maxX, y: rect.minY + ext * 0.35)
        )
        // Right side down to bottom-right corner
        p.addLine(to: CGPoint(x: rect.maxX, y: maxY - br))
        // Bottom-right: cubic bezier for continuous-curvature corner
        p.addCurve(
            to: CGPoint(x: rect.maxX - br, y: maxY),
            control1: CGPoint(x: rect.maxX, y: maxY - br * (1 - k)),
            control2: CGPoint(x: rect.maxX - br * (1 - k), y: maxY)
        )
        // Bottom edge
        p.addLine(to: CGPoint(x: rect.minX + br, y: maxY))
        // Bottom-left: cubic bezier for continuous-curvature corner
        p.addCurve(
            to: CGPoint(x: rect.minX, y: maxY - br),
            control1: CGPoint(x: rect.minX + br * (1 - k), y: maxY),
            control2: CGPoint(x: rect.minX, y: maxY - br * (1 - k))
        )
        // Left side up to shoulder
        p.addLine(to: CGPoint(x: rect.minX, y: rect.minY + ext))
        // Left shoulder: cubic bezier tangent to left side (vertical) and top line (horizontal)
        p.addCurve(
            to: CGPoint(x: rect.minX - ext, y: rect.minY),
            control1: CGPoint(x: rect.minX, y: rect.minY + ext * 0.35),
            control2: CGPoint(x: rect.minX - ext * 0.35, y: rect.minY)
        )
        p.closeSubpath()
        return p
    }
}

// MARK: - Side Dock Views & Shape

/// Rounded inner corners flush against either the right or left screen edge.
private struct SidePanelShape: Shape {
    let edge: DockEdge
    var cornerRadius: CGFloat

    var animatableData: CGFloat {
        get { cornerRadius }
        set { cornerRadius = newValue }
    }

    func path(in rect: CGRect) -> Path {
        let r = min(cornerRadius, rect.width / 2, rect.height / 2)
        var p = Path()

        if edge == .left {
            p.move(to: CGPoint(x: rect.minX, y: rect.minY))
            p.addLine(to: CGPoint(x: rect.maxX - r, y: rect.minY))
            p.addQuadCurve(
                to: CGPoint(x: rect.maxX, y: rect.minY + r),
                control: CGPoint(x: rect.maxX, y: rect.minY)
            )
            p.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY - r))
            p.addQuadCurve(
                to: CGPoint(x: rect.maxX - r, y: rect.maxY),
                control: CGPoint(x: rect.maxX, y: rect.maxY)
            )
            p.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
            p.closeSubpath()
        } else {
            p.move(to: CGPoint(x: rect.maxX, y: rect.minY))
            p.addLine(to: CGPoint(x: rect.minX + r, y: rect.minY))
            p.addQuadCurve(
                to: CGPoint(x: rect.minX, y: rect.minY + r),
                control: CGPoint(x: rect.minX, y: rect.minY)
            )
            p.addLine(to: CGPoint(x: rect.minX, y: rect.maxY - r))
            p.addQuadCurve(
                to: CGPoint(x: rect.minX + r, y: rect.maxY),
                control: CGPoint(x: rect.minX, y: rect.maxY)
            )
            p.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
            p.closeSubpath()
        }

        return p
    }
}

private struct SideCollapsedPill: View {
    var appState: AppState
    let edge: DockEdge

    @ObservedObject private var l10n = L10n.shared
    @AppStorage(SettingsKey.defaultSource) private var settingsDefaultSource = SettingsDefaults.defaultSource
    @AppStorage(SettingsKey.mascotStyle) private var mascotStyle = SettingsDefaults.mascotStyle
    @AppStorage(SettingsKey.soundEnabled) private var soundEnabled = SettingsDefaults.soundEnabled
    @AppStorage(SettingsKey.quietHoursEnabled) private var quietHoursEnabled = SettingsDefaults.quietHoursEnabled
    @AppStorage(SettingsKey.quietHoursStart) private var quietHoursStart = SettingsDefaults.quietHoursStart
    @AppStorage(SettingsKey.quietHoursEnd) private var quietHoursEnd = SettingsDefaults.quietHoursEnd

    private var displaySession: SessionSnapshot? {
        let sid = appState.rotatingSessionId ?? appState.activeSessionId ?? appState.sessions.keys.sorted().first
        guard let sid else { return nil }
        return appState.sessions[sid]
    }

    private var displayStatus: AgentStatus { displaySession?.status ?? .idle }

    private var displaySource: String {
        if displayStatus == .idle { return settingsDefaultSource }
        if let s = displaySession {
            let resolved = s.mascotSource
            if !resolved.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                return resolved
            }
        }
        return appState.primarySource
    }

    private var displayOutcome: MascotOutcome? {
        guard MascotStyle(setting: mascotStyle) == .critter else { return nil }
        return MascotOutcome.collapsed(
            status: displayStatus,
            lastTurnFailed: displaySession?.lastTurnFailed == true,
            completionGlance: appState.glanceCompletionActive
        )
    }

    private var inQuietHours: Bool {
        guard soundEnabled, quietHoursEnabled else { return false }
        let c = Calendar.current.dateComponents([.hour, .minute], from: Date())
        return SoundManager.isInQuietHours(
            minutesSinceMidnight: (c.hour ?? 0) * 60 + (c.minute ?? 0),
            start: quietHoursStart,
            end: quietHoursEnd
        )
    }

    private var hasAttentionBadge: Bool {
        inQuietHours
            || appState.glanceCompletionActive
            || appState.hiddenPendingQuestionSessionId != nil
            || appState.followUps.hintActive
            || appState.status == .waitingApproval
            || appState.status == .waitingQuestion
    }

    var body: some View {
        VStack(spacing: 4) {
            // Subtle drag handle indicating vertical repositioning
            HStack(spacing: 2) {
                ForEach(0..<3, id: \.self) { _ in
                    Circle()
                        .fill(Palette.ink(0.24))
                        .frame(width: 2, height: 2)
                }
            }

            MascotView(source: displaySource, status: displayStatus, size: 22, outcome: displayOutcome)
                .id(displaySource)

            if hasAttentionBadge {
                HStack(spacing: 3) {
                    if inQuietHours {
                        Image(systemName: "moon.fill")
                            .font(.system(size: 8, weight: .bold))
                            .foregroundStyle(Palette.ink(0.5))
                            .help(l10n["quiet_hours"])
                    }
                    if appState.glanceCompletionActive {
                        Circle()
                            .fill(Palette.current.workingBright)
                            .frame(width: 7, height: 7)
                            .shadow(color: Palette.current.workingBright.opacity(0.7), radius: 3)
                    }
                    if appState.hiddenPendingQuestionSessionId != nil {
                        Image(systemName: "questionmark.bubble.fill")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(Palette.current.caution)
                            .modifier(WaitingBadgePulse())
                            .symbolEffect(.bounce, value: appState.followUps.hintPulse)
                            .help(l10n["question_waiting_hint"])
                    } else if appState.followUps.hintActive {
                        Image(systemName: "bell.badge.fill")
                            .font(.system(size: 9, weight: .bold))
                            .foregroundStyle(Palette.current.caution)
                            .symbolEffect(.bounce, value: appState.followUps.hintPulse)
                            .help(l10n["follow_up_hint"])
                    } else if appState.status == .waitingApproval || appState.status == .waitingQuestion {
                        Image(systemName: "bell.fill")
                            .font(.system(size: 9, weight: .bold))
                            .foregroundStyle(Palette.current.caution)
                            .modifier(WaitingBadgePulse())
                    }
                }
            }

            HStack(spacing: 0) {
                let active = appState.activeSessionCount
                let total = appState.totalSessionCount
                if active > 0 {
                    Text("\(active)")
                        .foregroundStyle(Palette.current.workingBright)
                    Text("/")
                        .foregroundStyle(Palette.ink(0.5))
                }
                Text("\(total)")
                    .foregroundStyle(Palette.ink(0.9))
            }
            .font(.system(size: 11, weight: .bold, design: .monospaced))
            .lineLimit(1)
            .minimumScaleFactor(0.75)
        }
        .padding(.vertical, 8)
        .padding(.horizontal, 4)
        .frame(minHeight: SideDockLayout.collapsedPillEstimatedHeight)
        .accessibilityElement(children: .combine)
    }
}

private struct SideIdlePill: View {
    let hovered: Bool
    @ObservedObject private var l10n = L10n.shared
    @AppStorage(SettingsKey.soundEnabled) private var soundEnabled = SettingsDefaults.soundEnabled
    @AppStorage(SettingsKey.defaultSource) private var defaultSource = SettingsDefaults.defaultSource
    @StateObject private var quit = QuitConfirmation()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Group {
            if hovered {
                HStack(spacing: 6) {
                    MascotView(source: defaultSource, status: .idle, size: 22)
                        .opacity(0.9)
                    if !quit.isArmed {
                        Text("0")
                            .font(.system(size: 12, weight: .bold, design: .monospaced))
                            .foregroundStyle(Palette.ink(0.5))
                    }
                    HStack(spacing: 4) {
                        NotchIconButton(
                            icon: soundEnabled ? "speaker.wave.2" : "speaker.slash",
                            tooltip: soundEnabled ? l10n["mute"] : l10n["enable_sound_tooltip"]
                        ) {
                            soundEnabled.toggle()
                        }
                        NotchIconButton(icon: "gearshape", tooltip: l10n["settings"]) {
                            SettingsWindowController.shared.show()
                        }
                        QuitConfirmButton(confirmation: quit)
                    }
                }
                .padding(.horizontal, 10)
                .frame(height: 40)
            } else {
                VStack(spacing: 4) {
                    HStack(spacing: 2) {
                        ForEach(0..<3, id: \.self) { _ in
                            Circle()
                                .fill(Palette.ink(0.22))
                                .frame(width: 2, height: 2)
                        }
                    }
                    MascotView(source: defaultSource, status: .idle, size: 22)
                        .opacity(0.55)
                    Text("0")
                        .font(.system(size: 11, weight: .bold, design: .monospaced))
                        .foregroundStyle(Palette.ink(0.45))
                }
                .padding(.vertical, 8)
                .padding(.horizontal, 4)
                .frame(minHeight: SideDockLayout.collapsedPillEstimatedHeight)
            }
        }
        .animation(NotchAnimation.micro, value: hovered)
        .animation(reduceMotion ? nil : NotchAnimation.micro, value: quit.isArmed)
    }
}

/// Interactive resize handles along the inner vertical edge, bottom edge,
/// and inner-bottom corner of the expanded side panel.
private struct SidePanelResizeHandles: View {
    let edge: DockEdge
    let maxWidth: CGFloat
    let maxScreenHeight: CGFloat
    @Binding var sidePanelWidth: Double
    @Binding var sidePanelHeight: Double
    @Binding var isResizing: Bool
    @Binding var resizeHUDText: String?

    @State private var widthDragStart: (mouseX: CGFloat, width: CGFloat)?
    @State private var heightDragStart: (mouseY: CGFloat, height: CGFloat)?
    @State private var cornerDragStart: (mouse: CGPoint, width: CGFloat, height: CGFloat)?
    @State private var hoveringInner = false
    @State private var hoveringBottom = false
    @State private var hoveringCorner = false
    @State private var pushedHorizontalCursor = false
    @State private var pushedVerticalCursor = false

    private func setHorizontalCursor(_ active: Bool) {
        if active && !pushedHorizontalCursor {
            NSCursor.resizeLeftRight.push()
            pushedHorizontalCursor = true
        } else if !active && pushedHorizontalCursor {
            NSCursor.pop()
            pushedHorizontalCursor = false
        }
    }

    private func setVerticalCursor(_ active: Bool) {
        if active && !pushedVerticalCursor {
            NSCursor.resizeUpDown.push()
            pushedVerticalCursor = true
        } else if !active && pushedVerticalCursor {
            NSCursor.pop()
            pushedVerticalCursor = false
        }
    }

    private func updateHUD() {
        let w = Int(SideDockLayout.clampedSideWidth(CGFloat(sidePanelWidth), maxWidth: maxWidth).rounded())
        let h = Int(SideDockLayout.clampedSideHeight(CGFloat(sidePanelHeight), maxHeight: maxScreenHeight).rounded())
        resizeHUDText = "\(w) × \(h)"
    }

    var body: some View {
        ZStack {
            // Inner vertical edge (width)
            HStack(spacing: 0) {
                if edge == .left { Spacer(minLength: 0) }
                ZStack {
                    Color.clear
                    Capsule()
                        .fill(Palette.ink(hoveringInner || widthDragStart != nil ? 0.45 : 0.16))
                        .frame(width: 3, height: 28)
                }
                .frame(width: 10)
                .contentShape(Rectangle())
                .onHover { hovering in
                    hoveringInner = hovering
                    setHorizontalCursor(hovering || widthDragStart != nil)
                }
                .gesture(
                    DragGesture(minimumDistance: 1, coordinateSpace: .global)
                        .onChanged { _ in
                            let mouseX = NSEvent.mouseLocation.x
                            if widthDragStart == nil {
                                widthDragStart = (
                                    mouseX,
                                    SideDockLayout.clampedSideWidth(CGFloat(sidePanelWidth), maxWidth: maxWidth)
                                )
                                isResizing = true
                                setHorizontalCursor(true)
                            }
                            if let start = widthDragStart {
                                let newW = SideDockLayout.resizedWidth(
                                    startWidth: start.width,
                                    deltaX: mouseX - start.mouseX,
                                    edge: edge,
                                    maxWidth: maxWidth
                                )
                                sidePanelWidth = Double(newW)
                                updateHUD()
                            }
                        }
                        .onEnded { _ in
                            widthDragStart = nil
                            isResizing = false
                            resizeHUDText = nil
                            setHorizontalCursor(hoveringInner)
                        }
                )
                if edge == .right { Spacer(minLength: 0) }
            }
            .padding(.vertical, 18)

            // Bottom edge (max height)
            VStack(spacing: 0) {
                Spacer(minLength: 0)
                ZStack {
                    Color.clear
                    Capsule()
                        .fill(Palette.ink(hoveringBottom || heightDragStart != nil ? 0.45 : 0.16))
                        .frame(width: 28, height: 3)
                }
                .frame(height: 10)
                .contentShape(Rectangle())
                .onHover { hovering in
                    hoveringBottom = hovering
                    setVerticalCursor(hovering || heightDragStart != nil)
                }
                .gesture(
                    DragGesture(minimumDistance: 1, coordinateSpace: .global)
                        .onChanged { _ in
                            let mouseY = NSEvent.mouseLocation.y
                            if heightDragStart == nil {
                                heightDragStart = (
                                    mouseY,
                                    SideDockLayout.clampedSideHeight(CGFloat(sidePanelHeight), maxHeight: maxScreenHeight)
                                )
                                isResizing = true
                                setVerticalCursor(true)
                            }
                            if let start = heightDragStart {
                                let newH = SideDockLayout.resizedHeight(
                                    startHeight: start.height,
                                    deltaY: mouseY - start.mouseY,
                                    maxHeight: maxScreenHeight
                                )
                                sidePanelHeight = Double(newH)
                                updateHUD()
                            }
                        }
                        .onEnded { _ in
                            heightDragStart = nil
                            isResizing = false
                            resizeHUDText = nil
                            setVerticalCursor(hoveringBottom)
                        }
                )
            }
            .padding(.horizontal, 18)

            // Inner-bottom corner (width + height)
            VStack(spacing: 0) {
                Spacer(minLength: 0)
                HStack(spacing: 0) {
                    if edge == .left { Spacer(minLength: 0) }
                    RoundedRectangle(cornerRadius: 3)
                        .fill(Palette.ink(hoveringCorner || cornerDragStart != nil ? 0.42 : 0.14))
                        .frame(width: 7, height: 7)
                        .padding(4)
                        .frame(width: 16, height: 16)
                        .contentShape(Rectangle())
                        .onHover { hovering in
                            hoveringCorner = hovering
                            setHorizontalCursor(hovering || cornerDragStart != nil)
                        }
                        .gesture(
                            DragGesture(minimumDistance: 1, coordinateSpace: .global)
                                .onChanged { _ in
                                    let mouse = NSEvent.mouseLocation
                                    if cornerDragStart == nil {
                                        cornerDragStart = (
                                            mouse,
                                            SideDockLayout.clampedSideWidth(CGFloat(sidePanelWidth), maxWidth: maxWidth),
                                            SideDockLayout.clampedSideHeight(CGFloat(sidePanelHeight), maxHeight: maxScreenHeight)
                                        )
                                        isResizing = true
                                        setHorizontalCursor(true)
                                    }
                                    if let start = cornerDragStart {
                                        sidePanelWidth = Double(SideDockLayout.resizedWidth(
                                            startWidth: start.width,
                                            deltaX: mouse.x - start.mouse.x,
                                            edge: edge,
                                            maxWidth: maxWidth
                                        ))
                                        sidePanelHeight = Double(SideDockLayout.resizedHeight(
                                            startHeight: start.height,
                                            deltaY: mouse.y - start.mouse.y,
                                            maxHeight: maxScreenHeight
                                        ))
                                        updateHUD()
                                    }
                                }
                                .onEnded { _ in
                                    cornerDragStart = nil
                                    isResizing = false
                                    resizeHUDText = nil
                                    setHorizontalCursor(hoveringCorner)
                                }
                        )
                    if edge == .right { Spacer(minLength: 0) }
                }
            }

            if let hud = resizeHUDText {
                VStack {
                    Spacer()
                    Text(hud)
                        .font(.system(size: 10, weight: .semibold, design: .monospaced))
                        .foregroundStyle(Palette.ink(0.9))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(Capsule().fill(Palette.ink(0.14)))
                        .padding(.bottom, 14)
                }
                .allowsHitTesting(false)
            }
        }
        .onDisappear {
            setHorizontalCursor(false)
            setVerticalCursor(false)
            isResizing = false
            resizeHUDText = nil
        }
    }
}

/// Terminal icon + name badge (display only, not a button)
private struct TerminalBadge: View {
    let session: SessionSnapshot

    /// The card header keeps its tags at full size, so a long terminal or
    /// host name is cut here rather than squeezing the project name.
    static let labelMaxWidth: CGFloat = 96

    private static let sourceBundleIds: [String: String] = [
        "cursor": "com.todesktop.230313mzl4w4u92",
        "trae": "com.trae.app",
        "traecn": "cn.trae.app",
        "qoder": "com.qoder.ide",
        "qoderwork": "com.qoder.work",
        "droid": "ai.factory.desktop",
        "codebuddy": "com.tencent.codebuddy",
        "codybuddycn": "com.tencent.codebuddycn",
        "stepfun": "com.stepfun.stepcode",
        "codex": "com.openai.codex",
        "opencode": "ai.opencode.desktop",
        "aiwork": "com.alipay.dtcoder.ide",
        "aiwork-cli": "com.alipay.dtcoder.ide",
        "workbuddy": "com.tencent.workbuddy.mac",
    ]
    private static var termIconCache: [String: NSImage] = [:]

    private var termIcon: NSImage? {
        // CLI hosted in a foreign IDE: show the agent icon, not the host IDE.
        if session.isCLIHostedInForeignApp,
           let src = SessionSnapshot.normalizedSupportedSource(session.source),
           let icon = cliIcon(source: src, size: 13) {
            return icon
        }
        let bid = session.termBundleId ?? Self.sourceBundleIds[session.mascotSource]
        guard let bid else { return nil }
        if let cached = Self.termIconCache[bid] { return cached }
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bid) else { return nil }
        let icon = NSWorkspace.shared.icon(forFile: url.path)
        Self.termIconCache[bid] = icon
        return icon
    }

    private var badgeLabel: String? {
        session.terminalBadgeLabel
    }

    private let remoteColor = Color(red: 0.3, green: 0.75, blue: 0.5)

    /// Small chip naming the multiplexer the CLI sits in (tmux, zellij), shown
    /// next to — never instead of — the terminal it runs inside. Same chip
    /// vocabulary as the queue counter and the AskUserQuestion header.
    @ViewBuilder
    private func multiplexerChip(fg: Color, bg: Color) -> some View {
        if let mux = session.multiplexerLabel {
            Text(mux)
                .font(.system(size: 8, weight: .bold, design: .monospaced))
                // A squeezed badge cuts its host name, not this word: Text
                // given less wraps it a letter a line, into a tall sliver.
                .fixedSize()
                .foregroundStyle(fg)
                .padding(.horizontal, 4)
                .padding(.vertical, 1)
                .background(bg)
                .clipShape(RoundedRectangle(cornerRadius: 3))
        }
    }

    /// Same chip for the UI harness that spawned the CLI (T3 Code): the
    /// terminal badge still names where the harness server runs, the chip
    /// says the conversation itself lives in the harness (#321).
    @ViewBuilder
    private func hostHarnessChip(fg: Color, bg: Color) -> some View {
        if let harness = session.hostHarnessLabel {
            Text(harness)
                .font(.system(size: 8, weight: .bold, design: .monospaced))
                .fixedSize()
                .foregroundStyle(fg)
                .padding(.horizontal, 4)
                .padding(.vertical, 1)
                .background(bg)
                .clipShape(RoundedRectangle(cornerRadius: 3))
                .help(String(format: L10n.shared["hosted_by_harness_hint"], harness))
        }
    }

    var body: some View {
        Group {
            if session.isRemote {
                HStack(spacing: 4) {
                    Image(systemName: "network")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(remoteColor)
                    if let term = session.terminalName {
                        Text(term)
                            .font(.system(size: 9.5, weight: .medium, design: .monospaced))
                            .foregroundStyle(remoteColor)
                            .lineLimit(1)
                            .hugWidth(upTo: Self.labelMaxWidth)
                    }
                    multiplexerChip(fg: remoteColor, bg: remoteColor.opacity(0.16))
                }
                .padding(.horizontal, 6)
                .padding(.vertical, 3)
                .background(
                    RoundedRectangle(cornerRadius: 5)
                        .fill(remoteColor.opacity(0.08))
                )
            } else {
                HStack(spacing: 3) {
                    if let icon = termIcon {
                        Image(nsImage: icon)
                            .resizable()
                            .frame(width: 13, height: 13)
                    }
                    if let term = badgeLabel {
                        Text(term)
                            .font(.system(size: 9.5, weight: .medium, design: .monospaced))
                            .foregroundStyle(Palette.ink(0.5))
                            .lineLimit(1)
                            .hugWidth(upTo: Self.labelMaxWidth)
                    }
                    multiplexerChip(fg: Palette.ink(0.5), bg: Palette.ink(0.1))
                    hostHarnessChip(fg: Palette.ink(0.5), bg: Palette.ink(0.1))
                }
            }
        }
    }
}

/// Collapsed single-line row for idle sessions >15 min
// MARK: - Pixel Text (5×7 dot matrix style)

struct PixelText: View {
    let text: String
    let color: Color
    var pixelSize: CGFloat = 2

    private static let W = 5  // glyph width
    private static let H = 7  // glyph height
    /// Rows any glyph draws in: the bottom two are always blank, and framing
    /// them too set the letters high in a centred strip.
    private static let inkRows = 5

    // 5×7 bitmaps — each row is 5 bits, 7 rows per glyph
    static let glyphs: [Character: [UInt8]] = [
        "0": [0,1,1,1,0, 1,0,0,1,1, 1,0,1,0,1, 1,1,0,0,1, 0,1,1,1,0, 0,0,0,0,0, 0,0,0,0,0],
        "1": [0,0,1,0,0, 0,1,1,0,0, 0,0,1,0,0, 0,0,1,0,0, 0,1,1,1,0, 0,0,0,0,0, 0,0,0,0,0],
        "2": [0,1,1,1,0, 1,0,0,0,1, 0,0,1,1,0, 0,1,0,0,0, 1,1,1,1,1, 0,0,0,0,0, 0,0,0,0,0],
        "3": [0,1,1,1,0, 1,0,0,0,1, 0,0,1,1,0, 1,0,0,0,1, 0,1,1,1,0, 0,0,0,0,0, 0,0,0,0,0],
        "4": [0,0,0,1,0, 0,0,1,1,0, 0,1,0,1,0, 1,1,1,1,1, 0,0,0,1,0, 0,0,0,0,0, 0,0,0,0,0],
        "5": [1,1,1,1,1, 1,0,0,0,0, 1,1,1,1,0, 0,0,0,0,1, 1,1,1,1,0, 0,0,0,0,0, 0,0,0,0,0],
        "6": [0,1,1,1,0, 1,0,0,0,0, 1,1,1,1,0, 1,0,0,0,1, 0,1,1,1,0, 0,0,0,0,0, 0,0,0,0,0],
        "7": [1,1,1,1,1, 0,0,0,0,1, 0,0,0,1,0, 0,0,1,0,0, 0,0,1,0,0, 0,0,0,0,0, 0,0,0,0,0],
        "8": [0,1,1,1,0, 1,0,0,0,1, 0,1,1,1,0, 1,0,0,0,1, 0,1,1,1,0, 0,0,0,0,0, 0,0,0,0,0],
        "9": [0,1,1,1,0, 1,0,0,0,1, 0,1,1,1,1, 0,0,0,0,1, 0,1,1,1,0, 0,0,0,0,0, 0,0,0,0,0],
        "A": [0,0,1,0,0, 0,1,0,1,0, 1,0,0,0,1, 1,1,1,1,1, 1,0,0,0,1, 0,0,0,0,0, 0,0,0,0,0],
        "B": [1,1,1,1,0, 1,0,0,0,1, 1,1,1,1,0, 1,0,0,0,1, 1,1,1,1,0, 0,0,0,0,0, 0,0,0,0,0],
        "C": [0,1,1,1,0, 1,0,0,0,1, 1,0,0,0,0, 1,0,0,0,1, 0,1,1,1,0, 0,0,0,0,0, 0,0,0,0,0],
        "D": [1,1,1,1,0, 1,0,0,0,1, 1,0,0,0,1, 1,0,0,0,1, 1,1,1,1,0, 0,0,0,0,0, 0,0,0,0,0],
        "E": [1,1,1,1,1, 1,0,0,0,0, 1,1,1,1,0, 1,0,0,0,0, 1,1,1,1,1, 0,0,0,0,0, 0,0,0,0,0],
        "F": [1,1,1,1,1, 1,0,0,0,0, 1,1,1,1,0, 1,0,0,0,0, 1,0,0,0,0, 0,0,0,0,0, 0,0,0,0,0],
        "G": [0,1,1,1,0, 1,0,0,0,0, 1,0,0,1,1, 1,0,0,0,1, 0,1,1,1,0, 0,0,0,0,0, 0,0,0,0,0],
        "H": [1,0,0,0,1, 1,0,0,0,1, 1,1,1,1,1, 1,0,0,0,1, 1,0,0,0,1, 0,0,0,0,0, 0,0,0,0,0],
        "I": [0,1,1,1,0, 0,0,1,0,0, 0,0,1,0,0, 0,0,1,0,0, 0,1,1,1,0, 0,0,0,0,0, 0,0,0,0,0],
        "K": [1,0,0,1,0, 1,0,1,0,0, 1,1,0,0,0, 1,0,1,0,0, 1,0,0,1,0, 0,0,0,0,0, 0,0,0,0,0],
        "L": [1,0,0,0,0, 1,0,0,0,0, 1,0,0,0,0, 1,0,0,0,0, 1,1,1,1,1, 0,0,0,0,0, 0,0,0,0,0],
        "N": [1,0,0,0,1, 1,1,0,0,1, 1,0,1,0,1, 1,0,0,1,1, 1,0,0,0,1, 0,0,0,0,0, 0,0,0,0,0],
        "O": [0,1,1,1,0, 1,0,0,0,1, 1,0,0,0,1, 1,0,0,0,1, 0,1,1,1,0, 0,0,0,0,0, 0,0,0,0,0],
        "P": [1,1,1,1,0, 1,0,0,0,1, 1,1,1,1,0, 1,0,0,0,0, 1,0,0,0,0, 0,0,0,0,0, 0,0,0,0,0],
        "R": [1,1,1,1,0, 1,0,0,0,1, 1,1,1,1,0, 1,0,0,1,0, 1,0,0,0,1, 0,0,0,0,0, 0,0,0,0,0],
        "S": [0,1,1,1,1, 1,0,0,0,0, 0,1,1,1,0, 0,0,0,0,1, 1,1,1,1,0, 0,0,0,0,0, 0,0,0,0,0],
        "T": [1,1,1,1,1, 0,0,1,0,0, 0,0,1,0,0, 0,0,1,0,0, 0,0,1,0,0, 0,0,0,0,0, 0,0,0,0,0],
        "U": [1,0,0,0,1, 1,0,0,0,1, 1,0,0,0,1, 1,0,0,0,1, 0,1,1,1,0, 0,0,0,0,0, 0,0,0,0,0],
        "W": [1,0,0,0,1, 1,0,0,0,1, 1,0,1,0,1, 1,0,1,0,1, 0,1,0,1,0, 0,0,0,0,0, 0,0,0,0,0],
        "X": [1,0,0,0,1, 0,1,0,1,0, 0,0,1,0,0, 0,1,0,1,0, 1,0,0,0,1, 0,0,0,0,0, 0,0,0,0,0],
        "/": [0,0,0,0,1, 0,0,0,1,0, 0,0,1,0,0, 0,1,0,0,0, 1,0,0,0,0, 0,0,0,0,0, 0,0,0,0,0],
        "-": [0,0,0,0,0, 0,0,0,0,0, 1,1,1,1,1, 0,0,0,0,0, 0,0,0,0,0, 0,0,0,0,0, 0,0,0,0,0],
        " ": [0,0,0,0,0, 0,0,0,0,0, 0,0,0,0,0, 0,0,0,0,0, 0,0,0,0,0, 0,0,0,0,0, 0,0,0,0,0],
    ]

    var body: some View {
        let chars = Array(text.uppercased())
        let px = pixelSize
        let gap: CGFloat = px

        Canvas { ctx, size in
            var xOff: CGFloat = 0
            for ch in chars {
                guard let glyph = Self.glyphs[ch] else {
                    xOff += 3 * px
                    continue
                }
                for row in 0..<Self.H {
                    for col in 0..<Self.W {
                        if glyph[row * Self.W + col] == 1 {
                            let rect = CGRect(x: xOff + CGFloat(col) * px, y: CGFloat(row) * px, width: px, height: px)
                            ctx.fill(Path(rect), with: .color(color))
                        }
                    }
                }
                xOff += CGFloat(Self.W) * px + gap
            }
        }
        .frame(width: charWidth(chars.count), height: CGFloat(Self.inkRows) * pixelSize)
    }

    private func charWidth(_ count: Int) -> CGFloat {
        guard count > 0 else { return 0 }
        let px = pixelSize
        return CGFloat(count) * (CGFloat(Self.W) * px + px) - px
    }
}

private struct Line: Shape {
    func path(in rect: CGRect) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: rect.minX, y: rect.midY))
        p.addLine(to: CGPoint(x: rect.maxX, y: rect.midY))
        return p
    }
}

// MARK: - Shared Helpers

let cliIconFiles: [String: String] = [
    "claude": "claude",
    "codex": "codex",
    "gemini": "gemini",
    "google-antigravity": "antigravity",
    "cursor": "cursor",
    "cursor-cli": "cursor",
    "trae": "trae",
    "traecn": "trae",
    "traecli": "trae",
    "traecli-next": "trae",
    "copilot": "copilot",
    "qoder": "qoder",
    "qoder-cli": "qoder",
    "qoder-cn": "qoder",
    "qoderwork": "qoder",
    "droid": "factory",
    "codebuddy": "codebuddy",
    "codybuddycn": "codebuddy",
    "stepfun": "stepfun",
    "workbuddy": "workbuddy",
    "workbuddy-ai": "workbuddy",
    "hermes": "hermes",
    "grok": "grok",
    "qwen": "qwen",
    "kimi": "kimi",
    "pi": "pi",
    "omp": "pi",
    "opencode": "opencode",
    "cline": "cline",
    // A stand-in for DeepSeek Harness Desktop's own icon (`cliIconAppBundleIds`).
    "dsh": "dsh",
    // ZCode's app icon (zai-org/ZCode packages/desktop/build/icon.png).
    "zcode": "zcode",
    // AiWork (formerly DTCoder). GUI and CLI share one asset, as qoder/qoder-cli
    // and cursor/cursor-cli do; the NSWorkspace branch in cliIcon() prefers the
    // installed app's own icon and falls back to this when AiWork is absent.
    "aiwork": "aiwork",
    "aiwork-cli": "aiwork",
    // Rendered from the in-house pixel mascots via
    // MascotRenderHarness/testRenderCliIcons (MASCOT_ICON_DIR=…).
    "kiro": "kiro",
    "openclaw": "openclaw",
    "minimax": "minimax",
    "mimo": "mimo",
]

/// Sources that show the installed app's own icon, by the app's bundle id;
/// the bundled image (`cliIconFiles`) stands in while it is not installed.
/// AiWork (formerly DTCoder) has its own. DeepSeek Harness's whale is
/// DeepSeek's brand material, which its BRAND_GUIDELINES.md asks others not
/// to present in a way that suggests endorsement, so CodeIsland does not
/// ship it: DeepSeek Harness Desktop supplies it, and dsh.png stands in.
let cliIconAppBundleIds: [String: String] = [
    "aiwork": "com.alipay.dtcoder.ide",
    "aiwork-cli": "com.alipay.dtcoder.ide",
    "dsh": "com.deepseek.dsh",
]

private var cliIconCache: [String: NSImage] = [:]

func cliIcon(source: String, size: CGFloat = 16) -> NSImage? {
    let key = "\(source)_\(Int(size))"
    if let cached = cliIconCache[key] { return cached }

    // The installed app's own icon first (`cliIconAppBundleIds`), then the
    // bundled image below.
    if let bundleId = cliIconAppBundleIds[source],
       let appURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleId) {
        let icon = NSWorkspace.shared.icon(forFile: appURL.path)
        icon.size = NSSize(width: size, height: size)
        cliIconCache[key] = icon
        return icon
    }

    guard let filename = cliIconFiles[source],
          let url = Bundle.appModule.url(forResource: filename, withExtension: "png", subdirectory: "Resources/cli-icons"),
          let image = NSImage(contentsOf: url)
    else {
        // No asset (new integrations, custom CLIs): draw a monogram tile so
        // every row in the settings CLI list still gets an icon.
        let fallback = monogramIcon(for: source, size: size)
        cliIconCache[key] = fallback
        return fallback
    }
    image.size = NSSize(width: size, height: size)
    cliIconCache[key] = image
    return image
}

/// Rounded tile with the source's first letter; hue derived from the source
/// name so distinct CLIs get stable, distinct colors.
private func monogramIcon(for source: String, size: CGFloat) -> NSImage {
    let letter = String(source.trimmingCharacters(in: CharacterSet(charactersIn: ".")).prefix(1)).uppercased()
    // Deterministic hash — Swift's hashValue is seeded per launch and would
    // repaint the tile a different color every run.
    let stableHash = source.unicodeScalars.reduce(0) { ($0 &* 31 &+ Int($1.value)) & 0x7FFF_FFFF }
    let hue = Double(stableHash % 360) / 360.0
    let scale: CGFloat = 4  // draw at 4x so small sizes stay crisp
    let px = size * scale
    let image = NSImage(size: NSSize(width: px, height: px), flipped: false) { rect in
        let bg = NSColor(hue: hue, saturation: 0.55, brightness: 0.72, alpha: 1)
        NSBezierPath(roundedRect: rect.insetBy(dx: px * 0.02, dy: px * 0.02),
                     xRadius: px * 0.22, yRadius: px * 0.22).addClip()
        bg.setFill()
        rect.fill()
        let font = NSFont.systemFont(ofSize: px * 0.58, weight: .bold)
        let attrs: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: NSColor.white,
        ]
        let text = NSAttributedString(string: letter, attributes: attrs)
        let textSize = text.size()
        text.draw(at: NSPoint(x: (px - textSize.width) / 2, y: (px - textSize.height) / 2))
        return true
    }
    image.size = NSSize(width: size, height: size)
    return image
}

/// How long ago the session started, on the card's header. It turns over on
/// the minute while the list is open and waits while the list is hidden;
/// drawn as part of the card it only changed when the card was drawn again,
/// which a list kept across openings no longer does on every opening.
struct SessionAgeTag: View {
    let start: Date
    @Environment(\.panelContentVisibility) private var visibility

    var body: some View {
        TimelineView(PanelMinuteSchedule(anchor: start, paused: visibility?.isVisible == false)) { context in
            SessionTag(Self.label(since: start, now: context.date))
        }
    }

    static func label(since start: Date, now: Date) -> String {
        let seconds = Int(now.timeIntervalSince(start))
        if seconds < 60 { return "<1m" }
        if seconds < 3600 { return "\(seconds / 60)m" }
        if seconds < 86400 { return "\(seconds / 3600)h" }
        return "\(seconds / 86400)d"
    }
}

private struct SessionTag: View {
    let text: String
    var color: Color = Palette.ink(0.7)
    /// Widest the tag gets (host names, model labels); it still hugs a
    /// short text and gives way when the header runs out of room.
    var maxWidth: CGFloat?

    static let fontSize: CGFloat = 9.5

    init(_ text: String, color: Color = Palette.ink(0.7), maxWidth: CGFloat? = nil) {
        self.text = text
        self.color = color
        self.maxWidth = maxWidth
    }

    var body: some View {
        Text(text)
            .font(.system(size: Self.fontSize, weight: .medium, design: .monospaced))
            .foregroundStyle(color)
            .lineLimit(1)
            .hugWidth(upTo: maxWidth.map { $0 - 12 })
            .padding(.horizontal, 6)
            .padding(.vertical, 3)
            .background(
                RoundedRectangle(cornerRadius: 5)
                    .fill(color.opacity(0.12))
            )
    }
}

private extension View {
    /// Label that hugs its text up to `cap` and truncates below that only
    /// when its row runs out of room. `.frame(maxWidth:)` alone would
    /// stretch a short label to the cap.
    @ViewBuilder
    func hugWidth(upTo cap: CGFloat?) -> some View {
        if let cap {
            HuggingTextLayout(cap: cap, hugsWhenUnconstrained: true) { self }
        } else {
            self
        }
    }
}

// MARK: - Typing Indicator (three bouncing dots)

private struct TypingIndicator: View {
    let fontSize: CGFloat
    var label: String? = nil
    var bright: Bool = false
    var color: Color? = nil
    /// Each indicator starts its sweep at the left edge.
    @State private var origin = Date.timeIntervalSinceReferenceDate
    @ObservedObject private var animationGate = MascotAnimationGate.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static let sweepDuration: Double = 2.5

    var body: some View {
        if let label {
            // Reduce Motion, or the island's animations held (hidden, asleep):
            // the label stays, the endless shimmer goes.
            if animationGate.animationsActive && !reduceMotion {
                // On the island's clock: as a repeatForever animation the sweep
                // laid the panel out on every display frame (FrameClock).
                FrameClock(interval: FrameTicker.step) { now in
                    let progress = ((now - origin) / Self.sweepDuration).truncatingRemainder(dividingBy: 1)
                    shimmer(label, sweep: MascotMotion.easeInOut(CGFloat(max(0, progress))))
                }
            } else {
                shimmer(label, sweep: 0)
            }
        }
    }

    /// The label with its bright band `sweep` (0…1) of the way across.
    private func shimmer(_ label: String, sweep: CGFloat) -> some View {
        let baseColor: Color = color ?? Palette.ink(1)
        let baseOpacity: Double = bright ? 0.6 : 0.35
        let peakOpacity: Double = bright ? 0.8 : 0.5
        let midOpacity: Double = bright ? 0.5 : 0.3
        let bandWidth: CGFloat = bright ? 80 : 60
        let startPhase: CGFloat = bright ? -80 : -60
        let endPhase: CGFloat = bright ? 100 : 80

        return Text(label)
            .font(.system(size: fontSize, design: .monospaced))
            .foregroundStyle(baseColor.opacity(baseOpacity))
            .overlay(
                LinearGradient(
                    stops: [
                        .init(color: .clear, location: 0),
                        .init(color: Palette.ink(midOpacity), location: bright ? 0.35 : 0.4),
                        .init(color: Palette.ink(peakOpacity), location: 0.5),
                        .init(color: Palette.ink(midOpacity), location: bright ? 0.65 : 0.6),
                        .init(color: .clear, location: 1),
                    ],
                    startPoint: .leading,
                    endPoint: .trailing
                )
                .frame(width: bandWidth)
                .offset(x: startPhase + (endPhase - startPhase) * sweep)
                .mask(
                    Text(label)
                        .font(.system(size: fontSize, design: .monospaced))
                )
            )
    }
}

// MARK: - Mini Agent Icon (8-bit robot head)

struct MiniAgentIcon: View {
    let active: Bool
    var size: CGFloat = 12

    // 0=empty, 1=body, 2=eye, 3=antenna tip, 4=highlight, 5=shadow
    private let grid: [[Int]] = [
        [0, 0, 0, 3, 0, 0, 0],  // antenna tip (glows)
        [0, 0, 0, 1, 0, 0, 0],  // antenna stem
        [0, 4, 1, 1, 1, 5, 0],  // head top
        [0, 1, 2, 1, 2, 1, 0],  // eyes
        [0, 1, 1, 1, 1, 1, 0],  // face
        [0, 5, 1, 0, 1, 5, 0],  // mouth
        [0, 0, 1, 0, 1, 0, 0],  // legs
    ]

    var body: some View {
        let base = active ? Color.green : Color.gray
        let bright = active ? Color(red: 0.5, green: 1.0, blue: 0.5) : Color(white: 0.7)
        let dark = active ? Color(red: 0.1, green: 0.5, blue: 0.15) : Color(white: 0.35)
        let eye = active ? Color.white : Color(white: 0.85)
        let glow = active ? Color(red: 0.4, green: 1.0, blue: 0.4) : Color(white: 0.6)

        Canvas { ctx, sz in
            let px = sz.width / 7
            for row in 0..<7 {
                for col in 0..<7 {
                    let v = grid[row][col]
                    guard v != 0 else { continue }
                    let color: Color = switch v {
                    case 2: eye
                    case 3: glow
                    case 4: bright
                    case 5: dark
                    default: base
                    }
                    ctx.fill(
                        Path(CGRect(x: CGFloat(col) * px, y: CGFloat(row) * px, width: px, height: px)),
                        with: .color(color)
                    )
                }
            }
        }
        .frame(width: size, height: size)
        .shadow(color: active ? .green.opacity(0.4) : .clear, radius: 2)
    }
}

// MARK: - Shared Helpers

/// Generate a short session ID with better disambiguation.
private func shortSessionId(_ id: String) -> String {
    let clean = id.replacingOccurrences(of: "-", with: "")
    if clean.count >= 8 {
        return String(clean.suffix(4))
    }
    return String(id.prefix(4))
}

/// Build the help-tooltip string for a subagent mini-icon. Lives outside
/// the SwiftUI ViewBuilder so the body stays trivial — complex inline
/// expressions in ForEach were measurably slowing the hover-expand
/// animation per #141 review.
private func subagentTooltipText(_ sub: SubagentState, showModel: Bool = false) -> String {
    var typeLabel = sub.agentType.isEmpty ? "Subagent" : sub.agentType
    // The subagent's own model — it often differs from the parent card's tag.
    if showModel, let model = sub.modelLabel {
        typeLabel += " · \(model)"
    }
    var detail = ""
    if let tool = sub.currentTool, !tool.isEmpty {
        detail = tool
        if let desc = sub.toolDescription, !desc.isEmpty {
            detail += " " + desc
        }
    }
    return detail.isEmpty ? typeLabel : "\(typeLabel) — \(detail)"
}

// MARK: - Session metadata (recap + model tag)

enum SessionMetadataStyle {
    static let modelTagColor = Color(red: 0.55, green: 0.82, blue: 0.78)
    /// Recap glyph tint — distinct from the green ">" user and orange "$"
    /// reply markers so a recap never reads as the agent speaking.
    static let recapAccent = Color(red: 0.6, green: 0.68, blue: 1.0)

    /// Tooltip for the collapsed bar: the displayed idle session's recap,
    /// headed like its card — so with "Show project name" off it names the
    /// session title (or the agent), never the folder.
    static func collapsedRecapTooltip(for session: SessionSnapshot?, showProjectName: Bool) -> String {
        guard let session, let recap = session.visibleRecap else { return "" }
        return "↻ \(session.headline(showProjectName: showProjectName).text)\n\(recap.text)"
    }
}

/// Claude Code's "while you were away" recap on an idle card: a ↻ marker and
/// secondary-colored text, set apart from the "●" reply rows.
private struct SessionRecapRow: View, Equatable {
    let text: String
    let fontSize: CGFloat
    let lineLimit: Int?

    var body: some View {
        HStack(alignment: .top, spacing: 5) {
            Text(SessionGlyph.recap)
                .font(.system(size: fontSize, weight: .bold, design: .monospaced))
                .foregroundStyle(SessionMetadataStyle.recapAccent)
                .frame(width: SessionGlyph.columnWidth(fontSize))
            Text(text)
                .font(.system(size: fontSize, design: .monospaced))
                .foregroundStyle(Palette.ink(0.55))
                .lineLimit(lineLimit)
                .truncationMode(.tail)
        }
        .help(text)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(L10n.shared["session_recap"]): \(text)")
    }
}

/// Strip internal directives (::code-comment{}, ::git-*{}, etc.) from message text
/// so they don't leak into the UI preview.
// MARK: - Chat Message Row (extracted for render-skip optimization)

/// Separate view so SwiftUI skips body re-evaluation when only the parent's
/// hover state changes — avoids expensive text processing on every hover.
private struct ChatMessageRow: View, Equatable {
    let text: String
    let isUser: Bool
    let fontSize: CGFloat
    let aiLineLimit: Int?
    var promptLineLimit: Int = 1
    /// The finished reply on the completion card: rendered in full, ignoring
    /// aiLineLimit.
    var isCompletionReply = false
    /// Keep a capped reply at its full height (up to the cap) instead of
    /// letting a crowded card squeeze it — on the completion card, where the
    /// reply's scroll area is sized around these rows.
    var pinsHeight = false

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.text == rhs.text && lhs.isUser == rhs.isUser
        && lhs.fontSize == rhs.fontSize && lhs.aiLineLimit == rhs.aiLineLimit
        && lhs.promptLineLimit == rhs.promptLineLimit
        && lhs.isCompletionReply == rhs.isCompletionReply && lhs.pinsHeight == rhs.pinsHeight
    }

    var body: some View {
        // `›` your prompt, `●` the agent's reply — the running tool has its
        // own `▸` chip, so no glyph means two things any more.
        if isUser {
            HStack(alignment: .top, spacing: 5) {
                Text(SessionGlyph.prompt)
                    .font(.system(size: fontSize, weight: .bold, design: .monospaced))
                    .foregroundStyle(SessionGlyph.promptColor)
                    .frame(width: SessionGlyph.columnWidth(fontSize))
                    .accessibilityLabel(SessionGlyph.promptSpoken)
                Text(ChatMessageTextFormatter.literalText(text))
                    .font(.system(size: fontSize, design: .monospaced))
                    .foregroundStyle(SessionGlyph.promptTextColor)
                    .lineLimit(promptLineLimit)
                    .truncationMode(.tail)
            }
        } else {
            HStack(alignment: .top, spacing: 5) {
                Text(SessionGlyph.reply)
                    .font(.system(size: fontSize, weight: .bold, design: .monospaced))
                    .foregroundStyle(SessionGlyph.replyColor)
                    .scaleEffect(SessionGlyph.replyScale)
                    .frame(width: SessionGlyph.columnWidth(fontSize))
                    .accessibilityLabel(SessionGlyph.replySpoken)
                // Block Markdown when uncapped or on the completion card, a
                // marker-free preview under the reply-line cap
                // (MarkdownReplyView.swift).
                AssistantReplyText(
                    text: stripDirectives(text),
                    fontSize: fontSize,
                    lineLimit: aiLineLimit,
                    isCompletionReply: isCompletionReply
                )
                .fixedSize(horizontal: false, vertical: pinsHeight && !isCompletionReply)
            }
        }
    }
}

private func stripDirectives(_ text: String) -> String {
    // Match ::directive-name{...} patterns (may span multiple lines)
    // Use a simple approach: remove lines that start with ::word{ or are continuation of a directive
    var result: [String] = []
    var inDirective = false
    var braceDepth = 0

    for line in text.split(separator: "\n", omittingEmptySubsequences: false) {
        if inDirective {
            for ch in line {
                if ch == "{" { braceDepth += 1 }
                if ch == "}" { braceDepth -= 1 }
            }
            if braceDepth <= 0 {
                inDirective = false
                braceDepth = 0
            }
            continue
        }
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        if trimmed.hasPrefix("::") && trimmed.contains("{") {
            // Count braces to handle single-line vs multi-line directives
            braceDepth = 0
            for ch in line {
                if ch == "{" { braceDepth += 1 }
                if ch == "}" { braceDepth -= 1 }
            }
            if braceDepth > 0 {
                inDirective = true
            }
            // Either way, skip this line
            continue
        }
        result.append(String(line))
    }

    let cleaned = result.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
    return cleaned
}
