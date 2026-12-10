import AppKit
import CodeIslandCore
import QuartzCore
import SwiftUI

/// Scene bucket for classic mascots: every animated classic mascot has three
/// distinct scenes (`idle`, `work`, `alert`); Grok is static across all states.
enum MascotSceneKind: Hashable {
    case idle
    case work
    case alert

    init(status: MascotAgentStatus) {
        switch status {
        case .idle:
            self = .idle
        case .processing, .running:
            self = .work
        case .waitingApproval, .waitingQuestion:
            self = .alert
        }
    }

    var representativeStatus: MascotAgentStatus {
        switch self {
        case .idle: return .idle
        case .work: return .running
        case .alert: return .waitingApproval
        }
    }
}

/// Canonical identity of a mascot + style + state. Collapsing aliases and
/// identical scene statuses minimizes cache entries and rasterization work.
enum MascotVariant: Hashable {
    case critter(isCodex: Bool, pose: PixelCritterView.Pose)
    case classic(canonicalSource: String, scene: MascotSceneKind)

    /// Fast-path lookup for all built-in source identifiers so `MascotView.body`
    /// never reads `UserDefaults` (custom sources) for standard agents.
    private static let builtInCanonicalMap: [String: String] = [
        "claude": "claude",
        "codex": "codex",
        "grok": "grok",
        "gemini": "gemini",
        "cursor": "cursor",
        "cursor-cli": "cursor",
        "trae": "trae",
        "traecn": "trae",
        "traecli": "trae",
        "traecli-next": "trae",
        "copilot": "copilot",
        "qoder": "qoder",
        "qoder-cli": "qoder",
        "qoder-cn": "qoder",
        "qoderwork": "qoder",
        "droid": "droid",
        "codebuddy": "codebuddy",
        "codybuddycn": "codebuddy",
        "stepfun": "stepfun",
        "opencode": "opencode",
        "mimo": "mimo",
        "qwen": "qwen",
        "google-antigravity": "google-antigravity",
        "workbuddy": "workbuddy",
        "workbuddy-ai": "workbuddy",
        "hermes": "hermes",
        "openclaw": "openclaw",
        "kiro": "kiro",
        "kimi": "kimi",
        "pi": "pi",
        "omp": "pi",
        "cline": "cline",
        "aiwork": "aiwork",
        "aiwork-cli": "aiwork",
        "minimax": "minimax",
        "dsh": "dsh",
    ]

    static func resolve(
        source: String,
        status: MascotAgentStatus,
        style: MascotStyle,
        outcome: MascotOutcome?
    ) -> MascotVariant {
        let canonical: String
        if let direct = builtInCanonicalMap[source] {
            canonical = direct
        } else {
            let normalized = SessionSnapshot.normalizedSupportedSource(source) ?? source
            canonical = builtInCanonicalMap[normalized] ?? "claude"
        }

        switch canonical {
        case "codex":
            if style.critter(codex: true) != nil {
                return .critter(isCodex: true, pose: PixelCritterView.pose(status: status, outcome: outcome))
            }
            return .classic(canonicalSource: "codex", scene: MascotSceneKind(status: status))
        case "claude":
            if style.critter(codex: false) != nil {
                return .critter(isCodex: false, pose: PixelCritterView.pose(status: status, outcome: outcome))
            }
            return .classic(canonicalSource: "claude", scene: MascotSceneKind(status: status))
        case "grok":
            // Grok's mark is deliberately static across all statuses.
            return .classic(canonicalSource: "grok", scene: .idle)
        default:
            return .classic(canonicalSource: canonical, scene: MascotSceneKind(status: status))
        }
    }

    struct SpriteLoopSpec {
        let frameCount: Int
        let duration: TimeInterval
        /// Optional custom timeline instants; nil means evenly spaced `[0, duration)`.
        let sampleTimes: [Double]?

        var isStatic: Bool { frameCount <= 1 || duration <= 0 }

        func times() -> [Double] {
            if let sampleTimes { return sampleTimes }
            guard frameCount > 1 else { return [0] }
            return (0..<frameCount).map { k in
                duration * Double(k) / Double(frameCount)
            }
        }
    }

