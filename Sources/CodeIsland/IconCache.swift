import AppKit
import ImageIO

extension Notification.Name {
    /// Posted on memory pressure or panel idle teardown to flush transient caches.
    static let codeIslandReleaseTransientMemory = Notification.Name("CodeIslandReleaseTransientMemory")
}

/// Downsampled 2× bitmap cache for CLI and terminal/app icons.
///
/// Never caches raw `NSWorkspace.shared.icon(forFile:)` multi-resolution `.icns`
/// images (up to 1024×1024px) or unscaled bundled PNGs (e.g. 816×816px `codex.png`),
/// rasterizing each icon once to exact `2×` display pixels (~3–4 KB per entry).
@MainActor
final class IconCache {
    static let shared = IconCache()

    nonisolated static let cliIconFiles: [String: String] = [
        "claude": "claude",
        "codex": "codex",
        "gemini": "gemini",
        "google-antigravity": "antigravity",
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
        "droid": "factory",
        "codebuddy": "codebuddy",
        "codybuddycn": "codebuddy",
        "stepfun": "stepfun",
        "workbuddy": "workbuddy",
        "workbuddy-ai": "workbuddy",
        "hermes": "hermes",
        "grok": "grok",
        "qwen": "qwen",
        "kimi": "kimi",
        "pi": "pi",
        "omp": "pi",
        "opencode": "opencode",
        "cline": "cline",
        "dsh": "dsh",
        "zcode": "zcode",
        "aiwork": "aiwork",
        "aiwork-cli": "aiwork",
        "kiro": "kiro",
        "openclaw": "openclaw",
        "minimax": "minimax",
        "mimo": "mimo",
    ]

    nonisolated static let cliIconAppBundleIds: [String: String] = [
        "aiwork": "com.alipay.dtcoder.ide",
        "aiwork-cli": "com.alipay.dtcoder.ide",
        "dsh": "com.deepseek.dsh",
    ]

    private static let maxCliEntries = 48
    private static let maxTermEntries = 32
    private static let backingScale: CGFloat = 2.0

    private var cliIcons: [String: NSImage] = [:]
    private var termIcons: [String: NSImage] = [:]
    private var memoryObserver: NSObjectProtocol?

