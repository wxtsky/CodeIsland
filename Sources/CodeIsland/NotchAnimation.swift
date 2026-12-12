import AppKit
import QuartzCore
import SwiftUI

enum NotchAnimation {
    /// 展开面板：微弹，有少许回弹感
    static var open: Animation {
        .spring(response: NotchAnimationMetrics.openResponse, dampingFraction: 0.82)
    }
    /// 收起面板：临界阻尼，无过冲（防止 NotchPanelShape 底边露出刘海）
    static var close: Animation {
        .spring(response: NotchAnimationMetrics.closeResponse, dampingFraction: 1.0)
    }
    /// 通知弹出：快速弹跳，用于 completion/approval 自动展开
    static let pop = Animation.spring(response: 0.3, dampingFraction: 0.65)
    /// 微交互：hover 状态变化、按钮高亮等
    static let micro = Animation.easeOut(duration: 0.12)
    /// Hover 预备段：全量展开的延迟计时期间，先给一个轻量的"我看到你了"反馈
    static let hoverPrehover = Animation.easeOut(duration: NotchHoverInteraction.prehoverAnimationDuration)
}

// MARK: - Blur + Fade transition

private struct BlurFadeModifier: ViewModifier {
    let active: Bool
    func body(content: Content) -> some View {
        // No compositingGroup here: macOS 26 renders compositingGroup + blur
        // (even with radius 0 in the identity state) transparent until a forced
        // re-composition, which made the approval card invisible except on hover
        // (issue #100).
        content
            .blur(radius: active ? 5 : 0)
            .opacity(active ? 0 : 1)
    }
}

extension AnyTransition {
    /// Blur out + fade — smoother than plain opacity for notch content switches.
    static var blurFade: AnyTransition {
        .modifier(
            active: BlurFadeModifier(active: true),
            identity: BlurFadeModifier(active: false)
        )
    }
}

// MARK: - MorphText — blur morph on text change

/// Text that briefly blurs when its content changes, creating a smooth "morph" effect.
///
/// Opt in with `streamsRapidly` for sources that push token-level deltas (AiWork /
/// Agentix `stream.text_delta` into the `$` row): those updates swap text
/// immediately instead of morphing, because each change would otherwise restart the
/// blur cycle and leave the label permanently unreadable. Every other caller keeps
/// the original morph behaviour — this is deliberately not a global change.
struct MorphText: View {
    let text: String
    var font: Font = .system(size: 12)
    var color: Color = .white
    var lineLimit: Int? = 1
    /// True only for sources in `SessionSnapshot.rapidStreamingSources`.
    var streamsRapidly: Bool = false
    @Environment(\.panelContentVisibility) private var visibility

    @State private var displayed: String
    @State private var blur: CGFloat = 0
    @State private var generation = 0
    /// Monotonic (`systemUptime`), not wall-clock: an NTP correction or a
    /// sleep/wake that steps the clock backward would make the elapsed test
    /// negative and pin the label into no-morph mode. Same posture as
    /// MascotAnimationGate's wake-drift handling (#225).
    @State private var lastChangeAt: TimeInterval = -.greatestFiniteMagnitude

    /// Updates arriving within this window are treated as a stream, not a morph.
    private static let streamWindow: TimeInterval = 0.22

    init(
        text: String,
        font: Font = .system(size: 12),
        color: Color = .white,
        lineLimit: Int? = 1,
        streamsRapidly: Bool = false
    ) {
        self.text = text
        self.font = font
        self.color = color
        self.lineLimit = lineLimit
        self.streamsRapidly = streamsRapidly
        _displayed = State(initialValue: text)
    }

