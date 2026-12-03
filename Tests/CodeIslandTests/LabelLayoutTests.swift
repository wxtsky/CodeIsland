import AppKit
import Observation
import SwiftUI
import XCTest
@testable import CodeIsland
import CodeIslandCore

/// The label layouts that replaced AppKit string measuring (#405) lay out as
/// the frames they replaced, and the card's identity line stays inside the
/// width it is offered (#395).
@MainActor
final class LabelLayoutTests: XCTestCase {
    private var sandbox: DefaultsSandbox?
    private var fonts: [String: NSFont] = [:]

    override func setUp() {
        super.setUp()
        _ = NSApplication.shared
        sandbox = DefaultsSandbox(keys: DefaultsSandbox.allSettingsKeys)
        MascotAnimationGate.shared.setPanelVisible(false)
    }

    override func tearDown() {
        MascotAnimationGate.shared.setPanelVisible(true)
        sandbox?.restore()
        super.tearDown()
    }

    // MARK: - #405: the same widths as the AppKit-measured frames

    func testHuggingLabelLaysOutAsTheFrameItReplaced() throws {
        let proposals: [CGFloat?] = [nil, 0, 10, 30, 47, 47.6, 48, 49, 50, 80, 119, 120, 121, 300, .infinity]
        for text in ["web-app", "a", "sample_project_layout_fixture", "沟通策略确认完成",
                     "Refactor the authentication middleware so session tokens rotate"] {
            // CompactContextLabel, as v1.0.41 measured it.
            let size = CompactContextLabel.fontSize
            let old = min((try appKitWidth(text, size, .medium)).rounded(.up) + 1, CompactContextLabel.maxWidth)
            let label = Text(text).font(.system(size: size, weight: .medium, design: .monospaced))
                .lineLimit(1).truncationMode(.tail)
            for proposal in proposals {
                XCTAssertEqual(
                    measure(HuggingTextLayout(cap: CompactContextLabel.maxWidth) { label }, proposal),
                    measure(label.frame(minWidth: 0, maxWidth: old, alignment: .leading), proposal),
                    "\(text) offered \(String(describing: proposal))"
                )
            }
            // A header tag (SessionTag, TerminalBadge), as v1.0.41 measured it.
            let tag = Text(text).font(.system(size: 9.5, weight: .medium, design: .monospaced)).lineLimit(1)
            let tagWidth = min((try appKitWidth(text, 9.5, .medium) + 1).rounded(.up), 108)
            for proposal in proposals {
                XCTAssertEqual(
                    measure(HuggingTextLayout(cap: 108, hugsWhenUnconstrained: true) { tag }, proposal),
                    measure(tag.frame(minWidth: 0, idealWidth: tagWidth, maxWidth: tagWidth, alignment: .leading), proposal),
                    "tag \(text) offered \(String(describing: proposal))"
                )
            }
        }
    }

    func testBranchFloorLaysOutAsTheFrameItReplaced() throws {
        let proposals: [CGFloat?] = [nil, 0, 20, 60, 82, 83, 90, 150, 400, .infinity]
        for branch in ["main", "feat/x", "release-1.2.3", "dev_2_search_very_long_branch",
                       "feature/very-long-branch-name-for-onboarding-flow ⧉", "修复登录跳转", "x"] {
            for size in stride(from: CGFloat(10), through: 16, by: 1) {
                // BranchLabelMetrics.minimumWidth, as v1.0.41 measured it.
                let old = (min(try appKitWidth(branch, size, .medium), try appKitWidth("M", size, .medium) * 12) + 1).rounded(.up)
                let text = Text(branch).font(.system(size: size, weight: .medium, design: .monospaced))
                    .lineLimit(1).truncationMode(.middle)
                for proposal in proposals {
                    XCTAssertEqual(measure(text.branchFloor(fontSize: size), proposal),
                                   measure(text.frame(minWidth: old), proposal),
                                   "\(branch) at \(size)pt offered \(String(describing: proposal))")
                }
            }
        }
    }

    func testSqueezedBranchKeepsAFewCharacters() {
        // A long project name used to leave the branch an icon and "…".
        func squeezed(_ branch: String) -> CGFloat {
            measure(Text(branch).font(.system(size: 11, weight: .medium, design: .monospaced))
                .lineLimit(1).truncationMode(.middle).branchFloor(fontSize: 11), 0).width
        }
        let twelve = squeezed(String(repeating: "x", count: 12))
        XCTAssertLessThan(squeezed("main"), twelve, "a short branch must not be padded")
        XCTAssertEqual(squeezed("feature/very-long-branch-name-for-onboarding-flow"), twelve, accuracy: 1,
                       "a long branch keeps room for twelve characters")
        XCTAssertEqual(twelve, BranchLabelMetrics.floorWidth(fontSize: 11))
    }

