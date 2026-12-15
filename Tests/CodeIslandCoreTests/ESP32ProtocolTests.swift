import XCTest
@testable import CodeIslandCore

final class ESP32ProtocolTests: XCTestCase {
    // MARK: - Source folding

    func testMascotIDFoldsAllCanonicalSources() {
        let pairs: [(String, MascotID)] = [
            ("claude", .claude), ("codex", .codex), ("gemini", .gemini),
            ("cursor", .cursor), ("copilot", .copilot),
            ("trae", .trae), ("traecn", .trae), ("traecli", .trae),
            ("qoder", .qoder),
            ("droid", .droid), ("factory", .droid),
            ("codebuddy", .codebuddy), ("codybuddycn", .codebuddy),
            ("stepfun", .stepfun), ("opencode", .opencode),
            ("qwen", .qwen), ("qwen-code", .qwen),
            ("google-antigravity", .antigravity), ("antigravity", .antigravity), ("ag", .antigravity),
            ("workbuddy", .workbuddy), ("hermes", .hermes),
            ("kimi", .kimi),
        ]
        for (name, expected) in pairs {
            XCTAssertEqual(MascotID(sourceName: name), expected, "source=\(name)")
        }
    }

    func testMascotIDReturnsNilForUnknownSource() {
        XCTAssertNil(MascotID(sourceName: nil))
        XCTAssertNil(MascotID(sourceName: ""))
        XCTAssertNil(MascotID(sourceName: "not-a-real-agent"))
    }

    // MARK: - Status mapping

    func testStatusCodeMapping() {
        XCTAssertEqual(MascotStatusCode(.idle).rawValue, 0)
        XCTAssertEqual(MascotStatusCode(.processing).rawValue, 1)
        XCTAssertEqual(MascotStatusCode(.running).rawValue, 2)
        XCTAssertEqual(MascotStatusCode(.waitingApproval).rawValue, 3)
        XCTAssertEqual(MascotStatusCode(.waitingQuestion).rawValue, 4)
    }

    // MARK: - Frame encoding

    func testEncodeMinimalFrameHasThreeBytes() {
        let frame = MascotFramePayload(mascot: .copilot, status: .waitingApproval)
        let data = frame.encode()
        XCTAssertEqual(Array(data), [4, 3, 0])
    }

    func testEncodeWithShortToolName() {
        let frame = MascotFramePayload(mascot: .claude, status: .running, toolName: "Bash")
        let data = frame.encode()
        XCTAssertEqual(data[0], 0)
        XCTAssertEqual(data[1], 2)
        XCTAssertEqual(data[2], 4)
        XCTAssertEqual(data.count, 3 + 4)
        XCTAssertEqual(String(data: data.subdata(in: 3..<data.count), encoding: .utf8), "Bash")
    }

    func testEncodeTruncatesToolNameToSeventeenBytes() {
        let long = "ThisIsAVeryLongToolName_WayPast17Bytes"
        let frame = MascotFramePayload(mascot: .gemini, status: .processing, toolName: long)
        let data = frame.encode()
        XCTAssertLessThanOrEqual(data.count, ESP32Protocol.maxFrameBytes)
        XCTAssertEqual(data[2], UInt8(ESP32Protocol.maxToolNameBytes))
        XCTAssertEqual(data.count, 3 + ESP32Protocol.maxToolNameBytes)
        // First 17 bytes of the UTF-8 must match.
        let expected = Array(long.utf8.prefix(ESP32Protocol.maxToolNameBytes))
        XCTAssertEqual(Array(data.suffix(ESP32Protocol.maxToolNameBytes)), expected)
    }

    func testEncodeEmptyToolNameIsTreatedAsNone() {
        let frame = MascotFramePayload(mascot: .kimi, status: .idle, toolName: "")
        XCTAssertEqual(Array(frame.encode()), [15, 0, 0])
    }

    func testEncodeBrightnessConfigFrame() {
        let frame = BuddyBrightnessPayload(percent: UInt8(64))
        XCTAssertEqual(Array(frame.encode()), [ESP32Protocol.brightnessFrameMarker, 64])
    }

