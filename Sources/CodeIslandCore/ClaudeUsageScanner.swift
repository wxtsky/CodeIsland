import Foundation
import Darwin

public struct ClaudeUsageTotals: Equatable, Sendable {
    public var inputTokens = 0
    public var outputTokens = 0
    public var cacheCreationTokens = 0
    public var cacheReadTokens = 0
    public var messageCount = 0

    public var isEmpty: Bool { messageCount == 0 }

    public init() {}

    mutating func add(_ other: ClaudeUsageTotals) {
        inputTokens += other.inputTokens
        outputTokens += other.outputTokens
        cacheCreationTokens += other.cacheCreationTokens
        cacheReadTokens += other.cacheReadTokens
        messageCount += other.messageCount
    }
}

/// Token-usage aggregation over the local Claude Code transcripts
/// (~/.claude/projects/**/*.jsonl) — local-first, no provider API calls.
/// Every assistant line carries `message.usage`; `message.id` repeats across
/// tool-use continuation lines of the same API response, so totals dedupe on it.
public enum ClaudeUsageScanner {
    /// Sparkline resolution: one bucket per hour, oldest first.
    public static let sparklineHours = 12

    public struct Snapshot: Equatable, Sendable {
        public let last5h: ClaudeUsageTotals
        public let today: ClaudeUsageTotals
        /// Output tokens per hour for the trailing `sparklineHours` hours,
        /// index 0 oldest, last index = the current hour.
        public let hourlyOutputTokens: [Int]
        public let scannedAt: Date

        public init(last5h: ClaudeUsageTotals, today: ClaudeUsageTotals, hourlyOutputTokens: [Int], scannedAt: Date) {
            self.last5h = last5h
            self.today = today
            self.hourlyOutputTokens = hourlyOutputTokens
            self.scannedAt = scannedAt
        }
    }

    /// Per-file incremental parse state. Transcripts are append-only, so each
    /// rescan reads only the bytes past `consumedBytes` — a day-long multi-MB
    /// transcript is never re-read in full. Value semantics: the caller owns a
    /// copy, hands it to the background scan, and stores the returned state.
    public struct FileCache: Sendable {
        struct CachedMessage: Sendable, Equatable {
            let timestamp: Date
            let usage: ClaudeUsageTotals
        }
        struct FileEntry: Sendable {
            var consumedBytes: UInt64 = 0
            var entries: [CachedMessage] = []
            // Dedupe is per file: an assistant message's continuation lines
            // repeat its id within the same transcript; ids never straddle files.
            var seenIds: Set<String> = []
        }
        var files: [String: FileEntry] = [:]
        public init() {}
    }

    /// One-shot convenience (tests, callers without persistent state).
    public static func scan(
        claudeHome: String = ClaudeConfigPaths.configDir(),
        now: Date = Date()
    ) -> Snapshot {
        var cache = FileCache()
        return scan(claudeHome: claudeHome, now: now, cache: &cache)
    }

    public static func scan(
        claudeHome: String = ClaudeConfigPaths.configDir(),
        now: Date = Date(),
        cache: inout FileCache
    ) -> Snapshot {
        scan(claudeHomes: [claudeHome], now: now, cache: &cache)
    }

