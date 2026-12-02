import AppKit
import SwiftUI
import XCTest
@testable import CodeIsland
import CodeIslandCore

/// The label layouts that replaced AppKit string measuring (#405) lay out as
/// the frames they replaced.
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

    // MARK: - Fixtures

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