    var body: some View {
        Text(displayed)
            .font(font)
            .foregroundStyle(color)
            .lineLimit(lineLimit)
            .blur(radius: blur * 4)
            .opacity(1 - blur * 0.15)
            .compositingGroup()
            .onPanelContentHidden {
                generation += 1
                displayImmediately(text)
            }
            .onChange(of: text) { _, newText in
                guard newText != displayed else { return }
                let now = ProcessInfo.processInfo.systemUptime
                let streaming = streamsRapidly
                    && (now - lastChangeAt < Self.streamWindow || blur > 0.01)
                lastChangeAt = now
                generation += 1
                let gen = generation

                if visibility?.isVisible == false || visibility?.isScrolling == true {
                    displayImmediately(newText)
                    return
                }

                if streaming {
                    // Keep the label sharp while content is still arriving.
                    displayed = newText
                    if blur != 0 {
                        withAnimation(.easeOut(duration: 0.12)) { blur = 0 }
                    }
                    return
                }

                withAnimation(.easeOut(duration: 0.1)) { blur = 1 }
                Task { @MainActor in
                    try? await Task.sleep(for: .milliseconds(60))
                    guard gen == generation else { return }
                    // The list started scrolling meanwhile: no second half.
                    if visibility?.isScrolling == true {
                        displayImmediately(newText)
                        return
                    }
                    displayed = newText
                    withAnimation(.easeOut(duration: 0.15)) { blur = 0 }
                }
            }
    }

    private func displayImmediately(_ text: String) {
        var transaction = Transaction(animation: nil)
        transaction.disablesAnimations = true
        withTransaction(transaction) {
            displayed = text
            blur = 0
        }
    }
}

// MARK: - GPU CALayer Shimmer (drop-in replacement for 20fps FrameClock TypingIndicator)

/// Pure CoreAnimation GPU-composited shimmering monospaced label.
/// Drop-in replacement for `TypingIndicator` with identical initializer parameters
/// (`fontSize`, `label`, `bright`, `color`) and zero `FrameClock` / `NSHostingView.layout()` wakeups.
struct GPUTypingIndicator: View {
    let fontSize: CGFloat
    var label: String? = nil
    var bright: Bool = false
    var color: Color? = nil

    @ObservedObject private var animationGate = MascotAnimationGate.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.panelContentVisibility) private var visibility
    @Environment(\.mascotStaticTime) private var staticTimeOverride
    @AppStorage(SettingsKey.islandTheme) private var islandTheme = SettingsDefaults.islandTheme

    private static let sweepDuration: TimeInterval = 2.5

    var body: some View {
        if let label {
            let baseColor: Color = color ?? Palette.ink(1)
            let baseOpacity: Double = bright ? 0.6 : 0.35
            let shouldAnimate = animationGate.animationsActive
                && !reduceMotion
                && (visibility?.isVisible ?? true)
                && staticTimeOverride == nil

            if shouldAnimate {
                // Hidden SwiftUI Text reserves exact intrinsic sizing, baseline, and VoiceOver label;
                // GPUShimmerTextLayerView renders base text + CAGradientLayer shimmer purely on CALayers.
                Text(label)
                    .font(.system(size: fontSize, design: .monospaced))
                    .lineLimit(1)
                    .hidden()
                    .accessibilityLabel(label)
                    .overlay {
                        GPUShimmerTextLayerView(
                            text: label,
                            fontSize: fontSize,
                            baseColor: NSColor(baseColor.opacity(baseOpacity)),
                            inkColor: NSColor(Palette.ink(1)),
                            bright: bright,
                            duration: Self.sweepDuration,
                            themeKey: islandTheme
                        )
                        .allowsHitTesting(false)
                    }
            } else {
                Text(label)
                    .font(.system(size: fontSize, design: .monospaced))
                    .foregroundStyle(baseColor.opacity(baseOpacity))
                    .lineLimit(1)
            }
        }
    }
}

private struct GPUShimmerTextLayerView: NSViewRepresentable {
    let text: String
    let fontSize: CGFloat
    let baseColor: NSColor
    let inkColor: NSColor
    let bright: Bool
    let duration: TimeInterval
    let themeKey: String

    func makeNSView(context: Context) -> GPUShimmerTextNSView {
        let view = GPUShimmerTextNSView()
        view.configure(
            text: text,
            fontSize: fontSize,
            baseColor: baseColor,
            inkColor: inkColor,
            bright: bright,
            duration: duration,
            themeKey: themeKey
        )
        return view
    }

    func updateNSView(_ nsView: GPUShimmerTextNSView, context: Context) {
        nsView.configure(
            text: text,
            fontSize: fontSize,
            baseColor: baseColor,
            inkColor: inkColor,
            bright: bright,
            duration: duration,
            themeKey: themeKey
        )
    }
}

