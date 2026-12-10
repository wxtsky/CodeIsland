import AppKit
import Foundation

/// Pure geometry and preference bounds shared between `PanelWindowController`
/// and `NotchPanelView` (plus `SettingsView`) so window sizing, collapsed/expanded
/// width unlocking, and adaptive label budgets stay in lockstep.
enum PanelLayoutMetrics {
    // MARK: - Preference keys & bounds

    static let collapsedWidthScaleKey = "collapsedWidthScale"
    static let defaultCollapsedWidthScale = 100
    static let collapsedWidthScaleRange: ClosedRange<Int> = 10...600
    static let collapsedWidthScaleStep = 1

    static let expandedPanelWidthKey = "expandedPanelWidth"
    static let defaultExpandedPanelWidth: CGFloat = 580
    static let minExpandedPanelWidth: CGFloat = 340
    static let maxExpandedPanelWidthCap: CGFloat = 2400
    static let expandedPanelWidthStep: CGFloat = 10

    /// Horizontal screen-edge margin (split evenly left & right).
    static let screenHorizontalMargin: CGFloat = 40
    /// Minimum readable width for the collapsed bar (mascot + badge/count).
    static let minSafeCompactWidth: CGFloat = 72
    /// Horizontal breathing room added to the collapsed NSPanel window for
    /// `NotchPanelShape` top shoulder extensions (3pt each side) and prehover widen/scale.
    static let collapsedWindowHorizontalSlack: CGFloat = 20
    /// Vertical breathing room added to the collapsed NSPanel window for
    /// prehover scale and anti-aliased bottom corners.
    static let collapsedWindowVerticalSlack: CGFloat = 8

    // MARK: - Clamping & preference readers

    static func clampedCollapsedWidthScale(_ raw: Int) -> Int {
        min(max(raw, collapsedWidthScaleRange.lowerBound), collapsedWidthScaleRange.upperBound)
    }

    static func storedCollapsedWidthScale(defaults: UserDefaults = .standard) -> Int {
        guard defaults.object(forKey: collapsedWidthScaleKey) != nil else {
            return defaultCollapsedWidthScale
        }
        return clampedCollapsedWidthScale(defaults.integer(forKey: collapsedWidthScaleKey))
    }

    static func maxAvailablePanelWidth(screenWidth: CGFloat) -> CGFloat {
        guard screenWidth.isFinite, screenWidth > 0 else { return defaultExpandedPanelWidth }
        return max(minSafeCompactWidth, screenWidth - screenHorizontalMargin)
    }

    static func expandedPanelWidthRange(screenWidth: CGFloat) -> ClosedRange<CGFloat> {
        let screenCap = screenWidth.isFinite && screenWidth > 0
            ? screenWidth - screenHorizontalMargin
            : maxExpandedPanelWidthCap
        let upper = max(minExpandedPanelWidth, min(maxExpandedPanelWidthCap, screenCap))
        return minExpandedPanelWidth...upper
    }

    static func storedExpandedPanelWidth(defaults: UserDefaults = .standard) -> CGFloat {
        guard defaults.object(forKey: expandedPanelWidthKey) != nil else {
            return defaultExpandedPanelWidth
        }
        let raw = CGFloat(defaults.double(forKey: expandedPanelWidthKey))
        guard raw.isFinite, raw > 0 else { return defaultExpandedPanelWidth }
        return raw
    }

    // MARK: - Collapsed width math

    /// Scaled central notch span. Unlike the legacy implementation, this applies
    /// symmetrically on both notched and non-notched displays so users can freely
    /// narrow or widen the collapsed island.
    static func effectiveNotchWidth(
        notchW: CGFloat,
        collapsedWidthScale: Int,
        hasNotch: Bool,
        screenWidth: CGFloat = .greatestFiniteMagnitude
    ) -> CGFloat {
        _ = hasNotch
        let clampedScale = clampedCollapsedWidthScale(collapsedWidthScale)
        let scaled = max(0, notchW) * CGFloat(clampedScale) / 100.0
        guard screenWidth.isFinite, screenWidth > 0 else { return scaled }
        return min(scaled, maxAvailablePanelWidth(screenWidth: screenWidth))
    }

    /// Wing width beside the center span. Matches `mascotSize + 14` at 100%+,
    /// tightens smoothly down to `mascotSize + 4` at 50%, and further down to
    /// `mascotSize + 1` toward 10% so ultra-narrow pills stay slim.
    static func compactWingWidth(mascotSize: CGFloat, collapsedWidthScale: Int) -> CGFloat {
        let clampedScale = clampedCollapsedWidthScale(collapsedWidthScale)
        guard clampedScale < 100 else { return mascotSize + 14 }
        if clampedScale >= 50 {
            let t = CGFloat(clampedScale - 50) / 50.0
            return mascotSize + 4 + 10 * min(max(t, 0), 1)
        }
        let lower = collapsedWidthScaleRange.lowerBound
        let span = CGFloat(max(1, 50 - lower))
        let t = CGFloat(clampedScale - lower) / span
        return mascotSize + 1 + 3 * min(max(t, 0), 1)
    }

