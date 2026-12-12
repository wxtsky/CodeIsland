import Foundation
import Darwin

/// Codex's plan limits (the 5-hour and weekly windows `/status` shows), read
/// from Codex's own session logs — local files only, no network. Every
/// `token_count` event Codex writes to `<CODEX_HOME>/sessions/YYYY/MM/DD/
/// rollout-*.jsonl` carries the latest `rate_limits` it got from its server,
/// so the newest such event across the last week's logs is the current
/// reading.
///
/// The windows reuse `ClaudeQuotaLimit` so the footer draws them exactly like
/// Claude's: same bar, colours, countdown and pace.
public enum CodexRateLimits {
    public struct Reading: Equatable, Sendable {
        /// 5h first, then weekly; windows of any other length are left out
        /// (`ClaudeQuotaLimit.Kind` derives pace from a fixed window length).
        public let limits: [ClaudeQuotaLimit]
        /// When Codex logged the event — how fresh the numbers are.
        public let observedAt: Date
        /// "plus", "pro", "team", … as Codex reports it.
        public let planType: String?

        public init(limits: [ClaudeQuotaLimit], observedAt: Date, planType: String? = nil) {
            self.limits = limits
            self.observedAt = observedAt
            self.planType = planType
        }

        /// The reading as a footer snapshot at `now`: a window whose reset
        /// time has passed has started over, so it reads 0% with no reset
        /// time rather than the previous window's number.
        public func snapshot(now: Date = Date()) -> ClaudeQuotaSnapshot {
            let current = limits.map { limit in
                limit.hasReset(now: now) ? ClaudeQuotaLimit(kind: limit.kind, percent: 0) : limit
            }
            return ClaudeQuotaSnapshot(limits: current, fetchedAt: observedAt)
        }
    }

    // MARK: Parsing

    /// What one log line says about Codex's limits.
    enum Line: Equatable {
        /// A `token_count` event with at least one 5h or weekly window of
        /// Codex's own limit.
        case reading(Reading)
        /// A `token_count` event with no limits: Codex has none to report
        /// (signed in with an API key, or no reply yet since a resume).
        case noLimits
        /// Any other line — another event, another limit, a window length
        /// the footer doesn't draw.
        case other
    }

    /// One JSONL line → a reading, when it is a `token_count` event with at
    /// least one 5h or weekly window of Codex's own limit.
    public static func parse(line: Data) -> Reading? {
        if case .reading(let reading) = classify(line: line) { return reading }
        return nil
    }

    static func classify(line: Data) -> Line {
        guard let obj = try? JSONSerialization.jsonObject(with: line) as? [String: Any],
              let payload = obj["payload"] as? [String: Any],
              payload["type"] as? String == "token_count" else { return .other }
        guard let rateLimits = payload["rate_limits"] as? [String: Any] else { return .noLimits }
        // Codex tracks more than one limit: the account's own ("codex") and
        // others a model can be metered against (`codex_bengalfox`, say),
        // and logs whichever changed last. The footer draws the account's;
        // Codex before limit ids logged only that one.
        if let id = rateLimits["limit_id"] as? String, id != "codex" { return .other }
        guard let observedAt = ClaudeQuotaSnapshot.date(obj["timestamp"]) else { return .other }
        var limits: [ClaudeQuotaLimit] = []
        for (key, fallback) in [("primary", ClaudeQuotaLimit.Kind.session), ("secondary", .weeklyAll)] {
            guard let window = rateLimits[key] as? [String: Any],
                  let used = (window["used_percent"] as? NSNumber)?.doubleValue else { continue }
            let kind: ClaudeQuotaLimit.Kind
            switch (window["window_minutes"] as? NSNumber)?.intValue {
            case nil: kind = fallback
            case 300: kind = .session
            case 10_080: kind = .weeklyAll
            default: continue
            }
            guard !limits.contains(where: { $0.kind == kind }) else { continue }
            // `resets_at` (Unix seconds) since Codex 0.48; 0.41–0.47 logged
            // `resets_in_seconds`, counted from the event.
            let resetsAt = (window["resets_at"] as? NSNumber).map { Date(timeIntervalSince1970: $0.doubleValue) }
                ?? (window["resets_in_seconds"] as? NSNumber).map { observedAt.addingTimeInterval($0.doubleValue) }
            limits.append(ClaudeQuotaLimit(kind: kind, percent: used, resetsAt: resetsAt))
        }
        guard !limits.isEmpty else { return .other }
        limits.sort { $0.kind == .session && $1.kind != .session }
        return .reading(Reading(limits: limits, observedAt: observedAt, planType: rateLimits["plan_type"] as? String))
    }

