import XCTest
@testable import CodeIslandCore

final class CodexRateLimitsTests: XCTestCase {
    private var home: String!
    private let calendar = Calendar.current

    override func setUpWithError() throws {
        home = NSTemporaryDirectory() + "codex-limits-tests-" + UUID().uuidString
        try FileManager.default.createDirectory(atPath: home, withIntermediateDirectories: true)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(atPath: home)
        super.tearDown()
    }

    /// Noon local time: "an hour ago" stays on today's date whenever the
    /// test runs.
    private var noon: Date {
        calendar.date(bySettingHour: 12, minute: 0, second: 0, of: Date())!
    }

    private func iso(_ date: Date) -> String {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f.string(from: date)
    }

    private func tokenCountLine(at date: Date, primary: Double = 30, secondary: Double = 22,
                                primaryResets: Date? = nil, secondaryResets: Date? = nil,
                                primaryMinutes: Int = 300) -> String {
        let p = Int((primaryResets ?? date.addingTimeInterval(3600)).timeIntervalSince1970)
        let s = Int((secondaryResets ?? date.addingTimeInterval(3 * 86_400)).timeIntervalSince1970)
        return """
        {"timestamp":"\(iso(date))","type":"event_msg","payload":{"type":"token_count","info":{"total_token_usage":{"total_tokens":10}},"rate_limits":{"limit_id":"codex","primary":{"used_percent":\(primary),"window_minutes":\(primaryMinutes),"resets_at":\(p)},"secondary":{"used_percent":\(secondary),"window_minutes":10080,"resets_at":\(s)},"plan_type":"plus"}}}
        """
    }

    @discardableResult
    private func writeLog(_ lines: [String], day: Date, name: String = "rollout-a.jsonl", mtime: Date? = nil) throws -> String {
        let c = calendar.dateComponents([.year, .month, .day], from: day)
        let dir = String(format: "%@/sessions/%04d/%02d/%02d", home, c.year!, c.month!, c.day!)
        try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        let path = dir + "/" + name
        try (lines.joined(separator: "\n") + "\n").write(toFile: path, atomically: true, encoding: .utf8)
        if let mtime {
            try FileManager.default.setAttributes([.modificationDate: mtime], ofItemAtPath: path)
        }
        return path
    }

    func testParsesBothWindowsFromATokenCountLine() throws {
        let line = tokenCountLine(at: noon, primary: 30, secondary: 22)
        let reading = try XCTUnwrap(CodexRateLimits.parse(line: Data(line.utf8)))
        XCTAssertEqual(reading.limits.map(\.kind), [.session, .weeklyAll])
        XCTAssertEqual(reading.limits.map(\.percent), [30, 22])
        XCTAssertEqual(reading.limits[0].resetsAt, Date(timeIntervalSince1970: (noon.timeIntervalSince1970 + 3600).rounded(.down)))
        XCTAssertEqual(reading.planType, "plus")
        XCTAssertEqual(reading.observedAt.timeIntervalSince1970, noon.timeIntervalSince1970, accuracy: 0.001)
    }

