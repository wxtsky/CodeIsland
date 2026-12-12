import CoreGraphics
import XCTest
@testable import CodeIsland

final class SideDockLayoutTests: XCTestCase {
    private let screenFrame = CGRect(x: 0, y: 0, width: 1440, height: 900)
    private let visibleFrame = CGRect(x: 0, y: 70, width: 1440, height: 805)
    private let panelSize = CGSize(width: 620, height: 510)

    func testRightAndLeftEdgeAlignment() {
        let rightPlacement = SideDockLayout.panelPlacement(
            edge: .right,
            panelSize: panelSize,
            screenFrame: screenFrame,
            visibleFrame: visibleFrame,
            verticalPosition: 0.25
        )
        XCTAssertEqual(rightPlacement.windowFrame.maxX, screenFrame.maxX, accuracy: 0.001)

        let leftPlacement = SideDockLayout.panelPlacement(
            edge: .left,
            panelSize: panelSize,
            screenFrame: screenFrame,
            visibleFrame: visibleFrame,
            verticalPosition: 0.25
        )
        XCTAssertEqual(leftPlacement.windowFrame.minX, screenFrame.minX, accuracy: 0.001)
    }

    func testVerticalBoundsStayClearOfMenuBarAndDock() {
        let topPlacement = SideDockLayout.panelPlacement(
            edge: .right,
            panelSize: panelSize,
            screenFrame: screenFrame,
            visibleFrame: visibleFrame,
            verticalPosition: 0.0
        )
        XCTAssertLessThanOrEqual(
            topPlacement.windowFrame.maxY,
            visibleFrame.maxY - SideDockLayout.verticalEdgeMargin + 0.001
        )
        XCTAssertEqual(topPlacement.collapsedPillTopOffset, 0, accuracy: 0.001)

        let bottomPlacement = SideDockLayout.panelPlacement(
            edge: .right,
            panelSize: panelSize,
            screenFrame: screenFrame,
            visibleFrame: visibleFrame,
            verticalPosition: 1.0
        )
        XCTAssertGreaterThanOrEqual(
            bottomPlacement.windowFrame.minY,
            visibleFrame.minY + SideDockLayout.verticalEdgeMargin - 0.001
        )
    }

    func testExpandedCardAlwaysCoversCollapsedPillWithinWindow() {
        let positions = [0.0, 0.25, 0.5, 0.75, 0.95, 1.0]
        let heights: [CGFloat] = [120, 260, 400, 510]

        for pos in positions {
            let placement = SideDockLayout.panelPlacement(
                edge: .right,
                panelSize: panelSize,
                screenFrame: screenFrame,
                visibleFrame: visibleFrame,
                verticalPosition: pos
            )
            let pillTop = placement.collapsedPillTopOffset
            let pillBottom = pillTop + SideDockLayout.collapsedPillEstimatedHeight

            for measuredH in heights {
                let effectiveCardH = max(
                    SideDockLayout.collapsedPillEstimatedHeight,
                    min(measuredH, panelSize.height)
                )
                let expandedTop = SideDockLayout.expandedCardTopOffset(
                    collapsedPillTopOffset: pillTop,
                    panelHeight: panelSize.height,
                    measuredCardHeight: measuredH
                )
                XCTAssertLessThanOrEqual(expandedTop, pillTop + 0.001)
                XCTAssertGreaterThanOrEqual(expandedTop + effectiveCardH, pillBottom - 0.001)
                XCTAssertLessThanOrEqual(expandedTop + effectiveCardH, panelSize.height + 0.001)
            }
        }
    }

    func testDraggedVerticalPositionMovesOppositeToAppKitDeltaYAndClamps() {
        let travel: CGFloat = 700
        let upRatio = SideDockLayout.draggedVerticalPosition(
            startPosition: 0.5,
            deltaY: 140,
            verticalTravel: travel
        )
        XCTAssertEqual(upRatio, 0.3, accuracy: 0.001)

        let clampedMin = SideDockLayout.draggedVerticalPosition(
            startPosition: 0.1,
            deltaY: 500,
            verticalTravel: travel
        )
        XCTAssertEqual(clampedMin, 0.0, accuracy: 0.001)

        let clampedMax = SideDockLayout.draggedVerticalPosition(
            startPosition: 0.9,
            deltaY: -500,
            verticalTravel: travel
        )
        XCTAssertEqual(clampedMax, 1.0, accuracy: 0.001)
    }

    func testSideResizeWidthAndHeightClamping() {
        // Right edge: dragging left (negative deltaX) widens
        XCTAssertEqual(
            SideDockLayout.resizedWidth(startWidth: 320, deltaX: -80, edge: .right, maxWidth: 560),
            400,
            accuracy: 0.001
        )
        // Left edge: dragging right (positive deltaX) widens
        XCTAssertEqual(
            SideDockLayout.resizedWidth(startWidth: 320, deltaX: 80, edge: .left, maxWidth: 560),
            400,
            accuracy: 0.001
        )
        // Clamp to min/max width
        XCTAssertEqual(
            SideDockLayout.resizedWidth(startWidth: 320, deltaX: 200, edge: .right, maxWidth: 560),
            SideDockLayout.sideExpandedMinWidth,
            accuracy: 0.001
        )
        XCTAssertEqual(
            SideDockLayout.resizedWidth(startWidth: 320, deltaX: -400, edge: .right, maxWidth: 500),
            500,
            accuracy: 0.001
        )
        // Height: dragging down (negative deltaY in AppKit) grows height
        XCTAssertEqual(
            SideDockLayout.resizedHeight(startHeight: 620, deltaY: -100, maxHeight: 780),
            720,
            accuracy: 0.001
        )
        XCTAssertEqual(
            SideDockLayout.resizedHeight(startHeight: 620, deltaY: -400, maxHeight: 780),
            780,
            accuracy: 0.001
        )
        XCTAssertEqual(
            SideDockLayout.resizedHeight(startHeight: 350, deltaY: 200, maxHeight: 780),
            SideDockLayout.sideExpandedMinHeight,
            accuracy: 0.001
        )
    }
}
