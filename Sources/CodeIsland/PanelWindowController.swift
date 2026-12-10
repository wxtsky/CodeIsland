import AppKit
import Darwin
import QuartzCore
import SwiftUI
import os.log

private let log = Logger(subsystem: "com.codeisland", category: "Panel")

/// When the island may take keyboard focus from the app in front.
enum PanelKeyPolicy {
    /// The island is a non-activating overlay, and almost every click on it
    /// (Allow, Deny, a session row, an option) is a pointer action that needs
    /// no keyboard. Making the panel key on each of those took key status from
    /// the frontmost app: the caret left the editor and the next keystrokes
    /// went nowhere. The one thing on the island that needs the keyboard is a
    /// text field — a question card's typed answer — so only a click that
    /// lands in an editable text field may make the panel key.
    static func mayBecomeKey(forClickOn view: NSView?) -> Bool {
        var current = view
        while let candidate = current {
            if let field = candidate as? NSTextField, field.isEditable { return true }
            if let text = candidate as? NSTextView, text.isEditable { return true }
            current = candidate.superview
        }
        return false
    }

    /// The same check for a click at `locationInWindow`: the view AppKit
    /// hands the click to is the one hit-tested from the window's content.
    static func mayBecomeKey(forClickAt locationInWindow: NSPoint, in window: NSWindow) -> Bool {
        guard let content = window.contentView else { return false }
        // `hitTest` takes a point in the superview's coordinates.
        let point = content.superview?.convert(locationInWindow, from: nil) ?? locationInWindow
        return mayBecomeKey(forClickOn: content.hitTest(point))
    }
}

/// What a view on the island asks of its window's keyboard.
@MainActor
enum PanelKeyboard {
    /// The user just opened something that reads keys (the "Other" field,
    /// the remove-idle banner): the island takes the keyboard for it.
    static func take() {
        (NSApp.delegate as? AppDelegate)?.panelController?.takeKeyboard()
    }
}

/// The island's window (internal for its tests).
final class KeyablePanel: NSPanel {
    /// Set when the user hands the island the keyboard — a click into a
    /// text field (`PanelKeyPolicy`), or opening something that reads keys
    /// (`takeKeyboard`) — and cleared when the panel resigns key, so the
    /// island never takes focus by itself: not on a click elsewhere, and not
    /// on AppKit promoting it after a window closes.
    var allowsKeyForTextInput = false

    override var canBecomeKey: Bool { allowsKeyForTextInput }
    override var canBecomeMain: Bool { false }

    /// Every click passes here before AppKit hands it to the view under it.
    /// The check can't wait for the hosting view's `mouseDown`: a SwiftUI
    /// text field is an AppKit text field of its own, the click goes straight
    /// to it, and the hosting view never sees the one click that needs the
    /// keyboard. Made key first, the panel takes that click as the key
    /// window, so the caret and the typing land in the field.
    override func sendEvent(_ event: NSEvent) {
        if event.type == .leftMouseDown, !isKeyWindow,
           PanelKeyPolicy.mayBecomeKey(forClickAt: event.locationInWindow, in: self) {
            allowsKeyForTextInput = true
            makeKey()
        }
        super.sendEvent(event)
    }

    /// The user just opened something on the island that reads keys: the
    /// "Other" answer field they picked, the remove-idle banner that Esc
    /// cancels. Like a click into a text field, that hands the island the
    /// keyboard; nothing the island opens by itself does.
    func takeKeyboard() {
        guard !isKeyWindow else { return }
        allowsKeyForTextInput = true
        makeKey()
    }

    override func resignKey() {
        super.resignKey()
        allowsKeyForTextInput = false
    }

    /// The island deliberately overlaps the menu-bar / notch area. AppKit's
    /// default constrain clamps borderless windows below the menu bar whenever
    /// the system re-places windows (display reconfigure, wake from sleep),
    /// which detaches the panel from the notch (#263).
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
        frameRect
    }
}

/// Plain container view that decouples `NotchHostingView` from being
/// `NSWindow.contentView` directly, preventing SwiftUI's `NSHostingView.windowDidLayout()`
/// -> `updateAnimatedWindowSize(_:)` from mutating `NSPanel.frame` behind
/// `PanelWindowController`'s back during animations and post-collapse recycle.
private final class PanelContentContainerView: NSView {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

/// Ensures first click on a nonactivatingPanel fires SwiftUI actions
/// instead of being consumed for key-window activation.
/// Also guards against NSHostingView constraint-update re-entrancy crash:
/// during updateConstraints(), SwiftUI may invalidate the view graph and
/// call setNeedsUpdateConstraints again, which AppKit forbids.
private class NotchHostingView<Content: View>: NSHostingView<Content> {
    /// When true, the deferred handler is setting super — don't re-defer.
    private var applyingDeferred = false

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    /// Never propagate SwiftUI intrinsic content size up to `NSWindow`'s layout
    /// constraints: `PanelWindowController` exclusively owns `NSPanel.frame` so
    /// external `expandedPanelWidth` updates can never stretch the window
    /// rightward off-screen or block shrinking back down.
    override var intrinsicContentSize: NSSize {
        NSSize(width: NSView.noIntrinsicMetric, height: NSView.noIntrinsicMetric)
    }

    /// Latest requested value awaiting its deferred apply, or nil when nothing
    /// is queued. Coalescing matters: SwiftUI sets these several times per
    /// animation frame, and the mascot drives frames continuously, so one
    /// `DispatchQueue.main.async` per *set* was a permanent stream of closure
    /// allocations and main-queue wakeups on an otherwise idle Mac (#299).
    private var pendingConstraintsValue: Bool?
    private var pendingLayoutValue: Bool?

    /// Always defer `needsUpdateConstraints = true` to the next run-loop turn.
    /// During AppKit's display-cycle (constraint-update or layout phases),
    /// calling setNeedsUpdateConstraints synchronously re-enters
    /// `_postWindowNeedsUpdateConstraints` and throws.  Deferring avoids
    /// that entirely; the one-tick delay is imperceptible.
    /// Clearing to `false` never re-enters and is applied synchronously so
    /// AppKit does not re-queue an extra layout pass on the next turn.
    override var needsUpdateConstraints: Bool {
        get { super.needsUpdateConstraints }
        set {
            if applyingDeferred {
                super.needsUpdateConstraints = newValue
                return
            }
            if !newValue {
                pendingConstraintsValue = nil
                if super.needsUpdateConstraints {
                    applySuperNeedsUpdateConstraints(false)
                }
                return
            }
            // Nothing queued and already in the requested state — no-op.
            if pendingConstraintsValue == nil, super.needsUpdateConstraints { return }
            let alreadyScheduled = pendingConstraintsValue != nil
            pendingConstraintsValue = true
            guard !alreadyScheduled else { return }
            DispatchQueue.main.async { [weak self] in
                guard let self, let value = self.pendingConstraintsValue else { return }
                self.pendingConstraintsValue = nil
                guard self.window != nil else { return }
                self.applySuperNeedsUpdateConstraints(value)
            }
        }
    }

    private func applySuperNeedsUpdateConstraints(_ value: Bool) {
        guard super.needsUpdateConstraints != value else { return }
        applyingDeferred = true
        super.needsUpdateConstraints = value
        applyingDeferred = false
    }

    override var needsLayout: Bool {
        get { super.needsLayout }
        set {
            if applyingDeferred {
                super.needsLayout = newValue
                return
            }
            if !newValue {
                pendingLayoutValue = nil
                if super.needsLayout {
                    applySuperNeedsLayout(false)
                }
                return
            }
            if pendingLayoutValue == nil, super.needsLayout { return }
            let alreadyScheduled = pendingLayoutValue != nil
            pendingLayoutValue = true
            guard !alreadyScheduled else { return }
            DispatchQueue.main.async { [weak self] in
                guard let self, let value = self.pendingLayoutValue else { return }
                self.pendingLayoutValue = nil
                guard self.window != nil else { return }
                self.applySuperNeedsLayout(value)
            }
        }
    }

