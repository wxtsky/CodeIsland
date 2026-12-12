import Foundation
import XCTest
import CodeIslandCore
@testable import CodeIsland

final class DoubaoWorkMonitorTests: XCTestCase {
    func testIgnoresOrdinaryChatsAndResumedReceiverEnds() {
        XCTAssertNil(DoubaoWork.Event.parse(record("on_message_session_start", mode: "chat")[...]))
        XCTAssertNil(DoubaoWork.Event.parse(record(
            "on_message_session_end", fields: #","session_success":1,"resumed":1"#
        )[...]))
        let failure = DoubaoWork.Event.parse(record(
            "on_message_session_end", fields: #","session_success":1,"agent_error":1"#
        )[...])
        let cancellation = DoubaoWork.Event.parse(record(
            "on_message_session_end", fields: #","session_success":0,"cancel_source":"user""#
        )[...])
        let sendFailure = DoubaoWork.Event.parse(record(
            "on_message_sending_end", fields: #","send_success":0"#
        )[...])
        XCTAssertEqual(failure?.phase, .failed)
        XCTAssertEqual(cancellation?.phase, .interrupted)
        XCTAssertEqual(sendFailure?.phase, .failed)
        XCTAssertEqual(Set(failure?.payload.keys.map { $0 } ?? []), [
            "_source", "_term_bundle", "hook_event_name", "session_id",
        ])
    }

