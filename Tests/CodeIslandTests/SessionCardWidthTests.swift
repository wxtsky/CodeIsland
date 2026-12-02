import AppKit
import SwiftUI
import XCTest
@testable import CodeIsland
import CodeIslandCore

/// No session card runs past the panel, whatever the density, text size or
/// language. In #395 a Codex card with a long project and branch beside a
/// CJK title measured 634.5pt in the 580pt panel and was cut off at both
/// edges. The panel is rendered as the app hosts it: a card running past it
/// fills the margin the panel keeps beside its cards.
@MainActor
final class SessionCardWidthTests: XCTestCase {
    private var sandbox: DefaultsSandbox?
    private var savedLanguage = ""
    private var savedArguments: [String: Any] = [:]

    override func setUp() {
        super.setUp()
        _ = NSApplication.shared
        sandbox = DefaultsSandbox(keys: DefaultsSandbox.allSettingsKeys)
        savedLanguage = L10n.shared.language
        savedArguments = UserDefaults.standard.volatileDomain(forName: UserDefaults.argumentDomain)
        MascotAnimationGate.shared.setPanelVisible(false)
    }

    override func tearDown() {
        MascotAnimationGate.shared.setPanelVisible(true)
        UserDefaults.standard.setVolatileDomain(savedArguments, forName: UserDefaults.argumentDomain)
        L10n.shared.language = savedLanguage
        sandbox?.restore()
        super.tearDown()
    }

    func testTheReportedCardsStayInsideThePanel() throws {
        L10n.shared.language = "en"
        try assertCardsStayInside(crowded: false, fontSize: 13, density: .comfortable, "#395's cards at 13pt")
    }

    func testNoCardRunsPastThePanelAtAnySizeDensityOrLanguage() throws {
        for language in ["en", "de", "tr", "zh", "zh-Hant", "ja", "ko"] {
            L10n.shared.language = language
            for density in SessionListDensity.allCases {
                for fontSize in ContentFontSize.choices {
                    try assertCardsStayInside(crowded: true, fontSize: fontSize, density: density,
                                              "\(language), \(density.rawValue), \(fontSize)pt")
                }
            }
        }
    }

    func testACompactRowWithNothingToShowYetSpansTheList() throws {
        // A session that has done nothing yet has no prompt, reply or recap
        // for the compact row's activity column. Its row shrank to the
        // mascot, name and status word and sat in the middle of the list.
        L10n.shared.language = "en"
        pin(fontSize: SettingsDefaults.contentFontSize, density: .compact)
        var fresh = SessionSnapshot(startTime: Date().addingTimeInterval(-30))
        fresh.source = "claude"
        fresh.status = .idle
        fresh.cwd = "/Users/dev/code/web-app"
        let state = AppState()
        state.sessions = ["fresh": fresh]
        state.activeSessionId = "fresh"
        state.surface = .sessionList
        state.refreshDerivedState()
        let panel = try render(state)
        // Through the row, under the bar: its card runs from the list's
        // leading margin to its trailing one, as every other row's does.
        let span = try XCTUnwrap(panel.cardSpan(atY: 32 + 4 + CompactSessionRowMetrics.rowHeight / 2), "no row drawn")
        XCTAssertEqual(span.lowerBound, 6, accuracy: 1, "the row doesn't start at the list's leading edge")
        XCTAssertEqual(span.upperBound, 580 - 6, accuracy: 1, "the row doesn't reach the list's trailing edge")
    }

    // MARK: - Fixture

    /// The issue's two Codex cards; `crowded` adds one whose header carries
    /// every tag at once beside long names.
    private func state(crowded: Bool) -> AppState {
        var control = SessionSnapshot(startTime: Date().addingTimeInterval(-60))
        control.source = "codex"
        control.status = .idle
        control.cwd = "/tmp/CodeIsland"
        control.gitBranch = "main"
        control.sessionTitle = "Short control"
        control.providerSessionId = "d0161234-5678-4000-8000-abcdef123456"
        control.termApp = "Codex"
        control.lastUserPrompt = "Control header fits"

        var overflow = LabelLayoutTests.overflowingSession()
        overflow.addRecentMessage(ChatMessage(isUser: true, text: String(repeating: "确认各渠道使用自己的序列化策略和产物类型。", count: 4)))
        overflow.addRecentMessage(ChatMessage(isUser: false, text: String(repeating: "序列化策略决定如何生成内容，并保证结果可被追溯。", count: 4)))
        overflow.addRecentMessage(ChatMessage(isUser: false, text: String(repeating: "已确认接口契约、序列化规则与生成内容。", count: 4)))

        let state = AppState()
        state.sessions = ["cardwidth-control": control, "cardwidth-overflow": overflow]
        if crowded {
            var busy = SessionSnapshot(startTime: Date().addingTimeInterval(-7_200))
            busy.source = "claude"
            busy.status = .waitingQuestion
            busy.cwd = "/srv/customer-onboarding-service-v2-migration"
            busy.gitBranch = "feature/very-long-branch-name-for-onboarding-flow"
            busy.gitIsWorktree = true
            busy.sessionTitle = "サービス移行の手順を確認して整理する"
            busy.providerSessionId = "9a7b1234-5678-4000-8000-abcdef123456"
            busy.remoteHostId = "build-host"
            busy.remoteHostName = "build-server-eu-west-1.internal.example.com"
            busy.tmuxPane = "%3"
            busy.isYoloMode = true
            busy.model = "claude-opus-4-1-20250805"
            busy.reasoningEffort = "xhigh"
            for index in 1...3 {
                busy.subagents["agent-\(index)"] = SubagentState(agentId: "agent-\(index)", agentType: "general-purpose")
            }
            busy.lastUserPrompt = "Walk the migration plan and list what still blocks the cut-over"
            state.sessions["cardwidth-busy"] = busy
        }
        state.activeSessionId = "cardwidth-overflow"
        state.surface = .sessionList
        state.refreshDerivedState()
        return state
    }