    private func applySuperNeedsLayout(_ value: Bool) {
        guard super.needsLayout != value else { return }
        applyingDeferred = true
        super.needsLayout = value
        applyingDeferred = false
    }
}

struct PanelScreenHopFrames {
    let outgoing: NSRect
    let incoming: NSRect
}

struct PanelScreenHopMotion {
    let outgoingOffset: CGFloat
    let incomingOffset: CGFloat
    let fadeOutDuration: TimeInterval
    let incomingPauseDuration: TimeInterval
    let fadeInDuration: TimeInterval
}

enum PanelHeightMetrics {
    /// Window height the panel asks for before clamping to the screen: room
    /// for `maxVisibleSessions` cards plus the notch bar. Shared with the
    /// completion card, whose reply area has to fit inside the same window.
    static func desiredHeight(maxVisibleSessions: Int) -> CGFloat {
        let sessions = CGFloat(max(2, maxVisibleSessions))
        return max(300, sessions * 90 + 60)
    }
}

/// Hide in Fullscreen's hold on the island: the latch a fullscreen app on
/// the island's display sets, and the reveal a shortcut makes over it.
struct PanelFullscreenHide {
    /// The island's display shows a fullscreen app.
    private(set) var isLatched = false
    /// A shortcut asked for the island while the latch hid it. Hide in
    /// Fullscreen keeps the island out of the way by itself; a key press
    /// that asks for it gets it, until it collapses again (#384).
    private(set) var isRevealed = false

    mutating func latch() { isLatched = true }

    mutating func unlatch() {
        isLatched = false
        isRevealed = false
    }

    mutating func reveal() {
        if isLatched { isRevealed = true }
    }

    mutating func islandCollapsed() { isRevealed = false }

    func hidesIsland(hideInFullscreen: Bool) -> Bool {
        hideInFullscreen && isLatched && !isRevealed
    }
}

/// Where the island is for a shortcut the user just pressed.
enum PanelSight {
    /// Whether the press should bring the island to the user rather than
    /// take it as seen. It should when the island is hidden over a
    /// fullscreen app, or up on another display than the one being worked
    /// on — or on its way between two — with the user not on it (typing
    /// into its card, pointing at it). Hidden for another reason — no
    /// session running — there is nothing to bring.
    static func isAway(
        hiddenInFullscreen: Bool,
        isShown: Bool,
        userIsOnIsland: Bool,
        isOnWorkingDisplay: @autoclosure () -> Bool
    ) -> Bool {
        if hiddenInFullscreen { return true }
        guard isShown, !userIsOnIsland else { return false }
        return !isOnWorkingDisplay()
    }
}

@MainActor
class PanelWindowController: NSObject, NSWindowDelegate {
    private enum ScreenHopMetrics {
        static let outgoingOffset: CGFloat = 18
        static let incomingOffset: CGFloat = 30
        static let fadeOutDuration: TimeInterval = 0.14
        static let incomingPauseDuration: TimeInterval = 0.06
        static let fadeInDuration: TimeInterval = 0.34
    }

    nonisolated static func screenHopMotion() -> PanelScreenHopMotion {
        PanelScreenHopMotion(
            outgoingOffset: ScreenHopMetrics.outgoingOffset,
            incomingOffset: ScreenHopMetrics.incomingOffset,
            fadeOutDuration: ScreenHopMetrics.fadeOutDuration,
            incomingPauseDuration: ScreenHopMetrics.incomingPauseDuration,
            fadeInDuration: ScreenHopMetrics.fadeInDuration
        )
    }

    private var panel: NSPanel?
    private var hostingView: NotchHostingView<NotchPanelView>?
    private let appState: AppState

    nonisolated static func screenHopFrames(
        oldFrame: NSRect,
        newFrame: NSRect
    ) -> PanelScreenHopFrames {
        let motion = screenHopMotion()
        return PanelScreenHopFrames(
            outgoing: oldFrame.offsetBy(dx: 0, dy: motion.outgoingOffset),
            incoming: newFrame.offsetBy(dx: 0, dy: motion.incomingOffset)
        )
    }

    private static let collapsedWidthDidChangeNotification = Notification.Name("CodeIslandCollapsedWidthDidChange")
    private static let expandedWidthDidChangeNotification = Notification.Name("CodeIslandExpandedWidthDidChange")
    private static let memoryPressureNotification = Notification.Name("CodeIslandMemoryPressure")
    private nonisolated(unsafe) static var defaultsKVOContext = 0
    /// Extra horizontal width for `NotchPanelShape`'s 14pt top-shoulder extensions when expanded.
    private static let expandedShoulderSlack: CGFloat = 28
    /// Idle no-session bar widens by 80pt on hover to expose Mute/Settings/Quit controls.
    private static let idleHoverOverflowFallback: CGFloat = 80

    private struct LayoutSettingsSnapshot: Equatable {
        let displayChoice: String
        let notchHeightMode: String
        let customNotchHeight: Double
        let collapsedWidthScale: Int
        let expandedPanelWidth: CGFloat
        let maxVisibleSessions: Int
        let allowHorizontalDrag: Bool
        let panelHorizontalOffset: Double
        let avoidMenuBarIcons: Bool
        let showToolStatus: Bool
        let hideInFullscreen: Bool
        let hideWhenNoSession: Bool

        @MainActor
        static func current() -> LayoutSettingsSnapshot {
            let defaults = UserDefaults.standard
            let settings = SettingsManager.shared
            let showTool = defaults.object(forKey: SettingsKey.showToolStatus) == nil
                ? SettingsDefaults.showToolStatus
                : defaults.bool(forKey: SettingsKey.showToolStatus)
            return LayoutSettingsSnapshot(
                displayChoice: settings.displayChoice,
                notchHeightMode: settings.notchHeightMode.rawValue,
                customNotchHeight: settings.customNotchHeight,
                collapsedWidthScale: PanelLayoutMetrics.storedCollapsedWidthScale(defaults: defaults),
                expandedPanelWidth: PanelLayoutMetrics.storedExpandedPanelWidth(defaults: defaults),
                maxVisibleSessions: defaults.integer(forKey: SettingsKey.maxVisibleSessions),
                allowHorizontalDrag: settings.allowHorizontalDrag,
                panelHorizontalOffset: settings.panelHorizontalOffset,
                avoidMenuBarIcons: settings.avoidMenuBarIcons,
                showToolStatus: showTool,
                hideInFullscreen: settings.hideInFullscreen,
                hideWhenNoSession: settings.hideWhenNoSession
            )
        }
    }

    private var shouldExpandPanel: Bool {
        let settings = SettingsManager.shared
        let showBar = appState.hasSessions && !(settings.hideWhenNoSession && appState.activeSessionCount == 0)
        return showBar && appState.surface.isExpanded
    }

    private func actualCollapsedBarWidth(for screen: NSScreen) -> CGFloat {
        let maxW = PanelLayoutMetrics.maxAvailablePanelWidth(screenWidth: screen.frame.width)
        if let reported = reportedCollapsedOuterWidth, reported.isFinite, reported > 0 {
            return min(max(reported, PanelLayoutMetrics.minSafeCompactWidth), maxW)
        }
        let hasNotch = ScreenDetector.screenHasNotch(screen)
        let notchHeight = ScreenDetector.topBarHeight(for: screen)
        let notchW = ScreenDetector.notchWidth(for: screen)
        let mascotSize = min(27, notchHeight - 6)
        let scale = PanelLayoutMetrics.storedCollapsedWidthScale()
        let showToolStatus = UserDefaults.standard.object(forKey: SettingsKey.showToolStatus) == nil
            ? SettingsDefaults.showToolStatus
            : UserDefaults.standard.bool(forKey: SettingsKey.showToolStatus)
        return PanelLayoutMetrics.collapsedPanelWidth(
            notchW: notchW,
            mascotSize: mascotSize,
            collapsedWidthScale: scale,
            hasNotch: hasNotch,
            isIdle: appState.status == .idle,
            showToolStatus: showToolStatus,
            screenWidth: screen.frame.width,
            prehoverExtra: NotchHoverInteraction.prehoverWidthDelta
        )
    }