    /// The last reading in a log's contents.
    public static func latest(in data: Data) -> Reading? {
        scan(data).reading
    }

    private static let rateLimitsMarkerBytes: [UInt8] = Array("\"rate_limits\"".utf8)

    private static func containsRateLimitsMarker(_ ptr: UnsafePointer<UInt8>, length: Int) -> Bool {
        guard length >= rateLimitsMarkerBytes.count else { return false }
        return rateLimitsMarkerBytes.withUnsafeBytes { needle in
            guard let base = needle.baseAddress else { return false }
            return memmem(ptr, length, base, needle.count) != nil
        }
    }

    /// The last reading in `data`, and whether any `token_count` event
    /// turned up at all (with limits or without). Walks backwards by newline
    /// without allocating a split array across the whole buffer.
    static func scan(_ data: Data) -> (reading: Reading?, sawTokenCount: Bool) {
        data.withUnsafeBytes { raw -> (Reading?, Bool) in
            guard let base = raw.baseAddress?.assumingMemoryBound(to: UInt8.self) else {
                return (nil, false)
            }
            let total = raw.count
            guard containsRateLimitsMarker(base, length: total) else {
                return (nil, false)
            }
            var sawTokenCount = false
            var lineEnd = total
            while lineEnd > 0 {
                var lineStart = lineEnd - 1
                while lineStart >= 0 && base[lineStart] != 0x0A {
                    lineStart -= 1
                }
                let start = lineStart + 1
                let length = lineEnd - start
                if length > 0, containsRateLimitsMarker(base + start, length: length) {
                    let classification: Line = autoreleasepool {
                        classify(line: Data(bytes: base + start, count: length))
                    }
                    switch classification {
                    case .reading(let reading): return (reading, true)
                    case .noLimits: sawTokenCount = true
                    case .other: break
                    }
                }
                lineEnd = lineStart
            }
            return (nil, sawTokenCount)
        }
    }

    /// Furthest back from a log's end `latest(inFileAt:)` reads. Codex logs a
    /// `token_count` after every reply, so in practice the newest one is a
    /// few kilobytes from the end; logs themselves run past 100 MB.
    public static let maxTailBytes = 4 * 1024 * 1024

