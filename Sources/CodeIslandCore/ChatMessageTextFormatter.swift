import Foundation

public enum ChatMessageTextFormatter {
    /// Streaming replies produce a new key per chunk, so every cache is
    /// bounded by entry count and by the bytes of text it holds.
    private static let cacheCountLimit = 48
    private static let cacheByteLimit = 128 * 1024

    private struct PreviewKey: Hashable {
        let text: String
        let singleLine: Bool
    }

    /// Thread-safe holder for all four render caches. Lookups and insertions
    /// take the lock only around dictionary access (never during `render`),
    /// avoiding deadlocks when `markdownPreview` calls `markdownBlocks` and
    /// `inlineSpans`, and clears cleanly on `CodeIslandReleaseTransientMemory`.
    private final class CacheStore: @unchecked Sendable {
        static let shared = CacheStore()

        private let lock = NSLock()
        private var markdownCache = TextRenderCache<String, AttributedString>(
            countLimit: cacheCountLimit,
            byteLimit: cacheByteLimit
        )
        // Separate from markdownCache: inlineMarkdown() also splits fences, so the
        // same key can render differently there.
        private var inlineSpanCache = TextRenderCache<String, AttributedString>(
            countLimit: cacheCountLimit,
            byteLimit: cacheByteLimit
        )
        private var blockCache = TextRenderCache<String, [MarkdownBlock]>(
            countLimit: cacheCountLimit,
            byteLimit: cacheByteLimit
        )
        private var previewCache = TextRenderCache<PreviewKey, AttributedString>(
            countLimit: cacheCountLimit,
            byteLimit: cacheByteLimit,
            cost: { $0.text.utf8.count }
        )
        private var observer: NSObjectProtocol?

        private init() {
            observer = NotificationCenter.default.addObserver(
                forName: Notification.Name("CodeIslandReleaseTransientMemory"),
                object: nil,
                queue: nil
            ) { [weak self] _ in
                self?.clearAll()
            }
        }

        func clearAll() {
            lock.lock()
            markdownCache.removeAll(keepingCapacity: false)
            inlineSpanCache.removeAll(keepingCapacity: false)
            blockCache.removeAll(keepingCapacity: false)
            previewCache.removeAll(keepingCapacity: false)
            lock.unlock()
        }

        var byteCounts: [Int] {
            lock.lock()
            defer { lock.unlock() }
            return [
                markdownCache.byteCount,
                inlineSpanCache.byteCount,
                blockCache.byteCount,
                previewCache.byteCount,
            ]
        }

        func markdown(for text: String, render: () -> AttributedString) -> AttributedString {
            lock.lock()
            let hit = markdownCache.lookup(text)
            lock.unlock()
            if let hit { return hit }
            let value = render()
            lock.lock()
            markdownCache.insert(value, for: text)
            lock.unlock()
            return value
        }

        func inlineSpans(for text: String, render: () -> AttributedString) -> AttributedString {
            lock.lock()
            let hit = inlineSpanCache.lookup(text)
            lock.unlock()
            if let hit { return hit }
            let value = render()
            lock.lock()
            inlineSpanCache.insert(value, for: text)
            lock.unlock()
            return value
        }

        func blocks(for text: String, render: () -> [MarkdownBlock]) -> [MarkdownBlock] {
            lock.lock()
            let hit = blockCache.lookup(text)
            lock.unlock()
            if let hit { return hit }
            let value = render()
            lock.lock()
            blockCache.insert(value, for: text)
            lock.unlock()
            return value
        }

        func preview(for key: PreviewKey, render: () -> AttributedString) -> AttributedString {
            lock.lock()
            let hit = previewCache.lookup(key)
            lock.unlock()
            if let hit { return hit }
            let value = render()
            lock.lock()
            previewCache.insert(value, for: key)
            lock.unlock()
            return value
        }
    }

    /// Thread-safely release all cached attributed strings and parsed Markdown blocks.
    public static func clearCaches() {
        CacheStore.shared.clearAll()
    }

    /// Bytes of source text each cache holds, for tests.
    static var cachedTextBytes: [Int] {
        CacheStore.shared.byteCounts
    }

    public static func displayText(for message: ChatMessage) -> AttributedString {
        message.isUser ? literalText(message.text) : inlineMarkdown(message.text)
    }

    public static func literalText(_ text: String) -> AttributedString {
        AttributedString(text)
    }

    public static func inlineMarkdown(_ text: String) -> AttributedString {
        CacheStore.shared.markdown(for: text) {
            text.contains("```") ? renderWithFencedCodeBlocks(text) : renderInlineOnly(text)
        }
    }

    /// Inline spans only (bold, italic, code, links, strikethrough) with
    /// whitespace preserved — the per-block renderer for text that
    /// MarkdownBlockParser has already split out of its block syntax.
    public static func inlineSpans(_ text: String) -> AttributedString {
        CacheStore.shared.inlineSpans(for: text) { renderInlineOnly(text) }
    }

    /// Block structure of an assistant reply. Cached because the island
    /// re-evaluates card bodies on hover and during expand animations, while
    /// the reply text itself rarely changes between those passes.
    public static func markdownBlocks(_ text: String) -> [MarkdownBlock] {
        CacheStore.shared.blocks(for: text) { MarkdownBlockParser.parse(text) }
    }

    /// Clean, marker-free preview of a reply for line-capped rows. See
    /// MarkdownPreviewText. Only the reply's head is flattened
    /// (MarkdownPreviewText.previewSource): a preview can't show more.
    public static func markdownPreview(_ text: String, singleLine: Bool) -> AttributedString {
        let source = MarkdownPreviewText.previewSource(text)
        return CacheStore.shared.preview(for: PreviewKey(text: source, singleLine: singleLine)) {
            MarkdownPreviewText.attributed(markdownBlocks(source), singleLine: singleLine)
        }
    }

    /// Apple's inline-only markdown parser treats ``` as inline code delimiters, which collapses
    /// fenced code blocks and leaks the language identifier into the text (issue #101). Split the
    /// input around fence markers and render code bodies literally, preserving newlines.
    private static func renderWithFencedCodeBlocks(_ text: String) -> AttributedString {
        var result = AttributedString()
        var buffer = ""
        var inFence = false
        var hasOutput = false

        func flush() {
            guard !buffer.isEmpty else { return }
            let piece = inFence ? AttributedString(buffer) : renderInlineOnly(buffer)
            if hasOutput {
                result.append(AttributedString("\n"))
            }
            result.append(piece)
            hasOutput = true
            buffer = ""
        }

        for line in text.components(separatedBy: "\n") {
            if line.trimmingCharacters(in: .whitespaces).hasPrefix("```") {
                flush()
                inFence.toggle()
                continue
            }
            if !buffer.isEmpty { buffer.append("\n") }
            buffer.append(line)
        }
        flush()
        return result
    }

    /// `*`, `_` and `~` inside a word stay literal — see MarkdownInlineLiterals.
    private static func renderInlineOnly(_ text: String) -> AttributedString {
        if let attr = try? AttributedString(
            markdown: MarkdownInlineLiterals.escapingWordDelimiters(text),
            options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        ) {
            return attr
        }
        return AttributedString(text)
    }
}