    // MARK: - Rendering

    private func assertCardsStayInside(crowded: Bool, fontSize: Int, density: SessionListDensity, _ label: String,
                                       file: StaticString = #filePath, line: UInt = #line) throws {
        pin(fontSize: fontSize, density: density)
        if let finding = try render(state(crowded: crowded)).cardAtTheEdge() {
            XCTFail("\(label): \(finding)", file: file, line: line)
        }
    }

    /// Every setting the cards read, pinned in this process's argument
    /// domain, which outranks the defaults domain every test process shares:
    /// another one changing a setting can't reach the render.
    private func pin(fontSize: Int, density: SessionListDensity) {
        let settings: [String: Any] = [
            SettingsKey.contentFontSize: fontSize,
            SettingsKey.sessionListDensity: density.rawValue,
            SettingsKey.showModelLabel: true,
            SettingsKey.showProjectName: true,
            SettingsKey.showGitBranch: true,
            SettingsKey.showAgentDetails: true,
            SettingsKey.showUsageStats: false,
            SettingsKey.showClaudeQuota: false,
            SettingsKey.sessionGroupingMode: "all",
            SettingsKey.maxVisibleSessions: SettingsDefaults.maxVisibleSessions,
            SettingsKey.aiMessageLines: SettingsDefaults.aiMessageLines,
        ]
        UserDefaults.standard.setVolatileDomain(savedArguments.merging(settings) { _, pinned in pinned },
                                                forName: UserDefaults.argumentDomain)
    }

    /// The panel as the app hosts it, 32pt notch, read back as pixels.
    private func render(_ state: AppState) throws -> RenderedPanel {
        let panel = try PanelHost(state, notchHeight: 32)
        defer { panel.close() }
        panel.settle()
        let rep = try XCTUnwrap(panel.host.bitmapImageRepForCachingDisplay(in: panel.host.bounds))
        panel.host.cacheDisplay(in: panel.host.bounds, to: rep)
        let image = try XCTUnwrap(rep.cgImage)
        let width = image.width, height = image.height
        let context = try XCTUnwrap(CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        let pixels = try XCTUnwrap(context.data).assumingMemoryBound(to: UInt8.self)
        let rendered = RenderedPanel(
            pixels: Array(UnsafeBufferPointer(start: pixels, count: width * height * 4)),
            width: width, height: height, scale: CGFloat(height) / panel.height
        )
        // The panel's edges where the list starts: black on the red backdrop.
        XCTAssertEqual(CGFloat(rendered.right - rendered.left + 1) / rendered.scale, 580, accuracy: 2,
                       "the panel isn't 580pt wide")
        return rendered
    }
}

/// A rendered panel's pixels: black on the red backdrop, its cards a shade
/// lighter than the panel.
private struct RenderedPanel {
    let pixels: [UInt8]
    let width: Int
    let height: Int
    let scale: CGFloat
    /// Where the list starts, 12pt under the 32pt bar.
    let top: Int
    /// The panel's edges there, in pixels.
    let left: Int
    let right: Int

    init(pixels: [UInt8], width: Int, height: Int, scale: CGFloat) {
        let top = Int((32 + 12) * scale)
        self.pixels = pixels
        self.width = width
        self.height = height
        self.scale = scale
        self.top = top
        left = (0..<width).first { !Self.isBackdrop(pixels, width, $0, top) } ?? 0
        right = (0..<width).last { !Self.isBackdrop(pixels, width, $0, top) } ?? width - 1
    }

    private static func isBackdrop(_ pixels: [UInt8], _ width: Int, _ x: Int, _ y: Int) -> Bool {
        let p = (y * width + x) * 4
        return pixels[p] > 200 && pixels[p + 1] < 60 && pixels[p + 2] < 60
    }

    private func isBackdrop(_ x: Int, _ y: Int) -> Bool {
        Self.isBackdrop(pixels, width, x, y)
    }

    private func brightest(_ x: Int, _ y: Int) -> UInt8 {
        let p = (y * width + x) * 4
        return max(pixels[p], pixels[p + 1], pixels[p + 2])
    }

    /// Where a card reaches into the margin beside the cards, if one does.
    func cardAtTheEdge() -> String? {
        var bottom = height - 1
        while bottom > 0, isBackdrop(width / 2, bottom) { bottom -= 1 }
        // Cards keep 6pt from the panel's sides; 3pt in, below the bar and
        // above the rounded bottom corners, it is panel black throughout.
        let inset = Int(3 * scale)
        for y in stride(from: top, to: bottom - Int(28 * scale), by: 1) {
            for x in [left + inset, right - inset] where brightest(x, y) > 6 {
                return "a card reaches the panel's edge \(Int(CGFloat(y) / scale))pt down"
            }
        }
        return nil
    }

    /// The card drawn across `y` (points down the panel), in points from
    /// the panel's leading edge; nil where no card is.
    func cardSpan(atY y: CGFloat) -> ClosedRange<CGFloat>? {
        let row = Int(y * scale)
        // From 3pt inside the panel: its own edge is blended with the backdrop.
        let inside = (left + Int(3 * scale))...(right - Int(3 * scale))
        guard let start = inside.first(where: { brightest($0, row) > 6 }),
              let end = inside.last(where: { brightest($0, row) > 6 }) else { return nil }
        return CGFloat(start - left) / scale...CGFloat(end - left + 1) / scale
    }
}