    /// Totals across several config dirs — one per Claude account the user
    /// registered (`ClaudeConfigPaths.allConfigDirs()`). The cache is keyed by
    /// transcript path, so one cache serves all of them. Homes whose
    /// `projects/` resolve to the same directory are scanned once, or a
    /// symlinked account would count every token twice.
    public static func scan(
        claudeHomes: [String],
        now: Date = Date(),
        cache: inout FileCache
    ) -> Snapshot {
        let fiveHoursAgo = now.addingTimeInterval(-5 * 3600)
        let midnight = Calendar.current.startOfDay(for: now)
        let sparklineStart = now.addingTimeInterval(-Double(sparklineHours) * 3600)
        let cutoff = min(fiveHoursAgo, midnight, sparklineStart)

        var last5h = ClaudeUsageTotals()
        var today = ClaudeUsageTotals()
        var hourly = [Int](repeating: 0, count: sparklineHours)
        var activeFiles = Set<String>()

        let fm = FileManager.default
        var scannedProjectDirs = Set<String>()
        var didReadBytes = false
        for claudeHome in claudeHomes {
            let projectsDir = claudeHome + "/projects"
            guard scannedProjectDirs.insert(ExtraConfigDirs.identity(of: projectsDir)).inserted else { continue }
            for project in (try? fm.contentsOfDirectory(atPath: projectsDir)) ?? [] {
                let projectPath = projectsDir + "/" + project
                for file in (try? fm.contentsOfDirectory(atPath: projectPath)) ?? [] {
                    guard file.hasSuffix(".jsonl") else { continue }
                    let path = projectPath + "/" + file
                    // mtime gate: untouched-since-cutoff transcripts can't contain
                    // in-window lines, so the scan stays cheap on big histories.
                    guard let attrs = try? fm.attributesOfItem(atPath: path),
                          let mtime = attrs[.modificationDate] as? Date,
                          mtime >= cutoff else { continue }
                    activeFiles.insert(path)
                    let size = (attrs[.size] as? NSNumber)?.uint64Value ?? 0

                    var entry = cache.files[path] ?? FileCache.FileEntry()
                    if size < entry.consumedBytes {
                        // Truncated or replaced — start over.
                        entry = FileCache.FileEntry()
                    }
                    if size > entry.consumedBytes {
                        didReadBytes = true
                        autoreleasepool {
                            consumeNewLines(path: path, into: &entry)
                        }
                    }
                    entry.entries.removeAll { $0.timestamp < cutoff }
                    cache.files[path] = entry

                    for message in entry.entries where message.timestamp <= now {
                        if message.timestamp >= fiveHoursAgo { last5h.add(message.usage) }
                        if message.timestamp >= midnight { today.add(message.usage) }
                        let hoursAgo = Int(now.timeIntervalSince(message.timestamp) / 3600)
                        if hoursAgo >= 0 && hoursAgo < sparklineHours {
                            hourly[sparklineHours - 1 - hoursAgo] += message.usage.outputTokens
                        }
                    }
                }
            }
        }
        // Files that fell out of the mtime window carry no in-window entries.
        cache.files = cache.files.filter { activeFiles.contains($0.key) }
        if didReadBytes {
            _ = Darwin.malloc_zone_pressure_relief(nil, 0)
        }
        return Snapshot(last5h: last5h, today: today, hourlyOutputTokens: hourly, scannedAt: now)
    }