    var spriteLoopSpec: SpriteLoopSpec {
        switch self {
        case .critter(_, let pose):
            switch pose {
            case .idle:
                return SpriteLoopSpec(frameCount: 12, duration: 2.4, sampleTimes: nil)
            case .thinking:
                // 16 frames over 3.0s; frame 0 has eyes open, final frame lands inside
                // the 2.85–3.0s blink window so the critter blinks once per loop.
                var times = (0..<15).map { 3.0 * Double($0) / 16.0 }
                times.append(2.90)
                return SpriteLoopSpec(frameCount: 16, duration: 3.0, sampleTimes: times)
            case .running:
                return SpriteLoopSpec(frameCount: 12, duration: 1.0, sampleTimes: nil)
            case .approval:
                return SpriteLoopSpec(frameCount: 16, duration: 2.0, sampleTimes: nil)
            case .question:
                return SpriteLoopSpec(frameCount: 12, duration: 1.6, sampleTimes: nil)
            case .done:
                return SpriteLoopSpec(frameCount: 12, duration: 1.0, sampleTimes: nil)
            case .error:
                return SpriteLoopSpec(frameCount: 12, duration: 1.0, sampleTimes: nil)
            }
        case .classic(let canonicalSource, let scene):
            if canonicalSource == "grok" {
                return SpriteLoopSpec(frameCount: 1, duration: 0, sampleTimes: [0])
            }
            switch scene {
            case .idle:
                return SpriteLoopSpec(frameCount: 14, duration: 2.8, sampleTimes: nil)
            case .work:
                switch canonicalSource {
                case "claude":
                    return SpriteLoopSpec(frameCount: 15, duration: 1.05, sampleTimes: nil)
                case "droid", "cline":
                    return SpriteLoopSpec(frameCount: 12, duration: 1.0, sampleTimes: nil)
                case "openclaw", "pi":
                    return SpriteLoopSpec(frameCount: 15, duration: 1.26, sampleTimes: nil)
                case "kiro":
                    return SpriteLoopSpec(frameCount: 16, duration: 1.8, sampleTimes: nil)
                default:
                    return SpriteLoopSpec(frameCount: 15, duration: 1.2, sampleTimes: nil)
                }
            case .alert:
                return SpriteLoopSpec(frameCount: 16, duration: 3.5, sampleTimes: nil)
            }
        }
    }

    /// Maps a `PixelCritterView.Pose` back to `(status, outcome)` without a
    /// 7-branch `@ViewBuilder` `_ConditionalContent` tree.
    private static func critterInputs(for pose: PixelCritterView.Pose) -> (MascotAgentStatus, MascotOutcome?) {
        switch pose {
        case .idle: return (.idle, nil)
        case .thinking: return (.processing, nil)
        case .running: return (.running, nil)
        case .approval: return (.waitingApproval, nil)
        case .question: return (.waitingQuestion, nil)
        case .done: return (.idle, .done)
        case .error: return (.idle, .error)
        }
    }

