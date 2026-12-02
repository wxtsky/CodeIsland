import SwiftUI

// One-line labels sized from SwiftUI's own measurement of their text. The
// first two replace frames whose widths came from AppKit string measuring,
// which aborted the app whenever `monospacedSystemFont` answered nil (#405,
// see MonospacedTextMetrics); each lays out exactly as the frame it replaces.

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
    /// See `HuggingTextLayout`.
    func huggingWidth(upTo cap: CGFloat, hugsWhenUnconstrained: Bool = false) -> some View {
        HuggingTextLayout(cap: cap, hugsWhenUnconstrained: hugsWhenUnconstrained) { self }
    }

    /// See `BranchFloorLayout`.
    func branchFloor(fontSize: CGFloat) -> some View {
        BranchFloorLayout(floor: BranchLabelMetrics.floorWidth(fontSize: fontSize)) { self }
    }
}

/// Views of one layout priority side by side, laid out as an HStack lays
/// them out (the least flexible first, each offered an even share of the
/// room left), except that none is offered so much that the ones after it
/// get less than their minimum. HStack doesn't hold that back: beside a long
/// session title the branch, which keeps a dozen characters, ran the card
/// past the panel (#395).
struct FairShareHStack: Layout {
    var spacing: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let shares = shares(of: proposal.width, subviews)
        let height = zip(subviews, shares).map { subview, share in
            subview.sizeThatFits(ProposedViewSize(width: share.offer, height: proposal.height)).height
        }.max() ?? 0
        return CGSize(width: shares.reduce(0) { $0 + $1.width } + gaps(subviews), height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX
        for (subview, share) in zip(subviews, shares(of: proposal.width, subviews)) {
            // Offered what it was measured with, as HStack does: offered just
            // the width it took, a row of tags shares it out again and cuts one.
            subview.place(
                at: CGPoint(x: x, y: bounds.midY),
                anchor: .leading,
                proposal: ProposedViewSize(width: share.offer, height: bounds.height)
            )
            x += share.width + spacing
        }
    }

    private func gaps(_ subviews: Subviews) -> CGFloat {
        spacing * CGFloat(max(subviews.count - 1, 0))
    }

    /// The width each view is offered (nil: its ideal) and the width it takes.
    private func shares(of proposed: CGFloat?, _ subviews: Subviews) -> [(offer: CGFloat?, width: CGFloat)] {
        guard let proposed else { return subviews.map { (nil, $0.sizeThatFits(.unspecified).width) } }
        let minimum = subviews.map { $0.sizeThatFits(ProposedViewSize(width: 0, height: nil)).width }
        let maximum = subviews.map { $0.sizeThatFits(ProposedViewSize(width: .infinity, height: nil)).width }
        let order = subviews.indices.sorted { a, b in
            let flexA = maximum[a] - minimum[a], flexB = maximum[b] - minimum[b]
            return flexA == flexB ? a < b : flexA < flexB
        }
        var shares: [(offer: CGFloat?, width: CGFloat)] = minimum.map { (0, $0) }
        var remaining = proposed - gaps(subviews)
        var reserved = minimum.reduce(0, +)
        for (placed, index) in order.enumerated() {
            reserved -= minimum[index]
            let even = remaining / CGFloat(order.count - placed)
            let offer = max(minimum[index], min(even, remaining - reserved))
            let width = subviews[index].sizeThatFits(ProposedViewSize(width: offer, height: nil)).width
            shares[index] = (offer, width)
            remaining -= width
        }
        return shares
    }
}