    private static let assistantMarker: [UInt8] = Array(#""assistant""#.utf8)
    private static let usageMarker: [UInt8] = Array(#""usage""#.utf8)

    private static func containsBytes(_ haystack: UnsafeBufferPointer<UInt8>, needle: [UInt8]) -> Bool {
        guard let base = haystack.baseAddress, !needle.isEmpty, haystack.count >= needle.count else {
            return false
        }
        return needle.withUnsafeBytes { needleBuf in
            guard let needleBase = needleBuf.baseAddress else { return false }
            return memmem(base, haystack.count, needleBase, needleBuf.count) != nil
        }
    }

    /// Read bytes past `entry.consumedBytes` in bounded 64 KB chunks and parse
    /// COMPLETE lines only — a partial trailing line (writer mid-append) is
    /// left for the next scan. Streaming avoids whole-file RAM spikes and
    /// malloc fragmentation on multi-100 MB transcripts.
    private static func consumeNewLines(path: String, into entry: inout FileCache.FileEntry) {
        let fd = open(path, O_RDONLY)
        guard fd >= 0 else { return }
        defer { close(fd) }
        guard lseek(fd, off_t(clamping: entry.consumedBytes), SEEK_SET) >= 0 else { return }

        let chunkSize = 64 * 1024
        var readBuffer = [UInt8](repeating: 0, count: chunkSize)
        var pending = Data()
        var consumedInPass: UInt64 = 0
        let newline: UInt8 = 0x0A

        func processLineBytes(_ ptr: UnsafeBufferPointer<UInt8>) {
            guard ptr.count >= assistantMarker.count + usageMarker.count,
                  containsBytes(ptr, needle: assistantMarker),
                  containsBytes(ptr, needle: usageMarker) else { return }
            autoreleasepool {
                let data = Data(bytes: ptr.baseAddress!, count: ptr.count)
                guard let parsed = parseAssistantUsage(data: data),
                      !entry.seenIds.contains(parsed.messageId) else { return }
                entry.seenIds.insert(parsed.messageId)
                entry.entries.append(.init(timestamp: parsed.timestamp, usage: parsed.usage))
            }
        }

        while true {
            let bytesRead = readBuffer.withUnsafeMutableBufferPointer { buf in
                read(fd, buf.baseAddress, buf.count)
            }
            if bytesRead < 0 {
                if errno == EINTR { continue }
                break
            }
            if bytesRead == 0 { break }

            var lineStart = 0
            for index in 0..<bytesRead where readBuffer[index] == newline {
                if pending.isEmpty {
                    let lineLen = index - lineStart
                    if lineLen > 0 {
                        readBuffer.withUnsafeBufferPointer { buf in
                            let slice = UnsafeBufferPointer(
                                start: buf.baseAddress?.advanced(by: lineStart),
                                count: lineLen
                            )
                            processLineBytes(slice)
                        }
                    }
                    consumedInPass += UInt64(lineLen + 1)
                } else {
                    if index > lineStart {
                        pending.append(contentsOf: readBuffer[lineStart..<index])
                    }
                    consumedInPass += UInt64(pending.count + 1)
                    pending.withUnsafeBytes { raw in
                        if let base = raw.baseAddress {
                            let buf = UnsafeBufferPointer(
                                start: base.assumingMemoryBound(to: UInt8.self),
                                count: raw.count
                            )
                            processLineBytes(buf)
                        }
                    }
                    // Free oversized buffers immediately after a large tool_result line.
                    pending.removeAll(keepingCapacity: pending.count <= chunkSize)
                }
                lineStart = index + 1
            }

            if lineStart < bytesRead {
                pending.append(contentsOf: readBuffer[lineStart..<bytesRead])
            }
        }

        entry.consumedBytes += consumedInPass
    }

    /// Parse one transcript line into (timestamp, message id, usage) — nil for
    /// non-assistant lines and lines without usage.
    static func parseAssistantUsage(_ line: String) -> (timestamp: Date, messageId: String, usage: ClaudeUsageTotals)? {
        // Cheap pre-filter before full JSON decoding: assistant lines only.
        guard line.contains("\"assistant\""), line.contains("\"usage\""),
              let data = line.data(using: .utf8) else { return nil }
        return parseAssistantUsage(data: data)
    }

    private static func parseAssistantUsage(data: Data) -> (timestamp: Date, messageId: String, usage: ClaudeUsageTotals)? {
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              obj["type"] as? String == "assistant",
              let timestampRaw = obj["timestamp"] as? String,
              let timestamp = parseISO8601(timestampRaw),
              let message = obj["message"] as? [String: Any],
              let messageId = message["id"] as? String,
              let usage = message["usage"] as? [String: Any]
        else { return nil }

        var totals = ClaudeUsageTotals()
        totals.inputTokens = usage["input_tokens"] as? Int ?? 0
        totals.outputTokens = usage["output_tokens"] as? Int ?? 0
        totals.cacheCreationTokens = usage["cache_creation_input_tokens"] as? Int ?? 0
        totals.cacheReadTokens = usage["cache_read_input_tokens"] as? Int ?? 0
        totals.messageCount = 1
        return (timestamp, messageId, totals)
    }

    private static let formatterLock = NSLock()
    private static let fractionalFormatter: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()
    private static let plainFormatter = ISO8601DateFormatter()

    static func parseISO8601(_ raw: String) -> Date? {
        formatterLock.lock()
        defer { formatterLock.unlock() }
        return fractionalFormatter.date(from: raw) ?? plainFormatter.date(from: raw)
    }

    /// Compact human token count: 950, 32.5K, 1.4M. Unit selection uses the
    /// rounded value so 999,950 rolls over to "1M" instead of "1000K".
    public static func formatTokens(_ count: Int) -> String {
        if count < 1000 { return "\(count)" }
        func fmt(_ value: Double, _ unit: String) -> String {
            String(format: "%.1f\(unit)", value).replacingOccurrences(of: ".0\(unit)", with: unit)
        }
        let thousands = Double(count) / 1000
        if thousands < 999.95 { return fmt(thousands, "K") }
        let millions = Double(count) / 1_000_000
        if millions < 999.95 { return fmt(millions, "M") }
        return fmt(Double(count) / 1_000_000_000, "B")
    }
}