    /// The last reading in a log file. Streams backwards from EOF in bounded
    /// chunks (first `tailBytes`, then 64 KB chunks up to `maxBytes`) instead
    /// of allocating a single multi-MB buffer or re-reading already-scanned
    /// tail bytes. Token counts without limits (an API-key sign-in) stop the
    /// backward walk at the end of the chunk they appear in.
    public static func latest(inFileAt path: String, tailBytes: Int = 64 * 1024,
                              maxBytes: Int = maxTailBytes) -> Reading? {
        guard let handle = FileHandle(forReadingAtPath: path) else { return nil }
        defer { try? handle.close() }
        guard let size = try? handle.seekToEnd(), size > 0 else { return nil }

        let limit = UInt64(max(maxBytes, 1))
        let floor = size > limit ? size - limit : 0
        let initialChunkSize = UInt64(max(tailBytes, 1))
        let stepChunkSize: UInt64 = 64 * 1024
        let maxCarryBytes = 256 * 1024

        var cursor = size
        var carry = Data()
        var discardingOversizedLine = false
        var firstChunk = true

        while cursor > floor {
            let requested = firstChunk ? initialChunkSize : stepChunkSize
            firstChunk = false
            let chunkLen = min(requested, cursor - floor)
            let chunkStart = cursor - chunkLen

            var foundReading: Reading?
            var shouldStop = false

            autoreleasepool {
                guard (try? handle.seek(toOffset: chunkStart)) != nil,
                      let chunk = try? handle.read(upToCount: Int(chunkLen)),
                      !chunk.isEmpty else {
                    shouldStop = true
                    return
                }

                var sawTokenCount = false
                let newline: UInt8 = 0x0A

                func inspectLine(_ lineData: Data) -> Bool {
                    guard !lineData.isEmpty else { return false }
                    let hasMarker = lineData.withUnsafeBytes { raw -> Bool in
                        guard let base = raw.baseAddress?.assumingMemoryBound(to: UInt8.self) else { return false }
                        return containsRateLimitsMarker(base, length: raw.count)
                    }
                    guard hasMarker else { return false }
                    switch classify(line: lineData) {
                    case .reading(let reading):
                        foundReading = reading
                        return true
                    case .noLimits:
                        sawTokenCount = true
                        return false
                    case .other:
                        return false
                    }
                }

                if let lastNL = chunk.lastIndex(of: newline) {
                    // 1. Complete line spanning the boundary between this chunk and `carry`.
                    if discardingOversizedLine {
                        discardingOversizedLine = false
                        carry.removeAll(keepingCapacity: false)
                    } else {
                        let tailPart = chunk[chunk.index(after: lastNL)..<chunk.endIndex]
                        if !tailPart.isEmpty || !carry.isEmpty {
                            if tailPart.count + carry.count <= maxCarryBytes {
                                var boundaryLine = Data()
                                boundaryLine.reserveCapacity(tailPart.count + carry.count)
                                boundaryLine.append(tailPart)
                                boundaryLine.append(carry)
                                if inspectLine(boundaryLine) { return }
                            }
                        }
                        carry.removeAll(keepingCapacity: false)
                    }

                    // 2. Scan complete lines inside `chunk` backwards down to `firstNL`.
                    let firstNL = chunk.firstIndex(of: newline)!
                    if lastNL > firstNL {
                        let inner = scan(Data(chunk[chunk.index(after: firstNL)..<lastNL]))
                        if let reading = inner.reading {
                            foundReading = reading
                            return
                        }
                        if inner.sawTokenCount { sawTokenCount = true }
                    }

                    // 3. Bytes before `firstNL`: complete line only if `chunkStart == 0`.
                    let headPart = chunk[chunk.startIndex..<firstNL]
                    if chunkStart == 0 {
                        if !headPart.isEmpty, inspectLine(Data(headPart)) { return }
                    } else if chunkStart > floor {
                        if headPart.count > maxCarryBytes {
                            carry.removeAll(keepingCapacity: false)
                            discardingOversizedLine = true
                        } else {
                            carry = Data(headPart)
                        }
                    }
                } else if !discardingOversizedLine {
                    // No newline inside this chunk.
                    if chunkStart == 0 {
                        if chunk.count + carry.count <= maxCarryBytes {
                            var fullLine = Data()
                            fullLine.reserveCapacity(chunk.count + carry.count)
                            fullLine.append(chunk)
                            fullLine.append(carry)
                            _ = inspectLine(fullLine)
                        }
                        shouldStop = true
                        return
                    } else if chunkStart > floor {
                        if chunk.count + carry.count > maxCarryBytes {
                            carry.removeAll(keepingCapacity: false)
                            discardingOversizedLine = true
                        } else {
                            var combined = Data()
                            combined.reserveCapacity(chunk.count + carry.count)
                            combined.append(chunk)
                            combined.append(carry)
                            carry = combined
                        }
                    }
                }

                if sawTokenCount {
                    shouldStop = true
                }
            }

            if let foundReading { return foundReading }
            if shouldStop { return nil }
            cursor = chunkStart
        }

        return nil
    }

    // MARK: Files

    /// Per-file readings keyed by path, reused while a file's size is
    /// unchanged — a log only grows, so the same size means nothing new.
    /// Value semantics: the caller owns a copy, hands it to the background
    /// read and keeps the returned state.
    public struct FileCache: Sendable {
        struct Entry: Sendable {
            let size: UInt64
            let reading: Reading?
        }
        var files: [String: Entry] = [:]
        public init() {}
    }