    /// Instantiates ONLY the single concrete SwiftUI mascot view for this
    /// variant, type-erased to `AnyView` so Swift never materializes metadata
    /// for the other 25 mascot structs or a 26-branch `_ConditionalContent` tree.
    @MainActor
    func makeErasedSwiftUIView(size: CGFloat) -> AnyView {
        switch self {
        case .critter(let isCodex, let pose):
            let critterStyle: CritterStyle = isCodex ? .dex : .clawd
            let (status, outcome) = Self.critterInputs(for: pose)
            return AnyView(PixelCritterView(status: status, outcome: outcome, size: size, style: critterStyle))
        case .classic(let canonicalSource, let scene):
            let status = scene.representativeStatus
            switch canonicalSource {
            case "codex":
                return AnyView(DexView(status: status, size: size))
            case "grok":
                return AnyView(GrokView(status: status, size: size))
            case "gemini":
                return AnyView(GeminiView(status: status, size: size))
            case "cursor":
                return AnyView(CursorView(status: status, size: size))
            case "trae":
                return AnyView(TraeView(status: status, size: size))
            case "copilot":
                return AnyView(CopilotView(status: status, size: size))
            case "qoder":
                return AnyView(QoderView(status: status, size: size))
            case "droid":
                return AnyView(DroidView(status: status, size: size))
            case "codebuddy":
                return AnyView(BuddyView(status: status, size: size))
            case "stepfun":
                return AnyView(StepFunView(status: status, size: size))
            case "opencode":
                return AnyView(OpenCodeView(status: status, size: size))
            case "mimo":
                return AnyView(MiMoView(status: status, size: size))
            case "qwen":
                return AnyView(QwenView(status: status, size: size))
            case "google-antigravity":
                return AnyView(AntiGravityView(status: status, size: size))
            case "workbuddy":
                return AnyView(WorkBuddyView(status: status, size: size))
            case "hermes":
                return AnyView(HermesView(status: status, size: size))
            case "openclaw":
                return AnyView(OpenClawView(status: status, size: size))
            case "kiro":
                return AnyView(KiroView(status: status, size: size))
            case "kimi":
                return AnyView(KimiView(status: status, size: size))
            case "pi":
                return AnyView(PiView(status: status, size: size))
            case "cline":
                return AnyView(ClineView(status: status, size: size))
            case "aiwork":
                return AnyView(AiWorkView(status: status, size: size))
            case "minimax":
                return AnyView(MinimaxView(status: status, size: size))
            case "dsh":
                return AnyView(DeepSeekView(status: status, size: size))
            default:
                return AnyView(ClawdView(status: status, size: size))
            }
        }
    }
}

/// Single-type wrapper used by `MascotSpriteCache` so `ImageRenderer` is
/// specialized once (`ImageRenderer<ClassicSpriteFrameView>`) and reused across
/// every frame of a classic mascot sprite sheet.
private struct ClassicSpriteFrameView: View {
    let content: AnyView
    let size: CGFloat
    let time: Double

    var body: some View {
        content
            .environment(\.mascotAnimationsActive, false)
            .environment(\.mascotStaticTime, time)
            .environment(\.mascotSpeed, 1.0)
            .frame(width: size, height: size)
    }
}

/// Direct CoreGraphics rasterizer matching `PixelCritterView.draw` on its 16×16
/// grid with zero `ImageRenderer`, zero `SwiftUI.ViewGraph`, and zero Swift
/// metadata instantiation.
private enum PixelCritterCGRenderer {
    private static let sRGB = CGColorSpace(name: CGColorSpace.sRGB)!

    private static let clawdBody = CGColor(colorSpace: sRGB, components: [0.851, 0.467, 0.341, 1.0])!
    private static let clawdKeyLit = CGColor(colorSpace: sRGB, components: [1.0, 1.0, 1.0, 1.0])!
    private static let dexBody = CGColor(colorSpace: sRGB, components: [0.92, 0.92, 0.93, 1.0])!
    private static let dexKeyLit = CGColor(colorSpace: sRGB, components: [0.55, 0.55, 0.58, 1.0])!
    private static let eyeColor = CGColor(colorSpace: sRGB, components: [0.0, 0.0, 0.0, 1.0])!
    private static let alertColor = CGColor(colorSpace: sRGB, components: [1.0, 0.62, 0.2, 1.0])!
    private static let errorColor = CGColor(colorSpace: sRGB, components: [1.0, 0.24, 0.0, 1.0])!
    private static let inkColor = CGColor(colorSpace: sRGB, components: [1.0, 1.0, 1.0, 1.0])!
    private static let ink85Color = CGColor(colorSpace: sRGB, components: [1.0, 1.0, 1.0, 0.85])!
    private static let antennaTipColor = CGColor(colorSpace: sRGB, components: [0.45, 0.55, 1.0, 1.0])!

    private enum Arms { case side, up, down, wave }

    private struct Grid {
        let s: CGFloat
        var dx: CGFloat = 0
        var dy: CGFloat = 0

        init(size: CGFloat) {
            s = size / 16
        }

