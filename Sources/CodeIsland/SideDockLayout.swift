import CoreGraphics
import Foundation

/// Pure geometry helpers for positioning and resizing the side-docked pill and
/// expanded vertical drawer cleanly along the left or right screen edge below
/// the menu bar and above the Dock.
enum SideDockLayout {
    static let collapsedPillWidth: CGFloat = 38
    static let prehoverWidthDelta: CGFloat = 5
    static let collapsedPillEstimatedHeight: CGFloat = 74
    static let verticalEdgeMargin: CGFloat = 12
    static let sideExpandedMinWidth: CGFloat = 240
    static let sideExpandedDefaultWidth: CGFloat = 300
    static let sideExpandedMaxWidth: CGFloat = 560
    static let sideExpandedMinHeight: CGFloat = 180
    static let sideExpandedDefaultHeight: CGFloat = 420
    static let sideExpandedMaxHeight: CGFloat = 860

    struct PanelPlacement: Equatable {
        /// Frame of the transparent hosting `NSPanel` in AppKit global coordinates.
        let windowFrame: CGRect
        /// Top-down Y offset inside the hosting `NSPanel` where the collapsed
        /// side pill sits so it tracks `verticalPosition` while keeping the
        /// expanded panel safely above the Dock.
        let collapsedPillTopOffset: CGFloat
        /// Total vertical drag distance available for the collapsed pill.
        let verticalTravel: CGFloat
    }

    static func clampedVerticalPosition(_ raw: Double) -> Double {
        guard raw.isFinite else { return SettingsDefaults.sideVerticalPosition }
        return min(max(raw, 0.0), 1.0)
    }

    static func clampedSideWidth(_ raw: CGFloat, maxWidth: CGFloat) -> CGFloat {
        let upper = max(sideExpandedMinWidth, min(sideExpandedMaxWidth, maxWidth))
        guard raw.isFinite else { return min(sideExpandedDefaultWidth, upper) }
        return min(max(raw, sideExpandedMinWidth), upper)
    }

    static func clampedSideHeight(_ raw: CGFloat, maxHeight: CGFloat) -> CGFloat {
        let upper = max(sideExpandedMinHeight, min(sideExpandedMaxHeight, maxHeight))
        guard raw.isFinite else { return min(sideExpandedDefaultHeight, upper) }
        return min(max(raw, sideExpandedMinHeight), upper)
    }

    static func resizedWidth(
        startWidth: CGFloat,
        deltaX: CGFloat,
        edge: DockEdge,
        maxWidth: CGFloat
    ) -> CGFloat {
        let proposed: CGFloat
        switch edge {
        case .right:
            // Dragging the left/inner edge further left (deltaX < 0) widens.
            proposed = startWidth - deltaX
        case .left:
            // Dragging the right/inner edge further right (deltaX > 0) widens.
            proposed = startWidth + deltaX
        case .top:
            proposed = startWidth
        }
        return clampedSideWidth(proposed, maxWidth: maxWidth)
    }

    static func resizedHeight(
        startHeight: CGFloat,
        deltaY: CGFloat,
        maxHeight: CGFloat
    ) -> CGFloat {
        // In AppKit global coordinates, dragging downward gives deltaY < 0 -> taller.
        clampedSideHeight(startHeight - deltaY, maxHeight: maxHeight)
    }

    static func panelPlacement(
        edge: DockEdge,
        panelSize: CGSize,
        screenFrame: CGRect,
        visibleFrame: CGRect,
        verticalPosition: Double,
        pillHeight: CGFloat = collapsedPillEstimatedHeight
    ) -> PanelPlacement {
        let clampedPos = clampedVerticalPosition(verticalPosition)
        let usableTop = visibleFrame.maxY - verticalEdgeMargin
        let usableBottom = visibleFrame.minY + verticalEdgeMargin
        let usableHeight = max(pillHeight, usableTop - usableBottom)
        let travel = max(0, usableHeight - pillHeight)

        let pillTopY = usableTop - CGFloat(clampedPos) * travel
        let minPanelTopY = min(usableTop, usableBottom + panelSize.height)
        let panelTopY = min(max(pillTopY, minPanelTopY), usableTop)
        let panelOriginY = panelTopY - panelSize.height
        let pillTopOffset = min(
            max(0, panelTopY - pillTopY),
            max(0, panelSize.height - pillHeight)
        )

        let originX: CGFloat
        switch edge {
        case .left:
            originX = screenFrame.minX
        case .right:
            originX = screenFrame.maxX - panelSize.width
        case .top:
            originX = screenFrame.midX - panelSize.width / 2
        }

        return PanelPlacement(
            windowFrame: CGRect(x: originX, y: panelOriginY, width: panelSize.width, height: panelSize.height),
            collapsedPillTopOffset: pillTopOffset,
            verticalTravel: travel
        )
    }

    /// Ensures the expanded card always covers the collapsed pill's Y range
    /// (preventing hover-exit flicker on expand) and stays within the window.
    static func expandedCardTopOffset(
        collapsedPillTopOffset: CGFloat,
        panelHeight: CGFloat,
        measuredCardHeight: CGFloat
    ) -> CGFloat {
        let effectiveCardH = max(collapsedPillEstimatedHeight, min(measuredCardHeight, panelHeight))
        let maxTopOffset = max(0, panelHeight - effectiveCardH)
        return min(max(0, collapsedPillTopOffset), maxTopOffset)
    }

    static func draggedVerticalPosition(
        startPosition: Double,
        deltaY: CGFloat,
        verticalTravel: CGFloat
    ) -> Double {
        let clampedStart = clampedVerticalPosition(startPosition)
        guard verticalTravel > 1 else { return clampedStart }
        // In AppKit global coordinates, positive deltaY moves upward -> smaller top ratio.
        return clampedVerticalPosition(clampedStart - Double(deltaY / verticalTravel))
    }
}