    func testBrightnessConfigClampsToSupportedRange() {
        XCTAssertEqual(BuddyBrightnessPayload(percent: 1.0).percent, ESP32Protocol.minBrightnessPercent)
        XCTAssertEqual(BuddyBrightnessPayload(percent: 150.0).percent, ESP32Protocol.maxBrightnessPercent)
        XCTAssertEqual(BuddyBrightnessPayload(percent: Double.nan).percent, ESP32Protocol.defaultBrightnessPercent)
    }

    func testEncodeScreenOrientationConfigFrame() {
        XCTAssertEqual(
            Array(BuddyScreenOrientationPayload(orientation: .up).encode()),
            [ESP32Protocol.orientationFrameMarker, 0]
        )
        XCTAssertEqual(
            Array(BuddyScreenOrientationPayload(orientation: .down).encode()),
            [ESP32Protocol.orientationFrameMarker, 1]
        )
    }

    func testEncodeWorkspaceFrame() {
        let frame = BuddyWorkspacePayload(workspaceName: "CodeIsland")
        let data = frame.encode()
        XCTAssertEqual(data[0], ESP32Protocol.workspaceFrameMarker)
        XCTAssertEqual(data[1], 10)
        XCTAssertEqual(String(data: data.subdata(in: 2..<data.count), encoding: .utf8), "CodeIsland")
    }

    func testEncodeMessagePreviewFrame() {
        let frame = BuddyMessagePreviewPayload(index: 1, total: 3, isUser: true, text: "Need help")
        let data = frame.encode()
        XCTAssertEqual(data[0], ESP32Protocol.messagePreviewFrameMarker)
        XCTAssertEqual(data[1], 1)
        XCTAssertEqual(data[2], 3)
        XCTAssertEqual(data[3] & 0x80, 0x80)
        XCTAssertEqual(data[3] & 0x7F, 9)
        XCTAssertEqual(String(data: data.subdata(in: 4..<data.count), encoding: .utf8), "Need help")
    }

    func testMessagePreviewPayloadPreservesBoundarySpacesInsideSegment() {
        let frame = BuddyMessagePreviewPayload(index: 0, total: 2, isUser: false, text: "generated ")

        XCTAssertEqual(frame.text, "generated ")
        XCTAssertEqual(String(data: frame.encode().subdata(in: 4..<frame.encode().count), encoding: .utf8), "generated ")
    }

    func testScreenOrientationDefaultsToUpForUnknownValues() {
        XCTAssertEqual(BuddyScreenOrientation(settingsValue: "down"), .down)
        XCTAssertEqual(BuddyScreenOrientation(settingsValue: "sideways"), .up)
        XCTAssertEqual(BuddyScreenOrientation(wireValue: 1), .down)
        XCTAssertEqual(BuddyScreenOrientation(wireValue: 7), .up)
    }

    func testConvenienceInitFromSourceString() {
        let frame = MascotFramePayload(source: "factory", status: .running, toolName: "Edit")
        XCTAssertNotNil(frame)
        XCTAssertEqual(frame?.mascot, .droid)
        XCTAssertEqual(frame?.status, .running)
    }

    func testConvenienceInitReturnsNilForUnknownSource() {
        XCTAssertNil(MascotFramePayload(source: "bogus", status: .idle))
    }

    func testBuddyUplinkEventParsesControlCommands() {
        XCTAssertEqual(BuddyUplinkEvent(payload: Data([0xF0])), .command(.approveCurrentPermission))
        XCTAssertEqual(BuddyUplinkEvent(payload: Data([0xF1])), .command(.denyCurrentPermission))
        XCTAssertEqual(BuddyUplinkEvent(payload: Data([0xF2])), .command(.skipCurrentQuestion))
    }

    // MARK: - All 24 × 5 round-trip sanity

    func testAllMascotStatusCombinationsEncodeWithinLimits() {
        for mascot in MascotID.allCases {
            for statusRaw: UInt8 in 0...4 {
                let status = MascotStatusCode(rawValue: statusRaw)!
                let data = MascotFramePayload(mascot: mascot, status: status, toolName: "abc").encode()
                XCTAssertEqual(data[0], mascot.rawValue)
                XCTAssertEqual(data[1], statusRaw)
                XCTAssertEqual(data[2], 3)
                XCTAssertEqual(data.count, 6)
            }
        }
    }

    // MARK: - Model frame encoding

    func testEncodeModelFrame() {
        let frame = BuddyModelPayload(modelName: "opus")
        let data = frame.encode()
        XCTAssertEqual(data[0], ESP32Protocol.modelFrameMarker)
        XCTAssertEqual(data[1], 4)
        XCTAssertEqual(String(data: data.subdata(in: 2..<data.count), encoding: .utf8), "opus")
    }