    func testIgnoresOtherLinesAndUnknownWindowLengths() throws {
        XCTAssertNil(CodexRateLimits.parse(line: Data(#"{"timestamp":"2026-01-01T00:00:00.000Z","type":"event_msg","payload":{"type":"agent_message"}}"#.utf8)))
        XCTAssertNil(CodexRateLimits.parse(line: Data(#"{"timestamp":"2026-01-01T00:00:00.000Z","type":"event_msg","payload":{"type":"token_count","rate_limits":null}}"#.utf8)))
        XCTAssertNil(CodexRateLimits.parse(line: Data("not json".utf8)))
        // A primary window that is not five hours is dropped; the weekly stays.
        let odd = try XCTUnwrap(CodexRateLimits.parse(line: Data(tokenCountLine(at: noon, primaryMinutes: 60).utf8)))
        XCTAssertEqual(odd.limits.map(\.kind), [.weeklyAll])
    }

    func testLatestReadingInAFileIsTheLastOne() throws {
        let path = try writeLog([
            tokenCountLine(at: noon.addingTimeInterval(-600), primary: 10),
            #"{"timestamp":"\#(iso(noon))","type":"event_msg","payload":{"type":"agent_message","message":"hi"}}"#,
            tokenCountLine(at: noon.addingTimeInterval(-60), primary: 12),
            #"{"timestamp":"\#(iso(noon))","type":"event_msg","payload":{"type":"token_count","rate_limits":null}}"#,
        ], day: noon)
        XCTAssertEqual(CodexRateLimits.latest(inFileAt: path)?.limits.first?.percent, 12)
    }

    func testTailReadWidensUntilItFindsAReading() throws {
        let filler = String(repeating: #"{"type":"response_item","payload":{"text":"xxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx"}}"#, count: 1)
        let path = try writeLog([tokenCountLine(at: noon, primary: 41)] + Array(repeating: filler, count: 400), day: noon)
        // ~30 KB of non-reading lines after the reading; a 1 KB tail must widen.
        XCTAssertEqual(CodexRateLimits.latest(inFileAt: path, tailBytes: 1024)?.limits.first?.percent, 41)
    }

    func testNewestReadingAcrossTodaysLogsWins() throws {
        try writeLog([tokenCountLine(at: noon.addingTimeInterval(-3600), primary: 50)], day: noon, name: "rollout-a.jsonl")
        try writeLog([tokenCountLine(at: noon.addingTimeInterval(-60), primary: 33)], day: noon, name: "rollout-b.jsonl")
        var cache = CodexRateLimits.FileCache()
        let reading = CodexRateLimits.read(codexHomes: [home], now: noon, calendar: calendar, cache: &cache)
        XCTAssertEqual(reading?.limits.first?.percent, 33)
    }

    func testAnEarlierDaysLogCountsForAWeek() throws {
        // No Codex turn since yesterday: yesterday's reading is still the
        // latest (its 5h window reads 0% once past its reset).
        let yesterday = calendar.date(byAdding: .day, value: -1, to: noon)!
        let path = try writeLog([tokenCountLine(at: yesterday, primary: 61)], day: yesterday, mtime: yesterday)
        var cache = CodexRateLimits.FileCache()
        XCTAssertEqual(CodexRateLimits.read(codexHomes: [home], now: noon, calendar: calendar, cache: &cache)?.limits.first?.percent, 61)

        // Past the weekly window both windows have reset: nothing to show.
        let lastWeek = calendar.date(byAdding: .day, value: -8, to: noon)!
        try FileManager.default.setAttributes([.modificationDate: lastWeek], ofItemAtPath: path)
        XCTAssertNil(CodexRateLimits.read(codexHomes: [home], now: noon, calendar: calendar, cache: &cache))
        XCTAssertTrue(cache.files.isEmpty)
    }

    func testAResumedSessionsLogInAnOlderFolderCounts() throws {
        // `codex resume` writes on to the log in the folder of the day the
        // session began; the island passes the logs of its Codex sessions.
        let began = calendar.date(byAdding: .day, value: -20, to: noon)!
        let path = try writeLog([tokenCountLine(at: noon.addingTimeInterval(-30), primary: 44)], day: began, mtime: noon)
        var cache = CodexRateLimits.FileCache()
        XCTAssertNil(CodexRateLimits.read(codexHomes: [home], now: noon, calendar: calendar, cache: &cache))
        XCTAssertEqual(CodexRateLimits.read(codexHomes: [home], sessionLogs: [path], now: noon, calendar: calendar,
                                            cache: &cache)?.limits.first?.percent, 44)
        // Only a rollout log under a Codex home's sessions folder is read.
        let elsewhere = home + "/rollout-elsewhere.jsonl"
        try (tokenCountLine(at: noon, primary: 99) + "\n").write(toFile: elsewhere, atomically: true, encoding: .utf8)
        var fresh = CodexRateLimits.FileCache()
        XCTAssertNil(CodexRateLimits.read(codexHomes: [home], sessionLogs: [elsewhere], now: noon, calendar: calendar, cache: &fresh))
    }

    func testTheReadStopsAtTheFirstLogWrittenBeforeTheNewestReading() throws {
        let newest = try writeLog([tokenCountLine(at: noon.addingTimeInterval(-60), primary: 30)], day: noon,
                                  name: "rollout-new.jsonl", mtime: noon.addingTimeInterval(-60))
        try writeLog([tokenCountLine(at: noon.addingTimeInterval(-7200), primary: 10)], day: noon,
                     name: "rollout-old.jsonl", mtime: noon.addingTimeInterval(-7200))
        var cache = CodexRateLimits.FileCache()
        XCTAssertEqual(CodexRateLimits.read(codexHomes: [home], now: noon, calendar: calendar, cache: &cache)?.limits.first?.percent, 30)
        // The older log can hold nothing newer, so it was never opened.
        XCTAssertEqual(Array(cache.files.keys), [newest])
    }

    func testOnlyCodexsOwnLimitCounts() throws {
        // Codex logs whichever limit changed last; a model's own limit
        // (here `codex_bengalfox`) is not the account's 5h / weekly one.
        let other = """
        {"timestamp":"\(iso(noon))","type":"event_msg","payload":{"type":"token_count","info":null,"rate_limits":{"limit_id":"codex_bengalfox","limit_name":null,"primary":{"used_percent":91.0,"window_minutes":300,"resets_at":\(Int(noon.timeIntervalSince1970) + 3600)},"secondary":{"used_percent":12.0,"window_minutes":10080,"resets_at":\(Int(noon.timeIntervalSince1970) + 86_400)},"credits":null,"plan_type":null}}}
        """
        XCTAssertNil(CodexRateLimits.parse(line: Data(other.utf8)))
        let path = try writeLog([tokenCountLine(at: noon.addingTimeInterval(-60), primary: 20), other], day: noon)
        XCTAssertEqual(CodexRateLimits.latest(inFileAt: path)?.limits.first?.percent, 20)
        // Codex before limit ids logged only the account's limit.
        let unnamed = tokenCountLine(at: noon, primary: 25).replacingOccurrences(of: #""limit_id":"codex","#, with: "")
        XCTAssertEqual(CodexRateLimits.parse(line: Data(unnamed.utf8))?.limits.first?.percent, 25)
    }

    func testCodexBefore048CountsTheResetFromTheEvent() throws {
        // 0.41–0.47 logged seconds until the reset instead of its time.
        let line = """
        {"timestamp":"\(iso(noon))","type":"event_msg","payload":{"type":"token_count","info":null,"rate_limits":{"primary":{"used_percent":12.5,"window_minutes":300,"resets_in_seconds":5400},"secondary":{"used_percent":40.0,"window_minutes":10080,"resets_in_seconds":172800}}}}
        """
        let reading = try XCTUnwrap(CodexRateLimits.parse(line: Data(line.utf8)))
        XCTAssertEqual(reading.limits.map(\.kind), [.session, .weeklyAll])
        XCTAssertEqual(reading.limits[0].resetsAt?.timeIntervalSince(reading.observedAt) ?? 0, 5400, accuracy: 0.001)
        XCTAssertEqual(reading.limits[1].resetsAt?.timeIntervalSince(reading.observedAt) ?? 0, 172_800, accuracy: 0.001)
    }

    func testTokenCountsWithoutLimitsEndTheTailRead() throws {
        // Signed in with an API key, Codex logs `"rate_limits":null`: the
        // tail read stops there instead of widening through the whole log.
        let none = #"{"timestamp":"2026-01-01T00:00:00.000Z","type":"event_msg","payload":{"type":"token_count","info":null,"rate_limits":null}}"#
        let filler = #"{"type":"response_item","payload":{"text":"xxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx"}}"#
        let far = try writeLog([tokenCountLine(at: noon, primary: 41)] + Array(repeating: filler, count: 400) + [none],
                               day: noon, name: "rollout-far.jsonl")
        XCTAssertNil(CodexRateLimits.latest(inFileAt: far, tailBytes: 1024))
        // Within the part read, a reading before such a line still counts
        // (a resumed session logs one before its first reply).
        let near = try writeLog([tokenCountLine(at: noon, primary: 41), none], day: noon, name: "rollout-near.jsonl")
        XCTAssertEqual(CodexRateLimits.latest(inFileAt: near, tailBytes: 64 * 1024)?.limits.first?.percent, 41)
    }

    func testTheTailReadStopsAtItsCap() throws {
        let filler = #"{"type":"response_item","payload":{"text":"xxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx"}}"#
        let path = try writeLog([tokenCountLine(at: noon, primary: 41)] + Array(repeating: filler, count: 400), day: noon)
        // ~30 KB after the reading: out of reach of a 16 KB cap.
        XCTAssertNil(CodexRateLimits.latest(inFileAt: path, tailBytes: 1024, maxBytes: 16 * 1024))
        XCTAssertEqual(CodexRateLimits.latest(inFileAt: path, tailBytes: 1024, maxBytes: 64 * 1024)?.limits.first?.percent, 41)
    }

    func testCacheIsReusedUntilTheFileGrows() throws {
        let path = try writeLog([tokenCountLine(at: noon.addingTimeInterval(-120), primary: 20)], day: noon)
        var cache = CodexRateLimits.FileCache()
        XCTAssertEqual(CodexRateLimits.read(codexHomes: [home], now: noon, calendar: calendar, cache: &cache)?.limits.first?.percent, 20)

        // Same size, different contents: the cached reading stands.
        let sameSize = tokenCountLine(at: noon.addingTimeInterval(-120), primary: 21)
        try (sameSize + "\n").write(toFile: path, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.modificationDate: noon], ofItemAtPath: path)
        XCTAssertEqual(CodexRateLimits.read(codexHomes: [home], now: noon, calendar: calendar, cache: &cache)?.limits.first?.percent, 20)

        // Appended: re-read.
        let handle = try XCTUnwrap(FileHandle(forWritingAtPath: path))
        handle.seekToEndOfFile()
        handle.write(Data((tokenCountLine(at: noon.addingTimeInterval(-30), primary: 25) + "\n").utf8))
        try handle.close()
        XCTAssertEqual(CodexRateLimits.read(codexHomes: [home], now: noon, calendar: calendar, cache: &cache)?.limits.first?.percent, 25)
    }

    func testNoLogsMeansNoReading() {
        var cache = CodexRateLimits.FileCache()
        XCTAssertNil(CodexRateLimits.read(codexHomes: [home + "/missing"], now: noon, calendar: calendar, cache: &cache))
    }

    func testAWindowPastItsResetReadsZero() {
        let reading = CodexRateLimits.Reading(limits: [
            ClaudeQuotaLimit(kind: .session, percent: 80, resetsAt: noon.addingTimeInterval(-1)),
            ClaudeQuotaLimit(kind: .weeklyAll, percent: 40, resetsAt: noon.addingTimeInterval(86_400)),
        ], observedAt: noon.addingTimeInterval(-7200))
        let snapshot = reading.snapshot(now: noon)
        XCTAssertEqual(snapshot.limit(.session)?.percent, 0)
        XCTAssertNil(snapshot.limit(.session)?.resetsAt)
        XCTAssertEqual(snapshot.limit(.weeklyAll)?.percent, 40)
        XCTAssertEqual(snapshot.fetchedAt, reading.observedAt)
    }
}