        func rect(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat = 1, _ h: CGFloat = 1) -> CGRect {
            CGRect(x: (x + dx) * s, y: (y + dy) * s, width: w * s, height: h * s)
        }
    }

    private static func on(_ t: Double, _ period: Double, phase: Double = 0) -> Bool {
        (t + phase).truncatingRemainder(dividingBy: period) < period / 2
    }

    private static func fill(
        _ ctx: CGContext,
        _ g: Grid,
        _ color: CGColor,
        _ rects: [(CGFloat, CGFloat, CGFloat, CGFloat)]
    ) {
        ctx.setFillColor(color)
        for (x, y, w, h) in rects {
            ctx.fill(g.rect(x, y, w, h))
        }
    }

    private static func drawFigure(
        _ ctx: CGContext,
        _ g: Grid,
        isCodex: Bool,
        arms: Arms,
        legsSquash: Bool = false,
        bodyTop: CGFloat = 5
    ) {
        let bodyC = isCodex ? dexBody : clawdBody
        fill(ctx, g, bodyC, [(2, bodyTop, 12, 13 - bodyTop)])
        if isCodex {
            fill(ctx, g, bodyC, [(5, bodyTop - 2, 1, 2)])
            fill(ctx, g, antennaTipColor, [(4, bodyTop - 3, 3, 1), (5, bodyTop - 4, 1, 1)])
        }
        let legH: CGFloat = legsSquash ? 1 : 2
        fill(ctx, g, bodyC, [(3, 13, 1, legH), (6, 13, 1, legH), (9, 13, 1, legH), (12, 13, 1, legH)])
        switch arms {
        case .side:
            fill(ctx, g, bodyC, [(0, 9, 2, 2), (14, 9, 2, 2)])
        case .down:
            fill(ctx, g, bodyC, [(1, 10, 1, 3), (14, 10, 1, 3)])
        case .up:
            fill(ctx, g, bodyC, [(1, 6, 1, 2), (0, 4, 1, 2), (14, 6, 1, 2), (15, 4, 1, 2)])
        case .wave:
            fill(ctx, g, bodyC, [(0, 9, 2, 2), (14, 6, 1, 2), (15, 4, 1, 2)])
        }
    }

    private static func drawOpenEyes(
        _ ctx: CGContext,
        _ g: Grid,
        lookUp: Bool = false,
        blink: Bool = false
    ) {
        let y: CGFloat = lookUp ? 6 : 7
        if blink {
            fill(ctx, g, eyeColor, [(5, y + 1, 1, 1), (10, y + 1, 1, 1)])
        } else {
            fill(ctx, g, eyeColor, [(5, y, 1, 2), (10, y, 1, 2)])
        }
    }

