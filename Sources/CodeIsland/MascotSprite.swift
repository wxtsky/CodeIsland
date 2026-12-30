import CodeIslandCore
import SwiftUI

/// The collapsed bar's mascot, drawn as a small bitmap in a layer of its own:
/// as a live Canvas, every frame laid the whole island out again and went
/// through the GPU renderer, which holds about 45 MB of buffers for as long as
/// anything it draws keeps changing.
struct CollapsedMascotView: View {
    let source: String
    let status: MascotAgentStatus
    let size: CGFloat
    let outcome: MascotOutcome?
    @AppStorage(SettingsKey.mascotSpeed) private var speedPct = SettingsDefaults.mascotSpeed
    @ObservedObject private var animationGate = MascotAnimationGate.shared

    /// The mascots drawn from the clock alone. Some others also run SwiftUI
    /// animations, which a frame rendered on its own does not show.
    private static let spriteSources: Set<String> = ["claude", "codex"]

    var body: some View {
        let mascot = MascotView(source: source, status: status, size: size, outcome: outcome)
        if Self.spriteSources.contains(SessionSnapshot.normalizedSupportedSource(source) ?? source) {
            // Held still (asleep, hidden, Reduce Motion): one frame, no timer.
            MascotSprite(mascot: mascot, size: size, speed: animationGate.animationsActive ? Double(speedPct) / 100 : 0)
                .frame(width: size, height: size)
        } else {
            mascot
        }
    }
}

struct MascotSprite: NSViewRepresentable {
    let mascot: MascotView
    let size: CGFloat
    /// Mascot seconds per second; 0 holds it still.
    let speed: Double

    func makeNSView(context: Context) -> MascotSpriteView { MascotSpriteView() }

    func updateNSView(_ view: MascotSpriteView, context: Context) {
        view.show(self)
    }
}

final class MascotSpriteView: NSView {
    private var sprite: MascotSprite?
    private var renderer: ImageRenderer<AnyView>?
    private var timer: Timer?

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layerContentsRedrawPolicy = .never
        layer?.contentsGravity = .resizeAspect
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    /// Clicks and hovers belong to the bar.
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func show(_ sprite: MascotSprite) {
        self.sprite = sprite
        run()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        run()
    }

    /// Held still, no timer redraws it for a display of another scale.
    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        drawFrame()
    }

    private func run() {
        drawFrame()
        guard window != nil, let sprite, sprite.speed > 0 else {
            timer?.invalidate()
            timer = nil
            return
        }
        guard timer == nil else { return }
        let interval = FrameClock<EmptyView>.collapsedInterval
        let timer = Timer(timeInterval: interval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.drawFrame() }
        }
        timer.tolerance = interval / 5
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    private func drawFrame() {
        guard let sprite, let window else { return }
        let scale = window.backingScaleFactor
        let time = sprite.speed > 0 ? Date.timeIntervalSinceReferenceDate * sprite.speed : nil
        let image = Self.frame(sprite, at: time, scale: scale, renderer: &renderer)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer?.contentsScale = scale
        layer?.contents = image
        CATransaction.commit()
    }

    /// One frame, drawn by Core Graphics into a bitmap the size of the sprite.
    /// Without a time: the pose the mascot holds while animations are off.
    static func frame(_ sprite: MascotSprite, at time: Double?, scale: CGFloat,
                      renderer: inout ImageRenderer<AnyView>?) -> CGImage? {
        let view = AnyView(sprite.mascot.environment(\.mascotStaticTime, time))
        let current = renderer ?? ImageRenderer(content: view)
        current.content = view
        renderer = current
        let pixels = Int((sprite.size * scale).rounded(.up))
        guard pixels > 0, let context = CGContext(
            data: nil, width: pixels, height: pixels, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        ) else { return nil }
        context.scaleBy(x: scale, y: scale)
        current.render(rasterizationScale: scale) { _, draw in draw(context) }
        return context.makeImage()
    }
}
