import XCTest
import Darwin
@testable import CodeIslandCore

final class AiWorkWatchClientTests: XCTestCase {

    // MARK: - Frame parsing

    func testParseResponseFrame() {
        let json = #"{"kind":"response","ok":true,"category":"session","operation":"sessions.list","data":{"sessions":[]},"meta":{"schema_version":"2.0"}}"#
        let frame = AiWorkWatchClient.parseFrame(Data(json.utf8))
        XCTAssertEqual(frame?.kind, .response(operation: "sessions.list", ok: true))
        XCTAssertNotNil(frame?.dataObject)
    }

    func testParseEventFrameExtractsSessionIdFromMeta() {
        let json = #"{"kind":"event","category":"session","operation":"sessions.watch","event":{"name":"stream.tool_call","phase":"start"},"data":{"title":"exec"},"meta":{"session_id":"acp:coder:abc","schema_version":"2.0"}}"#
        let frame = AiWorkWatchClient.parseFrame(Data(json.utf8))
        XCTAssertEqual(frame?.kind, .event(name: "stream.tool_call", phase: "start"))
        XCTAssertEqual(frame?.sessionId, "acp:coder:abc")
        XCTAssertEqual(AiWorkStatusMapper.toolName(from: frame?.dataObject), "exec")
    }

    func testParseEventFrameFallsBackToDataSession() {
        let json = #"{"kind":"event","category":"session","operation":"sessions.watch","event":{"name":"stream.started","phase":"start"},"data":{"session":{"session_id":"cli:coder:xyz"}},"meta":{}}"#
        let frame = AiWorkWatchClient.parseFrame(Data(json.utf8))
        XCTAssertEqual(frame?.sessionId, "cli:coder:xyz")
    }