    private init() {
        memoryObserver = NotificationCenter.default.addObserver(
            forName: .codeIslandReleaseTransientMemory,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.clear()
            }
        }
    }

    // MARK: - Static convenience API

    static func cliIcon(source: String, targetSize: CGFloat = 16) -> NSImage? {
        shared.cliIcon(source: source, targetSize: targetSize)
    }

    static func termIcon(bundleId: String, targetSize: CGFloat = 13) -> NSImage? {
        shared.termIcon(bundleId: bundleId, targetSize: targetSize)
    }

    static func clear() {
        shared.clear()
    }

    // MARK: - Instance API

    func cliIcon(source: String, targetSize: CGFloat = 16) -> NSImage? {
        let clampedSize = max(1, targetSize)
        let key = "\(source)_\(Int(clampedSize.rounded()))"
        if let cached = cliIcons[key] { return cached }

        let rendered: NSImage
        if let bundleId = Self.cliIconAppBundleIds[source],
           let appIcon = termIcon(bundleId: bundleId, targetSize: clampedSize) {
            rendered = appIcon
        } else if let filename = Self.cliIconFiles[source],
                  let url = Bundle.appModule.url(
                      forResource: filename,
                      withExtension: "png",
                      subdirectory: "Resources/cli-icons"
                  ),
                  let downsampled = Self.downsampledImage(at: url, targetSize: clampedSize) {
            rendered = downsampled
        } else {
            rendered = Self.monogramIcon(for: source, targetSize: clampedSize)
        }

        if cliIcons.count >= Self.maxCliEntries {
            cliIcons.removeAll(keepingCapacity: false)
        }
        cliIcons[key] = rendered
        return rendered
    }

    func termIcon(bundleId: String, targetSize: CGFloat = 13) -> NSImage? {
        guard !bundleId.isEmpty else { return nil }
        let clampedSize = max(1, targetSize)
        let key = "\(bundleId)_\(Int(clampedSize.rounded()))"
        if let cached = termIcons[key] { return cached }

        guard let appURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleId) else {
            return nil
        }
        let rawIcon = NSWorkspace.shared.icon(forFile: appURL.path)
        guard let downsampled = Self.rasterizedBitmap(from: rawIcon, targetSize: clampedSize) else {
            return nil
        }

        if termIcons.count >= Self.maxTermEntries {
            termIcons.removeAll(keepingCapacity: false)
        }
        termIcons[key] = downsampled
        return downsampled
    }

    func clear() {
        cliIcons.removeAll(keepingCapacity: false)
        termIcons.removeAll(keepingCapacity: false)
    }

    // MARK: - Downsampling helpers

    private static func downsampledImage(at url: URL, targetSize: CGFloat) -> NSImage? {
        let maxPixels = max(2, Int(ceil(targetSize * backingScale)))
        let sourceOptions: [CFString: Any] = [kCGImageSourceShouldCache: false]
        guard let source = CGImageSourceCreateWithURL(url as CFURL, sourceOptions as CFDictionary) else {
            return nil
        }
        let thumbOptions: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixels,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
        ]
        guard let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, thumbOptions as CFDictionary) else {
            return nil
        }
        return NSImage(cgImage: cgImage, size: NSSize(width: targetSize, height: targetSize))
    }

    private static func rasterizedBitmap(from source: NSImage, targetSize: CGFloat) -> NSImage? {
        let pixels = max(2, Int(ceil(targetSize * backingScale)))
        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: pixels,
            pixelsHigh: pixels,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ) else {
            return nil
        }
        rep.size = NSSize(width: targetSize, height: targetSize)

        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        guard let ctx = NSGraphicsContext(bitmapImageRep: rep) else { return nil }
        NSGraphicsContext.current = ctx
        ctx.imageInterpolation = .high
        source.draw(
            in: NSRect(x: 0, y: 0, width: targetSize, height: targetSize),
            from: .zero,
            operation: .copy,
            fraction: 1.0
        )

        let image = NSImage(size: NSSize(width: targetSize, height: targetSize))
        image.addRepresentation(rep)
        return image
    }

    private static func monogramIcon(for source: String, targetSize: CGFloat) -> NSImage {
        let letter = String(source.trimmingCharacters(in: CharacterSet(charactersIn: ".")).prefix(1)).uppercased()
        let stableHash = source.unicodeScalars.reduce(0) { ($0 &* 31 &+ Int($1.value)) & 0x7FFF_FFFF }
        let hue = Double(stableHash % 360) / 360.0
        let pixels = max(2, Int(ceil(targetSize * backingScale)))

        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: pixels,
            pixelsHigh: pixels,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ) else {
            return NSImage(size: NSSize(width: targetSize, height: targetSize))
        }
        rep.size = NSSize(width: targetSize, height: targetSize)

        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        if let ctx = NSGraphicsContext(bitmapImageRep: rep) {
            NSGraphicsContext.current = ctx
            let rect = NSRect(x: 0, y: 0, width: targetSize, height: targetSize)
            let bg = NSColor(hue: hue, saturation: 0.55, brightness: 0.72, alpha: 1)
            NSBezierPath(
                roundedRect: rect.insetBy(dx: targetSize * 0.02, dy: targetSize * 0.02),
                xRadius: targetSize * 0.22,
                yRadius: targetSize * 0.22
            ).addClip()
            bg.setFill()
            rect.fill()
            let font = NSFont.systemFont(ofSize: targetSize * 0.58, weight: .bold)
            let attrs: [NSAttributedString.Key: Any] = [
                .font: font,
                .foregroundColor: NSColor.white,
            ]
            let text = NSAttributedString(string: letter, attributes: attrs)
            let textSize = text.size()
            text.draw(at: NSPoint(x: (targetSize - textSize.width) / 2, y: (targetSize - textSize.height) / 2))
        }

        let image = NSImage(size: NSSize(width: targetSize, height: targetSize))
        image.addRepresentation(rep)
        return image
    }
}