    private func panelSize(for screen: NSScreen) -> NSSize {
        panelSize(for: screen, expanded: isWindowExpanded)
    }

    private func panelSize(for screen: NSScreen, expanded: Bool) -> NSSize {
        let desiredH = PanelHeightMetrics.desiredHeight(
            maxVisibleSessions: UserDefaults.standard.integer(forKey: SettingsKey.maxVisibleSessions)
        )
        let collapsedH = ScreenDetector.topBarHeight(for: screen)
        let collapsedW = actualCollapsedBarWidth(for: screen)
        let effectiveNotchW = PanelLayoutMetrics.effectiveNotchWidth(
            notchW: ScreenDetector.notchWidth(for: screen),
            collapsedWidthScale: PanelLayoutMetrics.storedCollapsedWidthScale(),
            hasNotch: ScreenDetector.screenHasNotch(screen),
            screenWidth: screen.frame.width
        )
        let expandedContentW = PanelLayoutMetrics.expandedPanelWidth(
            preferredWidth: reportedExpandedWidth ?? PanelLayoutMetrics.storedExpandedPanelWidth(),
            effectiveNotchW: effectiveNotchW,
            screenWidth: screen.frame.width
        )
        let expandedWindowW = expandedContentW + Self.expandedShoulderSlack
        let idleHoverOverflow: CGFloat = (!appState.hasSessions && reportedCollapsedOuterWidth == nil)
            ? Self.idleHoverOverflowFallback
            : 0

        // Clamp expanded height to the screen's usable height (#304), and size
        // tightly around the collapsed bar when collapsed so RenderBox/WindowServer
        // allocate a compact backing surface instead of an always-620×900pt texture.
        let baseSize = PanelLayoutMetrics.panelWindowSize(
            isExpanded: expanded,
            collapsedWidth: collapsedW,
            expandedWidth: expandedWindowW,
            collapsedHeight: collapsedH,
            expandedHeight: desiredH,
            screenWidth: screen.frame.width,
            visibleHeight: screen.visibleFrame.height,
            collapsedHorizontalOverflow: idleHoverOverflow
        )
        // `PanelLayoutMetrics.panelWindowSize` caps width to `screenWidth - 40`, which
        // keeps content clear of screen edges; expand the transparent backing window up
        // to `screen.frame.width` so `NotchPanelShape`'s outer top shoulders (±14pt
        // expanded, ±3pt + prehover scale collapsed) never clip at max widths.
        let shoulderAllowance: CGFloat = expanded
            ? Self.expandedShoulderSlack
            : PanelLayoutMetrics.collapsedWindowHorizontalSlack
        let visualRequiredW = (expanded ? expandedContentW : collapsedW + idleHoverOverflow) + shoulderAllowance
        let finalW = min(screen.frame.width, max(baseSize.width, ceil(visualRequiredW)))
        return NSSize(width: finalW, height: baseSize.height)
    }

    private var panelSize: NSSize {
        panelSize(for: currentHostScreen())
    }

    private var visibilityTimer: Timer?
    private var autoScreenPoller: Timer?
    private var fullscreenPoller: Timer?
    private var isSessionObservationArmed = false
    private var fullscreenHide = PanelFullscreenHide()
    private var settingsObservers: [NSObjectProtocol] = []
    private var workspaceObservers: [NSObjectProtocol] = []
    private var globalClickMonitor: Any?
    private var lastChosenScreenSignature = ""
    private var isAnimatingScreenHop = false
    private var dragStartMouseX: CGFloat?
    private var dragStartPanelX: CGFloat?
    private var isDraggingPanel = false
    private var localDragMonitor: Any?
    private var lastLayoutSettings: LayoutSettingsSnapshot?
    private var isWindowExpanded = false
    private var needsRecycleAfterCollapse = false
    private var collapseRecycleTask: Task<Void, Never>?
    private var collapsedShrinkTask: Task<Void, Never>?
    private var postRecycleReliefTask: Task<Void, Never>?
    private var reportedCollapsedOuterWidth: CGFloat?
    private var reportedExpandedWidth: CGFloat?
    private var isObservingDefaultsKVO = false
    private var pendingLayoutDefaultsUpdate = false
    private var lastObservedHasSessions = false
    private var lastObservedIsIdle = true
    private var frontmostAppPID: pid_t?
    private var isScreenLockedOrAsleep = false
    private var cachedAvoidanceShift: (screenSignature: String, widthBucket: Int, shift: CGFloat)?
    private var memoryPressureSource: DispatchSourceMemoryPressure?

    init(appState: AppState) {
        self.appState = appState
        super.init()
    }

    /// Watch `sessions` / `surface` for changes that affect panel visibility.
    ///
    /// `withObservationTracking` is one-shot, so it has to be re-armed. Doing
    /// that from a 500 ms polling loop meant a permanent timer wakeup on a Mac
    /// where nothing was happening (#299) — and it bought nothing, because the
    /// loop never *detected* anything: `onChange` already fires the instant a
    /// tracked property is written. Re-arm from `onChange` instead, so an idle
    /// app schedules no work at all.
    ///
    /// Re-arming happens in the same main-actor turn as `updateVisibility()`,
    /// with no await between them, so no mutation can slip through the window
    /// where tracking is momentarily disarmed.
    private func armSessionObservation() {
        guard !isSessionObservationArmed else { return }
        isSessionObservationArmed = true
        withObservationTracking {
            _ = appState.sessions
            _ = appState.surface
        } onChange: { [weak self] in
            Task { @MainActor in
                guard let self else { return }
                self.isSessionObservationArmed = false
                self.syncPanelExpansionState()
                self.updateVisibility()
                self.armSessionObservation()
            }
        }
    }

    /// Synchronizes `NSPanel` window dimensions with `appState.surface`:
    /// - Expanding resizes immediately so zero frames clip.
    /// - Collapsing keeps expanded dimensions through the close spring + grace period
    ///   (~1.8s) so rapid re-hover is instant, then shrinks and recycles `NotchHostingView`.
    private func syncPanelExpansionState() {
        let wantExpanded = shouldExpandPanel
        let currentHasSessions = appState.hasSessions
        let currentIsIdle = appState.status == .idle
        let fallbackCollapsedChanged = !isWindowExpanded
            && reportedCollapsedOuterWidth == nil
            && (currentHasSessions != lastObservedHasSessions || currentIsIdle != lastObservedIsIdle)
        lastObservedHasSessions = currentHasSessions
        lastObservedIsIdle = currentIsIdle

        if wantExpanded {
            collapseRecycleTask?.cancel()
            collapseRecycleTask = nil
            collapsedShrinkTask?.cancel()
            collapsedShrinkTask = nil
            postRecycleReliefTask?.cancel()
            postRecycleReliefTask = nil
            needsRecycleAfterCollapse = true
            if !isWindowExpanded {
                isWindowExpanded = true
                updatePosition(useCurrentScreen: true)
            }
            return
        }

        if isWindowExpanded {
            if collapseRecycleTask == nil {
                scheduleCollapseRecycle()
            }
        } else if fallbackCollapsedChanged {
            updatePosition(useCurrentScreen: true)
        }
    }

