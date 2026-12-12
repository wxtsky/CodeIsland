import Observation
import SwiftUI

@MainActor
@Observable
final class PanelContentVisibility {
    var isVisible: Bool
    /// The session list is being scrolled (a trackpad or wheel, or its
    /// scroller dragged). Labels change without their morph meanwhile: each
    /// morph is an animation, and with many sessions updating there is
    /// nearly always one running, every frame of which laid the panel out
    /// again while the list was trying to keep up with the pointer.
    var isScrolling = false
    init(isVisible: Bool) { self.isVisible = isVisible }
}

private struct PanelContentVisibilityKey: EnvironmentKey {
    static let defaultValue: PanelContentVisibility? = nil
}

extension EnvironmentValues {
    var panelContentVisibility: PanelContentVisibility? {
        get { self[PanelContentVisibilityKey.self] }
        set { self[PanelContentVisibilityKey.self] = newValue }
    }
}

private struct PanelContentHiddenAction: ViewModifier {
    @Environment(\.panelContentVisibility) private var visibility
    let action: () -> Void

    func body(content: Content) -> some View {
        content.onChange(of: visibility?.isVisible ?? true) { _, visible in
            if !visible { action() }
        }
    }
}

/// Once a minute while the panel's content is on screen, on the minute of
/// `anchor` (a session's age turns over on its own minute), and never while
/// retained content is hidden: a TimelineView kept in the collapsed list
/// would otherwise wake the island every minute for nobody to see. When the
/// content shows again the timeline starts from the current minute.
struct PanelMinuteSchedule: TimelineSchedule {
    var anchor = Date(timeIntervalSinceReferenceDate: 0)
    var paused: Bool

    func entries(from startDate: Date, mode: TimelineScheduleMode) -> Entries {
        Entries(upcoming: startDate, anchor: anchor, paused: paused)
    }

    struct Entries: Sequence, IteratorProtocol {
        var upcoming: Date?
        let anchor: Date
        let paused: Bool

        mutating func next() -> Date? {
            guard let date = upcoming else { return nil }
            if paused {
                upcoming = nil
            } else {
                let minutes = (date.timeIntervalSince(anchor) / 60).rounded(.down) + 1
                upcoming = anchor.addingTimeInterval(minutes * 60)
            }
            return date
        }
    }
}

extension View {
    /// Mirrors disappear cleanup when retained content is clipped shut.
    func onPanelContentHidden(perform action: @escaping () -> Void) -> some View {
        modifier(PanelContentHiddenAction(action: action))
    }
}

/// Reveals expanded panel content with a smooth height transition and genuinely
/// unmounts it once collapsed so `SessionListView` (and its `NSScrollView`,
/// `CABackingStore`s, `CA::Render::Image`s, and `AttributeGraph` nodes) are
/// never retained offscreen while collapsed.
struct CollapsiblePanelContent<Content: View>: View {
    let expanded: Bool
    let width: CGFloat
    private let content: () -> Content
    @State private var visibility: PanelContentVisibility
    @State private var isMounted: Bool
    @State private var unmountTask: Task<Void, Never>?

    init(expanded: Bool, width: CGFloat, @ViewBuilder content: @escaping () -> Content) {
        self.expanded = expanded
        self.width = width
        self.content = content
        _visibility = State(initialValue: PanelContentVisibility(isVisible: expanded))
        _isMounted = State(initialValue: expanded)
    }

    var body: some View {
        let shouldMount = expanded || isMounted
        RevealLayout(revealed: expanded ? 1 : 0) {
            if shouldMount {
                VStack(spacing: 0) { content() }
                    .frame(width: width)
                    .transition(.identity)
            }
        }
        .opacity(expanded ? 1 : 0)
        .clipped()
        .allowsHitTesting(expanded)
        .accessibilityHidden(!expanded)
        .environment(\.panelContentVisibility, visibility)
        .onChange(of: expanded, initial: true) { _, visible in
            visibility.isVisible = visible
            // Opened or closed, the list isn't scrolling yet.
            if visibility.isScrolling { visibility.isScrolling = false }
            unmountTask?.cancel()
            unmountTask = nil
            if visible {
                if !isMounted { isMounted = true }
            } else if isMounted {
                // Keep content mounted briefly so the collapse spring plays smoothly,
                // then genuinely unmount it from the view hierarchy.
                let delay = Self.unmountDelay
                unmountTask = Task { @MainActor in
                    try? await Task.sleep(for: .seconds(delay))
                    guard !Task.isCancelled else { return }
                    isMounted = false
                }
            }
        }
        .onDisappear {
            unmountTask?.cancel()
            unmountTask = nil
        }
    }

    /// How long the panel's close spring takes to settle, at the user's
    /// animation speed.
    static var closingDuration: TimeInterval {
        Spring(response: NotchAnimationMetrics.closeResponse, dampingRatio: 1).settlingDuration
    }

    /// Brief unmount delay after `expanded` becomes `false`: covers the close
    /// animation (~0.35s+) without retaining expanded views while collapsed.
    static var unmountDelay: TimeInterval {
        min(max(closingDuration, 0.35), 0.75)
    }
}

/// Lays its one subview out at the size its parent offers and takes up the
/// `revealed` fraction of that height, top first. Opening and closing animate
/// this one number: the subview is offered the same size on every frame, so
/// SwiftUI reuses its measurement instead of laying the rows out again.
struct RevealLayout: Layout {
    var revealed: CGFloat

    var animatableData: CGFloat {
        get { revealed }
        set { revealed = newValue }
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard let content = subviews.first else { return .zero }
        let size = content.sizeThatFits(proposal)
        return CGSize(width: size.width, height: size.height * revealed)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(at: CGPoint(x: bounds.minX, y: bounds.minY), anchor: .topLeading, proposal: proposal)
    }
}
