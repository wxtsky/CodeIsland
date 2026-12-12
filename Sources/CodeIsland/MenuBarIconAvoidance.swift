import AppKit
import CoreGraphics

/// #219 — on external screens the simulated notch sits centered in the menu
/// bar, which can overlap third-party status items (Bartender's bar, iStat
/// menus, …). This helper reads the geometry of visible status-bar windows
/// (bounds/layer/owner only — no Screen Recording permission needed) and
/// nudges the island into the nearest clear gap.
enum MenuBarIconAvoidance {

    /// NSStatusItem windows live on this CGWindow layer.
    private static let statusBarWindowLayer = 25

    /// Never move the island further than this fraction of the screen width
    /// away from its preferred position — a packed menu bar shouldn't shove
    /// the island into a corner.
    static let maxShiftFraction: CGFloat = 0.25

    /// Breathing room kept between the island and the nearest status icon.
    static let margin: CGFloat = 8

    /// X-intervals (AppKit coordinates, in `screen`'s space) of visible
    /// status-bar windows on `screen`'s menu bar, excluding our own windows.
    @MainActor
    static func occupiedMenuBarRanges(on screen: NSScreen) -> [ClosedRange<CGFloat>] {
        guard let windowInfo = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID)
            as? [[String: Any]] else { return [] }

        // CGWindowList uses a global top-left origin anchored at the primary
        // screen; AppKit uses bottom-left. Convert via the primary screen height.
        guard let primary = NSScreen.screens.first else { return [] }
        let primaryHeightCG = primary.frame.maxY

        let menuBarHeight = max(NSStatusBar.system.thickness, screen.frame.maxY - screen.visibleFrame.maxY)
        let menuBarTopY = screen.frame.maxY
        let ownPid = Int32(ProcessInfo.processInfo.processIdentifier)

        var ranges: [ClosedRange<CGFloat>] = []
        for info in windowInfo {
            guard let layer = info[kCGWindowLayer as String] as? Int,
                  layer == statusBarWindowLayer,
                  let ownerPid = info[kCGWindowOwnerPID as String] as? Int32,
                  ownerPid != ownPid,
                  let boundsDict = info[kCGWindowBounds as String] as? [String: CGFloat] else { continue }

            guard let x = boundsDict["X"], let y = boundsDict["Y"],
                  let width = boundsDict["Width"], let height = boundsDict["Height"],
                  width > 0, height > 0 else { continue }

            // Convert the window's CG top-left Y to AppKit bottom-left.
            let appKitMaxY = primaryHeightCG - y
            // Keep only windows whose top edge sits in this screen's menu bar band.
            guard appKitMaxY <= menuBarTopY + 1,
                  appKitMaxY >= menuBarTopY - menuBarHeight - 1 else { continue }
            // And which horizontally belong to this screen.
            let minX = x
            let maxX = x + width
            guard maxX > screen.frame.minX, minX < screen.frame.maxX else { continue }

            ranges.append(max(minX, screen.frame.minX)...min(maxX, screen.frame.maxX))
        }
        return ranges
    }

    /// Pure placement: returns the X for `panelWidth` that avoids `occupied`
    /// ranges while staying as close to `preferredX` as possible. Works cleanly
    /// across narrow (96pt) through ultra-wide (`screenWidth - 40`) collapsed
    /// bars without pushing offscreen or oscillating on near-equal gaps.
    static func resolvedX(
        preferredX: CGFloat,
        panelWidth: CGFloat,
        occupied: [ClosedRange<CGFloat>],
        screenMinX: CGFloat,
        screenMaxX: CGFloat,
        maxShift: CGFloat
    ) -> CGFloat {
        guard preferredX.isFinite,
              panelWidth.isFinite, panelWidth > 0,
              screenMinX.isFinite, screenMaxX.isFinite,
              screenMaxX > screenMinX else {
            return preferredX
        }

        let maxOriginX = screenMaxX - panelWidth
        guard maxOriginX >= screenMinX else {
            return screenMinX
        }

        let baseX = min(max(preferredX, screenMinX), maxOriginX)
        let allowedShift = maxShift.isFinite ? max(0, maxShift) : 0
        guard allowedShift > 0 else { return baseX }

        let merged = mergeRanges(occupied)
        guard overlaps(x: baseX, width: panelWidth, ranges: merged) else { return baseX }

        var candidates: [CGFloat] = []
        candidates.reserveCapacity(merged.count * 2)
        for range in merged {
            candidates.append(range.lowerBound - margin - panelWidth) // slide in on the left
            candidates.append(range.upperBound + margin)              // slide in on the right
        }

        let viable = candidates.filter { x in
            x >= screenMinX
                && x <= maxOriginX
                && abs(x - baseX) <= allowedShift
                && !overlaps(x: x, width: panelWidth, ranges: merged)
        }

        // Break near-equal distance ties deterministically so sub-pixel jitter
        // from CGWindowList bounds never oscillates left/right between ticks.
        return viable.min { a, b in
            let da = abs(a - baseX)
            let db = abs(b - baseX)
            if abs(da - db) > 0.5 { return da < db }
            return a < b
        } ?? baseX
    }

    static func mergeRanges(_ ranges: [ClosedRange<CGFloat>]) -> [ClosedRange<CGFloat>] {
        let valid = ranges.filter { $0.lowerBound.isFinite && $0.upperBound.isFinite }
        guard !valid.isEmpty else { return [] }
        let sorted = valid.sorted { $0.lowerBound < $1.lowerBound }
        var merged: [ClosedRange<CGFloat>] = [sorted[0]]
        for range in sorted.dropFirst() {
            let last = merged[merged.count - 1]
            if range.lowerBound <= last.upperBound + margin {
                merged[merged.count - 1] = last.lowerBound...max(last.upperBound, range.upperBound)
            } else {
                merged.append(range)
            }
        }
        return merged
    }

    private static func overlaps(x: CGFloat, width: CGFloat, ranges: [ClosedRange<CGFloat>]) -> Bool {
        guard width >= 0 else { return false }
        let panelRange = x...(x + width)
        return ranges.contains { $0.overlaps(panelRange) }
    }
}