    static func renderFrame(
        isCodex: Bool,
        pose: PixelCritterView.Pose,
        size: CGFloat,
        pixelSize: Int,
        time t: Double
    ) -> CGImage? {
        guard let ctx = CGContext(
            data: nil,
            width: pixelSize,
            height: pixelSize,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: sRGB,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }

        let scale = CGFloat(pixelSize) / size
        // Flip to SwiftUI Canvas's top-left origin so grid coordinates match 1:1.
        ctx.translateBy(x: 0, y: CGFloat(pixelSize))
        ctx.scaleBy(x: scale, y: -scale)

        var g = Grid(size: size)
        let keyLit = isCodex ? dexKeyLit : clawdKeyLit

        switch pose {
        case .idle:
            g.dy = on(t, 2.4) ? 0 : 0.5
            drawFigure(ctx, g, isCodex: isCodex, arms: .side)
            fill(ctx, g, eyeColor, [(4, 8, 2, 1), (10, 8, 2, 1)])
            let rise = CGFloat(t.truncatingRemainder(dividingBy: 2.4) / 2.4) * 2
            var z = Grid(size: size)
            z.dy = -rise
            let alpha = CGFloat(max(0, min(1, 1 - Double(rise) / 2.4)))
            let zColor = CGColor(colorSpace: sRGB, components: [1.0, 1.0, 1.0, alpha]) ?? inkColor
            fill(ctx, z, zColor, [(12, 2, 3, 1), (13, 3, 1, 1), (12, 4, 3, 1)])

        case .thinking:
            drawFigure(ctx, g, isCodex: isCodex, arms: .side)
            drawOpenEyes(ctx, g, lookUp: true, blink: PixelCritterView.isBlinking(at: t))
            if on(t, 1.0) {
                fill(ctx, g, inkColor, [(11, 3, 1, 1)])
            }
            if on(t, 1.0, phase: 0.5) {
                fill(ctx, g, inkColor, [(13, 0, 2, 2)])
            }

        case .running:
            g.dy = on(t, 0.25) ? 0 : -0.5
            drawFigure(ctx, g, isCodex: isCodex, arms: .side)
            drawOpenEyes(ctx, g)
            let phase = Int(t * 8) % 2
            for k in 0..<6 {
                let lit = (k + phase) % 2 == 0
                fill(ctx, g, lit ? keyLit : eyeColor, [(CGFloat(5 + k), 10, 1, 1)])
            }
            var lines = Grid(size: size)
            lines.dx = on(t, 0.25) ? 0 : 0.5
            fill(ctx, lines, ink85Color, [(14, 2, 2, 1), (14, 4, 2, 1)])

        case .approval:
            drawFigure(ctx, g, isCodex: isCodex, arms: on(t, 0.5) ? .up : .wave)
            drawOpenEyes(ctx, g)
            if on(t, 0.8) {
                fill(ctx, g, alertColor, [(12, 0, 1, 2), (12, 3, 1, 1)])
            }

        case .question:
            g.dx = on(t, 1.6) ? 0 : 0.5
            drawFigure(ctx, g, isCodex: isCodex, arms: .side)
            fill(ctx, g, eyeColor, [(5, 8, 1, 2), (10, 7, 1, 2)])
            var q = Grid(size: size)
            q.dy = on(t, 0.8) ? 0 : -0.5
            fill(ctx, q, inkColor, [(12, 0, 2, 1), (14, 1, 1, 1), (13, 2, 1, 1), (13, 4, 1, 1)])

        case .done:
            g.dy = on(t, 0.5) ? -1 : 0
            drawFigure(ctx, g, isCodex: isCodex, arms: .up)
            fill(ctx, g, eyeColor, [
                (4, 8, 1, 1), (5, 7, 1, 1), (6, 8, 1, 1),
                (9, 8, 1, 1), (10, 7, 1, 1), (11, 8, 1, 1),
            ])
            if on(t, 0.5, phase: 0.25) {
                fill(ctx, Grid(size: size), inkColor, [
                    (13, 0, 1, 1), (12, 1, 1, 1), (14, 1, 1, 1), (13, 2, 1, 1),
                ])
            }

        case .error:
            drawFigure(ctx, g, isCodex: isCodex, arms: .down, legsSquash: true, bodyTop: 6)
            fill(ctx, g, eyeColor, [
                (4, 7, 1, 1), (6, 7, 1, 1), (5, 8, 1, 1), (4, 9, 1, 1), (6, 9, 1, 1),
                (9, 7, 1, 1), (11, 7, 1, 1), (10, 8, 1, 1), (9, 9, 1, 1), (11, 9, 1, 1),
            ])
            if on(t, 1.0) {
                fill(ctx, g, errorColor, [
                    (12, 0, 1, 1), (14, 0, 1, 1), (13, 1, 1, 1), (12, 2, 1, 1), (14, 2, 1, 1),
                ])
            }
        }

        return ctx.makeImage()
    }
}

/// Pre-rasterized 8-bit sRGB sprite sheet for a mascot loop (~11 KB/frame at 27pt@2x).
struct MascotSpriteSheet {
    let frames: [CGImage]
    let duration: TimeInterval
}

/// Bounded LRU cache of pre-rasterized mascot sprite sheets (capped at 12
/// animated entries and 16 single-frame static entries). Stays warm across
/// routine collapse recycles to avoid rebuilding `ImageRenderer` ViewGraphs on
/// every idle↔working transition, and purges on real OS memory pressure
/// (`CodeIslandMemoryPressure`).
@MainActor
final class MascotSpriteCache {
    static let shared = MascotSpriteCache()

