import Observation
import SwiftUI

@MainActor
@Observable
final class PanelContentVisibility {
    var isVisible: Bool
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

extension View {
    /// Mirrors disappear cleanup when retained content is clipped shut.
    func onPanelContentHidden(perform action: @escaping () -> Void) -> some View {
        modifier(PanelContentHiddenAction(action: action))
    }
}

/// Reveals already laid-out content without rebuilding or reflowing its rows.
///
/// The content is laid out in the room the panel offers whether it shows or
/// not: its rows keep one size while the panel opens and closes, and the
/// session list's scroll area still shrinks to fit the window. Held at its
/// natural height instead, the list ran past a window shorter than the list's
/// budget (a taller notch, the remove-idle banner, a clamped window).
struct CollapsiblePanelContent<Content: View>: View {
    let expanded: Bool
    let width: CGFloat
    @ViewBuilder let content: Content
    @State private var visibility = PanelContentVisibility(isVisible: false)

    var body: some View {
        RevealLayout(revealed: expanded ? 1 : 0) {
            VStack(spacing: 0) { content }
                .frame(width: width)
        }
        .opacity(expanded ? 1 : 0)
        .clipped()
        .allowsHitTesting(expanded)
        .accessibilityHidden(!expanded)
        .environment(\.panelContentVisibility, visibility)
        .onChange(of: expanded, initial: true) { _, visible in visibility.isVisible = visible }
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
        subviews.first?.place(at: bounds.origin, anchor: .topLeading, proposal: proposal)
    }
}
