import AppKit
import XCTest
@testable import CodeIsland

/// The island sizes its monospaced labels from SF Mono's metrics instead of
/// measuring strings through an AppKit font, which `monospacedSystemFont`
/// can hand back as nil (#405). These check the metrics against AppKit.
@MainActor
final class MonospacedTextMetricsTests: XCTestCase {
    /// AppKit's monospaced font, kept for the test's lifetime: a font of a
    /// size and weight whose last instance was just freed can come back nil.
    private var fonts: [String: NSFont] = [:]

    private func font(_ size: CGFloat, _ weight: NSFont.Weight) throws -> NSFont {
        let key = "\(size)-\(weight.rawValue)"
        if let font = fonts[key] { return font }
        for _ in 0..<20 {
            let font = NSFont.monospacedSystemFont(ofSize: size, weight: weight)
            // AppKit declares the result nonnull; it isn't always.
            if unsafeBitCast(font, to: Int.self) != 0 {
                fonts[key] = font
                return font
            }
        }
        throw XCTSkip("AppKit has no monospaced system font at \(size)pt")
    }

    private func appKitWidth(_ text: String, _ size: CGFloat, _ weight: NSFont.Weight = .bold) throws -> CGFloat {
        (text as NSString).size(withAttributes: [.font: try font(size, weight)]).width
    }

    func testAdvanceIsSFMonosInEveryWeight() throws {
        for weight in [NSFont.Weight.regular, .medium, .semibold, .bold] {
            for size in stride(from: CGFloat(8), through: 24, by: 0.5) {
                XCTAssertEqual(MonospacedTextMetrics.advance(size), try appKitWidth("M", size, weight), accuracy: 0.0001,
                               "\(size)pt weight \(weight.rawValue)")
                XCTAssertEqual(MonospacedTextMetrics.width(of: "feature/login-v2_fix", fontSize: size),
                               try appKitWidth("feature/login-v2_fix", size, weight), accuracy: 0.001)
            }
        }
    }

    func testLineHeightIsNSLayoutManagers() throws {
        for size in stride(from: CGFloat(8), through: 24, by: 0.5) {
            XCTAssertEqual(MonospacedTextMetrics.lineHeight(size),
                           ceil(NSLayoutManager().defaultLineHeight(for: try font(size, .regular))), "\(size)pt")
        }
    }

    func testStatusColumnHoldsEveryWordInEveryLanguage() throws {
        let saved = L10n.shared.language
        defer { L10n.shared.language = saved }
        for language in ["en", "de", "tr", "zh", "zh-Hant", "ja", "ko"] {
            L10n.shared.language = language
            for contentSize in 10...16 {
                let size = CompactSessionRowMetrics.statusFontSize(CGFloat(contentSize))
                let column = CompactSessionRowMetrics.statusColumnWidth(fontSize: size)
                var widest: CGFloat = 0
                for word in SessionCardStatus.allCases.map(\.label) {
                    let drawn = try appKitWidth(word, size)
                    widest = max(widest, drawn)
                    XCTAssertLessThanOrEqual(drawn + 2, column, "\(language) \(word) at \(size)pt")
                }
                if ["en", "de", "tr"].contains(language) {
                    // The words are all SF Mono's own: the column is what AppKit measured.
                    XCTAssertEqual(column, (widest + 2).rounded(.up), "\(language) at \(size)pt")
                } else {
                    // Another font draws them; the column errs a little wide, never narrow.
                    XCTAssertLessThanOrEqual(column, (widest * 1.06 + 2).rounded(.up) + 1, "\(language) at \(size)pt")
                }
            }
        }
    }

    func testEstimateNeverCutsOtherScripts() throws {
        for text in ["沟通策略确认完成", "ひらがなカタカナ", "확인필요작업중", "ＡＢＣ１２３", "😀🚀", "👨‍👩‍👧", "feature ⧉",
                     "ภาษาไทย", "עברית", "عربي", "हिन्दी", "e\u{301}"] {
            for size in [CGFloat(9), 11, 13, 16] {
                XCTAssertGreaterThanOrEqual(MonospacedTextMetrics.width(of: text, fontSize: size) + 0.01,
                                            try appKitWidth(text, size), "\(text) at \(size)pt")
            }
        }
    }

    /// The app asks no AppKit font to measure a string: the font can come
    /// back nil, and Core Text aborts on a nil font (#405).
    func testNothingMeasuresStringsThroughAnAppKitFont() throws {
        let sources = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sources/CodeIsland")
        let files = try XCTUnwrap(FileManager.default.enumerator(at: sources, includingPropertiesForKeys: nil))
            .compactMap { $0 as? URL }
            .filter { $0.pathExtension == "swift" }
        XCTAssertGreaterThan(files.count, 50)
        for file in files {
            let lines = try String(contentsOf: file, encoding: .utf8).components(separatedBy: "\n")
            for (number, line) in lines.enumerated() {
                let code = line.trimmingCharacters(in: .whitespaces)
                guard !code.hasPrefix("//") else { continue }
                for call in ["monospacedSystemFont(", "size(withAttributes:", "boundingRect(with:"] {
                    XCTAssertFalse(code.contains(call), "\(file.lastPathComponent):\(number + 1) calls \(call)")
                }
            }
        }
    }
}