    private struct CacheKey: Hashable {
        let variant: MascotVariant
        /// Exact 2× pixel dimension (`ceil(size * 2)`), keeping cache keys stable.
        let pixelSize: Int
    }

    private static let backingScale: CGFloat = 2.0
    private static let maxAnimatedEntries = 12
    private static let maxStaticEntries = 16
    /// Maximum 2× pixel dimension kept across `.codeIslandReleaseTransientMemory`
    /// trims. Collapsed/expanded notch mascots are ≤ 27pt (`pixelSize <= 54`),
    /// whereas Settings previews are 32–40pt (`pixelSize >= 64`).
    private static let transientRetainedMaxPixelSize = 60
    private static let transientRetainedAnimatedEntries = 2
    private static let transientRetainedStaticEntries = 4
    private static let memoryPressureNotification = Notification.Name("CodeIslandMemoryPressure")
    private static let sRGBColorSpace = CGColorSpace(name: CGColorSpace.sRGB)

    private var animatedSheets: [CacheKey: MascotSpriteSheet] = [:]
    private var animatedOrder: [CacheKey] = []

    private var staticFrames: [CacheKey: CGImage] = [:]
    private var staticOrder: [CacheKey] = []

    private var memoryObserver: NSObjectProtocol?
    private var transientObserver: NSObjectProtocol?

