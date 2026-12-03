import XCTest
@testable import CodeIsland
import CodeIslandCore

/// Gemini CLI's chats: the JSONL log it writes since 0.39, and the runtime dir
/// a run in its macOS sandbox keeps them in (~/.cache/.gemini). Temp dirs only.
final class GeminiChatStoreTests: XCTestCase {
    private let fm = FileManager.default
    private var home = ""
    private let sessionId = "5f0c2e1a-7d3b-4c1e-9a55-2b8f6d0e4c11"

    override func setUpWithError() throws {
        home = fm.temporaryDirectory.appendingPathComponent("codeisland-gemini-\(UUID().uuidString)").path
        try fm.createDirectory(atPath: home, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? fm.removeItem(atPath: home)
    }

    private var metadata: [String: Any] {
        ["sessionId": sessionId, "projectHash": "3f2a", "startTime": "2026-12-01T10:00:00.000Z",
         "lastUpdated": "2026-12-01T10:00:00.000Z", "kind": "main"]
    }

    private func message(_ id: String, _ type: String, _ content: Any, model: String? = nil) -> [String: Any] {
        var record: [String: Any] = ["id": id, "timestamp": "2026-12-01T10:00:00.000Z", "type": type, "content": content]
        if let model { record["model"] = model }
        return record
    }

    private func line(_ record: Any) throws -> String {
        String(decoding: try JSONSerialization.data(withJSONObject: record, options: [.sortedKeys]), as: UTF8.self)
    }

    /// Writes a chat under `<root>/tmp/<project>/chats` and maps `cwd` to it
    /// in `<root>/projects.json`, as Gemini CLI does.
    @discardableResult
    private func writeChat(
        root: String, project: String = "app", cwd: String = "/Users/u/app",
        name: String, records: [Any], modified: Date = Date()
    ) throws -> String {
        let chats = "\(root)/tmp/\(project)/chats"
        try fm.createDirectory(atPath: chats, withIntermediateDirectories: true)
        try line(["projects": [cwd: project]]).write(toFile: "\(root)/projects.json", atomically: true, encoding: .utf8)
        let path = "\(chats)/\(name)"
        try (records.map(line).joined(separator: "\n") + "\n").write(toFile: path, atomically: true, encoding: .utf8)
        try fm.setAttributes([.modificationDate: modified], ofItemAtPath: path)
        return path
    }

    // MARK: - Where the chats are

    func testASandboxedRunsChatsAreFound() throws {
        XCTAssertEqual(GeminiDiscovery.runtimeRoots(home: home), [home + "/.gemini", home + "/.cache/.gemini"])
        XCTAssertTrue(GeminiDiscovery.chatStores(home: home, fm: fm).isEmpty)

        let path = try writeChat(root: home + "/.cache/.gemini", name: "session-2026-12-01T10-00-5f0c2e1a.jsonl",
                                 records: [metadata])
        let stores = GeminiDiscovery.chatStores(home: home, fm: fm)
        XCTAssertEqual(stores.map(\.tmpBase), [home + "/.cache/.gemini/tmp"])
        XCTAssertEqual(GeminiDiscovery.mostRecentChat(for: "/Users/u/app", after: nil, in: stores, fm: fm)?.path, path)
        XCTAssertNil(GeminiDiscovery.mostRecentChat(for: "/Users/u/elsewhere", after: nil, in: stores, fm: fm))
    }

    func testTheNewerChatWinsWhicheverDirHasIt() throws {
        let now = Date()
        let plain = try writeChat(root: home + "/.gemini", name: "session-a.jsonl", records: [metadata],
                                  modified: now.addingTimeInterval(-120))
        let sandboxed = try writeChat(root: home + "/.cache/.gemini", name: "session-b.jsonl", records: [metadata],
                                      modified: now.addingTimeInterval(-10))
        let stores = GeminiDiscovery.chatStores(home: home, fm: fm)
        XCTAssertEqual(stores.count, 2)
        XCTAssertEqual(GeminiDiscovery.mostRecentChat(for: "/Users/u/app", after: nil, in: stores, fm: fm)?.path, sandboxed)

        try fm.setAttributes([.modificationDate: now], ofItemAtPath: plain)
        XCTAssertEqual(GeminiDiscovery.mostRecentChat(for: "/Users/u/app", after: nil, in: stores, fm: fm)?.path, plain)
    }

    func testBothChatFormatsCountButNotTheirLeftovers() {
        XCTAssertTrue(GeminiDiscovery.isChatFile("session-2026-12-01T10-00-5f0c2e1a.jsonl"))
        XCTAssertTrue(GeminiDiscovery.isChatFile("session-2026-04-04T14-50-e7461d9a.json"))
        XCTAssertFalse(GeminiDiscovery.isChatFile("session-2026-12-01T10-00-5f0c2e1a.jsonl.tmp-4242"))
        XCTAssertFalse(GeminiDiscovery.isChatFile("session-2026-12-01T10-00-5f0c2e1a.jsonl.unreadable-1796000000000"))
        XCTAssertFalse(GeminiDiscovery.isChatFile("logs.json"))
    }

    // MARK: - Reading a chat

    func testAJSONLChatGivesItsSessionModelAndLastMessages() throws {
        let path = try writeChat(root: home + "/.gemini", name: "session-2026-12-01T10-00-5f0c2e1a.jsonl", records: [
            metadata,
            message("u1", "user", [["text": "Fix the build"]]),
            message("i1", "info", "Update available"),
            message("g1", "gemini", "", model: "gemini-3-pro-preview"),
            ["$patch": ["id": "g1", "content": "Done: the build passes."]],
            ["$set": ["lastUpdated": "2026-12-01T10:01:00.000Z"]],
        ])
        let (id, model, messages) = GeminiDiscovery.readRecentFromGeminiTranscript(path: path)
        XCTAssertEqual(id, sessionId)
        XCTAssertEqual(model, "gemini-3-pro-preview")
        XCTAssertEqual(messages.map(\.isUser), [true, false])
        XCTAssertEqual(messages.map(\.text), ["Fix the build", "Done: the build passes."], "the CLI's own notices aren't replies")
    }

    func testARewindDropsItsTargetAndWhatFollows() throws {
        let path = try writeChat(root: home + "/.gemini", name: "session-r.jsonl", records: [
            metadata,
            message("u1", "user", "first"), message("g1", "gemini", "reply one"),
            message("u2", "user", "second"), message("g2", "gemini", "reply two"),
            ["$rewindTo": "u2"],
            message("u3", "user", "second, again"), message("g3", "gemini", "reply three"),
        ])
        XCTAssertEqual(GeminiDiscovery.readRecentFromGeminiTranscript(path: path).2.map(\.text),
                       ["reply one", "second, again", "reply three"])

        let cleared = try writeChat(root: home + "/.gemini", name: "session-c.jsonl", records: [
            metadata, message("u1", "user", "first"), ["$rewindTo": "not-here"], message("u2", "user", "over"),
        ])
        XCTAssertEqual(GeminiDiscovery.readRecentFromGeminiTranscript(path: cleared).2.map(\.text), ["over"])
    }

    func testPatchesReplaceRemoveAndReorderMessages() throws {
        let path = try writeChat(root: home + "/.gemini", name: "session-p.jsonl", records: [
            metadata,
            message("u1", "user", "a"), message("g1", "gemini", "b"), message("u2", "user", "c"),
            message("g1", "gemini", "b2"),
            ["$patch": ["updates": [["id": "u2", "content": "c2"]], "removeIds": ["u1"]]],
        ])
        XCTAssertEqual(GeminiDiscovery.readRecentFromGeminiTranscript(path: path).2.map(\.text), ["b2", "c2"],
                       "a repeated id replaces the message in its place")

        try FileHandle(forWritingAtPath: path).map { handle in
            handle.seekToEndOfFile()
            handle.write(Data((try line(["$patch": ["orderIds": ["g1"]]]) + "\n").utf8))
            handle.closeFile()
        }
        XCTAssertEqual(GeminiDiscovery.readRecentFromGeminiTranscript(path: path).2.map(\.text), ["c2", "b2"])
    }

    func testASetWithMessagesReplacesThemAll() throws {
        let path = try writeChat(root: home + "/.gemini", name: "session-s.jsonl", records: [
            metadata, message("u1", "user", "old"),
            ["$set": ["messages": [message("n1", "user", "new"), message("n2", "gemini", "newer")]]],
        ])
        XCTAssertEqual(GeminiDiscovery.readRecentFromGeminiTranscript(path: path).2.map(\.text), ["new", "newer"])
    }

    func testALongLogIsReadFromItsFirstLineAndItsEnd() throws {
        var records: [Any] = [metadata]
        for index in 0..<200 {
            records.append(message("u\(index)", "user", "prompt \(index)"))
            records.append(message("g\(index)", "gemini", "reply \(index)", model: "gemini-3-flash"))
        }
        let path = try writeChat(root: home + "/.gemini", name: "session-l.jsonl", records: records)
        XCTAssertGreaterThan(try XCTUnwrap(fm.attributesOfItem(atPath: path)[.size] as? Int), 4096)

        let log = try XCTUnwrap(GeminiDiscovery.readJSONLChat(path: path, tailBytes: 1024))
        XCTAssertEqual(log.sessionId, sessionId, "from the first line")
        XCTAssertLessThan(log.messages.count, 400)
        XCTAssertEqual(log.messages.last?["content"] as? String, "reply 199")
        XCTAssertEqual(GeminiDiscovery.readRecentFromGeminiTranscript(path: path).2.map(\.text),
                       ["reply 198", "prompt 199", "reply 199"])
    }

    func testAnOldWholeFileChatStillReads() throws {
        let chats = home + "/.gemini/tmp/app/chats"
        try fm.createDirectory(atPath: chats, withIntermediateDirectories: true)
        let path = chats + "/session-2026-04-04T14-50-e7461d9a.json"
        var chat = metadata
        chat["messages"] = [
            message("u1", "user", [["text": "Explain the cache"]]),
            message("w1", "warning", "Slow response"),
            message("g1", "gemini", "It keeps the last answer.", model: "gemini-2.5-pro"),
        ]
        try JSONSerialization.data(withJSONObject: chat, options: [.prettyPrinted]).write(to: URL(fileURLWithPath: path))
        let (id, model, messages) = GeminiDiscovery.readRecentFromGeminiTranscript(path: path)
        XCTAssertEqual(id, sessionId)
        XCTAssertEqual(model, "gemini-2.5-pro", "the model is the reply's: a chat file has none of its own")
        XCTAssertEqual(messages.map(\.text), ["Explain the cache", "It keeps the last answer."])
    }
}