    func testRejectsJSONBooleanTimestampAndAcceptsStringTimestamp() {
        let boolLine = Data(#"[logifier-report]: {"eventName":"on_message_session_start","meta":{"mode_type":"work_task","conversation_id":"123456","query_send_timestamp":true}}"#.utf8)
        XCTAssertNil(DoubaoWork.Event.parse(boolLine[...]))

        let stringLine = Data(#"[logifier-report]: {"eventName":"on_message_session_start","meta":{"mode_type":"work_task","conversation_id":"123456","query_send_timestamp":"1720000000000"}}"#.utf8)
        XCTAssertEqual(DoubaoWork.Event.parse(stringLine[...])?.turn, 1_720_000_000_000)
    }

    func testTailsPartialLinesAndKeepsIntermediateRotations() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        let first = directory.appendingPathComponent("saman_frontend_1.log")
        let second = directory.appendingPathComponent("saman_frontend_2.log")
        let third = directory.appendingPathComponent("saman_frontend_3.log")
        try Data().write(to: first)
        var reader = DoubaoWork.Reader(directory: directory)
        XCTAssertTrue(reader.read().history.isEmpty)

        let handle = try FileHandle(forWritingTo: first)
        defer { try? handle.close() }
        try handle.write(contentsOf: record("on_message_session_start"))
        XCTAssertTrue(reader.read().live.isEmpty)
        try handle.write(contentsOf: Data([10]))
        try (record("on_message_session_end", fields: #","session_success":1"#) + Data([10])).write(to: second)
        try (record("on_message_session_start", conversation: "234567") + Data([10])).write(to: third)

        XCTAssertEqual(reader.read().live.map(\.phase), [.started, .completed])
        XCTAssertEqual(reader.read().live.map(\.conversation), ["234567"])
        XCTAssertTrue(reader.read().live.isEmpty)
    }

    func testRecoversAnActiveTaskFromBeforeThePreviousTailLimit() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        let older = directory.appendingPathComponent("saman_frontend_2026.1206.6.log")
        let current = directory.appendingPathComponent("saman_frontend_2026.1206.7.log")
        let turn = Int64(Date().timeIntervalSince1970 * 1000)
        func report(_ event: String, conversation: String, success: String = "") -> String {
            """
            [logifier-report]: {"eventName":"\(event)","meta":{"mode_type":"work_task","conversation_id":"\(conversation)","query_send_timestamp":\(turn)\(success)}}
            """ + "\n"
        }
        let first = report("on_message_session_start", conversation: "123456")
        let second = report("on_message_session_start", conversation: "234567")
        try Data((first + second).utf8).write(to: older)
        let third = report("on_message_session_end", conversation: "234567", success: #","session_success":"1""#)
        var log = Data(third.utf8)
        let padding = Data((String(repeating: "x", count: 8191) + "\n").utf8)
        for _ in 0..<2200 { log.append(padding) }
        try log.write(to: current)

        var reader = DoubaoWork.Reader(directory: directory)
        var tracker = DoubaoWork.Tracker()
        let initial = reader.read()
        for event in initial.history { _ = tracker.update(event) }

        XCTAssertTrue(initial.live.isEmpty)
        XCTAssertEqual(initial.history.count, 3)
        XCTAssertEqual(tracker.active.map(\.conversation), ["123456"])

        let appended = try FileHandle(forWritingTo: current)
        defer { try? appended.close() }
        try appended.seekToEnd()
        let last = report("on_message_session_end", conversation: "123456", success: #","session_success":"1""#)
        try appended.write(contentsOf: Data(last.utf8))
        let live = reader.read()
        XCTAssertTrue(live.history.isEmpty)
        XCTAssertEqual(live.live.compactMap { tracker.update($0) }.map(\.phase), [.completed])
        XCTAssertTrue(tracker.active.isEmpty)
    }

    func testTrackerExpiresStaleTasksAndResetsOnExit() {
        var tracker = DoubaoWork.Tracker()
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let staleTurn = Int64((now.timeIntervalSince1970 - 5 * 60 * 60) * 1000)
        let freshTurn = Int64((now.timeIntervalSince1970 - 60) * 1000)

        _ = tracker.update(DoubaoWork.Event(conversation: "111111", turn: staleTurn, phase: .started))
        _ = tracker.update(DoubaoWork.Event(conversation: "222222", turn: freshTurn, phase: .started))

        let expired = tracker.expire(now: now)
        XCTAssertEqual(expired.map(\.conversation), ["111111"])
        XCTAssertEqual(expired.map(\.phase), [.expired])
        XCTAssertEqual(tracker.active.map(\.conversation), ["222222"])

        let resetEvents = tracker.reset()
        XCTAssertEqual(resetEvents.map(\.conversation), ["222222"])
        XCTAssertEqual(resetEvents.map(\.phase), [.expired])
        XCTAssertTrue(tracker.active.isEmpty)
    }

    func testPollIntervalSlowsDownWhenIdleInBackground() {
        XCTAssertEqual(DoubaoWork.pollInterval(appFrontmost: true, hasActiveTasks: false), 1.5)
        XCTAssertEqual(DoubaoWork.pollInterval(appFrontmost: false, hasActiveTasks: true), 1.5)
        XCTAssertEqual(DoubaoWork.pollInterval(appFrontmost: false, hasActiveTasks: false), 6.0)
    }

    @MainActor
    func testDefaultsPersistenceHeadlineAndBadge() {
        XCTAssertFalse(SettingsDefaults.trackDoubaoWork)
        _ = SettingsManager.shared
        XCTAssertEqual(UserDefaults.standard.object(forKey: SettingsKey.trackDoubaoWork) as? Bool, false)

        var snapshot = SessionSnapshot()
        snapshot.source = DoubaoWork.source
        snapshot.termBundleId = DoubaoWork.bundleID

        XCTAssertFalse(SessionPersistence.isPersisted(sessionId: DoubaoWork.sessionPrefix + "123456", session: snapshot))
        XCTAssertEqual(snapshot.headline(showProjectName: true).text, DoubaoWork.displayName)
        XCTAssertEqual(snapshot.terminalName, DoubaoWork.displayName)
        XCTAssertEqual(TerminalActivator.desktopAppBundleId(forSource: DoubaoWork.source), DoubaoWork.bundleID)
    }

    private func record(
        _ name: String, conversation: String = "123456", mode: String = "work_task", fields: String = ""
    ) -> Data {
        Data("""
        [logifier-report]: {"eventName":"\(name)","meta":{"mode_type":"\(mode)","conversation_id":"\(conversation)","query_send_timestamp":1720000000000,"prompt":"synthetic sensitive text"\(fields)}}
        """.utf8)
    }
}