private final class GPUShimmerTextNSView: NSView {
    private static let sweepAnimationKey = "gpuShimmerSweep"
    private static let backingScale: CGFloat = 2.0

    private let baseTextLayer = CALayer()
    private let shimmerContainer = CALayer()
    private let shimmerMaskLayer = CALayer()
    private let gradientLayer = CAGradientLayer()

    private var currentText = ""
    private var currentFontSize: CGFloat = 11
    private var currentBaseColor: NSColor = .white
    private var currentInkColor: NSColor = .white
    private var currentBright = false
    private var currentDuration: TimeInterval = 2.5
    private var lastConfigSignature = ""
    private var lastRenderedSize: CGSize = .zero

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layerContentsRedrawPolicy = .never

        let noActions: [String: CAAction] = [
            "bounds": NSNull(),
            "position": NSNull(),
            "contents": NSNull(),
            "colors": NSNull(),
            "locations": NSNull(),
        ]
        baseTextLayer.actions = noActions
        baseTextLayer.contentsGravity = .resize
        baseTextLayer.contentsScale = Self.backingScale

        shimmerMaskLayer.actions = noActions
        shimmerMaskLayer.contentsGravity = .resize
        shimmerMaskLayer.contentsScale = Self.backingScale

        shimmerContainer.actions = noActions
        shimmerContainer.masksToBounds = true
        shimmerContainer.mask = shimmerMaskLayer

        gradientLayer.actions = noActions
        gradientLayer.startPoint = CGPoint(x: 0, y: 0.5)
        gradientLayer.endPoint = CGPoint(x: 1, y: 0.5)
        shimmerContainer.addSublayer(gradientLayer)

        layer?.addSublayer(baseTextLayer)
        layer?.addSublayer(shimmerContainer)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        baseTextLayer.frame = bounds
        shimmerContainer.frame = bounds
        shimmerMaskLayer.frame = bounds
        CATransaction.commit()