    /// How far back logs count: the weekly window. An older reading has
    /// both windows reset since.
    public static let lookbackDays = 7

    /// A log that may hold the newest reading.
    struct Candidate {
        let path: String
        let modified: Date
        let size: UInt64
    }

    /// Logs written to in the last `lookbackDays`, newest first: those in
    /// each Codex home's `sessions/YYYY/MM/DD` folders for those days (Codex
    /// names the folder by the local date a session began), plus
    /// `sessionLogs` — the logs of the Codex sessions on the island, since a
    /// resumed session goes on writing to the folder of the day it began.
    /// A session log is only taken from under a Codex home's `sessions`.
    static func candidates(
        codexHomes: [String],
        sessionLogs: [String] = [],
        now: Date = Date(),
        calendar: Calendar = .current
    ) -> [Candidate] {
        let fm = FileManager.default
        let dayStart = calendar.startOfDay(for: now)
        let oldest = calendar.date(byAdding: .day, value: -lookbackDays, to: now) ?? now
        var paths: [String] = []
        for home in codexHomes {
            for back in 0...lookbackDays {
                guard let day = calendar.date(byAdding: .day, value: -back, to: dayStart) else { continue }
                let c = calendar.dateComponents([.year, .month, .day], from: day)
                let dir = String(format: "%@/sessions/%04d/%02d/%02d", home, c.year ?? 0, c.month ?? 0, c.day ?? 0)
                guard let names = try? fm.contentsOfDirectory(atPath: dir) else { continue }
                paths += names.filter(isLogName).map { dir + "/" + $0 }
            }
        }
        let sessionRoots = codexHomes.map { URL(fileURLWithPath: $0).standardizedFileURL.path + "/sessions/" }
        paths += sessionLogs.filter { path in
            let standardized = URL(fileURLWithPath: path).standardizedFileURL.path
            return isLogName((standardized as NSString).lastPathComponent)
                && sessionRoots.contains { standardized.hasPrefix($0) }
        }
        var seen = Set<String>()
        var found: [Candidate] = []
        for path in paths where seen.insert(URL(fileURLWithPath: path).standardizedFileURL.path).inserted {
            guard let attributes = try? fm.attributesOfItem(atPath: path),
                  let modified = attributes[.modificationDate] as? Date, modified >= oldest,
                  let size = (attributes[.size] as? NSNumber)?.uint64Value else { continue }
            found.append(Candidate(path: path, modified: modified, size: size))
        }
        return found.sorted { $0.modified > $1.modified }
    }

    private static func isLogName(_ name: String) -> Bool {
        name.hasPrefix("rollout-") && name.hasSuffix(".jsonl")
    }

    /// The newest reading in the last week's logs, or nil when Codex has
    /// logged none. Logs are read newest first, and the search stops at the
    /// first log last written before the newest reading so far — nothing in
    /// it can be newer — so a read usually opens one or two files. Blocking
    /// file IO: call off the main thread.
    public static func read(
        codexHomes: [String],
        sessionLogs: [String] = [],
        now: Date = Date(),
        calendar: Calendar = .current,
        cache: inout FileCache
    ) -> Reading? {
        var newest: Reading?
        var kept: [String: FileCache.Entry] = [:]
        var didReadFile = false
        for file in candidates(codexHomes: codexHomes, sessionLogs: sessionLogs, now: now, calendar: calendar) {
            if let newest, file.modified < newest.observedAt { break }
            let entry: FileCache.Entry
            if let cached = cache.files[file.path], cached.size == file.size {
                entry = cached
            } else {
                didReadFile = true
                entry = FileCache.Entry(size: file.size, reading: latest(inFileAt: file.path))
            }
            kept[file.path] = entry
            if let reading = entry.reading, reading.observedAt > (newest?.observedAt ?? .distantPast) {
                newest = reading
            }
        }
        // Logs no longer looked at drop out of the cache.
        cache.files = kept
        if didReadFile {
            _ = Darwin.malloc_zone_pressure_relief(nil, 0)
        }
        return newest
    }
}
