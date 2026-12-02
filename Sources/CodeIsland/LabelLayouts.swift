import SwiftUI

// One-line labels sized from SwiftUI's own measurement of their text. They
// replace frames whose widths came from AppKit string measuring, which
// aborted the app whenever `monospacedSystemFont` answered nil (#405, see
// MonospacedTextMetrics); each lays out exactly as the frame it replaces.

/// A label that hugs its text up to `cap` and gives way below that when its
/// row runs out of room; `.frame(maxWidth:)` alone would stretch a short
/// label to the cap. The hugged width is the text's plus a point of slack,
/// so the label never truncates at its own width. Lays out as
/// `.frame(minWidth: 0, maxWidth: hug, alignment: .leading)` did.
struct HuggingTextLayout: Layout {
    var cap: CGFloat
    /// Unconstrained, take the hugged width rather than the text's (the
    /// header tags' frame set it as their ideal width too).
    var hugsWhenUnconstrained = false

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard let text = subviews.first else { return .zero }
        let ideal = text.sizeThatFits(.unspecified).width
        let hug = min(ideal.rounded(.up) + 1, cap)
        let width = proposal.width.map { min($0, hug) } ?? (hugsWhenUnconstrained ? hug : min(ideal, hug))
        let height = text.sizeThatFits(ProposedViewSize(width: width, height: proposal.height)).height
        return CGSize(width: width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(
            at: CGPoint(x: bounds.minX, y: bounds.midY),
            anchor: .leading,
            proposal: ProposedViewSize(width: bounds.width, height: bounds.height)
        )
    }
}

/// A branch name squeezed beside a long project name keeps
/// `BranchLabelMetrics.minimumCharacters`, or all of itself when shorter
/// (plus a point of slack). Lays out as `.frame(minWidth:)` did.
struct BranchFloorLayout: Layout {
    /// Room for `BranchLabelMetrics.minimumCharacters`.
    var floor: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard let text = subviews.first else { return .zero }
        let minimum = min((text.sizeThatFits(.unspecified).width + 1).rounded(.up), floor)
        let size = text.sizeThatFits(ProposedViewSize(
            width: proposal.width.map { max($0, minimum) },
            height: proposal.height
        ))
        return CGSize(width: max(minimum, size.width), height: size.height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        // Centred, as the frame placed it.
        subviews.first?.place(
            at: CGPoint(x: bounds.midX, y: bounds.midY),
            anchor: .center,
            proposal: ProposedViewSize(width: bounds.width, height: bounds.height)
        )
    }
}

extension View {
    /// See `BranchFloorLayout`.
    func branchFloor(fontSize: CGFloat) -> some View {
        BranchFloorLayout(floor: BranchLabelMetrics.floorWidth(fontSize: fontSize)) { self }
    }
}
