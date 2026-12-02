import CoreGraphics

/// The island's monospaced text, measured without asking AppKit for a font
/// (#405).
///
/// `NSFont.monospacedSystemFont(ofSize:weight:)` can answer nil: readily
/// when the last font of that size and weight has just been freed, which a
/// label measured in a view body and let go straight after made routine (a
/// few calls in a hundred, in a loop on the main thread alone).
/// Swift takes AppKit's word that the result is never nil, so the nil went
/// into `[.font: font]`, and Core Text aborted the app copying that
/// dictionary (`TAttributes::ApplyFont`: "attempt to insert nil object from
/// objects[0]"). Nothing here creates a font. SF Mono, the system's
/// monospaced font in every weight, gives every character it draws the same
/// advance, and its line height follows from its ascent and descent. A label
/// that has to hug its text exactly is measured by SwiftUI's own layout
/// instead (LabelLayouts.swift).
enum MonospacedTextMetrics {
    /// SF Mono's advance: 1266 of the font's 2048 units per em.
    static let advancePerPoint: CGFloat = 1266.0 / 2048.0

    /// The width of one character SF Mono draws itself, at `fontSize`.
    static func advance(_ fontSize: CGFloat) -> CGFloat {
        fontSize * advancePerPoint
    }

    /// SF Mono's line height as NSLayoutManager gives it: the ascent (1980
    /// units) and the descent (432 units) at `fontSize`, each rounded.
    static func lineHeight(_ fontSize: CGFloat) -> CGFloat {
        (fontSize * 1980 / 2048).rounded() + (fontSize * 432 / 2048).rounded()
    }

    /// `text`'s width on one line at `fontSize`, for a column sized before
    /// layout. Exact for SF Mono's own characters (Latin, Greek, Cyrillic,
    /// punctuation). Characters another font draws get at least their real
    /// width, so a column sized from this never cuts its widest label: CJK,
    /// kana and fullwidth forms 1 em (PingFang and Hiragino draw them 0.95 to
    /// 1 em wide), Hangul 0.9 em (0.865 drawn), emoji 1.5 em (1.46 drawn) and
    /// any other script 1 em.
    static func width(of text: String, fontSize: CGFloat) -> CGFloat {
        text.unicodeScalars.reduce(0) { $0 + ems($1) } * fontSize
    }

    private static func ems(_ scalar: Unicode.Scalar) -> CGFloat {
        switch scalar.properties.generalCategory {
        case .nonspacingMark, .enclosingMark, .format, .control:
            return 0
        default:
            break
        }
        let value = scalar.value
        // Latin, IPA, Greek and Cyrillic; general punctuation (… — ‹ › “ ”).
        if value < 0x0530 || (0x2000...0x206F).contains(value) { return advancePerPoint }
        if value >= 0x2100, scalar.properties.isEmoji { return 1.5 }
        // Hangul jamo, compatibility jamo and syllables.
        if (0x1100...0x11FF).contains(value) || (0x3130...0x318F).contains(value)
            || (0xAC00...0xD7AF).contains(value) {
            return 0.9
        }
        return 1
    }
}
