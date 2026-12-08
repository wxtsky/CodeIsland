import Foundation
import Testing
@testable import CodeIsland

struct DoubaoWorkMonitorTests {
    @Test func ignoresOrdinaryChatsAndResumedReceiverEnds() {
        #expect(DoubaoWork.Event.parse(record("on_message_session_start", mode: "chat")) == nil)
        #expect(DoubaoWork.Event.parse(record(
            "on_message_session_end", fields: #","session_success":1,"resumed":1"#
        )) == nil)
        let failure = DoubaoWork.Event.parse(record(
            "on_message_session_end", fields: #","session_success":1,"agent_error":1"#
        ))
        let cancellation = DoubaoWork.Event.parse(record(
            "on_message_session_end", fields: #","session_success":0,"cancel_source":"user""#
        ))
        #expect(failure?.phase == .failed)
        #expect(cancellation?.phase == .interrupted)
        #expect(Set(failure?.payload.keys.map { $0 } ?? []) == [
            "_source", "_term_bundle", "hook_event_name", "session_id",
        ])
    }

    @Test func tailsPartialLinesAndKeepsIntermediateRotations() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        let first = directory.appendingPathComponent("saman_frontend_1.log")
        let second = directory.appendingPathComponent("saman_frontend_2.log")
        let third = directory.appendingPathComponent("saman_frontend_3.log")
        try Data().write(to: first)
        var reader = DoubaoWork.Reader(directory: directory)
        #expect(reader.read().history.isEmpty)

        let handle = try FileHandle(forWritingTo: first)
        defer { try? handle.close() }
        try handle.write(contentsOf: record("on_message_session_start"))
        #expect(reader.read().live.isEmpty)
        try handle.write(contentsOf: Data([10]))
        try (record("on_message_session_end", fields: #","session_success":1"#) + Data([10])).write(to: second)
        try (record("on_message_session_start", conversation: "234567") + Data([10])).write(to: third)

        #expect(reader.read().live.map(\.phase) == [.started, .completed])
        #expect(reader.read().live.map(\.conversation) == ["234567"])
        #expect(reader.read().live.isEmpty)
    }

    private func record(
        _ name: String, conversation: String = "123456", mode: String = "work_task", fields: String = ""
    ) -> Data {
        Data("""
        [logifier-report]: {"eventName":"\(name)","meta":{"mode_type":"\(mode)","conversation_id":"\(conversation)","query_send_timestamp":1720000000000,"prompt":"synthetic sensitive text"\(fields)}}
        """.utf8)
    }

    @Test func recoversAnActiveTaskFromBeforeThePreviousTailLimit() throws {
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

        #expect(initial.live.isEmpty)
        #expect(initial.history.count == 3)
        #expect(tracker.active.map(\.conversation) == ["123456"])

        let appended = try FileHandle(forWritingTo: current)
        defer { try? appended.close() }
        try appended.seekToEnd()
        let last = report("on_message_session_end", conversation: "123456", success: #","session_success":"1""#)
        try appended.write(contentsOf: Data(last.utf8))
        let live = reader.read()
        #expect(live.history.isEmpty)
        #expect(live.live.compactMap { tracker.update($0) }.map(\.phase) == [.completed])
        #expect(tracker.active.isEmpty)
    }
}