    func testEncodeModelFrameNil() {
        let frame = BuddyModelPayload(modelName: nil)
        let data = frame.encode()
        XCTAssertEqual(Array(data), [ESP32Protocol.modelFrameMarker, 0])
    }

    func testEncodeModelFrameTruncates() {
        let long = String(repeating: "a", count: 30)
        let frame = BuddyModelPayload(modelName: long)
        let data = frame.encode()
        XCTAssertEqual(data[1], UInt8(ESP32Protocol.maxModelNameBytes))
        XCTAssertEqual(data.count, 2 + ESP32Protocol.maxModelNameBytes)
    }

    // MARK: - Stats frame encoding

    func testEncodeStatsFrame() {
        let frame = BuddyStatsPayload(activeSessionCount: 2, totalSessionCount: 5, toolCallCount: 47, sessionDurationMinutes: 23)
        let data = frame.encode()
        XCTAssertEqual(data[0], ESP32Protocol.statsFrameMarker)
        XCTAssertEqual(data[1], 2)
        XCTAssertEqual(data[2], 5)
        XCTAssertEqual(UInt16(data[3]) << 8 | UInt16(data[4]), 47)
        XCTAssertEqual(data[5], 23)
        XCTAssertEqual(data.count, 6)
    }

    func testEncodeStatsFrameClampsValues() {
        let frame = BuddyStatsPayload(activeSessionCount: 300, totalSessionCount: -1, toolCallCount: 70000, sessionDurationMinutes: 999)
        XCTAssertEqual(frame.activeSessionCount, 255)
        XCTAssertEqual(frame.totalSessionCount, 0)
        XCTAssertEqual(frame.toolCallCount, 65535)
        XCTAssertEqual(frame.sessionDurationMinutes, 255)
    }

    // MARK: - Subagent frame encoding

    func testEncodeSubagentFrame() {
        let frame = BuddySubagentPayload(count: 3)
        let data = frame.encode()
        XCTAssertEqual(Array(data), [ESP32Protocol.subagentFrameMarker, 3])
    }

    func testEncodeSubagentFrameClampsToFifteen() {
        let frame = BuddySubagentPayload(count: 20)
        XCTAssertEqual(frame.count, 15)
    }

    // MARK: - Event frame encoding

    func testEncodeEventFrame() {
        XCTAssertEqual(Array(BuddyEventPayload.complete.encode()), [ESP32Protocol.eventFrameMarker, 1])
        XCTAssertEqual(Array(BuddyEventPayload.error.encode()), [ESP32Protocol.eventFrameMarker, 2])
    }

    // MARK: - Time hint frame encoding

    func testEncodeTimeHintFrame() {
        let frame = BuddyTimeHintPayload(hour: 14)
        XCTAssertEqual(Array(frame.encode()), [ESP32Protocol.timeHintFrameMarker, 14])
    }

    func testEncodeTimeHintFrameClampsRange() {
        XCTAssertEqual(BuddyTimeHintPayload(hour: 25).hour, 23)
        XCTAssertEqual(BuddyTimeHintPayload(hour: -1).hour, 0)
    }

    // MARK: - Tool history frame encoding

    func testEncodeToolHistoryFrame() {
        let frame = BuddyToolHistoryPayload(index: 0, success: true, toolName: "Bash")
        let data = frame.encode()
        XCTAssertEqual(data[0], ESP32Protocol.toolHistoryFrameMarker)
        XCTAssertEqual(data[1], 0)
        XCTAssertEqual(data[2] & 0x80, 0x80)
        XCTAssertEqual(data[2] & 0x7F, 4)
        XCTAssertEqual(String(data: data.subdata(in: 3..<data.count), encoding: .utf8), "Bash")
    }

    func testEncodeToolHistoryFrameFailure() {
        let frame = BuddyToolHistoryPayload(index: 2, success: false, toolName: "Edit")
        let data = frame.encode()
        XCTAssertEqual(data[2] & 0x80, 0x00)
    }

    func testEncodeToolHistoryFrameTruncatesName() {
        let long = "VeryLongToolNameThatExceeds"
        let frame = BuddyToolHistoryPayload(index: 0, success: true, toolName: long)
        let data = frame.encode()
        let nameLen = data[2] & 0x7F
        XCTAssertEqual(nameLen, UInt8(ESP32Protocol.maxToolHistoryNameBytes))
    }