        if bounds.width > 0, bounds.height > 0,
           abs(bounds.width - lastRenderedSize.width) > 0.5 || abs(bounds.height - lastRenderedSize.height) > 0.5 {
            rebuildGlyphBitmapsAndAnimation()
        }
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        updateSweepAnimation()
    }

    override func viewDidHide() {
        super.viewDidHide()
        gradientLayer.removeAnimation(forKey: Self.sweepAnimationKey)
    }

    override func viewDidUnhide() {
        super.viewDidUnhide()
        updateSweepAnimation()
    }

    func configure(
        text: String,
        fontSize: CGFloat,
        baseColor: NSColor,
        inkColor: NSColor,
        bright: Bool,
        duration: TimeInterval,
        themeKey: String
    ) {
        let baseSRGB = baseColor.usingColorSpace(.sRGB) ?? baseColor
        let inkSRGB = inkColor.usingColorSpace(.sRGB) ?? inkColor
        let sig = "\(text)|\(Int((fontSize * 10).rounded()))|\(bright)|\(themeKey)|\(Self.colorKey(baseSRGB))|\(Self.colorKey(inkSRGB))|\(Int((duration * 100).rounded()))"
        guard sig != lastConfigSignature else { return }
        lastConfigSignature = sig

        currentText = text
        currentFontSize = fontSize
        currentBaseColor = baseSRGB
        currentInkColor = inkSRGB
        currentBright = bright
        currentDuration = duration

        configureGradientAppearance()
        if bounds.width > 0, bounds.height > 0 {
            rebuildGlyphBitmapsAndAnimation()
        }
    }

    private func configureGradientAppearance() {
        let peakOpacity: CGFloat = currentBright ? 0.8 : 0.5
        let midOpacity: CGFloat = currentBright ? 0.5 : 0.3
        let clear = currentInkColor.withAlphaComponent(0).cgColor
        let mid = currentInkColor.withAlphaComponent(midOpacity).cgColor
        let peak = currentInkColor.withAlphaComponent(peakOpacity).cgColor

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        gradientLayer.colors = [clear, mid, peak, mid, clear]
        gradientLayer.locations = [
            0.0,
            NSNumber(value: currentBright ? 0.35 : 0.4),
            0.5,
            NSNumber(value: currentBright ? 0.65 : 0.6),
            1.0,
        ]
        CATransaction.commit()
    }

    private func rebuildGlyphBitmapsAndAnimation() {
        let size = bounds.size
        guard size.width > 0, size.height > 0 else { return }
        lastRenderedSize = size

        let baseImage = Self.rasterizeText(
            currentText,
            fontSize: currentFontSize,
            color: currentBaseColor,
            boundsSize: size
        )
        let maskImage = Self.rasterizeText(
            currentText,
            fontSize: currentFontSize,
            color: .white,
            boundsSize: size
        )

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        baseTextLayer.contents = baseImage
        shimmerMaskLayer.contents = maskImage
        let bandWidth: CGFloat = currentBright ? 80 : 60
        gradientLayer.bounds = CGRect(x: 0, y: 0, width: bandWidth, height: size.height)
        gradientLayer.position = CGPoint(x: size.width / 2, y: size.height / 2)
        CATransaction.commit()

        updateSweepAnimation()
    }

    private func updateSweepAnimation() {
        guard window != nil, !isHiddenOrHasHiddenAncestor, bounds.width > 0, bounds.height > 0 else {
            gradientLayer.removeAnimation(forKey: Self.sweepAnimationKey)
            return
        }
        let startPhase: CGFloat = currentBright ? -80 : -60
        let endPhase: CGFloat = currentBright ? 100 : 80
        let midX = bounds.midX

        gradientLayer.removeAnimation(forKey: Self.sweepAnimationKey)
        let anim = CABasicAnimation(keyPath: "position.x")
        anim.fromValue = midX + startPhase
        anim.toValue = midX + endPhase
        anim.duration = max(0.2, currentDuration)
        anim.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        anim.repeatCount = .infinity
        anim.isRemovedOnCompletion = false
        gradientLayer.add(anim, forKey: Self.sweepAnimationKey)
    }

    private static func rasterizeText(
        _ text: String,
        fontSize: CGFloat,
        color: NSColor,
        boundsSize: CGSize
    ) -> CGImage? {
        let pxW = max(2, Int(ceil(boundsSize.width * backingScale)))
        let pxH = max(2, Int(ceil(boundsSize.height * backingScale)))
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(
                  data: nil,
                  width: pxW,
                  height: pxH,
                  bitsPerComponent: 8,
                  bytesPerRow: 0,
                  space: space,
                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
              )
        else { return nil }

        ctx.scaleBy(x: backingScale, y: backingScale)
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)

        let paragraph = NSMutableParagraphStyle()
        paragraph.lineBreakMode = .byTruncatingTail
        let font = NSFont.monospacedSystemFont(ofSize: fontSize, weight: .regular)
        let attrs: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: color,
            .paragraphStyle: paragraph,
        ]
        let attributed = NSAttributedString(string: text, attributes: attrs)
        let textSize = attributed.size()
        let y = max(0, (boundsSize.height - textSize.height) / 2)
        attributed.draw(in: NSRect(x: 0, y: y, width: boundsSize.width, height: textSize.height))
        return ctx.makeImage()
    }

    private static func colorKey(_ c: NSColor) -> String {
        let r = Int((c.redComponent * 255).rounded())
        let g = Int((c.greenComponent * 255).rounded())
        let b = Int((c.blueComponent * 255).rounded())
        let a = Int((c.alphaComponent * 255).rounded())
        return "\(r),\(g),\(b),\(a)"
    }
}

// MARK: - GPU CALayer Waiting Badge Pulse (replaces 20fps FrameClock WaitingBadgePulse)

/// Pure CoreAnimation GPU-composited SF Symbol badge with opacity pulse
/// (`1.0 -> 0.45 -> 1.0`, period `1.0s`, eased) and native CoreAnimation bounce
/// on `bounceValue` changes. Zero `FrameClock` wakeups, zero `NSHostingView.layout()`
/// passes, and zero `ImageRenderer` overhead.
///
/// Drop-in replacement for the waiting badges in `NotchPanelView.swift`
/// (`questionmark.bubble.fill` and `bell.fill`).
struct GPUPulsingSymbolView: View {
    let systemName: String
    let fontSize: CGFloat
    var weight: NSFont.Weight = .bold
    let color: Color
    var bounceValue: Int = 0