    private func scheduleCollapseRecycle() {
        collapseRecycleTask?.cancel()
        let settleDelay = max(1.8, CollapsiblePanelContent<EmptyView>.closingDuration + 1.2)
        collapseRecycleTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(settleDelay))
            guard let self, !Task.isCancelled else { return }
            while !Task.isCancelled {
                guard !self.shouldExpandPanel else {
                    self.collapseRecycleTask = nil
                    return
                }
                // Wait while pointer is over the island or dragging so hover/prehover
                // @State in NotchPanelView is never disrupted mid-interaction.
                if self.isUserOnIsland || self.isDraggingPanel || self.isAnimatingScreenHop {
                    try? await Task.sleep(for: .seconds(1.0))
                    continue
                }
                self.collapseRecycleTask = nil
                self.performCollapsedShrinkAndRecycle()
                return
            }
        }
    }

    private func performCollapsedShrinkAndRecycle() {
        guard let panel else { return }
        collapsedShrinkTask?.cancel()
        collapsedShrinkTask = nil
        isWindowExpanded = false
        needsRecycleAfterCollapse = false

        let screen = currentHostScreen()
        let compactFrame = panelFrame(for: screen)
        let freshHost = makeHostingView(for: screen)
        replacePanelContent(in: panel, with: freshHost, frame: compactFrame)

        NotificationCenter.default.post(name: .codeIslandReleaseTransientMemory, object: nil)
        malloc_zone_pressure_relief(nil, 0)
        // Follow up after the replaced hosting view's CATransaction and
        // autorelease pool finish draining so newly-empty malloc pages return
        // to the OS promptly.
        postRecycleReliefTask?.cancel()
        postRecycleReliefTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(450))
            guard let self, !Task.isCancelled else { return }
            self.postRecycleReliefTask = nil
            guard !self.isWindowExpanded else { return }
            malloc_zone_pressure_relief(nil, 0)
        }
    }

    func showPanel() {
        frontmostAppPID = NSWorkspace.shared.frontmostApplication?.processIdentifier
        isWindowExpanded = shouldExpandPanel
        needsRecycleAfterCollapse = isWindowExpanded
        lastObservedHasSessions = appState.hasSessions
        lastObservedIsIdle = appState.status == .idle

        let screen = chosenScreen()
        let size = panelSize(for: screen)
        let contentView = makeHostingView(for: screen)
        let container = makeContentContainer(hosting: contentView, size: size)
        self.hostingView = contentView

        let panel = KeyablePanel(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.isFloatingPanel = true
        panel.acceptsMouseMovedEvents = true
        panel.contentMinSize = NSSize(width: 40, height: 15)
        panel.contentMaxSize = NSSize(width: 10_000, height: 10_000)
        panel.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.mainMenuWindow)) + 2)
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = false
        panel.isMovableByWindowBackground = false
        panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        panel.sharingType = .readOnly
        panel.contentView = container
        panel.delegate = self

        self.panel = panel
        self.lastChosenScreenSignature = ScreenDetector.signature(for: screen)
        // A follow-up for the card under the pointer would remind someone who
        // is already reading it. The island's own hover says whether the
        // pointer is on the card (`pointerOverIsland`); the window frame —
        // mostly transparent, and as large as the card ever gets — only
        // backs that up against a hover flag a rebuilt view left behind.
        appState.followUps.isPointerOverPanel = { [weak self] in
            guard let panel = self?.panel, panel.isVisible else { return false }
            return panel.frame.contains(NSEvent.mouseLocation)
        }

        setupHorizontalDragMonitor()
        updatePosition(useCurrentScreen: true)
        panel.orderFrontRegardless()
        MascotAnimationGate.shared.setPanelVisible(true)

        // Collapsed width sync posted by NotchPanelView whenever collapsed bar content changes
        settingsObservers.append(NotificationCenter.default.addObserver(
            forName: Self.collapsedWidthDidChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] note in
            guard let width = note.userInfo?["width"] as? CGFloat, width.isFinite, width > 0 else { return }
            Task { @MainActor [weak self] in
                guard let self else { return }
                let previousWidth = self.reportedCollapsedOuterWidth
                let changed = previousWidth.map { abs($0 - width) > 0.5 } ?? true
                guard changed else { return }
                self.reportedCollapsedOuterWidth = width

                // Keep menu-bar avoidance shift anchored while pointer is on the island
                // so prehover / idle-hover widening never jumps the bar out from under the cursor.
                if !self.isPointerAnchoredOnIsland {
                    self.cachedAvoidanceShift = nil
                }

                guard !self.isWindowExpanded else { return }
                if let previousWidth, width < previousWidth - 0.5 {
                    // Defer window shrink briefly (~0.25s) so SwiftUI's unhover/collapse
                    // animation (e.g. IdleIndicatorBar buttons) finishes without clipping.
                    self.collapsedShrinkTask?.cancel()
                    self.collapsedShrinkTask = Task { @MainActor [weak self] in
                        try? await Task.sleep(for: .milliseconds(250))
                        guard let self, !Task.isCancelled, !self.isWindowExpanded else { return }
                        self.collapsedShrinkTask = nil
                        if !self.isPointerAnchoredOnIsland {
                            self.cachedAvoidanceShift = nil
                        }
                        self.updatePosition(useCurrentScreen: true)
                    }
                } else {
                    self.collapsedShrinkTask?.cancel()
                    self.collapsedShrinkTask = nil
                    self.updatePosition(useCurrentScreen: true)
                }
            }
        })

        // Expanded width sync posted by NotchPanelView whenever expandedPanelWidth changes
        settingsObservers.append(NotificationCenter.default.addObserver(
            forName: Self.expandedWidthDidChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] note in
            guard let width = note.userInfo?["width"] as? CGFloat, width.isFinite, width > 0 else { return }
            MainActor.assumeIsolated {
                guard let self else { return }
                let changed = self.reportedExpandedWidth.map { abs($0 - width) > 0.5 } ?? true
                guard changed else { return }
                self.reportedExpandedWidth = width
                if self.isWindowExpanded {
                    self.updatePosition(useCurrentScreen: true)
                }
            }
        })

        // Screen change observer
        settingsObservers.append(NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                self.cachedAvoidanceShift = nil
                self.reportedCollapsedOuterWidth = nil
                self.reportedExpandedWidth = nil
                self.refreshCurrentScreen(forceRebuild: true)
                self.configureAutoScreenPolling()
                // macOS may not have finished updating NSScreen.screens when the notification fires.
                // Rebuild again after a short delay to pick up the final screen configuration.
                try? await Task.sleep(nanoseconds: 500_000_000)
                self.cachedAvoidanceShift = nil
                self.refreshCurrentScreen(forceRebuild: true)
                // A pinned display that went away leaves the island to Auto
                // until it is back.
                self.configureAutoScreenPolling()
            }
        })

        // Active space change — check fullscreen off-main
        workspaceObservers.append(NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.activeSpaceDidChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                guard let self = self else { return }
                self.cachedAvoidanceShift = nil
                self.refreshCurrentScreenAsync()
                self.checkActiveSpaceFullscreenAsync()
            }
        })

        // Frontmost app change (capture PID directly from notification to avoid LaunchServices XPC)
        workspaceObservers.append(NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] note in
            let pid = (note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.processIdentifier
            Task { @MainActor in
                guard let self = self else { return }
                if let pid { self.frontmostAppPID = pid }
                self.cachedAvoidanceShift = nil
                self.refreshCurrentScreenAsync()
                if SettingsManager.shared.hideInFullscreen,
                   let pid,
                   pid != ProcessInfo.processInfo.processIdentifier {
                    self.checkActiveSpaceFullscreenAsync(explicitPID: pid)
                } else if !self.fullscreenHide.isLatched {
                    self.updateVisibility()
                }
            }
        })

        // Pause multi-display polling while asleep or screen-locked
        let sleepNotifications: [Notification.Name] = [
            NSWorkspace.willSleepNotification,
            NSWorkspace.screensDidSleepNotification,
            NSWorkspace.sessionDidResignActiveNotification,
        ]
        for name in sleepNotifications {
            workspaceObservers.append(NSWorkspace.shared.notificationCenter.addObserver(
                forName: name, object: nil, queue: .main
            ) { [weak self] _ in
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    self.isScreenLockedOrAsleep = true
                    self.configureAutoScreenPolling()
                }
            })
        }
        let wakeNotifications: [Notification.Name] = [
            NSWorkspace.didWakeNotification,
            NSWorkspace.screensDidWakeNotification,
            NSWorkspace.sessionDidBecomeActiveNotification,
        ]
        for name in wakeNotifications {
            workspaceObservers.append(NSWorkspace.shared.notificationCenter.addObserver(
                forName: name, object: nil, queue: .main
            ) { [weak self] _ in
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    self.isScreenLockedOrAsleep = false
                    self.configureAutoScreenPolling()
                }
            })
        }
        let distributed = DistributedNotificationCenter.default()
        for name in ["com.apple.screenIsLocked", "com.apple.screenIsUnlocked"] {
            distributed.addObserver(
                self,
                selector: #selector(handleDistributedLockNotification(_:)),
                name: Notification.Name(name),
                object: nil,
                suspensionBehavior: .deliverImmediately
            )
        }

        // Observe session changes via @Observable tracking
        armSessionObservation()

        // Observe layout/visibility settings changes (strictly filtered)
        observeSettingsChanges()
        configureAutoScreenPolling()
        setupMemoryPressureMonitoring()

        // Global click monitor: close panel + repost click when clicking outside
        globalClickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] event in
            Task { @MainActor in
                guard let self = self, self.appState.surface.isExpanded else { return }
                // Don't close during approval/question
                switch self.appState.surface {
                case .approvalCard, .questionCard: return
                default: break
                }
                // Don't collapse if click is within the panel frame (event leaked on external display)
                if let panelFrame = self.panel?.frame {
                    let clickLocation = NSEvent.mouseLocation
                    if panelFrame.contains(clickLocation) { return }
                }
                withAnimation(NotchAnimation.close) {
                    self.appState.surface = .collapsed
                    self.appState.cancelCompletionQueue()
                }
            }
        }
    }

    private func makeHostingView(for screen: NSScreen) -> NotchHostingView<NotchPanelView> {
        let hasNotch = ScreenDetector.screenHasNotch(screen)
        let notchHeight = ScreenDetector.topBarHeight(for: screen)
        let notchW = ScreenDetector.notchWidth(for: screen)

        let rootView = NotchPanelView(
            appState: appState,
            hasNotch: hasNotch,
            notchHeight: notchHeight,
            notchW: notchW,
            screenWidth: screen.frame.width
        )
        let contentView = NotchHostingView(rootView: rootView)
        contentView.sizingOptions = []
        contentView.translatesAutoresizingMaskIntoConstraints = true
        return contentView
    }

    private func makeContentContainer(
        hosting hostingView: NotchHostingView<NotchPanelView>,
        size: NSSize
    ) -> PanelContentContainerView {
        let container = PanelContentContainerView(frame: NSRect(origin: .zero, size: size))
        container.autoresizesSubviews = true
        hostingView.frame = container.bounds
        hostingView.autoresizingMask = [.width, .height]
        container.addSubview(hostingView)
        return container
    }

    /// Atomically swaps in a new hosting view and updates `panel.frame`:
    /// 1. Detaches the old hosting view first so it releases its RenderBox
    ///    Metal SharedSurface pool / AttributeGraph / CABackingStores without
    ///    a throwaway layout pass at the new size.
    /// 2. Resizes `panel` while hosting a lightweight empty container.
    /// 3. Installs the fresh container + hosting view already sized to `frame.size`
    ///    so the new `NSHostingView` never mounts at stale expanded dimensions.
    private func replacePanelContent(
        in panel: NSPanel,
        with newHostingView: NotchHostingView<NotchPanelView>,
        frame: NSRect
    ) {
        let container = makeContentContainer(hosting: newHostingView, size: frame.size)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        self.hostingView = nil
        panel.contentView = PanelContentContainerView(frame: NSRect(origin: .zero, size: frame.size))
        panel.setFrame(frame, display: false)
        self.hostingView = newHostingView
        panel.contentView = container
        panel.displayIfNeeded()
        CATransaction.commit()
    }

    /// Rebuild the SwiftUI view when the target screen changes
    /// (notchHeight, notchWidth, hasNotch may be different)
    private func rebuildForCurrentScreen(_ screen: NSScreen) {
        guard let panel = panel else { return }
        collapsedShrinkTask?.cancel()
        collapsedShrinkTask = nil
        cachedAvoidanceShift = nil
        reportedExpandedWidth = nil
        let targetFrame = panelFrame(for: screen)
        let contentView = makeHostingView(for: screen)
        lastChosenScreenSignature = ScreenDetector.signature(for: screen)
        replacePanelContent(in: panel, with: contentView, frame: targetFrame)
    }

    private func refreshCurrentScreen(forceRebuild: Bool = false) {
        if isAnimatingScreenHop { return }

        let screen = chosenScreen()
        let signature = ScreenDetector.signature(for: screen)

        if forceRebuild {
            rebuildForCurrentScreen(screen)
            return
        }

        // Not out from under the user: a move rebuilds the island, and one
        // while they point at it or type into it took their half-typed answer
        // and their place with it. It follows at the next check once they've
        // left it (the poll, the next app switch or Space change).
        if signature != lastChosenScreenSignature, !isUserOnIsland {
            animateScreenHop(to: screen, signature: signature)
        }
    }

    /// Off-main screen detection for multi-display Auto mode so SkyLight
    /// `CGWindowListCopyWindowInfo` never blocks the Main Thread.
    private func refreshCurrentScreenAsync() {
        if isAnimatingScreenHop { return }

        let screens = NSScreen.screens
        guard !screens.isEmpty else { return }

        // Single display or pinned display: pure in-memory resolution, zero XPC.
        if screens.count == 1 || isPinnedToConnectedDisplay {
            refreshCurrentScreen()
            return
        }

        let mainScreen = NSScreen.main
        let candidates = screens.map { screen in
            ScreenDetector.Candidate(
                frame: screen.frame,
                hasNotch: ScreenDetector.screenHasNotch(screen),
                isMain: mainScreen == screen
            )
        }
        let signatures = screens.map(ScreenDetector.signature(for:))
        let pid = frontmostAppPID

        ScreenDetector.resolveAutoPreferredIndexAsync(candidates: candidates, preferredPID: pid) { [weak self] index in
            let targetSignature = index.flatMap { $0 < signatures.count ? signatures[$0] : nil }
            Task { @MainActor [weak self] in
                guard let self, !self.isAnimatingScreenHop else { return }
                guard let targetSignature, targetSignature != self.lastChosenScreenSignature else { return }
                guard !self.isUserOnIsland else { return }
                guard let screen = NSScreen.screens.first(where: { ScreenDetector.signature(for: $0) == targetSignature }) else {
                    return
                }
                self.animateScreenHop(to: screen, signature: targetSignature)
            }
        }
    }

    private func animateScreenHop(to screen: NSScreen, signature: String) {
        guard let panel = panel else {
            rebuildForCurrentScreen(screen)
            return
        }

        if !panel.isVisible || NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            rebuildForCurrentScreen(screen)
            panel.alphaValue = 1
            return
        }

        isAnimatingScreenHop = true
        collapsedShrinkTask?.cancel()
        collapsedShrinkTask = nil
        reportedCollapsedOuterWidth = nil
        reportedExpandedWidth = nil
        cachedAvoidanceShift = nil
        let oldFrame = panel.frame
        let newFrame = panelFrame(for: screen)
        let motion = Self.screenHopMotion()
        let frames = Self.screenHopFrames(oldFrame: oldFrame, newFrame: newFrame)
        let targetSignature = signature

        NSAnimationContext.runAnimationGroup { context in
            context.duration = motion.fadeOutDuration
            context.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            panel.animator().alphaValue = 0
            panel.animator().setFrame(frames.outgoing, display: true)
        } completionHandler: { [weak self] in
            Task { @MainActor [weak self] in
                guard let self = self else { return }
                guard let panel = self.panel else {
                    self.isAnimatingScreenHop = false
                    return
                }

                let targetScreen = NSScreen.screens.first {
                    ScreenDetector.signature(for: $0) == targetSignature
                } ?? self.chosenScreen()

                self.rebuildForCurrentScreen(targetScreen)
                panel.alphaValue = 0
                panel.setFrame(frames.incoming, display: true)

                Task { @MainActor [weak self] in
                    try? await Task.sleep(nanoseconds: UInt64(motion.incomingPauseDuration * 1_000_000_000))
                    guard let self = self else { return }
                    guard let panel = self.panel else {
                        self.isAnimatingScreenHop = false
                        return
                    }

                    NSAnimationContext.runAnimationGroup { context in
                        context.duration = motion.fadeInDuration
                        context.timingFunction = CAMediaTimingFunction(controlPoints: 0.16, 1.0, 0.3, 1.0)
                        panel.animator().alphaValue = 1
                        panel.animator().setFrame(newFrame, display: true)
                    } completionHandler: { [weak self] in
                        Task { @MainActor [weak self] in
                            guard let self else { return }
                            self.lastChosenScreenSignature = targetSignature
                            self.isAnimatingScreenHop = false
                            // Apply any width/expansion changes received while the hop ran.
                            self.syncPanelExpansionState()
                            self.updatePosition(useCurrentScreen: true)
                        }
                    }
                }
            }
        }
    }

    private func observeSettingsChanges() {
        lastLayoutSettings = LayoutSettingsSnapshot.current()
        let observer = NotificationCenter.default.addObserver(
            forName: UserDefaults.didChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.scheduleLayoutDefaultsUpdate()
            }
        }
        settingsObservers.append(observer)

        // KVO on UserDefaults.standard catches external `defaults write` changes
        // cross-process immediately (even when `UserDefaults.didChangeNotification`
        // does not fire), keeping both expanded and collapsed widths centered in lockstep.
        let defaults = UserDefaults.standard
        defaults.addObserver(
            self,
            forKeyPath: PanelLayoutMetrics.expandedPanelWidthKey,
            options: [.new],
            context: &Self.defaultsKVOContext
        )
        defaults.addObserver(
            self,
            forKeyPath: PanelLayoutMetrics.collapsedWidthScaleKey,
            options: [.new],
            context: &Self.defaultsKVOContext
        )
        isObservingDefaultsKVO = true
    }

    override nonisolated func observeValue(
        forKeyPath keyPath: String?,
        of object: Any?,
        change: [NSKeyValueChangeKey: Any]?,
        context: UnsafeMutableRawPointer?
    ) {
        guard context == &Self.defaultsKVOContext else {
            super.observeValue(forKeyPath: keyPath, of: object, change: change, context: context)
            return
        }
        if Thread.isMainThread {
            MainActor.assumeIsolated {
                self.scheduleLayoutDefaultsUpdate()
            }
        } else {
            DispatchQueue.main.async { [weak self] in
                self?.scheduleLayoutDefaultsUpdate()
            }
        }
    }

    /// Coalesces rapid `UserDefaults.didChangeNotification` + KVO callbacks
    /// (e.g. continuous slider drags) into at most one layout pass per run-loop turn.
    private func scheduleLayoutDefaultsUpdate() {
        guard !pendingLayoutDefaultsUpdate else { return }
        pendingLayoutDefaultsUpdate = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.pendingLayoutDefaultsUpdate = false
            self.handleLayoutDefaultsDidChange()
        }
    }

    private func handleLayoutDefaultsDidChange() {
        let previous = lastLayoutSettings
        let current = LayoutSettingsSnapshot.current()
        // Ignore unrelated UserDefaults writes completely — never run
        // CGWindowListCopyWindowInfo or panel.setFrame on noise.
        guard current != previous else { return }
        lastLayoutSettings = current

        guard let previous else { return }
        if current.displayChoice != previous.displayChoice {
            cachedAvoidanceShift = nil
            reportedCollapsedOuterWidth = nil
            reportedExpandedWidth = nil
            refreshCurrentScreen(forceRebuild: true)
            configureAutoScreenPolling()
            return
        }
        if current.notchHeightMode != previous.notchHeightMode
            || abs(current.customNotchHeight - previous.customNotchHeight) > 0.001 {
            cachedAvoidanceShift = nil
            reportedCollapsedOuterWidth = nil
            reportedExpandedWidth = nil
            refreshCurrentScreen(forceRebuild: true)
            return
        }

        let visibilityChanged = current.hideInFullscreen != previous.hideInFullscreen
            || current.hideWhenNoSession != previous.hideWhenNoSession
        let collapsedWidthChanged = current.collapsedWidthScale != previous.collapsedWidthScale
        let expandedWidthChanged = abs(current.expandedPanelWidth - previous.expandedPanelWidth) > 0.001
        let maxSessionsChanged = current.maxVisibleSessions != previous.maxVisibleSessions
        let positionPrefsChanged = current.allowHorizontalDrag != previous.allowHorizontalDrag
            || abs(current.panelHorizontalOffset - previous.panelHorizontalOffset) > 0.001
            || current.avoidMenuBarIcons != previous.avoidMenuBarIcons
            || current.showToolStatus != previous.showToolStatus

        if visibilityChanged {
            syncPanelExpansionState()
            updateVisibility()
        }

        if collapsedWidthChanged {
            // Clear stale reported width until NotchPanelView posts the new one
            reportedCollapsedOuterWidth = nil
        }
        if expandedWidthChanged {
            reportedExpandedWidth = nil
        }

        // Only collapsed-bar width / alignment prefs affect menu-bar icon avoidance.
        if collapsedWidthChanged || positionPrefsChanged {
            cachedAvoidanceShift = nil
        }

        let affectsCurrentFrame = positionPrefsChanged
            || (isWindowExpanded ? (expandedWidthChanged || maxSessionsChanged || collapsedWidthChanged) : collapsedWidthChanged)
        if affectsCurrentFrame {
            updatePosition(useCurrentScreen: true)
        }
    }

    private func setupMemoryPressureMonitoring() {
        let source = DispatchSource.makeMemoryPressureSource(eventMask: [.warning, .critical], queue: .main)
        source.setEventHandler { [weak self] in
            MainActor.assumeIsolated {
                NotificationCenter.default.post(name: Self.memoryPressureNotification, object: nil)
                NotificationCenter.default.post(name: .codeIslandReleaseTransientMemory, object: nil)
                if let self, !self.shouldExpandPanel, !self.isUserOnIsland,
                   !self.isDraggingPanel, !self.isAnimatingScreenHop,
                   (self.isWindowExpanded || self.needsRecycleAfterCollapse) {
                    self.collapseRecycleTask?.cancel()
                    self.collapseRecycleTask = nil
                    self.performCollapsedShrinkAndRecycle()
                } else {
                    malloc_zone_pressure_relief(nil, 0)
                }
            }
        }
        source.resume()
        memoryPressureSource = source
    }

    private func configureAutoScreenPolling() {
        autoScreenPoller?.invalidate()
        autoScreenPoller = nil

        // Skip polling completely on single-display Macs, pinned displays, or while locked/asleep.
        guard NSScreen.screens.count > 1 else { return }
        guard !isPinnedToConnectedDisplay else { return }
        guard !isScreenLockedOrAsleep else { return }

        // Screen-parameter / Space-change / frontmost-app notifications already cover the
        // common cases. This poller is a fallback for the rare path where a window is
        // dragged to another display without switching focus — runs off the Main Thread
        // via ScreenDetector.resolveAutoPreferredIndexAsync (#92).
        autoScreenPoller = Timer.scheduledTimer(withTimeInterval: 5.0, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.refreshCurrentScreenAsync()
            }
        }
    }

    private func currentHostScreen() -> NSScreen {
        if !lastChosenScreenSignature.isEmpty,
           let match = NSScreen.screens.first(where: { ScreenDetector.signature(for: $0) == lastChosenScreenSignature }) {
            return match
        }
        return chosenScreen()
    }

    private func updatePosition(useCurrentScreen: Bool = false) {
        guard !isDraggingPanel, !isAnimatingScreenHop, let panel = panel else { return }
        let screen = useCurrentScreen ? currentHostScreen() : chosenScreen()
        // Another display than the one the view was built for is a display
        // change, which rebuilds the view for that display's notch.
        guard ScreenDetector.signature(for: screen) == lastChosenScreenSignature else {
            refreshCurrentScreen()
            return
        }
        let target = panelFrame(for: screen)
        let current = panel.frame
        let sameFrame = abs(current.origin.x - target.origin.x) < 0.5
            && abs(current.origin.y - target.origin.y) < 0.5
            && abs(current.size.width - target.size.width) < 0.5
            && abs(current.size.height - target.size.height) < 0.5
        guard !sameFrame else { return }
        panel.setFrame(target, display: true)
    }

    private func panelFrame(for screen: NSScreen) -> NSRect {
        let size = panelSize(for: screen)
        let screenFrame = screen.frame
        let centeredX = centeredX(for: size, screen: screen)
        let dragOffset = SettingsManager.shared.allowHorizontalDrag
            ? CGFloat(SettingsManager.shared.panelHorizontalOffset)
            : 0
        var desiredX = centeredX + dragOffset

        // #219: on external screens the simulated notch can land on third-party
        // status items (Bartender & co.) — slide it into the nearest clear gap
        // using the ACTUAL collapsed bar width (never 620pt or expanded width!),
        // and preserve that center while hovering or expanding so the island never jumps.
        if SettingsManager.shared.avoidMenuBarIcons,
           dragOffset == 0,
           !ScreenDetector.screenHasNotch(screen) {
            let actualCollapsedW = actualCollapsedBarWidth(for: screen)
            let sig = ScreenDetector.signature(for: screen)
            let bucket = Int((actualCollapsedW / 2).rounded())
            let shift: CGFloat
            if let cached = cachedAvoidanceShift,
               cached.screenSignature == sig,
               (cached.widthBucket == bucket || isPointerAnchoredOnIsland) {
                shift = cached.shift
            } else {
                let occupied = MenuBarIconAvoidance.occupiedMenuBarRanges(on: screen)
                let preferredCollapsedX = screenFrame.midX - actualCollapsedW / 2
                let resolvedCollapsedX = MenuBarIconAvoidance.resolvedX(
                    preferredX: preferredCollapsedX,
                    panelWidth: actualCollapsedW,
                    occupied: occupied,
                    screenMinX: screenFrame.minX,
                    screenMaxX: screenFrame.maxX,
                    maxShift: screenFrame.width * MenuBarIconAvoidance.maxShiftFraction
                )
                shift = resolvedCollapsedX - preferredCollapsedX
                cachedAvoidanceShift = (sig, bucket, shift)
            }
            desiredX = centeredX + shift
        }

        let x = clampedX(desiredX, panelWidth: size.width, on: screen)
        let y = screenFrame.maxY - size.height
        return NSRect(x: x, y: y, width: size.width, height: size.height)
    }

    /// True whenever the pointer is on the island (hovering, prehovering, or inside its
    /// visible frame). Used to keep menu-bar avoidance anchored during hover transitions.
    private var isPointerAnchoredOnIsland: Bool {
        if isUserOnIsland { return true }
        guard let panel, panel.isVisible else { return false }
        return panel.frame.contains(NSEvent.mouseLocation)
    }

    private func centeredX(for size: NSSize, screen: NSScreen) -> CGFloat {
        screen.frame.midX - size.width / 2
    }

    private func clampedX(_ desiredX: CGFloat, panelWidth: CGFloat, on screen: NSScreen) -> CGFloat {
        min(max(desiredX, screen.frame.minX), screen.frame.maxX - panelWidth)
    }

    private func setupHorizontalDragMonitor() {
        let dragThreshold: CGFloat = 5

        localDragMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .leftMouseDragged, .leftMouseUp]) { [weak self] event in
            guard let self, let panel = self.panel,
                  SettingsManager.shared.allowHorizontalDrag else { return event }

            switch event.type {
            case .leftMouseDown:
                if event.window === panel {
                    self.dragStartMouseX = NSEvent.mouseLocation.x
                    self.dragStartPanelX = panel.frame.origin.x
                    self.isDraggingPanel = false
                }
            case .leftMouseDragged:
                if let startMouseX = self.dragStartMouseX,
                   let startPanelX = self.dragStartPanelX {
                    let deltaX = NSEvent.mouseLocation.x - startMouseX
                    // Only start moving after exceeding threshold
                    if !self.isDraggingPanel {
                        guard abs(deltaX) > dragThreshold else { return event }
                        self.isDraggingPanel = true
                    }
                    let screen = self.currentHostScreen()
                    let size = panel.frame.size
                    let newX = self.clampedX(startPanelX + deltaX, panelWidth: size.width, on: screen)
                    let fixedY = screen.frame.maxY - size.height
                    panel.setFrameOrigin(NSPoint(x: newX, y: fixedY))
                }
            case .leftMouseUp:
                if self.isDraggingPanel, let panel = self.panel {
                    let screen = self.currentHostScreen()
                    let size = panel.frame.size
                    let offset = panel.frame.origin.x - self.centeredX(for: size, screen: screen)
                    SettingsManager.shared.panelHorizontalOffset = Double(offset)
                }
                self.dragStartMouseX = nil
                self.dragStartPanelX = nil
                self.isDraggingPanel = false
            default:
                break
            }
            return event
        }
    }

    /// Choose which screen to display on based on displayChoice setting
    private func chosenScreen() -> NSScreen {
        let screens = NSScreen.screens
        let uuids = screens.map(ScreenDetector.displayUUID(for:))
        let choice = SettingsManager.shared.displayChoice

        // A pin saved as a screen index takes its display's UUID the first
        // time it resolves; the display it names doesn't change.
        if let migrated = DisplayChoice.migrated(choice, displayUUIDs: uuids) {
            SettingsManager.shared.displayChoice = migrated
            lastLayoutSettings = LayoutSettingsSnapshot.current()
        }
        if case .pinned(let index) = DisplayChoice.resolve(choice, displayUUIDs: uuids) {
            return screens[index]
        }

        // Auto — prefer the active work screen, then notch, then main. A
        // pinned display that isn't connected gets the same, and its pin
        // stays for when it comes back.
        return ScreenDetector.preferredScreen
    }

    /// Whether the island stays on a pinned display, connected now; Auto
    /// (and a missing pin) follows the window in front.
    private var isPinnedToConnectedDisplay: Bool {
        let uuids = NSScreen.screens.map(ScreenDetector.displayUUID(for:))
        if case .pinned = DisplayChoice.resolve(SettingsManager.shared.displayChoice, displayUUIDs: uuids) {
            return true
        }
        return false
    }

    /// Poll every 1.5s while in fullscreen (off-main); stop when fullscreen ends
    private func startFullscreenExitPoller() {
        fullscreenPoller?.invalidate()
        fullscreenPoller = Timer.scheduledTimer(withTimeInterval: 1.5, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.checkActiveSpaceFullscreenAsync(isExitPoll: true)
            }
        }
    }

    private func checkActiveSpaceFullscreenAsync(isExitPoll: Bool = false, explicitPID: pid_t? = nil) {
        let livePID = explicitPID ?? NSWorkspace.shared.frontmostApplication?.processIdentifier
        if let livePID {
            frontmostAppPID = livePID
        }
        guard let pid = livePID ?? frontmostAppPID,
              let primaryMaxY = NSScreen.screens.first?.frame.maxY else {
            if isExitPoll {
                fullscreenHide.unlatch()
                updateVisibility()
                fullscreenPoller?.invalidate()
                fullscreenPoller = nil
            }
            return
        }
        let targetFrame = currentHostScreen().frame
        ScreenDetector.isFullscreenAsync(
            frontmostPID: pid,
            onScreenFrame: targetFrame,
            primaryScreenMaxY: primaryMaxY
        ) { [weak self] isFullscreen in
            Task { @MainActor [weak self] in
                guard let self else { return }
                if isFullscreen {
                    if !self.fullscreenHide.isLatched {
                        self.fullscreenHide.latch()
                        self.updateVisibility()
                        self.startFullscreenExitPoller()
                    }
                } else {
                    if self.fullscreenHide.isLatched {
                        self.fullscreenHide.unlatch()
                        self.fullscreenPoller?.invalidate()
                        self.fullscreenPoller = nil
                    }
                    self.updateVisibility()
                }
            }
        }
    }

    /// Update panel visibility based on settings
    private func updateVisibility() {
        guard let panel = panel else { return }
        let settings = SettingsManager.shared
        // A shortcut's reveal lasts while the island stays open.
        if !appState.surface.isExpanded { fullscreenHide.islandCollapsed() }
        if fullscreenHide.hidesIsland(hideInFullscreen: settings.hideInFullscreen) {
            panel.orderOut(nil)
            MascotAnimationGate.shared.setPanelVisible(false)
            return
        }

        if settings.hideWhenNoSession && appState.activeSessionCount == 0 {
            panel.orderOut(nil)
            MascotAnimationGate.shared.setPanelVisible(false)
            return
        }

        if !panel.isVisible {
            panel.orderFrontRegardless()
        }
        MascotAnimationGate.shared.setPanelVisible(true)
        MascotAnimationGate.shared.setIdleSettled(isIslandSettled())
    }

    /// Collapsed island with nothing running — the state a Mac spends most of
    /// its day in, and the one where a live mascot timeline costs real CPU for
    /// motion nobody is looking at (#299). Any expanded surface, or any session
    /// that is not idle, keeps the mascot animating.
    private func isIslandSettled() -> Bool {
        guard !appState.surface.isExpanded else { return false }
        return appState.sessions.values.allSatisfy { $0.status == .idle }
    }

    @objc private nonisolated func handleDistributedLockNotification(_ note: Notification) {
        let locked = note.name.rawValue == "com.apple.screenIsLocked"
        Task { @MainActor [weak self] in
            guard let self else { return }
            self.isScreenLockedOrAsleep = locked
            self.configureAutoScreenPolling()
        }
    }

    // MARK: - Shortcuts

    /// Whether the island is up on a screen, whichever display it is on: a
    /// card on it can be seen. Hidden over a fullscreen app, it can't.
    var isIslandOnScreen: Bool {
        panel?.isVisible == true
    }

    /// Whether a shortcut should bring the island to the user rather than
    /// take it as seen (`PanelSight.isAway`). With Auto, the working display
    /// is the one of the window in front, which the island otherwise follows
    /// only on an app switch, a Space change or a 5 s poll — not when the
    /// user moves between two windows of one app on different displays.
    var isIslandAwayFromUser: Bool {
        guard let panel else { return false }
        return PanelSight.isAway(
            hiddenInFullscreen: fullscreenHide.hidesIsland(hideInFullscreen: SettingsManager.shared.hideInFullscreen),
            isShown: panel.isVisible,
            userIsOnIsland: isUserOnIsland,
            isOnWorkingDisplay: !isAnimatingScreenHop
                && ScreenDetector.signature(for: chosenScreen()) == lastChosenScreenSignature
        )
    }

    /// Bring the island to the user for a shortcut they pressed: onto the
    /// display they are working on, and up even where Hide in Fullscreen
    /// hides it, until it collapses again. Call it once the surface the
    /// press opened is set. (#384)
    func bringIslandIntoSight() {
        fullscreenHide.reveal()
        syncPanelExpansionState()
        // Typing into its card or pointing at it, the user already has it.
        if !isUserOnIsland { refreshCurrentScreen() }
        updateVisibility()
    }

    /// The user is on the island itself: it holds keyboard focus (they
    /// clicked into it), or the pointer is on it. A view rebuilt mid-hover
    /// can leave `pointerOverIsland` behind, so the window frame backs it up.
    private var isUserOnIsland: Bool {
        guard let panel, panel.isVisible else { return false }
        if panel.isKeyWindow { return true }
        return appState.followUps.pointerOverIsland && panel.frame.contains(NSEvent.mouseLocation)
    }

    /// Whether the island currently holds keyboard focus. It only becomes key
    /// when the user clicks into one of its text fields
    /// (`KeyablePanel.sendEvent`, `PanelKeyPolicy`).
    var isPanelKeyWindow: Bool {
        panel?.isKeyWindow == true
    }

    /// Hands the island the keyboard for something the user just opened on
    /// it that reads keys (`KeyablePanel.takeKeyboard`).
    func takeKeyboard() {
        guard let panel = panel as? KeyablePanel, panel.isVisible else { return }
        panel.takeKeyboard()
    }

    /// Fast check: is the terminal running the active session the foreground app?
    /// Main-thread safe — no AppleScript or subprocess calls.
    func isActiveTerminalForeground() -> Bool {
        guard let sessionId = appState.activeSessionId,
              let session = appState.sessions[sessionId],
              session.termApp != nil else { return false }
        return TerminalVisibilityDetector.isTerminalFrontmostForSession(session)
    }

    func windowDidMove(_ notification: Notification) {
        // Horizontal drag (setupHorizontalDragMonitor) only ever changes x, and the
        // screen-hop animation runs under isAnimatingScreenHop. A y drifted off the
        // top edge therefore means the system re-placed the panel — e.g. a display
        // reconfigure clamping it below the menu bar (#263) — so snap it back.
        guard !isDraggingPanel, !isAnimatingScreenHop, let panel = panel else { return }
        let expectedY = currentHostScreen().frame.maxY - panel.frame.height
        guard abs(panel.frame.origin.y - expectedY) > 0.5 else { return }
        DispatchQueue.main.async { [weak self] in
            guard let self, !self.isDraggingPanel, !self.isAnimatingScreenHop else { return }
            self.updatePosition(useCurrentScreen: true)
        }
    }

    deinit {
        collapseRecycleTask?.cancel()
        collapsedShrinkTask?.cancel()
        postRecycleReliefTask?.cancel()
        memoryPressureSource?.cancel()
        autoScreenPoller?.invalidate()
        fullscreenPoller?.invalidate()
        for observer in settingsObservers {
            NotificationCenter.default.removeObserver(observer)
        }
        if isObservingDefaultsKVO {
            let defaults = UserDefaults.standard
            defaults.removeObserver(self, forKeyPath: PanelLayoutMetrics.expandedPanelWidthKey, context: &Self.defaultsKVOContext)
            defaults.removeObserver(self, forKeyPath: PanelLayoutMetrics.collapsedWidthScaleKey, context: &Self.defaultsKVOContext)
        }
        let wsCenter = NSWorkspace.shared.notificationCenter
        for observer in workspaceObservers {
            wsCenter.removeObserver(observer)
        }
        DistributedNotificationCenter.default().removeObserver(self)
        if let monitor = globalClickMonitor {
            NSEvent.removeMonitor(monitor)
        }
        if let monitor = localDragMonitor {
            NSEvent.removeMonitor(monitor)
        }
    }
}
