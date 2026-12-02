import AppKit
import SwiftUI
import XCTest
@testable import CodeIsland

final class PanelWindowControllerTests: XCTestCase {
    func testScreenHopMotionUsesMoreVisibleTiming() {
        let motion = PanelWindowController.screenHopMotion()

        XCTAssertEqual(motion.outgoingOffset, 18)
        XCTAssertEqual(motion.incomingOffset, 30)
        XCTAssertEqual(motion.fadeOutDuration, 0.14, accuracy: 0.001)
        XCTAssertEqual(motion.incomingPauseDuration, 0.06, accuracy: 0.001)
        XCTAssertEqual(motion.fadeInDuration, 0.34, accuracy: 0.001)
    }

    func testScreenHopFramesRetractOldFrameAndDropIntoNewFrame() {
        let oldFrame = NSRect(x: 100, y: 820, width: 420, height: 180)
        let newFrame = NSRect(x: 1800, y: 900, width: 420, height: 180)

        let frames = PanelWindowController.screenHopFrames(
            oldFrame: oldFrame,
            newFrame: newFrame
        )

        XCTAssertEqual(frames.outgoing.origin.x, oldFrame.origin.x)
        XCTAssertEqual(frames.outgoing.origin.y, oldFrame.origin.y + 18)
        XCTAssertEqual(frames.outgoing.size, oldFrame.size)

        XCTAssertEqual(frames.incoming.origin.x, newFrame.origin.x)
        XCTAssertEqual(frames.incoming.origin.y, newFrame.origin.y + 30)
        XCTAssertEqual(frames.incoming.size, newFrame.size)
    }

    /// A click on a button, a row or the card's background must leave key
    /// status with the app in front: the island needs no keyboard for it.
    func testClickOutsideATextFieldDoesNotMakeThePanelKey() {
        let container = NSView(frame: NSRect(x: 0, y: 0, width: 200, height: 100))
        let button = NSButton(title: "Allow", target: nil, action: nil)
        container.addSubview(button)

        XCTAssertFalse(PanelKeyPolicy.mayBecomeKey(forClickOn: nil))
        XCTAssertFalse(PanelKeyPolicy.mayBecomeKey(forClickOn: container))
        XCTAssertFalse(PanelKeyPolicy.mayBecomeKey(forClickOn: button))
    }

    /// Text on the card is drawn with non-editable fields; reading it is not typing.
    func testClickOnALabelDoesNotMakeThePanelKey() {
        XCTAssertFalse(PanelKeyPolicy.mayBecomeKey(forClickOn: NSTextField(labelWithString: "Run tests?")))
    }

    /// A question card's typed answer is the one place the island needs the keyboard.
    func testClickInAnEditableTextFieldMakesThePanelKey() {
        XCTAssertTrue(PanelKeyPolicy.mayBecomeKey(forClickOn: NSTextField(string: "")))
        XCTAssertTrue(PanelKeyPolicy.mayBecomeKey(forClickOn: NSTextView()))
    }

    /// The hit view is often a subview of the field (its cell's editor or a
    /// SwiftUI wrapper), so the check walks up to the field.
    func testClickInsideAnEditableTextFieldsSubviewMakesThePanelKey() {
        let field = NSTextField(string: "")
        let inner = NSView()
        field.addSubview(inner)

        XCTAssertTrue(PanelKeyPolicy.mayBecomeKey(forClickOn: inner))
    }

    /// The click into a SwiftUI text field is the one the panel must take the
    /// keyboard for, and AppKit hands it straight to the AppKit text field
    /// SwiftUI puts there, past the hosting view. A real panel, never put on
    /// screen (so it cannot become key and the test takes no focus), checks
    /// it where every click passes: the window.
    @MainActor
    func testAClickIntoASwiftUITextFieldLetsThePanelTakeTheKeyboard() throws {
        struct Card: View {
            @State private var answer = ""
            var body: some View {
                VStack(spacing: 0) {
                    Button("Allow") {}.frame(width: 200, height: 40)
                    TextField("Type an answer", text: $answer).textFieldStyle(.plain).frame(width: 200, height: 40)
                }
                .frame(width: 200, height: 80)
            }
        }
        let panel = KeyablePanel(
            contentRect: NSRect(x: 0, y: 0, width: 200, height: 80),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.isReleasedWhenClosed = false
        let host = NSHostingView(rootView: Card())
        host.frame = NSRect(x: 0, y: 0, width: 200, height: 80)
        panel.contentView = host
        for _ in 0..<3 {
            host.layoutSubtreeIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        }
        func click(at point: NSPoint) throws {
            panel.sendEvent(try XCTUnwrap(NSEvent.mouseEvent(
                with: .leftMouseDown, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: panel.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1
            )))
        }

        // Window coordinates run bottom-up: the button is the top half.
        try click(at: NSPoint(x: 100, y: 60))
        XCTAssertFalse(panel.allowsKeyForTextInput, "a button needs no keyboard")
        try click(at: NSPoint(x: 100, y: 20))
        XCTAssertTrue(panel.allowsKeyForTextInput, "a click into the answer field takes the keyboard")
        XCTAssertFalse(panel.isKeyWindow, "off screen, the test's panel never takes the keyboard for real")
    }

    /// Picking "Other" or opening the remove-idle banner hands the island the
    /// keyboard. Off screen the panel cannot become key, so the test takes none.
    @MainActor
    func testTakingTheKeyboardLetsThePanelBecomeKey() {
        let panel = KeyablePanel(
            contentRect: NSRect(x: 0, y: 0, width: 200, height: 80),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.isReleasedWhenClosed = false
        XCTAssertFalse(panel.canBecomeKey, "the island never takes the keyboard by itself")

        panel.takeKeyboard()

        XCTAssertTrue(panel.canBecomeKey)
        XCTAssertFalse(panel.canBecomeMain)
        XCTAssertFalse(panel.isKeyWindow)
    }
}