    func testDrainFramesKeepsPartialTrailingLine() {
        var buffer = Data()
        buffer.append(Data(#"{"kind":"event","category":"session","operation":"sessions.watch","event":{"name":"stream.started","phase":"start"},"data":{},"meta":{}}"#.utf8))
        buffer.append(0x0A)
        buffer.append(Data(#"{"kind":"event","event":{"name":"stream.partial"#.utf8))

        let frames = AiWorkWatchClient.drainFrames(buffer: &buffer)
        XCTAssertEqual(frames.count, 1)
        XCTAssertEqual(frames[0].eventName, "stream.started")
        XCTAssertEqual(String(data: buffer, encoding: .utf8), #"{"kind":"event","event":{"name":"stream.partial"#)
    }

    // MARK: - Status mapping

    func testStatusMappingPriorityEvents() {
        XCTAssertEqual(AiWorkStatusMapper.status(forEventName: "stream.approval_required"), .waitingApproval)
        XCTAssertEqual(AiWorkStatusMapper.status(forEventName: "stream.plan_confirmation_required"), .waitingApproval)
        XCTAssertEqual(AiWorkStatusMapper.status(forEventName: "stream.question_required"), .waitingQuestion)
        XCTAssertEqual(AiWorkStatusMapper.status(forEventName: "stream.tool_call"), .running)
        XCTAssertEqual(AiWorkStatusMapper.status(forEventName: "stream.thinking_delta"), .processing)
        XCTAssertEqual(AiWorkStatusMapper.status(forEventName: "stream.completed"), .idle)
        XCTAssertNil(AiWorkStatusMapper.status(forEventName: "stream.session_watch_diagnostic"))
    }

    func testSourceLabelFromSessionPrefix() {
        XCTAssertEqual(AiWorkStatusMapper.sourceLabel(forDaemonSessionId: "acp:coder:1"), "AiWork")
        XCTAssertEqual(AiWorkStatusMapper.sourceLabel(forDaemonSessionId: "cli:coder:1"), "AiWork CLI")
        XCTAssertEqual(AiWorkStatusMapper.sourceLabel(forDaemonSessionId: "gateway:coder:1"), "AiWork")
        XCTAssertEqual(AiWorkStatusMapper.sourceLabel(forDaemonSessionId: nil), "AiWork")
    }

    func testSourceLabelPrefersClientTypeOverAcpPrefix() {
        XCTAssertEqual(
            AiWorkStatusMapper.sourceLabel(
                forDaemonSessionId: "acp:coder:1",
                clientType: "DTCoderTUI"
            ),
            "AiWork CLI"
        )
        XCTAssertEqual(
            AiWorkStatusMapper.sourceLabel(
                forDaemonSessionId: "acp:coder:1",
                clientType: "DTCoderGUI"
            ),
            "AiWork"
        )
        XCTAssertEqual(
            AiWorkStatusMapper.sourceLabel(
                forDaemonSessionId: "acp:coder:1",
                clientType: "AiWorkTUI"
            ),
            "AiWork CLI"
        )
        XCTAssertEqual(
            AiWorkStatusMapper.sourceLabel(
                forDaemonSessionId: "acp:coder:1",
                clientType: "AiWorkGUI"
            ),
            "AiWork"
        )
    }

    func testActiveListEntryFilter() {
        let idle: [String: AnyCodableLike] = [
            "status": .string("active"),
            "readable_summary": .object(["phase": .string("idle")])
        ]
        XCTAssertFalse(AiWorkStatusMapper.isActiveListEntry(idle))

        let waiting: [String: AnyCodableLike] = [
            "status": .string("waiting_approval")
        ]
        XCTAssertTrue(AiWorkStatusMapper.isActiveListEntry(waiting))

        let streaming: [String: AnyCodableLike] = [
            "status": .string("active"),
            "readable_summary": .object(["phase": .string("llm_streaming")])
        ]
        XCTAssertTrue(AiWorkStatusMapper.isActiveListEntry(streaming))
    }

    func testAgentStatusFromListEntry() {
        let waitingQ: [String: AnyCodableLike] = [
            "status": .string("active"),
            "external_turn": .object(["status": .string("waiting_user_input"), "waiting_for": .string("question")])
        ]
        XCTAssertEqual(AiWorkStatusMapper.agentStatus(fromListEntry: waitingQ), .waitingQuestion)

        let tool: [String: AnyCodableLike] = [
            "status": .string("active"),
            "readable_summary": .object(["phase": .string("tool_execution")])
        ]
        XCTAssertEqual(AiWorkStatusMapper.agentStatus(fromListEntry: tool), .running)
    }

    // MARK: - Discovery

    func testDiscoverReadyDaemonsRequiresSockAndReady() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("codeisland-aiwork-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: root) }

        let coder = root.appendingPathComponent("run/coder", isDirectory: true)
        try fm.createDirectory(at: coder, withIntermediateDirectories: true)
        try Data().write(to: coder.appendingPathComponent("agent.sock"))
        try Data("1".utf8).write(to: coder.appendingPathComponent("agent.ready"))

        let incomplete = root.appendingPathComponent("run/default", isDirectory: true)
        try fm.createDirectory(at: incomplete, withIntermediateDirectories: true)
        try Data().write(to: incomplete.appendingPathComponent("agent.sock"))
        // no agent.ready

        let found = AiWorkWatchClient.discoverReadyDaemons(stateDir: root.path, fileManager: fm)
        XCTAssertEqual(found.map(\.agentId), ["coder"])
        XCTAssertTrue(found[0].socketPath.hasSuffix("/run/coder/agent.sock"))
    }

    func testDefaultStateDirHonorsEnv() {
        let path = AiWorkWatchClient.defaultStateDir(
            environment: ["AGENTIX_STATE_DIR": "/tmp/custom-agentix"],
            homeDirectory: "/Users/test"
        )
        XCTAssertEqual(path, "/tmp/custom-agentix")

        let fallback = AiWorkWatchClient.defaultStateDir(
            environment: [:],
            homeDirectory: "/Users/test"
        )
        XCTAssertEqual(fallback, "/Users/test/.agentix")
    }

    /// AiWork's global distribution (`aiworkcli`) keeps its state in
    /// ~/.agentix-global (install-aiwork.sh `default_user_state_dir`).
    func testDefaultStateDirsIncludeTheGlobalDistributions() {
        XCTAssertEqual(
            AiWorkWatchClient.defaultStateDirs(environment: [:], homeDirectory: "/Users/test"),
            ["/Users/test/.agentix", "/Users/test/.agentix-global"]
        )
        XCTAssertEqual(
            AiWorkWatchClient.defaultStateDirs(
                environment: ["AGENTIX_STATE_DIR": "/tmp/custom-agentix"],
                homeDirectory: "/Users/test"
            ),
            ["/tmp/custom-agentix", "/Users/test/.agentix-global"]
        )
        XCTAssertEqual(
            AiWorkWatchClient.defaultStateDirs(
                environment: ["AGENTIX_STATE_DIR": "/Users/test/.agentix-global"],
                homeDirectory: "/Users/test"
            ),
            ["/Users/test/.agentix-global"]
        )
    }

    /// Daemons are found under every state dir; an agent name already found
    /// under an earlier one hides the same name under a later one.
    func testDiscoverReadyDaemonsAcrossStateDirs() throws {
        let fm = FileManager.default
        let base = fm.temporaryDirectory.appendingPathComponent("agentix-dirs-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: base) }
        let primary = base.appendingPathComponent(".agentix").path
        let global = base.appendingPathComponent(".agentix-global").path
        let when = Date(timeIntervalSince1970: 1_780_000_000)
        try readyDaemon(primary, "coder", readyAt: when)
        try readyDaemon(global, "coder", readyAt: when)
        try readyDaemon(global, "claw", readyAt: when)

        let found = AiWorkWatchClient.discoverReadyDaemons(stateDirs: [primary, global], fileManager: fm, isListening: { _ in false })
        XCTAssertEqual(found.map(\.agentId), ["coder", "claw"])
        XCTAssertEqual(found.map(\.socketPath), [primary + "/run/coder/agent.sock", global + "/run/claw/agent.sock"], "a tie keeps the earlier directory")

        let globalOnly = AiWorkWatchClient.discoverReadyDaemons(
            stateDirs: [base.appendingPathComponent("missing").path, global],
            fileManager: fm
        )
        XCTAssertEqual(globalOnly.map(\.agentId), ["claw", "coder"])
        XCTAssertEqual(AiWorkWatchClient.discoverReadyDaemons(stateDir: primary, fileManager: fm).map(\.agentId), ["coder"])
    }

    /// A daemon a distribution left under its directory doesn't hide the
    /// live one of the same name: the one that became ready last wins, and
    /// one that takes a connection wins over one that doesn't.
    func testANameFoundTwiceGoesToTheLiveDaemon() throws {
        let fm = FileManager.default
        let base = fm.temporaryDirectory.appendingPathComponent("agentix-live-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: base) }
        let primary = base.appendingPathComponent(".agentix").path
        let global = base.appendingPathComponent(".agentix-global").path
        let primarySocket = primary + "/run/coder/agent.sock"
        let globalSocket = global + "/run/coder/agent.sock"
        let earlier = Date(timeIntervalSince1970: 1_780_000_000)
        let later = earlier.addingTimeInterval(3600)
        try readyDaemon(primary, "coder", readyAt: earlier)
        try readyDaemon(global, "coder", readyAt: later)
        func chosen(listening: Set<String>) -> String? {
            AiWorkWatchClient.discoverReadyDaemons(
                stateDirs: [primary, global], fileManager: fm, isListening: { listening.contains($0) }
            ).first?.socketPath
        }

        XCTAssertEqual(chosen(listening: []), globalSocket, "ready last")
        XCTAssertEqual(chosen(listening: [primarySocket, globalSocket]), globalSocket)
        XCTAssertEqual(chosen(listening: [primarySocket]), primarySocket, "the one that listens")
        XCTAssertEqual(chosen(listening: [globalSocket]), globalSocket)

        try fm.setAttributes([.modificationDate: later.addingTimeInterval(3600)], ofItemAtPath: primary + "/run/coder/agent.ready")
        XCTAssertEqual(chosen(listening: []), primarySocket)
        XCTAssertEqual(chosen(listening: [globalSocket]), globalSocket)
    }

    func testASocketTakesAConnectionOnlyWhileItsDaemonListens() throws {
        // A short path: a Unix socket's fits in 104 bytes.
        let path = "/tmp/ci-agentix-\(getpid())-\(UInt32.random(in: 0...UInt32.max)).sock"
        defer { unlink(path) }
        let server = socket(AF_UNIX, SOCK_STREAM, 0)
        XCTAssertGreaterThanOrEqual(server, 0)
        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        let bytes = path.utf8CString
        withUnsafeMutablePointer(to: &addr.sun_path) { ptr in
            ptr.withMemoryRebound(to: CChar.self, capacity: bytes.count) { dest in
                for (i, b) in bytes.enumerated() { dest[i] = b }
            }
        }
        let bound = withUnsafePointer(to: &addr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { Darwin.bind(server, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
        }
        XCTAssertEqual(bound, 0)
        XCTAssertEqual(listen(server, 4), 0)
        XCTAssertTrue(AiWorkWatchClient.socketAcceptsConnections(path))

        close(server)
        XCTAssertTrue(FileManager.default.fileExists(atPath: path), "a stopped daemon leaves its socket file")
        XCTAssertFalse(AiWorkWatchClient.socketAcceptsConnections(path))
        XCTAssertFalse(AiWorkWatchClient.socketAcceptsConnections(path + ".missing"))
    }

    /// Discovery runs every 3 s. A name a client already follows is not
    /// probed: its sockets get no connection, and it keeps the client's.
    func testAWatchedDaemonIsNotProbedAgain() throws {
        let fm = FileManager.default
        let base = fm.temporaryDirectory.appendingPathComponent("agentix-watched-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: base) }
        let primary = base.appendingPathComponent(".agentix").path
        let global = base.appendingPathComponent(".agentix-global").path
        let ready = Date(timeIntervalSince1970: 1_780_000_000)
        for dir in [primary, global] {
            try readyDaemon(dir, "coder", readyAt: ready)
            try readyDaemon(dir, "writer", readyAt: ready)
        }
        let coder = (primary: primary + "/run/coder/agent.sock", global: global + "/run/coder/agent.sock")
        let writer = (primary: primary + "/run/writer/agent.sock", global: global + "/run/writer/agent.sock")
        var probed: [String] = []
        func discover(watched: [String: String]) -> [String: String] {
            let found = AiWorkWatchClient.discoverReadyDaemons(
                stateDirs: [primary, global], fileManager: fm,
                isListening: { probed.append($0); return $0.hasPrefix(global) },
                watched: watched
            )
            return Dictionary(uniqueKeysWithValues: found.map { ($0.agentId, $0.socketPath) })
        }

        XCTAssertEqual(discover(watched: [:]), ["coder": coder.global, "writer": writer.global])
        XCTAssertEqual(Set(probed), [coder.primary, coder.global, writer.primary, writer.global])

        probed = []
        XCTAssertEqual(discover(watched: ["coder": coder.primary]), ["coder": coder.primary, "writer": writer.global])
        XCTAssertEqual(Set(probed), [writer.primary, writer.global], "only the name no client follows")

        probed = []
        let gone = discover(watched: ["coder": base.path + "/gone/agent.sock", "writer": writer.global])
        XCTAssertEqual(gone, ["coder": coder.primary, "writer": writer.global], "a socket no longer found: the earlier directory's")
        XCTAssertEqual(probed, [])
    }

    private func readyDaemon(_ stateDir: String, _ agent: String, readyAt: Date) throws {
        let fm = FileManager.default
        let dir = stateDir + "/run/" + agent
        try fm.createDirectory(atPath: dir, withIntermediateDirectories: true)
        try Data().write(to: URL(fileURLWithPath: dir + "/agent.sock"))
        try Data("1".utf8).write(to: URL(fileURLWithPath: dir + "/agent.ready"))
        try fm.setAttributes([.modificationDate: readyAt], ofItemAtPath: dir + "/agent.ready")
    }

    // Socket round trips (unary RPC, agent.stats parsing, hung/closing daemons)
    // run against an in-process fake in CodeIslandTests/AiWorkFakeDaemonTests —
    // never against a real Agentix daemon on the developer's machine.

    func testToolDescriptionPrefersCommandAndDisplayTitle() {
        let withCommand: [String: AnyCodableLike] = [
            "name": .string("exec"),
            "input": .object(["command": .string("pwd")])
        ]
        XCTAssertEqual(AiWorkStatusMapper.toolDescription(from: withCommand), "pwd")

        let withDisplay: [String: AnyCodableLike] = [
            "name": .string("web_search"),
            "_meta": .object([
                "agentix.tool_display.v1": .object([
                    "title": .string("web_search: today news"),
                    "tool_name": .string("web_search")
                ])
            ])
        ]
        XCTAssertEqual(AiWorkStatusMapper.toolName(from: withDisplay), "web_search")
        XCTAssertEqual(AiWorkStatusMapper.toolDescription(from: withDisplay), "web_search: today news")
    }

    func testProgressLabelAndText() {
        let data: [String: AnyCodableLike] = [
            "phase": .string("provider_waiting"),
            "text": .string("等待模型服务…")
        ]
        XCTAssertEqual(AiWorkStatusMapper.progressLabel(from: data, eventName: "stream.progress"), "waiting")
        XCTAssertEqual(AiWorkStatusMapper.progressText(from: data), "等待模型服务…")
    }

    func testShouldForceIdleSessionUsesBusySetAndGrace() {
        let now = Date()
        XCTAssertTrue(
            AiWorkStatusMapper.shouldForceIdleSession(
                daemonSessionId: "acp:coder:1",
                lastActivity: now.addingTimeInterval(-15),
                busyDaemonIds: [],
                now: now,
                grace: 8
            )
        )
        XCTAssertFalse(
            AiWorkStatusMapper.shouldForceIdleSession(
                daemonSessionId: "acp:coder:1",
                lastActivity: now.addingTimeInterval(-15),
                busyDaemonIds: ["acp:coder:1"],
                now: now,
                grace: 8
            )
        )
    }

    func testCodeIslandSourceSplitsGuiAndCli() {
        XCTAssertEqual(AiWorkStatusMapper.codeIslandSource(clientType: "DTCoderGUI"), "aiwork")
        XCTAssertEqual(AiWorkStatusMapper.codeIslandSource(clientType: "DTCoderTUI"), "aiwork-cli")
        XCTAssertEqual(AiWorkStatusMapper.codeIslandSource(clientType: "AiWorkGUI"), "aiwork")
        XCTAssertEqual(AiWorkStatusMapper.codeIslandSource(clientType: "AiWorkTUI"), "aiwork-cli")
        XCTAssertEqual(
            AiWorkStatusMapper.codeIslandSource(clientType: nil, daemonSessionId: "cli:coder:x"),
            "aiwork-cli"
        )
    }
    /// Force-idle groups stuck sessions per owning daemon; that grouping is only
    /// correct if `channel:agent:uuid` yields the agent segment.
    func testAgentIdFromDaemonSessionId() {
        XCTAssertEqual(AiWorkWatchClient.agentId(fromDaemonSessionId: "acp:coder:abc123"), "coder")
        XCTAssertEqual(AiWorkWatchClient.agentId(fromDaemonSessionId: "cli:coder:abc123"), "coder")
        XCTAssertEqual(AiWorkWatchClient.agentId(fromDaemonSessionId: "gateway:review:x"), "review")
        // No agent segment / malformed ids must not attribute to a wrong daemon.
        XCTAssertNil(AiWorkWatchClient.agentId(fromDaemonSessionId: "acp:coder"))
        XCTAssertNil(AiWorkWatchClient.agentId(fromDaemonSessionId: "bare-uuid"))
        XCTAssertNil(AiWorkWatchClient.agentId(fromDaemonSessionId: "acp::abc123"))
        XCTAssertNil(AiWorkWatchClient.agentId(fromDaemonSessionId: ""))
    }

}