    /// Extra status & tool-status reserve split between the wings. Matches the
    /// legacy reserve at 100%+, scales linearly down to 50%, and tapers smoothly
    /// toward zero below 50% so ultra-narrow pills are not artificially bloated.
    static func collapsedStatusExtra(
        isIdle: Bool,
        showToolStatus: Bool,
        hasNotch: Bool,
        screenWidth: CGFloat,
        collapsedWidthScale: Int
    ) -> CGFloat {
        let statusBase: CGFloat = isIdle ? 0 : 20
        let toolBase: CGFloat = showToolStatus
            ? (hasNotch ? screenWidth * 0.03 : screenWidth * 0.04)
            : 0
        let total = statusBase + toolBase
        let clampedScale = clampedCollapsedWidthScale(collapsedWidthScale)
        guard clampedScale < 100 else { return total }
        let linear = CGFloat(clampedScale) / 100.0
        if clampedScale >= 50 {
            return total * linear
        }
        return total * linear * (CGFloat(clampedScale) / 50.0)
    }

    /// Runtime collapsed bar width, safely clamped to `[minSafeCompactWidth, screenWidth - 40]`.
    static func collapsedPanelWidth(
        notchW: CGFloat,
        mascotSize: CGFloat,
        collapsedWidthScale: Int,
        hasNotch: Bool,
        isIdle: Bool,
        showToolStatus: Bool,
        screenWidth: CGFloat,
        prehoverExtra: CGFloat = 0,
        quotaExtraWidth: CGFloat = 0,
        rightWingReserve: CGFloat = 0
    ) -> CGFloat {
        let effectiveNW = effectiveNotchWidth(
            notchW: notchW,
            collapsedWidthScale: collapsedWidthScale,
            hasNotch: hasNotch,
            screenWidth: screenWidth
        )
        let wing = compactWingWidth(mascotSize: mascotSize, collapsedWidthScale: collapsedWidthScale)
        let statusExtra = collapsedStatusExtra(
            isIdle: isIdle,
            showToolStatus: showToolStatus,
            hasNotch: hasNotch,
            screenWidth: screenWidth,
            collapsedWidthScale: collapsedWidthScale
        )
        let raw = effectiveNW + wing * 2 + statusExtra + prehoverExtra + quotaExtraWidth + rightWingReserve
        let maxW = maxAvailablePanelWidth(screenWidth: screenWidth)
        return min(max(raw, minSafeCompactWidth), maxW)
    }

    // MARK: - Expanded width & adaptive label budgets

    /// Runtime expanded panel width, clamped cleanly to `expandedPanelWidthRange(screenWidth:)`.
    static func expandedPanelWidth(
        preferredWidth: CGFloat,
        effectiveNotchW: CGFloat = 0,
        screenWidth: CGFloat
    ) -> CGFloat {
        _ = effectiveNotchW
        let range = expandedPanelWidthRange(screenWidth: screenWidth)
        let target = (preferredWidth.isFinite && preferredWidth > 0) ? preferredWidth : defaultExpandedPanelWidth
        return min(max(target, range.lowerBound), range.upperBound)
    }

    /// Adaptive max width for the collapsed tool name label: contracts smoothly
    /// down to 56pt when narrow, holds 120pt around default (~340pt), and expands
    /// up to 480pt when widened.
    static func toolNameMaxWidth(collapsedWidth: CGFloat) -> CGFloat {
        if collapsedWidth <= 340 {
            let t = min(max((collapsedWidth - 140) / 200, 0), 1)
            return 56 + (120 - 56) * t
        }
        return min(480, 120 + (collapsedWidth - 340) * 0.45)
    }

    /// Adaptive max width for the collapsed project/context label: contracts smoothly
    /// down to 60pt when narrow, holds 120pt around default (~340pt), and expands
    /// up to 360pt when widened.
    static func contextLabelMaxWidth(collapsedWidth: CGFloat) -> CGFloat {
        if collapsedWidth <= 340 {
            let t = min(max((collapsedWidth - 140) / 200, 0), 1)
            return 60 + (120 - 60) * t
        }
        return min(360, 120 + (collapsedWidth - 340) * 0.35)
    }

    // MARK: - NSPanel backing window size

    /// Exact `NSPanel` window size shared by `PanelWindowController` and `NotchPanelView`.
    /// When collapsed, sizes tightly around the collapsed bar so WindowServer and
    /// CoreAnimation/RenderBox allocate a minimal backing surface instead of an
    /// always-expanded full-screen-height window.
    static func panelWindowSize(
        isExpanded: Bool,
        collapsedWidth: CGFloat,
        expandedWidth: CGFloat,
        collapsedHeight: CGFloat,
        expandedHeight: CGFloat,
        screenWidth: CGFloat,
        visibleHeight: CGFloat,
        collapsedHorizontalOverflow: CGFloat = 0
    ) -> NSSize {
        let maxW = maxAvailablePanelWidth(screenWidth: screenWidth)
        let safeCollapsedH = max(15, collapsedHeight)
        let maxH = visibleHeight.isFinite && visibleHeight > 0
            ? max(safeCollapsedH, visibleHeight)
            : max(safeCollapsedH, expandedHeight)

        if isExpanded {
            let range = expandedPanelWidthRange(screenWidth: screenWidth)
            let w = min(max(expandedWidth, range.lowerBound), maxW)
            let h = min(max(expandedHeight, safeCollapsedH), maxH)
            return NSSize(width: ceil(w), height: ceil(h))
        }

        let overflow = max(0, collapsedHorizontalOverflow)
        let rawCollapsedW = collapsedWidth + collapsedWindowHorizontalSlack + overflow
        let w = min(max(rawCollapsedW, minSafeCompactWidth), maxW)
        let h = min(max(safeCollapsedH + collapsedWindowVerticalSlack, 24), maxH)
        return NSSize(width: ceil(w), height: ceil(h))
    }
}