    @ObservedObject private var animationGate = MascotAnimationGate.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.panelContentVisibility) private var visibility
    @Environment(\.mascotStaticTime) private var staticTimeOverride
    @AppStorage(SettingsKey.islandTheme) private var islandTheme = SettingsDefaults.islandTheme

    private var swiftUIWeight: Font.Weight {
        switch weight {
        case .ultraLight: return .ultraLight
        case .thin: return .thin
        case .light: return .light
        case .regular: return .regular
        case .medium: return .medium
        case .semibold: return .semibold
        case .bold: return .bold
        case .heavy: return .heavy
        case .black: return .black
        default: return .bold
        }
    }

    var body: some View {
        let shouldPulse = animationGate.animationsActive
            && !reduceMotion
            && (visibility?.isVisible ?? true)
            && staticTimeOverride == nil

        let staticSymbol = Image(systemName: systemName)
            .font(.system(size: fontSize, weight: swiftUIWeight))
            .foregroundStyle(color)

        if shouldPulse {
            staticSymbol
                .hidden()
                .overlay {
                    GPUPulsingSymbolLayerView(
                        systemName: systemName,
                        fontSize: fontSize,
                        weight: weight,
                        color: NSColor(color),
                        themeKey: islandTheme,
                        bounceValue: bounceValue,
                        reduceMotion: reduceMotion
                    )
                    .allowsHitTesting(false)
                }
        } else {
            staticSymbol
                .symbolEffect(.bounce, value: bounceValue)
        }
    }
}

private struct GPUPulsingSymbolLayerView: NSViewRepresentable {
    let systemName: String
    let fontSize: CGFloat
    let weight: NSFont.Weight
    let color: NSColor
    let themeKey: String
    let bounceValue: Int
    let reduceMotion: Bool

    func makeNSView(context: Context) -> GPUPulsingSymbolNSView {
        let view = GPUPulsingSymbolNSView()
        view.configure(
            systemName: systemName,
            fontSize: fontSize,
            weight: weight,
            color: color,
            themeKey: themeKey,
            bounceValue: bounceValue,
            reduceMotion: reduceMotion,
            isInitial: true
        )
        return view
    }

    func updateNSView(_ nsView: GPUPulsingSymbolNSView, context: Context) {
        nsView.configure(
            systemName: systemName,
            fontSize: fontSize,
            weight: weight,
            color: color,
            themeKey: themeKey,
            bounceValue: bounceValue,
            reduceMotion: reduceMotion,
            isInitial: false
        )
    }
}

private final class GPUPulsingSymbolNSView: NSView {
    private static let pulseKey = "gpuWaitingBadgePulse"
    private static let bounceKey = "gpuWaitingBadgeBounce"
    private static let backingScale: CGFloat = 2.0

