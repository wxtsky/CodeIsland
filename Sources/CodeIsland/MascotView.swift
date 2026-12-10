import SwiftUI
import CodeIslandCore

// MARK: - Mascot Animation Speed Environment

private struct MascotSpeedKey: EnvironmentKey {
    static let defaultValue: Double = 1.0
}

extension EnvironmentValues {
    var mascotSpeed: Double {
        get { self[MascotSpeedKey.self] }
        set { self[MascotSpeedKey.self] = newValue }
    }
}

/// Routes a CLI source identifier to the correct pixel mascot view.
///
/// At runtime, renders through `MascotSpriteLayerView` (pre-rasterized 2×
/// sprite frames driven purely on the GPU via `CAKeyframeAnimation` on a
/// `CALayer`) so animating mascots incur zero `FrameClock` wakeups, zero
/// `NSHostingView.layout()` passes, and zero continuous Metal RenderBox work.
///
/// In static/offscreen/contact-sheet modes (`mascotStaticTime != nil`,
/// `mascotAnimationsActive == false`, or speed 0), renders the live SwiftUI
/// mascot directly so `ImageRenderer` and snapshot tests remain 100% compatible.
struct MascotView: View {
    let source: String
    let status: MascotAgentStatus
    var size: CGFloat = 27
    /// How the turn ended, for the Pixel critter's done / error poses. The
    /// classic mascots ignore it.
    var outcome: MascotOutcome? = nil
    @AppStorage(SettingsKey.mascotSpeed) private var speedPct = SettingsDefaults.mascotSpeed
    @AppStorage(SettingsKey.mascotStyle) private var mascotStyle = SettingsDefaults.mascotStyle
    @ObservedObject private var animationGate = MascotAnimationGate.shared
    @Environment(\.mascotStaticTime) private var staticTimeOverride
    @Environment(\.mascotAnimationsActive) private var envAnimationsActive
    @Environment(\.mascotSpeed) private var envSpeed
    @Environment(\.panelContentVisibility) private var panelVisibility

    var body: some View {
        let style = MascotStyle(setting: mascotStyle)
        let variant = MascotVariant.resolve(
            source: source,
            status: status,
            style: style,
            outcome: outcome
        )
        let useStaticSwiftUI = staticTimeOverride != nil
            || !envAnimationsActive
            || speedPct <= 0
            || envSpeed <= 0

        if useStaticSwiftUI {
            variant.makeErasedSwiftUIView(size: size)
                .environment(\.mascotSpeed, 0)
                .environment(\.mascotAnimationsActive, false)
                .environment(\.mascotAnimationEpoch, animationGate.epoch)
        } else {
            // Outside the notch panel (e.g. Settings previews), honor display
            // wake / Reduce Motion / gallery freeze without letting collapsed-
            // bar idle-settle freeze hovered previews.
            let isAnimating = panelVisibility.map {
                animationGate.animationsActive && $0.isVisible
            } ?? (animationGate.isPanelVisible && animationGate.isAwake && !animationGate.reduceMotion)
            let speed = Double(speedPct) / 100.0
            MascotSpriteLayerView(
                variant: variant,
                size: size,
                isAnimating: isAnimating,
                speed: speed
            )
            .frame(width: size, height: size)
        }
    }
}
