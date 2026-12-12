import AppKit
import QuartzCore
import SwiftUI

/// Shared frame driver for every pixel mascot (#225 → all mascots).
///
/// Ticks with the MascotAnimationGate plumbing that PixelCharacterView
/// pioneered, so ALL mascots — not just Clawd — stop their per-frame Canvas
/// redraws when the panel is hidden/occluded or the machine is asleep, and
/// re-anchor their schedules on wake instead of replaying every missed tick in
/// a catch-up burst. On the Mac the ticks come from FrameClock, the island's
/// one 20 fps clock: a TimelineView this fast updates on every display frame,
/// and laid the whole panel out each time (#381). The iOS companion keeps
/// `TimelineView(.periodic)`.
///
/// `content` receives the mascot-local time `t` (already scaled by the user's
/// animation-speed setting), exactly like the raw pattern it replaces:
///
///     MascotTimeline(interval: 0.05) { t in workCanvas(t: t) }
///
/// The effective interval is clamped to `minInterval` (20 fps): a menu-bar-
/// sized pixel sprite gains nothing perceivable above that, and the wasted
/// wakeups were a real contributor to "CodeIsland makes my Mac warm" (#14).
struct MascotTimeline<Content: View>: View {
    /// Floor for all mascot frame intervals — 20 fps.
    static var minInterval: TimeInterval { 0.05 }

    let interval: TimeInterval
    /// Time handed to `content` for the single static frame rendered while
    /// animations are gated off.
    var staticTime: Double = 0
    @ViewBuilder let content: (Double) -> Content

    @Environment(\.mascotSpeed) private var speed
    @Environment(\.mascotAnimationsActive) private var animationsActive
    @Environment(\.mascotAnimationEpoch) private var animationEpoch
    @Environment(\.mascotStaticTime) private var staticTimeOverride

    var body: some View {
        // Animation speed "Off" holds the mascot still: a clock would only
        // redraw the same frame.
        if animationsActive && speed > 0 {
            #if os(macOS)
            // Not TimelineView: see FrameClock.
            FrameClock(interval: max(interval, Self.minInterval)) { now in
                content(now * speed)
            }
            .id(animationEpoch)
            #else
            TimelineView(.periodic(from: .now, by: max(interval, Self.minInterval))) { ctx in
                content(ctx.date.timeIntervalSinceReferenceDate * speed)
            }
            .id(animationEpoch)
            #endif
        } else {
            content(staticTimeOverride ?? staticTime)
        }
    }
}

// MARK: - Sleep z

/// One of the z's floating up from a sleeping mascot, `fontSize` points tall.
/// It is laid out at `fullSize`, the largest it gets, and scaled down to
/// `fontSize` when drawn, so a frame only changes how it is drawn: a font size
/// or text colour changing every frame made SwiftUI resolve the text again and
/// lay the island out around it on every frame (#381).
struct MascotSleepZ: View {
    let fontSize: CGFloat
    let fullSize: CGFloat
    let color: Color
    let opacity: Double

    var body: some View {
        Text("z")
            .font(.system(size: fullSize, weight: .black, design: .monospaced))
            .foregroundStyle(color)
            .opacity(opacity)
            .scaleEffect(fontSize / fullSize)
    }
}

// MARK: - Alert glow

/// The soft glow behind a mascot that is waiting on you, pulsing once a
/// second. Uses a blur-free radial gradient in static/sprite-rasterize mode
/// and a GPU-composited CoreAnimation `CALayer` opacity `CABasicAnimation`
/// when live — zero SwiftUI `.blur` passes and zero `FrameClock` ticks.
struct MascotAlertGlow: View {
    let color: Color
    /// Opacity at the top of the pulse.
    let peak: Double
    let size: CGFloat
    /// Diameter, as a fraction of the mascot's size.
    var scale: CGFloat = 0.8

    @Environment(\.mascotSpeed) private var speed
    @Environment(\.mascotAnimationsActive) private var animationsActive
    @Environment(\.mascotStaticTime) private var staticTimeOverride
    @Environment(\.panelContentVisibility) private var visibility

    var body: some View {
        let diameter = max(2, size * scale * 1.15)
        let shouldAnimate = animationsActive && speed > 0 && staticTimeOverride == nil && (visibility?.isVisible ?? true)
        if shouldAnimate {
            MascotAlertGlowLayerView(
                color: NSColor(color),
                peak: peak,
                diameter: diameter,
                speed: speed
            )
            .frame(width: diameter, height: diameter)
            .allowsHitTesting(false)
        } else {
            let t = staticTimeOverride ?? 0
            Circle()
                .fill(
                    RadialGradient(
                        stops: [
                            .init(color: color, location: 0.0),
                            .init(color: color.opacity(0.85), location: 0.55),
                            .init(color: color.opacity(0.0), location: 1.0),
                        ],
                        center: .center,
                        startRadius: 0,
                        endRadius: diameter / 2
                    )
                )
                .frame(width: diameter, height: diameter)
                .opacity(peak * MascotMotion.glowPulse(t))
        }
    }
}