    func testEncodeToolHistoryClearFrame() {
        XCTAssertEqual(
            Array(BuddyToolHistoryClearPayload().encode()),
            [ESP32Protocol.toolHistoryFrameMarker, 0, 0]
        )
    }

    // MARK: - Pair request frame encoding

    func testEncodePairRequestFrame() {
        let hostId = Data([0xAA, 0xBB, 0xCC, 0xDD, 0xEE, 0xFF])
        let frame = BuddyPairRequestPayload(hostId: hostId)
        let data = frame.encode()
        XCTAssertEqual(data.count, ESP32Protocol.pairRequestFrameBytes)
        XCTAssertEqual(data[0], ESP32Protocol.pairRequestMarker)
        XCTAssertEqual(Array(data.suffix(6)), [0xAA, 0xBB, 0xCC, 0xDD, 0xEE, 0xFF])
    }

    func testPairRequestPadsShortHostId() {
        let shortId = Data([0x01, 0x02])
        let frame = BuddyPairRequestPayload(hostId: shortId)
        let data = frame.encode()
        XCTAssertEqual(data.count, ESP32Protocol.pairRequestFrameBytes)
        XCTAssertEqual(Array(data.suffix(6)), [0x01, 0x02, 0x00, 0x00, 0x00, 0x00])
    }

    func testPairRequestTruncatesLongHostId() {
        let longId = Data([0x01, 0x02, 0x03, 0x04, 0x05, 0x06, 0x07, 0x08])
        let frame = BuddyPairRequestPayload(hostId: longId)
        let data = frame.encode()
        XCTAssertEqual(data.count, ESP32Protocol.pairRequestFrameBytes)
        XCTAssertEqual(Array(data.suffix(6)), [0x01, 0x02, 0x03, 0x04, 0x05, 0x06])
    }

    // MARK: - Unpair frame encoding

    func testEncodeUnpairFrame() {
        let hostId = Data([0x11, 0x22, 0x33, 0x44, 0x55, 0x66])
        let frame = BuddyUnpairPayload(hostId: hostId)
        let data = frame.encode()
        XCTAssertEqual(data.count, ESP32Protocol.unpairFrameBytes)
        XCTAssertEqual(data[0], ESP32Protocol.unpairMarker)
        XCTAssertEqual(Array(data.suffix(6)), [0x11, 0x22, 0x33, 0x44, 0x55, 0x66])
    }

    // MARK: - Uplink pairing response parsing

    func testBuddyUplinkEventParsesPairAccepted() {
        let event = BuddyUplinkEvent(payload: Data([ESP32Protocol.pairAcceptedMarker]))
        XCTAssertEqual(event, .pairResponse(.accepted))
    }

    func testBuddyUplinkEventParsesPairRejected() {
        let event = BuddyUplinkEvent(payload: Data([ESP32Protocol.pairRejectedMarker]))
        XCTAssertEqual(event, .pairResponse(.rejected))
    }

    func testBuddyUplinkEventParsesPairPending() {
        let event = BuddyUplinkEvent(payload: Data([ESP32Protocol.pairPendingMarker]))
        XCTAssertEqual(event, .pairResponse(.pending))
    }

    func testBuddyUplinkEventEmptyPayloadReturnsNil() {
        XCTAssertNil(BuddyUplinkEvent(payload: Data()))
    }

    func testBuddyUplinkEventParsesCapabilities() {
        XCTAssertEqual(
            BuddyUplinkEvent(payload: Data([ESP32Protocol.capabilityNotifyMarker, ESP32Protocol.capabilityRichInfo])),
            .capabilities(ESP32Protocol.capabilityRichInfo)
        )
        XCTAssertEqual(
            BuddyUplinkEvent(payload: Data([ESP32Protocol.capabilityNotifyMarker])),
            .capabilities(0)
        )
    }

    // MARK: - Rich text frames

