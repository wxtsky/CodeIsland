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

    var body: some View {
        let resolved = SessionSnapshot.normalizedSupportedSource(source) ?? source
        let style = MascotStyle(setting: mascotStyle)
        Group {
            switch resolved {
            case "codex":
                if let critter = style.critter(codex: true) {
                    PixelCritterView(status: status, outcome: outcome, size: size, style: critter)
                } else {
                    DexView(status: status, size: size)
                }
            case "grok":
                GrokView(status: status, size: size)
            case "gemini":
                GeminiView(status: status, size: size)
            case "cursor", "cursor-cli":
                CursorView(status: status, size: size)
            case "trae", "traecn", "traecli":
                TraeView(status: status, size: size)
            case "copilot":
                CopilotView(status: status, size: size)
            case "qoder", "qoder-cli", "qoderwork":
                QoderView(status: status, size: size)
            case "droid":
                DroidView(status: status, size: size)
            case "codebuddy":
                BuddyView(status: status, size: size)
            case "codybuddycn":
                BuddyView(status: status, size: size)
            case "stepfun":
                StepFunView(status: status, size: size)
            case "opencode":
                OpenCodeView(status: status, size: size)
            case "mimo":
                MiMoView(status: status, size: size)
            case "qwen":
                QwenView(status: status, size: size)
            case DoubaoWork.source:
                if let icon = cliIcon(source: source, size: size) {
                    Image(nsImage: icon)
                        .resizable()
                        .scaledToFit()
                        .frame(width: size, height: size)
                        .accessibilityHidden(true)
                }
            case "google-antigravity":
                AntiGravityView(status: status, size: size)
            case "workbuddy":
                WorkBuddyView(status: status, size: size)
            case "hermes":
                HermesView(status: status, size: size)
            case "openclaw":
                OpenClawView(status: status, size: size)
            case "kiro":
                KiroView(status: status, size: size)
            case "kimi":
                KimiView(status: status, size: size)
            case "pi", "omp":
                PiView(status: status, size: size)
            case "cline":
                ClineView(status: status, size: size)
            case "aiwork", "aiwork-cli":
                AiWorkView(status: status, size: size)
            case "minimax":
                MinimaxView(status: status, size: size)
            case "dsh":
                DeepSeekView(status: status, size: size)
            default:
                if let critter = style.critter(codex: false) {
                    PixelCritterView(status: status, outcome: outcome, size: size, style: critter)
                } else {
                    ClawdView(status: status, size: size)
                }
            }
        }
        .environment(\.mascotSpeed, Double(speedPct) / 100.0)
        .environment(\.mascotAnimationsActive, animationGate.animationsActive)
        .environment(\.mascotAnimationEpoch, animationGate.epoch)
    }
}
