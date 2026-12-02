import XCTest
@testable import CodeIsland

@MainActor
final class KeepAwakeAssertionControllerTests: XCTestCase {
    private final class Token: NSObject {
        let name: String
        init(name: String) { self.name = name }
    }

    private func makeController() -> (KeepAwakeAssertionController, () -> [String]) {
        var events: [String] = []
        let controller = KeepAwakeAssertionController(
            beginActivity: { options, reason in
                let name = options.contains(.idleDisplaySleepDisabled) ? "display" : "system"
                events.append("begin \(name) \(reason)")
                return Token(name: name)
            },
            endActivity: { token in
                events.append("end \((token as? Token)?.name ?? "?")")
            }
        )
        return (controller, { events })
    }

    func testOffModeNeverHoldsAnAssertion() {
        let (controller, events) = makeController()
        controller.configure(mode: .off)
        controller.update(working: true)
        XCTAssertTrue(events().isEmpty)
    }

    func testWorkAcquiresOnceAndIdleReleases() {
        let (controller, events) = makeController()
        controller.configure(mode: .system)
        XCTAssertTrue(events().isEmpty)

        controller.update(working: true)
        controller.update(working: true)
        XCTAssertEqual(events(), [
            "begin system CodeIsland: agent working",
        ])

        controller.update(working: false)
        controller.update(working: false)
        XCTAssertEqual(events(), [
            "begin system CodeIsland: agent working",
            "end system",
        ])
    }

    func testScreenOptionCanBeChangedWithoutDroppingSystemAssertion() {
        let (controller, events) = makeController()
        controller.configure(mode: .system)
        controller.update(working: true)
        controller.configure(mode: .systemAndDisplay)
        controller.configure(mode: .systemAndDisplay)
        XCTAssertEqual(events(), [
            "begin system CodeIsland: agent working",
            "begin display CodeIsland: agent working",
        ])

        controller.configure(mode: .system)
        XCTAssertEqual(events().last, "end display")
        XCTAssertEqual(events().count, 3)

        controller.stop()
        XCTAssertEqual(events().last, "end system")
    }

    func testStopIsIdempotent() {
        let (controller, events) = makeController()
        controller.configure(mode: .systemAndDisplay)
        controller.update(working: true)
        controller.stop()
        controller.stop()
        XCTAssertEqual(events().filter { $0.hasPrefix("end") }.count, 2)
    }
}
