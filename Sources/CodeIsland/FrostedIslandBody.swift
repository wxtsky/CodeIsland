import AppKit
import SwiftUI

/// The expanded portion below the menu bar. Only this area samples the windows behind the island.
struct FrostedIslandBody: View {
    let palette: Palette
    private static let radius: CGFloat = 24

    var body: some View {
        let outline = UnevenRoundedRectangle(
            bottomLeadingRadius: Self.radius, bottomTrailingRadius: Self.radius, style: .circular
        )
        ZStack {
            IslandBackdrop()
            outline.fill(palette.panel.opacity(0.25))
            outline.strokeBorder(palette.ink.opacity(0.18), lineWidth: 0.5)
        }
    }

    private struct IslandBackdrop: NSViewRepresentable {
        // WindowServer uses this mask for the blur itself. Stretch the flat center;
        // the lower corners retain their radius as cards grow or shrink.
        private static let mask: NSImage = {
            let r = FrostedIslandBody.radius
            let size = NSSize(width: 2 * r + 1, height: 2 * r + 1)
            let image = NSImage(size: size, flipped: false) { rect in
                NSColor.black.setFill()
                NSBezierPath(roundedRect: rect, xRadius: r, yRadius: r).fill()
                NSBezierPath(rect: NSRect(x: 0, y: r, width: rect.width, height: rect.height - r)).fill()
                return true
            }
            image.capInsets = NSEdgeInsets(top: r, left: r, bottom: r, right: r)
            image.resizingMode = .stretch
            return image
        }()

        func makeNSView(context: Context) -> NSVisualEffectView {
            let view = NSVisualEffectView()
            view.blendingMode = .behindWindow
            view.material = .popover
            view.appearance = NSAppearance(named: .vibrantDark)
            view.state = .active
            view.maskImage = Self.mask
            return view
        }

        func updateNSView(_ view: NSVisualEffectView, context: Context) {}
    }
}