    private init() {
        memoryObserver = NotificationCenter.default.addObserver(
            forName: Self.memoryPressureNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.clear()
            }
        }
        transientObserver = NotificationCenter.default.addObserver(
            forName: .codeIslandReleaseTransientMemory,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.trimTransient()
            }
        }
    }

    deinit {
        if let memoryObserver {
            NotificationCenter.default.removeObserver(memoryObserver)
        }
        if let transientObserver {
            NotificationCenter.default.removeObserver(transientObserver)
        }
    }

    /// Returns a 1-frame static image (`t = 0`) when `animated == false` or for
    /// static mascots like Grok, avoiding unnecessary multi-frame rasterization
    /// while idle/paused. Returns the full 12–16 frame loop when `animated == true`.
    func spriteSheet(for variant: MascotVariant, size: CGFloat, animated: Bool) -> MascotSpriteSheet {
        let safeSize = max(4, size)
        let pixelSize = max(8, Int(ceil(safeSize * Self.backingScale)))
        let key = CacheKey(variant: variant, pixelSize: pixelSize)
        let spec = variant.spriteLoopSpec

        if let existing = animatedSheets[key] {
            touch(&animatedOrder, key: key)
            if animated && !spec.isStatic {
                return existing
            }
            if let first = existing.frames.first {
                return MascotSpriteSheet(frames: [first], duration: 0)
            }
        }

        if !animated || spec.isStatic {
            if let cached = staticFrames[key] {
                touch(&staticOrder, key: key)
                return MascotSpriteSheet(frames: [cached], duration: 0)
            }
            if let frame0 = Self.rasterizeFrames(variant: variant, size: safeSize, pixelSize: pixelSize, times: [0]).first {
                storeStatic(frame0, for: key)
                return MascotSpriteSheet(frames: [frame0], duration: 0)
            }
            return MascotSpriteSheet(frames: [], duration: 0)
        }

        let times = spec.times()
        let frames = Self.rasterizeFrames(variant: variant, size: safeSize, pixelSize: pixelSize, times: times)
        let sheet = MascotSpriteSheet(frames: frames, duration: spec.duration)
        if !frames.isEmpty {
            storeAnimated(sheet, for: key)
        }
        return sheet
    }

    func clear() {
        animatedSheets.removeAll(keepingCapacity: false)
        animatedOrder.removeAll(keepingCapacity: false)
        staticFrames.removeAll(keepingCapacity: false)
        staticOrder.removeAll(keepingCapacity: false)
    }

    /// Drops oversized Settings preview sheets (`pixelSize > 60`) and trims
    /// idle caches down to the hot notch mascot sheets so routine collapse↔expand
    /// stays cache-hit warm without retaining ~140 preview `CGImage`s.
    func trimTransient() {
        animatedOrder.removeAll { key in
            if key.pixelSize > Self.transientRetainedMaxPixelSize {
                animatedSheets.removeValue(forKey: key)
                return true
            }
            return false
        }
        while animatedOrder.count > Self.transientRetainedAnimatedEntries {
            let evicted = animatedOrder.removeFirst()
            animatedSheets.removeValue(forKey: evicted)
        }

        staticOrder.removeAll { key in
            if key.pixelSize > Self.transientRetainedMaxPixelSize {
                staticFrames.removeValue(forKey: key)
                return true
            }
            return false
        }
        while staticOrder.count > Self.transientRetainedStaticEntries {
            let evicted = staticOrder.removeFirst()
            staticFrames.removeValue(forKey: evicted)
        }
    }

    private func storeAnimated(_ sheet: MascotSpriteSheet, for key: CacheKey) {
        animatedSheets[key] = sheet
        touch(&animatedOrder, key: key)
        while animatedOrder.count > Self.maxAnimatedEntries {
            let evicted = animatedOrder.removeFirst()
            animatedSheets.removeValue(forKey: evicted)
        }
    }

    private func storeStatic(_ image: CGImage, for key: CacheKey) {
        staticFrames[key] = image
        touch(&staticOrder, key: key)
        while staticOrder.count > Self.maxStaticEntries {
            let evicted = staticOrder.removeFirst()
            staticFrames.removeValue(forKey: evicted)
        }
    }

    private func touch(_ order: inout [CacheKey], key: CacheKey) {
        if let idx = order.firstIndex(of: key) {
            order.remove(at: idx)
        }
        order.append(key)
    }

    /// Rasterizes every timestamp in `times` into 8-bit sRGB `CGImage`s at exact
    /// `2×` backing scale.
    /// - `.critter` draws directly into `CGContext` (zero `ImageRenderer`, zero `ViewGraph`).
    /// - `.classic` reuses ONE `ImageRenderer<ClassicSpriteFrameView>` across all
    ///   frames in the sheet with each frame wrapped in `autoreleasepool`.
    private static func rasterizeFrames(
        variant: MascotVariant,
        size: CGFloat,
        pixelSize: Int,
        times: [Double]
    ) -> [CGImage] {
        guard !times.isEmpty else { return [] }

        if case .critter(let isCodex, let pose) = variant {
            var frames: [CGImage] = []
            frames.reserveCapacity(times.count)
            for t in times {
                autoreleasepool {
                    if let img = PixelCritterCGRenderer.renderFrame(
                        isCodex: isCodex,
                        pose: pose,
                        size: size,
                        pixelSize: pixelSize,
                        time: t
                    ) {
                        frames.append(img)
                    }
                }
            }
            return frames
        }

        guard let firstTime = times.first, let space = sRGBColorSpace else { return [] }
        let erased = variant.makeErasedSwiftUIView(size: size)
        let scale = CGFloat(pixelSize) / size
        var frames: [CGImage] = []
        frames.reserveCapacity(times.count)

        autoreleasepool {
            let renderer = ImageRenderer(
                content: ClassicSpriteFrameView(content: erased, size: size, time: firstTime)
            )
            renderer.proposedSize = ProposedViewSize(width: size, height: size)

            for (index, t) in times.enumerated() {
                autoreleasepool {
                    if index > 0 {
                        renderer.content = ClassicSpriteFrameView(content: erased, size: size, time: t)
                    }
                    var result: CGImage?
                    renderer.render(rasterizationScale: scale) { _, draw in
                        guard let ctx = CGContext(
                            data: nil,
                            width: pixelSize,
                            height: pixelSize,
                            bitsPerComponent: 8,
                            bytesPerRow: 0,
                            space: space,
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
                        ) else { return }
                        ctx.scaleBy(x: scale, y: scale)
                        draw(ctx)
                        result = ctx.makeImage()
                    }
                    if let result {
                        frames.append(result)
                    }
                }
            }
        }
        return frames
    }
}