private struct MascotAlertGlowLayerView: NSViewRepresentable {
    let color: NSColor
    let peak: Double
    let diameter: CGFloat
    let speed: Double

    func makeNSView(context: Context) -> MascotAlertGlowNSView {
        let view = MascotAlertGlowNSView()
        view.configure(color: color, peak: peak, diameter: diameter, speed: speed)
        return view
    }

    func updateNSView(_ nsView: MascotAlertGlowNSView, context: Context) {
        nsView.configure(color: color, peak: peak, diameter: diameter, speed: speed)
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: MascotAlertGlowNSView, context: Context) -> CGSize? {
        CGSize(width: diameter, height: diameter)
    }
}

private final class MascotAlertGlowNSView: NSView {
    private let glowLayer = CALayer()
    private var lastSignature: String = ""
    private var currentPeak: Double = 0.12
    private var currentSpeed: Double = 1.0

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layerContentsRedrawPolicy = .never
        glowLayer.actions = ["opacity": NSNull(), "bounds": NSNull(), "position": NSNull(), "contents": NSNull()]
        glowLayer.contentsGravity = .resizeAspect
        layer?.addSublayer(glowLayer)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        glowLayer.frame = bounds
        CATransaction.commit()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        updateAnimationState()
    }

    override func viewDidHide() {
        super.viewDidHide()
        glowLayer.removeAnimation(forKey: "glowPulse")
    }

    override func viewDidUnhide() {
        super.viewDidUnhide()
        updateAnimationState()
    }

    func configure(color: NSColor, peak: Double, diameter: CGFloat, speed: Double) {
        let srgb = color.usingColorSpace(.sRGB) ?? color
        let r = Int((srgb.redComponent * 255).rounded())
        let g = Int((srgb.greenComponent * 255).rounded())
        let b = Int((srgb.blueComponent * 255).rounded())
        let px = max(4, Int(ceil(diameter * 2)))
        let speedBucket = Int((speed * 100).rounded())
        let peakBucket = Int((peak * 1000).rounded())
        let sig = "\(r):\(g):\(b):\(px):\(peakBucket):\(speedBucket)"
        guard sig != lastSignature else { return }
        lastSignature = sig
        currentPeak = peak
        currentSpeed = speed

        glowLayer.contents = Self.makeRadialGlowImage(r: srgb.redComponent, g: srgb.greenComponent, b: srgb.blueComponent, px: px)
        glowLayer.contentsScale = 2.0
        glowLayer.opacity = Float(peak)
        updateAnimationState()
    }

    private func updateAnimationState() {
        guard window != nil, !isHiddenOrHasHiddenAncestor, currentSpeed > 0 else {
            glowLayer.removeAnimation(forKey: "glowPulse")
            return
        }
        glowLayer.removeAnimation(forKey: "glowPulse")
        let anim = CABasicAnimation(keyPath: "opacity")
        anim.fromValue = Float(currentPeak)
        anim.toValue = Float(0.0)
        anim.duration = max(0.1, 0.5 / currentSpeed)
        anim.autoreverses = true
        anim.repeatCount = .infinity
        anim.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        anim.isRemovedOnCompletion = false
        glowLayer.add(anim, forKey: "glowPulse")
    }

    private static func makeRadialGlowImage(r: CGFloat, g: CGFloat, b: CGFloat, px: Int) -> CGImage? {
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(
                  data: nil,
                  width: px,
                  height: px,
                  bitsPerComponent: 8,
                  bytesPerRow: 0,
                  space: space,
                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
              )
        else { return nil }
        let colors: [CGColor] = [
            CGColor(colorSpace: space, components: [r, g, b, 1.0])!,
            CGColor(colorSpace: space, components: [r, g, b, 0.85])!,
            CGColor(colorSpace: space, components: [r, g, b, 0.0])!,
        ]
        let locations: [CGFloat] = [0.0, 0.55, 1.0]
        guard let gradient = CGGradient(colorsSpace: space, colors: colors as CFArray, locations: locations) else {
            return nil
        }
        let center = CGPoint(x: CGFloat(px) / 2, y: CGFloat(px) / 2)
        ctx.drawRadialGradient(
            gradient,
            startCenter: center,
            startRadius: 0,
            endCenter: center,
            endRadius: CGFloat(px) / 2,
            options: [.drawsBeforeStartLocation]
        )
        return ctx.makeImage()
    }
}

// MARK: - Static-frame override (render harness)

private struct MascotStaticTimeKey: EnvironmentKey {
    static let defaultValue: Double? = nil
}

extension EnvironmentValues {
    /// When set (and animations are gated off), MascotTimeline renders its
    /// single static frame at this timeline instant instead of `staticTime`.
    /// Used by the offscreen contact-sheet harness to inspect specific frames.
    var mascotStaticTime: Double? {
        get { self[MascotStaticTimeKey.self] }
        set { self[MascotStaticTimeKey.self] = newValue }
    }
}