    private let contentLayer = CALayer()
    private var lastSignature = ""
    private var lastBounceValue: Int = 0

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layerContentsRedrawPolicy = .never
        contentLayer.contentsGravity = .resizeAspect
        contentLayer.contentsScale = Self.backingScale
        contentLayer.actions = [
            "bounds": NSNull(),
            "position": NSNull(),
            "contents": NSNull(),
            "opacity": NSNull(),
            "transform": NSNull(),
        ]
        layer?.addSublayer(contentLayer)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        contentLayer.frame = bounds
        CATransaction.commit()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        updatePulseAnimation()
    }

    override func viewDidHide() {
        super.viewDidHide()
        contentLayer.removeAnimation(forKey: Self.pulseKey)
    }

    override func viewDidUnhide() {
        super.viewDidUnhide()
        updatePulseAnimation()
    }

    func configure(
        systemName: String,
        fontSize: CGFloat,
        weight: NSFont.Weight,
        color: NSColor,
        themeKey: String,
        bounceValue: Int,
        reduceMotion: Bool,
        isInitial: Bool
    ) {
        let srgb = color.usingColorSpace(.sRGB) ?? color
        let sig = "\(systemName)|\(Int((fontSize * 10).rounded()))|\(Int((weight.rawValue * 100).rounded()))|\(themeKey)|\(Int((srgb.redComponent * 255).rounded())),\(Int((srgb.greenComponent * 255).rounded())),\(Int((srgb.blueComponent * 255).rounded()))"
        if sig != lastSignature {
            lastSignature = sig
            let image = Self.rasterizeSymbol(
                systemName: systemName,
                fontSize: fontSize,
                weight: weight,
                color: srgb
            )
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            contentLayer.contents = image
            contentLayer.opacity = 1.0
            CATransaction.commit()
        }

        if isInitial {
            lastBounceValue = bounceValue
        } else if bounceValue != lastBounceValue {
            lastBounceValue = bounceValue
            if !reduceMotion && window != nil && !isHiddenOrHasHiddenAncestor {
                triggerBounceAnimation()
            }
        }

        updatePulseAnimation()
    }

    private func updatePulseAnimation() {
        guard window != nil, !isHiddenOrHasHiddenAncestor else {
            contentLayer.removeAnimation(forKey: Self.pulseKey)
            return
        }
        guard contentLayer.animation(forKey: Self.pulseKey) == nil else { return }
        let anim = CABasicAnimation(keyPath: "opacity")
        anim.fromValue = Float(1.0)
        anim.toValue = Float(0.45)
        anim.duration = 0.5
        anim.autoreverses = true
        anim.repeatCount = .infinity
        anim.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        anim.isRemovedOnCompletion = false
        contentLayer.add(anim, forKey: Self.pulseKey)
    }

    private func triggerBounceAnimation() {
        contentLayer.removeAnimation(forKey: Self.bounceKey)
        let anim = CAKeyframeAnimation(keyPath: "transform.scale")
        anim.values = [1.0, 1.32, 0.92, 1.08, 1.0]
        anim.keyTimes = [0.0, 0.28, 0.58, 0.80, 1.0]
        anim.duration = 0.42
        anim.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        contentLayer.add(anim, forKey: Self.bounceKey)
    }

    private static func rasterizeSymbol(
        systemName: String,
        fontSize: CGFloat,
        weight: NSFont.Weight,
        color: NSColor
    ) -> CGImage? {
        let config = NSImage.SymbolConfiguration(pointSize: fontSize, weight: weight)
        guard let symbol = NSImage(systemSymbolName: systemName, accessibilityDescription: nil)?
            .withSymbolConfiguration(config)
        else { return nil }

        let ptSize = symbol.size
        guard ptSize.width > 0, ptSize.height > 0 else { return nil }
        let pxW = max(2, Int(ceil(ptSize.width * backingScale)))
        let pxH = max(2, Int(ceil(ptSize.height * backingScale)))
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(
                  data: nil,
                  width: pxW,
                  height: pxH,
                  bitsPerComponent: 8,
                  bytesPerRow: 0,
                  space: space,
                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
              )
        else { return nil }

        ctx.scaleBy(x: backingScale, y: backingScale)
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)

        let rect = NSRect(origin: .zero, size: ptSize)
        symbol.draw(in: rect, from: .zero, operation: .sourceOver, fraction: 1.0)
        ctx.setBlendMode(.sourceAtop)
        ctx.setFillColor(color.cgColor)
        ctx.fill(rect)
        return ctx.makeImage()
    }
}

/// Safe generic `ViewModifier` fallback for arbitrary non-symbol views; prefer
/// `GPUPulsingSymbolView` for SF Symbol waiting badges so zero `FrameClock` ticks run.
struct GPUWaitingBadgePulse: ViewModifier {
    @ObservedObject private var animationGate = MascotAnimationGate.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.panelContentVisibility) private var visibility

    func body(content: Content) -> some View {
        if animationGate.animationsActive && !reduceMotion && (visibility?.isVisible ?? true) {
            FrameClock(interval: 0.20) { now in
                content.opacity(0.45 + 0.55 * MascotMotion.glowPulse(now))
            }
        } else {
            content
        }
    }
}