    // MARK: - #395: the identity line stays inside its slot

    func testFairShareMatchesHStackUntilHStackRunsOver() {
        // A view that gives way beside one with a floor, as the session
        // title sits beside the branch.
        let title = Rectangle().frame(minWidth: 10, idealWidth: 100, maxWidth: 100)
        let branch = Rectangle().frame(minWidth: 80, idealWidth: 200, maxWidth: 200)
        for proposal in stride(from: CGFloat(0), through: 340, by: 10) {
            let hstack = measure(HStack(spacing: 4) { title; branch }, proposal).width
            let fair = measure(FairShareHStack(spacing: 4) { title; branch }, proposal).width
            if hstack <= proposal {
                XCTAssertEqual(fair, hstack, "offered \(proposal)")
            } else {
                // HStack ran past what it was offered; the minimums fit.
                XCTAssertEqual(fair, max(proposal, 94), "offered \(proposal)")
            }
        }
    }

    func testRowOfTagsKeepsEveryTagWholeWhenItHasRoom() {
        // Placed with only the width it took, a row shares that out again,
        // least flexible first, and comes up short: the remote badge in the
        // gallery's header lost a letter beside empty space.
        let widths = WidthLog()
        func tag(_ index: Int, _ minimum: CGFloat, _ ideal: CGFloat) -> some View {
            Rectangle().frame(minWidth: minimum, idealWidth: ideal, maxWidth: ideal)
                .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { widths.values[index] = $0 }
        }
        let header = FairShareHStack(spacing: 6) {
            Color.clear.frame(maxWidth: .infinity)
            FairShareHStack(spacing: 4) {
                tag(0, 12, 24)
                tag(1, 12, 36)
                tag(2, 25, 62)
                tag(3, 12, 55)
            }
        }
        let host = NSHostingView(rootView: header.frame(width: 600))
        host.frame = NSRect(x: 0, y: 0, width: 600, height: 40)
        host.layoutSubtreeIfNeeded()
        XCTAssertEqual((0..<4).map { widths.values[$0] }, [24, 36, 62, 55])
    }

    func testIdentityLineStaysInsideItsSlot() {
        // #395: in a 426.5pt slot the line measured 482pt and took the card
        // ~55pt past the 580pt panel.
        for fontSize in 10...16 {
            let size = CGFloat(fontSize)
            let line = SessionIdentityLine(
                session: Self.overflowingSession(), sessionId: "cardwidth-overflow",
                projectFontSize: size + 2, projectColor: .white, sessionFontSize: size,
                sessionColor: .white, dividerColor: .white
            )
            let minimum = measure(line, 0).width
            let ideal = measure(line, nil).width
            XCTAssertLessThan(minimum, 260, "at \(fontSize)pt the line can't give way")
            for slot in stride(from: minimum.rounded(.up), through: ideal + 20, by: 7) {
                XCTAssertLessThanOrEqual(measure(line, slot).width, slot, "\(fontSize)pt line in a \(slot)pt slot")
            }
        }
    }

    // MARK: - Measuring an unchanged row again

    func testFairShareFollowsALabelThatChangesInsideIt() {
        // The row keeps what its labels measured until one of them changes —
        // here a label whose own view redraws, with the row left as it was.
        func titleWidth(in slot: CGFloat, startingWith first: String, then second: String?) -> CGFloat {
            let model = LabelModel()
            model.text = first
            let widths = WidthLog()
            let row = FairShareHStack(spacing: 4) {
                Text("feature/onboarding").lineLimit(1)
                ObservedLabel(model: model)
                    .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { widths.values[0] = $0 }
            }
            let host = NSHostingView(rootView: row.frame(width: slot, alignment: .leading))
            host.frame = NSRect(x: 0, y: 0, width: slot, height: 40)
            host.layoutSubtreeIfNeeded()
            if let second {
                model.text = second
                host.layoutSubtreeIfNeeded()
            }
            return widths.values[0] ?? 0
        }
        let long = "#a-much-longer-session-title"
        for slot in [CGFloat(600), 170] {
            let short = titleWidth(in: slot, startingWith: "#short", then: nil)
            XCTAssertGreaterThan(short, 0, "the label was never laid out")
            XCTAssertGreaterThan(titleWidth(in: slot, startingWith: long, then: nil), short)
            XCTAssertEqual(
                titleWidth(in: slot, startingWith: "#short", then: long),
                titleWidth(in: slot, startingWith: long, then: nil),
                "in \(slot)pt the row kept the label's old width"
            )
        }
    }