/// GPU-composited `CALayer` sprite player for any mascot in CodeIsland.
/// Drives frame cycling purely on CoreAnimation via `CAKeyframeAnimation(keyPath: "contents")`
/// with zero `FrameClock` wakeups, zero `NSHostingView.layout()` passes, and zero
/// continuous RenderBox Metal redraws.
struct MascotSpriteLayerView: NSViewRepresentable {
    let variant: MascotVariant
    let size: CGFloat
    let isAnimating: Bool
    let speed: Double

    func makeNSView(context: Context) -> MascotSpriteNSView {
        let view = MascotSpriteNSView()
        view.configure(variant: variant, size: size, isAnimating: isAnimating, speed: speed)
        return view
    }

    func updateNSView(_ nsView: MascotSpriteNSView, context: Context) {
        nsView.configure(variant: variant, size: size, isAnimating: isAnimating, speed: speed)
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: MascotSpriteNSView, context: Context) -> CGSize? {
        CGSize(width: size, height: size)
    }
}

final class MascotSpriteNSView: NSView {
    private struct Signature: Equatable {
        let variant: MascotVariant
        let pixelSize: Int
        let isAnimating: Bool
        let speedBucket: Int
    }

    private static let animationKey = "mascotSpriteLoop"
    private let spriteLayer = CALayer()
    private var currentSignature: Signature?
    private var currentVariant: MascotVariant?
    private var currentSize: CGFloat = 27
    private var currentAnimating: Bool = false
    private var currentSpeed: Double = 1.0

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layerContentsRedrawPolicy = .never
        spriteLayer.contentsGravity = .resizeAspect
        spriteLayer.contentsScale = 2.0
        spriteLayer.actions = [
            "contents": NSNull(),
            "bounds": NSNull(),
            "position": NSNull(),
        ]
        layer?.addSublayer(spriteLayer)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        spriteLayer.frame = bounds
        CATransaction.commit()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        // Never touch MascotSpriteCache / ImageRenderer when detaching during
        // unmount, recycle, or display rebuild — just stop the layer animation.
        if window == nil {
            pauseLayerAnimation()
            return
        }
        applyPlaybackState()
    }

    override func viewDidHide() {
        super.viewDidHide()
        pauseLayerAnimation()
    }

    override func viewDidUnhide() {
        super.viewDidUnhide()
        applyPlaybackState()
    }

    func configure(variant: MascotVariant, size: CGFloat, isAnimating: Bool, speed: Double) {
        let pixelSize = max(8, Int(ceil(max(4, size) * 2.0)))
        let speedBucket = Int((max(0, speed) * 100).rounded())
        let sig = Signature(
            variant: variant,
            pixelSize: pixelSize,
            isAnimating: isAnimating && speed > 0,
            speedBucket: speedBucket
        )
        guard sig != currentSignature else { return }
        currentSignature = sig
        currentVariant = variant
        currentSize = size
        currentAnimating = isAnimating && speed > 0
        currentSpeed = speed
        applyPlaybackState()
    }

    private func pauseLayerAnimation() {
        spriteLayer.removeAnimation(forKey: Self.animationKey)
        spriteLayer.speed = 1.0
    }

    private func applyPlaybackState() {
        guard let variant = currentVariant else { return }
        let canPlay = currentAnimating && currentSpeed > 0 && window != nil && !isHiddenOrHasHiddenAncestor
        let sheet = MascotSpriteCache.shared.spriteSheet(
            for: variant,
            size: currentSize,
            animated: canPlay
        )

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        spriteLayer.contents = sheet.frames.first
        CATransaction.commit()

        guard canPlay, sheet.frames.count > 1, sheet.duration > 0 else {
            pauseLayerAnimation()
            return
        }

        spriteLayer.removeAnimation(forKey: Self.animationKey)
        spriteLayer.speed = 1.0

        let anim = CAKeyframeAnimation(keyPath: "contents")
        anim.values = sheet.frames
        anim.calculationMode = .discrete
        anim.duration = max(0.1, sheet.duration / currentSpeed)
        anim.repeatCount = .infinity
        anim.isRemovedOnCompletion = false
        spriteLayer.add(anim, forKey: Self.animationKey)
    }
}
