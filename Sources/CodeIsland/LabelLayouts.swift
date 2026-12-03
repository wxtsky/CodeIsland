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

/// A proposal as a dictionary key: what the caching layouts below remember
/// a measurement by.
struct LayoutOffer: Hashable {
    let width: CGFloat?
    let height: CGFloat?

    /// Offers a layout remembers at most: a parent offering a new size on
    /// every pass (a width being animated) starts the cache over instead
    /// of growing it until the subview changes.
    static let cacheLimit = 32

    init(_ proposal: ProposedViewSize) {
        width = proposal.width
        height = proposal.height
    }
}

/// Lays its one subview out as it is, and remembers what it measured at each
/// offer until the subview changes: for a view its parent measures at more
/// offers than SwiftUI keeps sizes for, every time the parent is laid out (a
/// `ViewThatFits` inside a `FairShareHStack`).
struct SizeCachingLayout: Layout {
    func makeCache(subviews: Subviews) -> [LayoutOffer: CGSize] { [:] }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout [LayoutOffer: CGSize]) -> CGSize {
        guard let subview = subviews.first else { return .zero }
        if let size = cache[LayoutOffer(proposal)] { return size }
        let size = subview.sizeThatFits(proposal)
        if cache.count >= LayoutOffer.cacheLimit { cache.removeAll(keepingCapacity: true) }
        cache[LayoutOffer(proposal)] = size
        return size
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout [LayoutOffer: CGSize]) {
        subviews.first?.place(at: bounds.origin, anchor: .topLeading, proposal: proposal)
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

    /// What the subviews measured, kept until one of them changes. A card's
    /// row is laid out again whenever any card in the list changes size, and
    /// each time it asked every label for its minimum, its maximum and a size
    /// per offer — in each of `SessionIdentityLine`'s three candidates. With
    /// a dozen sessions updating, most of the list's frame went to measuring
    /// rows that had not changed.
    struct Cache {
        var minimum: [CGFloat]
        var maximum: [CGFloat]
        var shares: [CGFloat?: [(offer: CGFloat?, width: CGFloat)]] = [:]
        var heights: [LayoutOffer: CGFloat] = [:]
    }

    func makeCache(subviews: Subviews) -> Cache {
        Cache(
            minimum: subviews.map { $0.sizeThatFits(ProposedViewSize(width: 0, height: nil)).width },
            maximum: subviews.map { $0.sizeThatFits(ProposedViewSize(width: .infinity, height: nil)).width }
        )
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache) -> CGSize {
        let shares = shares(of: proposal.width, subviews, &cache)
        let height = cache.heights[LayoutOffer(proposal)] ?? zip(subviews, shares).map { subview, share in
            subview.sizeThatFits(ProposedViewSize(width: share.offer, height: proposal.height)).height
        }.max() ?? 0
        if cache.heights.count >= LayoutOffer.cacheLimit { cache.heights.removeAll(keepingCapacity: true) }
        cache.heights[LayoutOffer(proposal)] = height
        return CGSize(width: shares.reduce(0) { $0 + $1.width } + gaps(subviews), height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache) {
        var x = bounds.minX
        for (subview, share) in zip(subviews, shares(of: proposal.width, subviews, &cache)) {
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
    private func shares(of proposed: CGFloat?, _ subviews: Subviews, _ cache: inout Cache) -> [(offer: CGFloat?, width: CGFloat)] {
        if let known = cache.shares[proposed] { return known }
        guard let proposed else {
            let ideal = subviews.map { (offer: CGFloat?.none, width: $0.sizeThatFits(.unspecified).width) }
            if cache.shares.count >= LayoutOffer.cacheLimit { cache.shares.removeAll(keepingCapacity: true) }
            cache.shares[nil] = ideal
            return ideal
        }
        let minimum = cache.minimum, maximum = cache.maximum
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
        if cache.shares.count >= LayoutOffer.cacheLimit { cache.shares.removeAll(keepingCapacity: true) }
        cache.shares[proposed] = shares
        return shares
    }
}