    func testAnUnchangedRowIsNotMeasuredAgain() {
        // A card's identity line beside a list that keeps changing: SwiftUI
        // lays the row out again with the list, and it used to measure every
        // label each time (the list's cost on every session update).
        let model = LabelModel()
        let count = MeasureCount()
        // A card's header as SessionCard lays it out: status, the identity
        // line (three ways over, ViewThatFits) and its tags.
        func identity(_ shortId: Bool) -> some View {
            FairShareHStack(spacing: 4) {
                Text("very-long-project-name-for-the-test").lineLimit(1)
                CountingLayout(count: count) { Text("feature/onboarding-flow").lineLimit(1) }
                if shortId { Text("#4f2a").fixedSize() }
            }
        }
        let header = FairShareHStack(spacing: 6) {
            Text("Working").fixedSize()
            ViewThatFits(in: .horizontal) {
                identity(true)
                identity(false)
                identity(true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            FairShareHStack(spacing: 4) {
                Text("opus").lineLimit(1)
                Text("YOLO").lineLimit(1)
            }
        }
        let list = ScrollView {
            VStack(spacing: 0) {
                ObservedLabel(model: model)
                header
            }
        }
        let host = NSHostingView(rootView: list.frame(width: 260))
        host.frame = NSRect(x: 0, y: 0, width: 260, height: 200)
        func cycle() {
            // One to three lines: the stack offers the row a new height each time.
            for index in 0..<9 {
                model.text = String(repeating: "line\n", count: index % 3 + 1)
                host.layoutSubtreeIfNeeded()
            }
        }
        cycle()
        XCTAssertGreaterThan(count.value, 0, "the row was never measured")
        count.value = 0
        cycle()
        XCTAssertEqual(count.value, 0, "the row measured its unchanged labels again")
    }

    // MARK: - Fixtures

    /// The issue's card: long project and branch names beside a CJK title.
    static func overflowingSession() -> SessionSnapshot {
        var session = SessionSnapshot(startTime: Date().addingTimeInterval(-120))
        session.source = "codex"
        session.status = .idle
        session.cwd = "/tmp/sample_project_layout_fixture"
        session.gitBranch = "dev_2_search_very_long_branch"
        session.sessionTitle = "沟通策略确认完成"
        session.providerSessionId = "f6d61234-5678-4000-8000-abcdef123456"
        session.termApp = "Codex"
        return session
    }

    private func font(_ size: CGFloat, _ weight: NSFont.Weight) throws -> NSFont {
        let key = "\(size)-\(weight.rawValue)"
        if let font = fonts[key] { return font }
        for _ in 0..<20 {
            let font = NSFont.monospacedSystemFont(ofSize: size, weight: weight)
            if unsafeBitCast(font, to: Int.self) != 0 {
                fonts[key] = font
                return font
            }
        }
        throw XCTSkip("AppKit has no monospaced system font at \(size)pt")
    }

    private func appKitWidth(_ text: String, _ size: CGFloat, _ weight: NSFont.Weight) throws -> CGFloat {
        (text as NSString).size(withAttributes: [.font: try font(size, weight)]).width
    }

    /// The size `view` takes when offered `width` (nil: its ideal width).
    private func measure<V: View>(_ view: V, _ width: CGFloat?) -> CGSize {
        let probe = SizeProbe()
        let host = NSHostingView(rootView: ProposalProbe(width: width, probe: probe) { view })
        host.sizingOptions = []
        host.frame = NSRect(x: 0, y: 0, width: 1200, height: 200)
        host.layoutSubtreeIfNeeded()
        return probe.size
    }
}

private final class SizeProbe {
    var size = CGSize.zero
}

private final class WidthLog {
    var values: [Int: CGFloat] = [:]
}

@Observable
private final class LabelModel {
    var text = ""
}

/// A label that redraws on its own when the model changes.
private struct ObservedLabel: View {
    let model: LabelModel
    var body: some View {
        Text(model.text)
    }
}

private final class MeasureCount {
    var value = 0
}

/// Counts how often its one subview is measured.
private struct CountingLayout: Layout {
    let count: MeasureCount

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        count.value += 1
        return subviews[0].sizeThatFits(proposal)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews[0].place(at: bounds.origin, proposal: proposal)
    }
}

/// Offers its one subview `width` and records the size it takes.
private struct ProposalProbe: Layout {
    let width: CGFloat?
    let probe: SizeProbe

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let size = subviews[0].sizeThatFits(ProposedViewSize(width: width, height: nil))
        probe.size = size
        return size
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews[0].place(at: bounds.origin, proposal: ProposedViewSize(width: width, height: nil))
    }
}
