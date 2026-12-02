import AppKit
import SwiftUI
import XCTest
@testable import CodeIsland
import CodeIslandCore

/// Session cards skip redrawing when their own session is unchanged
/// (`.equatable()`); what they show must still follow their session, the
/// settings and the list around them.
@MainActor
final class SessionCardEquatableTests: XCTestCase {
    override func setUp() {
        super.setUp()
        _ = NSApplication.shared
        MascotAnimationGate.shared.setPanelVisible(false)
    }

    override func tearDown() {
        MascotAnimationGate.shared.setPanelVisible(true)
        super.tearDown()
    }

    func testACardRedrawsWhenItsSessionChanges() throws {
        let panel = try IsolatedPanel(sessions: 3)
        defer { panel.close() }
        panel.settle()
        let before = try panel.pixels()
        panel.state.sessions["s1"]?.toolDescription = "src/routes/orders/OrdersTable.tsx"
        panel.settle()
        XCTAssertNotEqual(try panel.pixels(), before, "the card kept its old tool")
    }

    func testUnchangedCardsTakeUpANewFontSize() throws {
        let panel = try IsolatedPanel(sessions: 3)
        defer { panel.close() }
        panel.settle()
        let before = try panel.pixels()
        panel.store.set(15, forKey: SettingsKey.contentFontSize)
        panel.settle()
        let larger = try panel.pixels()
        XCTAssertNotEqual(larger, before, "the cards kept the old text size")
        // And back: nothing in the sessions changed in between.
        panel.store.removeObject(forKey: SettingsKey.contentFontSize)
        panel.settle()
        XCTAssertEqual(try panel.pixels(), before)
    }

    func testFourCardsInGermanFitTheWindow() async throws {
        // Four cards and the two-line German footer fit the 510pt window
        // only with the cards giving way (the idle card's recap gives up its
        // second line). A card stack held at its natural height ran past the
        // window's bottom edge (the UI gallery's list/4-de: OVERFLOW).
        let saved = L10n.shared.language
        defer { L10n.shared.language = saved }
        L10n.shared.language = "de"
        let demo = try await GalleryDemo.list(count: 4, lang: .de, quota: false)
        defer { demo.release() }
        let panel = try IsolatedPanel(state: demo.state)
        defer { panel.close() }
        panel.settle()
        XCTAssertGreaterThan(try panel.gapUnderPanel(), 0, "the session list runs off the bottom of the window")
    }

    /// The open session list as PanelWindowController hosts it, on a red
    /// backdrop, reading its settings from a store of its own (every xctest
    /// process on the Mac shares UserDefaults.standard).
    @MainActor
    struct IsolatedPanel {
        let state: AppState
        let host: NSHostingView<AnyView>
        let window: NSWindow
        let store: UserDefaults
        let suiteName = "SessionCardEquatableTests.\(UUID().uuidString)"
        let height: CGFloat = 510

        init(sessions count: Int) throws {
            let state = AppState()
            for index in 0..<count {
                var s = SessionSnapshot(startTime: Date().addingTimeInterval(-600 - Double(index) * 60))
                s.source = "claude"
                s.cwd = "/Users/dev/code/project-\(index)"
                s.status = .running
                s.currentTool = "Edit"
                s.toolDescription = "src/components/Dashboard\(index).tsx"
                s.addRecentMessage(ChatMessage(isUser: true, text: "Add filters to the dashboard page"))
                s.addRecentMessage(ChatMessage(isUser: false, text: "Adding a date-range filter bar."))
                state.sessions["s\(index)"] = s
            }
            state.activeSessionId = "s0"
            state.refreshDerivedState()
            try self.init(state: state)
        }

        init(state: AppState) throws {
            self.state = state
            state.surface = .sessionList
            store = try XCTUnwrap(UserDefaults(suiteName: suiteName))
            let view = NotchPanelView(appState: state, hasNotch: true, notchHeight: 32, notchW: 185, screenWidth: 1512)
                .environment(\.mascotStaticTime, 5.2)
                .defaultAppStorage(store)
                .background(Color(red: 1, green: 0, blue: 0))
            host = NSHostingView(rootView: AnyView(view))
            host.sizingOptions = []
            host.frame = NSRect(x: 0, y: 0, width: 620, height: height)
            window = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.contentView = host
        }

        func close() {
            window.orderOut(nil)
            window.contentView = nil
            store.removePersistentDomain(forName: suiteName)
        }

        func settle() {
            for _ in 0..<6 {
                host.layoutSubtreeIfNeeded()
                RunLoop.main.run(until: Date().addingTimeInterval(0.08))
            }
        }

        func pixels() throws -> Data {
            let rep = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
            host.cacheDisplay(in: host.bounds, to: rep)
            return Data(bytes: try XCTUnwrap(rep.bitmapData), count: rep.bytesPerRow * rep.pixelsHigh)
        }

        /// Points of backdrop under the panel's bottom edge; 0 when the panel
        /// runs into the window's last row.
        func gapUnderPanel() throws -> CGFloat {
            let rep = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
            host.cacheDisplay(in: host.bounds, to: rep)
            let image = try XCTUnwrap(rep.cgImage)
            let context = try XCTUnwrap(CGContext(
                data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: image.width * 4,
                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ))
            context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
            let pixels = try XCTUnwrap(context.data).assumingMemoryBound(to: UInt8.self)
            let x = image.width / 2
            func isBackdrop(_ row: Int) -> Bool {
                let pixel = pixels + (row * image.width + x) * 4
                return pixel[0] > 200 && pixel[1] < 60 && pixel[2] < 60
            }
            var row = image.height - 1
            while row > 0, isBackdrop(row) { row -= 1 }
            return CGFloat(image.height - 1 - row) * height / CGFloat(image.height)
        }
    }
}