    func testRichTextSegmentsSplitAtSixteenBytes() {
        let text = "gemini-3-pro-preview (high)"
        let payload = BuddyRichTextPayload(field: .model, text: text)
        let segments = payload.encodeSegments()
        XCTAssertEqual(segments.count, 2)
        XCTAssertEqual(segments[0][0], ESP32Protocol.richTextFrameMarker)
        XCTAssertEqual(segments[0][1], BuddyTextField.model.rawValue)
        XCTAssertEqual(segments[0][2], 0)
        XCTAssertEqual(segments[0][3], UInt8(ESP32Protocol.maxRichTextSegmentBytes))
        XCTAssertEqual(segments[0].count, 4 + ESP32Protocol.maxRichTextSegmentBytes)
        XCTAssertEqual(segments[1][2], 1)
        XCTAssertEqual(segments[1][3], UInt8(text.utf8.count - ESP32Protocol.maxRichTextSegmentBytes))
        let joined = segments.reduce(into: Data()) { $0.append($1.suffix(from: 4)) }
        XCTAssertEqual(String(data: joined, encoding: .utf8), text)
    }

    func testRichTextEmptySendsClearFrame() {
        let payload = BuddyRichTextPayload(field: .activity, text: "   \n  ")
        XCTAssertEqual(Array(payload.encodeSegments()[0]), [ESP32Protocol.richTextFrameMarker, BuddyTextField.activity.rawValue, 0, 0])
    }

    func testRichTextSanitizesASCIIAndTruncates() {
        let payload = BuddyRichTextPayload(field: .activity, text: "  Run\n测试  tests  ")
        XCTAssertEqual(payload.text, "Run tests")
        let long = String(repeating: "x", count: 100)
        let truncated = BuddyRichTextPayload(field: .activity, text: long)
        XCTAssertEqual(truncated.text.count, ESP32Protocol.maxRichActivityBytes)
    }

    // MARK: - Quota frames

    func testQuotaWindowConvertsPercentAndResetMinutes() {
        let now = Date(timeIntervalSince1970: 1000)
        let window = BuddyQuotaWindow(percent: 42.4, resetsAt: now.addingTimeInterval(90), now: now)
        XCTAssertEqual(window.percent, 42)
        XCTAssertEqual(window.resetMinutes, 2)
        XCTAssertEqual(BuddyQuotaWindow(percent: nil, resetsAt: now, now: now), .unavailable)
        XCTAssertEqual(BuddyQuotaWindow(percent: 300, resetsAt: nil, now: now).percent, 254)
        XCTAssertEqual(BuddyQuotaWindow(percent: 10, resetsAt: now.addingTimeInterval(-60), now: now).resetMinutes, 0)
    }

    func testQuotaPayloadEncoding() {
        let payload = BuddyQuotaPayload(
            provider: .codex,
            windows: [
                BuddyQuotaWindow(percent: 42, resetMinutes: 0x0130),
                .unavailable,
            ],
            label: "Plus"
        )
        let data = payload.encode()
        XCTAssertEqual(Array(data.prefix(9)), [ESP32Protocol.quotaFrameMarker, 1, 2, 42, 0x01, 0x30, 0xFF, 0x00, 0x00])
        XCTAssertEqual(data[9], 4)
        XCTAssertEqual(String(data: data.dropFirst(10), encoding: .utf8), "Plus")
        XCTAssertLessThanOrEqual(data.count, 20)
    }

    func testQuotaFrameStaysWithinTwentyBytesWithThreeWindowsAndLabel() {
        let payload = BuddyQuotaPayload(
            provider: .claude,
            windows: [
                BuddyQuotaWindow(percent: 20, resetMinutes: 90),
                BuddyQuotaWindow(percent: 55, resetMinutes: 6000),
                BuddyQuotaWindow(percent: 80, resetMinutes: 7000),
            ],
            label: "Fable-Long"
        )
        let data = payload.encode()
        XCTAssertEqual(data.count, 20)
        XCTAssertEqual(data[1], 0)
        XCTAssertEqual(data[2], 3)
        XCTAssertEqual(data[12], 7)
        XCTAssertEqual(String(data: data.dropFirst(13), encoding: .utf8), "Fable-L")
    }

    func testQuotaPayloadTruncatesWindowsPerProvider() {
        let windows = (0..<3).map { BuddyQuotaWindow(percent: UInt8(10 + $0), resetMinutes: 10) }
        XCTAssertEqual(BuddyQuotaPayload(provider: .claude, windows: windows).windows.count, 3)
        XCTAssertEqual(BuddyQuotaPayload(provider: .codex, windows: windows).windows.count, 2)
    }
}
