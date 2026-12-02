import Darwin
import XCTest
@testable import CodeIslandCore

final class CodexAppServerClientTests: XCTestCase {

    // MARK: - drainMessages

    func testDrainMessagesEmptyBuffer() {
        var buffer = Data()
        let messages = CodexAppServerClient.drainMessages(buffer: &buffer)
        XCTAssertTrue(messages.isEmpty)
        XCTAssertTrue(buffer.isEmpty)
    }

    func testDrainMessagesSingleCompleteLine() {
        var buffer = Data(#"{"jsonrpc":"2.0","method":"thread/started","params":{"thread":{"id":"t-1"}}}"#.utf8)
        buffer.append(0x0A)

        let messages = CodexAppServerClient.drainMessages(buffer: &buffer)
        XCTAssertEqual(messages.count, 1)
        XCTAssertEqual(messages.first?.kind, .notification(method: "thread/started"))
        XCTAssertTrue(buffer.isEmpty)
    }

    func testDrainMessagesTwoLinesConsumedBothLeavesBufferEmpty() {
        var buffer = Data()
        buffer.append(Data(#"{"jsonrpc":"2.0","method":"thread/started","params":{}}"#.utf8))
        buffer.append(0x0A)
        buffer.append(Data(#"{"jsonrpc":"2.0","method":"turn/started","params":{}}"#.utf8))
        buffer.append(0x0A)

        let messages = CodexAppServerClient.drainMessages(buffer: &buffer)
        XCTAssertEqual(messages.count, 2)
        XCTAssertEqual(messages[0].kind, .notification(method: "thread/started"))
        XCTAssertEqual(messages[1].kind, .notification(method: "turn/started"))
        XCTAssertTrue(buffer.isEmpty)
    }

    func testDrainMessagesKeepsTrailingPartialLineInBuffer() {
        var buffer = Data()
        buffer.append(Data(#"{"jsonrpc":"2.0","method":"thread/started","params":{}}"#.utf8))
        buffer.append(0x0A)
        buffer.append(Data(#"{"jsonrpc":"2.0","method":"turn/partial"#.utf8))

        let messages = CodexAppServerClient.drainMessages(buffer: &buffer)
        XCTAssertEqual(messages.count, 1)
        XCTAssertEqual(String(data: buffer, encoding: .utf8), #"{"jsonrpc":"2.0","method":"turn/partial"#)
    }

    func testDrainMessagesSkipsBlankLines() {
        var buffer = Data()
        buffer.append(0x0A)
        buffer.append(0x0A)
        buffer.append(Data(#"{"jsonrpc":"2.0","method":"thread/started","params":{}}"#.utf8))
        buffer.append(0x0A)

        let messages = CodexAppServerClient.drainMessages(buffer: &buffer)
        XCTAssertEqual(messages.count, 1)
    }

    // MARK: - parseMessage kind detection

    func testParseMessageClassifiesRequest() {
        let data = Data(#"{"jsonrpc":"2.0","id":42,"method":"thread/start","params":{}}"#.utf8)
        let msg = CodexAppServerClient.parseMessage(data)
        XCTAssertEqual(msg?.kind, .request(method: "thread/start", id: .int(42)))
    }

    func testParseMessageClassifiesNotification() {
        let data = Data(#"{"jsonrpc":"2.0","method":"thread/started","params":{}}"#.utf8)
        let msg = CodexAppServerClient.parseMessage(data)
        XCTAssertEqual(msg?.kind, .notification(method: "thread/started"))
    }

    func testParseMessageClassifiesResponse() {
        let data = Data(#"{"id":7,"result":{"ok":true}}"#.utf8)
        let msg = CodexAppServerClient.parseMessage(data)
        XCTAssertEqual(msg?.kind, .response(id: .int(7)))
    }

    func testParseMessageClassifiesError() {
        let data = Data(#"{"id":7,"error":{"code":-32601,"message":"Method not found"}}"#.utf8)
        let msg = CodexAppServerClient.parseMessage(data)
        XCTAssertEqual(msg?.kind, .error(id: .int(7), code: -32601, message: "Method not found"))
    }

    func testParseMessageHandlesStringId() {
        let data = Data(#"{"jsonrpc":"2.0","id":"abc-1","method":"thread/start","params":{}}"#.utf8)
        let msg = CodexAppServerClient.parseMessage(data)
        XCTAssertEqual(msg?.kind, .request(method: "thread/start", id: .string("abc-1")))
    }

    func testParseMessageRejectsInvalidJSON() {
        let data = Data("not json".utf8)
        XCTAssertNil(CodexAppServerClient.parseMessage(data))
    }

    /// Codex surfaces plan-mode prompts as a server->client *request* (has an id),
    /// not a notification. It must classify as `.request` so AppState can answer it. (#209)
    func testParseMessageClassifiesRequestUserInput() {
        let data = Data(#"{"jsonrpc":"2.0","id":"r-1","method":"item/tool/requestUserInput","params":{"threadId":"t-1","turnId":"u-1","itemId":"i-1","questions":[{"id":"q1","header":"Plan","question":"Pick","isOther":false,"isSecret":false,"options":[{"label":"A","description":"d"}]}]}}"#.utf8)
        let msg = CodexAppServerClient.parseMessage(data)
        XCTAssertEqual(msg?.kind, .request(method: "item/tool/requestUserInput", id: .string("r-1")))
        let questions = msg?.raw["params"]?.asObject?["questions"]
        if case .array(let arr)? = questions {
            XCTAssertEqual(arr.first?.asObject?["id"]?.asString, "q1")
        } else {
            XCTFail("expected questions array")
        }
    }

    func testParseMessagePreservesRawParams() {
        let data = Data(#"{"jsonrpc":"2.0","method":"thread/started","params":{"thread":{"id":"t-1","preview":"hi"}}}"#.utf8)
        let msg = CodexAppServerClient.parseMessage(data)
        let params = msg?.raw["params"]?.asObject
        let thread = params?["thread"]?.asObject
        XCTAssertEqual(thread?["id"]?.asString, "t-1")
        XCTAssertEqual(thread?["preview"]?.asString, "hi")
    }

    func testParseMessageKeepsNumericRequestIdsDistinctFromBooleans() {
        let data = Data(#"{"method":"test","params":{"first":0,"second":1,"flag":true}}"#.utf8)
        let params = CodexAppServerClient.parseMessage(data)?.raw["params"]?.asObject
        XCTAssertEqual(params?["first"], .int(0))
        XCTAssertEqual(params?["second"], .int(1))
        XCTAssertEqual(params?["flag"], .bool(true))
    }

    func testUnixWebSocketUpgradeValidatesStatusAndChallenge() {
        let key = "dGhlIHNhbXBsZSBub25jZQ=="
        let header = [
            "HTTP/1.1 101 Switching Protocols",
            "connection: keep-alive, Upgrade",
            "Upgrade: WebSocket",
            "Sec-WebSocket-Accept: s3pPLMBiTxaQ9kYGzzhZRbK+xOo=",
        ].joined(separator: "\r\n")
        XCTAssertTrue(CodexWebSocketUpgrade.accepts(header, key: key))
        XCTAssertFalse(CodexWebSocketUpgrade.accepts(header, key: "wrong"))
        XCTAssertFalse(CodexWebSocketUpgrade.accepts(header.replacingOccurrences(of: "101", with: "200"), key: key))
        XCTAssertFalse(CodexWebSocketUpgrade.accepts(header.replacingOccurrences(of: "keep-alive, Upgrade", with: "keep-alive"), key: key))
    }

    func testDaemonConnectionRejectsMissingSocketAndSymlink() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? FileManager.default.removeItem(at: directory) }
        let path = directory.appendingPathComponent("control.sock")
        let client = CodexAppServerClient(daemonSocketPath: path.path)
        XCTAssertThrowsError(try client.start()) {
            XCTAssertEqual($0 as? CodexAppServerError, .daemonSocketUnavailable)
        }
        try FileManager.default.createSymbolicLink(at: path, withDestinationURL: directory)
        XCTAssertThrowsError(try client.start()) {
            XCTAssertEqual($0 as? CodexAppServerError, .daemonSocketUnavailable)
        }
        XCTAssertFalse(client.isRunning)
    }

    /// Codex binds the daemon's socket in its private per-user folder and
    /// advertises it through a symlink. Only that is the local daemon.
    func testDaemonSocketIsOnlyTheAliasIntoAPrivateFolder() throws {
        // sun_path holds 104 bytes; the temporary directory's path is too long.
        let base = "/tmp/ci-cd-\(UUID().uuidString.prefix(8))"
        let shared = base + "-d"
        let control = base + "-c"
        for dir in [shared, control] {
            try FileManager.default.createDirectory(
                atPath: dir, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700]
            )
        }
        defer { for dir in [shared, control] { try? FileManager.default.removeItem(atPath: dir) } }
        let socket = shared + "/0123abcd"
        try leaveSocket(at: socket)
        let advertised = control + "/app-server-control.sock"
        try FileManager.default.createSymbolicLink(atPath: advertised, withDestinationPath: socket)

        XCTAssertEqual(CodexAppServerClient.trustedDaemonSocket(path: advertised, daemonDirectory: shared), socket)

        // Its folder open to other users: anyone could have put it there.
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: shared)
        XCTAssertNil(CodexAppServerClient.trustedDaemonSocket(path: advertised, daemonDirectory: shared))
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: shared)

        // A symlink to a socket anywhere else.
        let elsewhere = control + "/other"
        try leaveSocket(at: elsewhere)
        try FileManager.default.removeItem(atPath: advertised)
        try FileManager.default.createSymbolicLink(atPath: advertised, withDestinationPath: elsewhere)
        XCTAssertNil(CodexAppServerClient.trustedDaemonSocket(path: advertised, daemonDirectory: shared))
    }

    /// A socket bound at the advertised path itself is not the local daemon:
    /// Codex's own clients refuse it, since an SSH-forwarded one looks so.
    func testDaemonSocketBoundAtTheAdvertisedPathIsRefused() throws {
        let control = "/tmp/ci-cd-\(UUID().uuidString.prefix(8))"
        try FileManager.default.createDirectory(
            atPath: control, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700]
        )
        defer { try? FileManager.default.removeItem(atPath: control) }
        let advertised = control + "/app-server-control.sock"
        try leaveSocket(at: advertised)
        XCTAssertNil(CodexAppServerClient.trustedDaemonSocket(path: advertised))
    }

    func testDaemonSocketPathMustFitASocketAddress() {
        XCTAssertTrue(CodexAppServerClient.fitsSocketAddress(
            "/private/tmp/codex-daemon-501/" + String(repeating: "a", count: 64)
        ))
        XCTAssertFalse(CodexAppServerClient.fitsSocketAddress("/" + String(repeating: "a", count: 103)))
    }

    /// The socket file a listener leaves at `path`: all these checks look at.
    private func leaveSocket(at path: String) throws {
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        XCTAssertGreaterThanOrEqual(fd, 0)
        defer { close(fd) }
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: Array(path.utf8)) }
        let bound = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.bind(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        guard bound == 0 else { throw XCTSkip("cannot bind \(path): \(String(cString: strerror(errno)))") }
    }

    // MARK: - AnyCodableLike

    func testAnyCodableLikeRoundTripsPrimitives() {
        XCTAssertEqual(AnyCodableLike.from(nil), .null)
        XCTAssertEqual(AnyCodableLike.from(NSNull()), .null)
        XCTAssertEqual(AnyCodableLike.from(true), .bool(true))
        XCTAssertEqual(AnyCodableLike.from(42), .int(42))
        XCTAssertEqual(AnyCodableLike.from("hi"), .string("hi"))

        // Floats end up as .double (bridged through NSNumber's float-check logic).
        if case .double(let value) = AnyCodableLike.from(3.14) {
            XCTAssertEqual(value, 3.14, accuracy: 0.0001)
        } else {
            XCTFail("expected .double for 3.14")
        }
    }

    func testAnyCodableLikeHandlesNestedObject() {
        let obj: [String: Any] = [
            "k1": "v1",
            "k2": 2,
            "k3": [1, 2, 3],
            "k4": ["inner": true]
        ]
        let wrapped = AnyCodableLike.from(obj)
        let dict = wrapped.asObject
        XCTAssertEqual(dict?["k1"]?.asString, "v1")
        XCTAssertEqual(dict?["k2"], .int(2))
        if case .array(let a) = dict?["k3"] ?? .null {
            XCTAssertEqual(a, [.int(1), .int(2), .int(3)])
        } else {
            XCTFail("expected array for k3")
        }
        XCTAssertEqual(dict?["k4"]?.asObject?["inner"]?.asBool, true)
    }

    // MARK: - Process lifecycle (sandboxed subprocess)

    /// When the spawned server exits, its stdout/stderr pipes hit EOF. A
    /// readabilityHandler left installed on an EOF'd pipe is re-invoked in a
    /// tight loop by the underlying dispatch source, pinning a CPU core
    /// forever (#278 class of bug). Spawn a process that exits immediately and
    /// assert both handlers are disarmed once EOF is observed.
    func testProcessExitDisarmsReadabilityHandlers() throws {
        let client = CodexAppServerClient(
            executableURL: URL(fileURLWithPath: "/bin/sh"),
            arguments: ["-c", "exit 0"]
        )
        let exited = expectation(description: "onExit fired")
        client.onExit = { _ in exited.fulfill() }

        try client.start()
        let stdoutHandle = try XCTUnwrap(client.currentStdoutPipe).fileHandleForReading
        let stderrHandle = try XCTUnwrap(client.currentStderrPipe).fileHandleForReading
        wait(for: [exited], timeout: 5)

        // The EOF callbacks race the termination notification — poll briefly.
        let deadline = Date().addingTimeInterval(2)
        while Date() < deadline,
              stdoutHandle.readabilityHandler != nil || stderrHandle.readabilityHandler != nil {
            Thread.sleep(forTimeInterval: 0.05)
        }

        XCTAssertNil(
            stdoutHandle.readabilityHandler,
            "stdout readabilityHandler still installed after EOF — its dispatch source respins forever at 100% CPU"
        )
        XCTAssertNil(
            stderrHandle.readabilityHandler,
            "stderr readabilityHandler still installed after EOF — its dispatch source respins forever at 100% CPU"
        )
        client.stop()
    }
}
