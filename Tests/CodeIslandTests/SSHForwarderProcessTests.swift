import Darwin
import XCTest
@testable import CodeIsland

/// `SSHForwarder` with a stand-in ssh (`FakeCommands`): the cleanup before
/// the tunnel and the tunnel itself are stopped when the host disconnects,
/// and a cleanup that hangs cannot keep the host connecting (#394).
@MainActor
final class SSHForwarderProcessTests: XCTestCase {
    private var fakes: FakeCommands!
    private var forwarder: SSHForwarder?

    override func setUpWithError() throws {
        fakes = try FakeCommands()
    }

    override func tearDown() {
        forwarder?.disconnect()
        forwarder = nil
        fakes.tearDown()
        super.tearDown()
    }

    /// A stand-in ssh: the cleanup (`rm -f`) does `cleanup`, the tunnel
    /// (`-N`) does `tunnel`; each notes its pid first.
    private func makeForwarder(cleanup: String, tunnel: String, cleanupTimeout: TimeInterval = 15) throws -> SSHForwarder {
        let script = try fakes.script("ssh", """
        case " $* " in
          *" -N "*) echo $$ >> '\(fakes.pidFile("tunnel"))'; \(tunnel) ;;
          *) echo $$ >> '\(fakes.pidFile("cleanup"))'; \(cleanup) ;;
        esac
        """)
        var ssh = RemoteSSH(executable: script)
        ssh.runner.terminateGrace = 0.5
        let forwarder = SSHForwarder(ssh: ssh, cleanupTimeout: cleanupTimeout, terminateGrace: 0.5)
        self.forwarder = forwarder
        return forwarder
    }

    private func connect(_ forwarder: SSHForwarder) {
        forwarder.connect(
            host: RemoteHost(name: "devbox", host: "devbox.invalid", user: "me"),
            localSocketPath: fakes.folder.appendingPathComponent("l.sock").path,
            remoteSocketPath: "/tmp/codeisland-501/island.sock"
        )
    }

    func testDisconnectStopsTheCleanupBeforeTheTunnel() async throws {
        let forwarder = try makeForwarder(cleanup: "sleep 300", tunnel: "sleep 300")
        connect(forwarder)
        XCTAssertEqual(forwarder.status, .connecting)
        await waitUntil("the cleanup never started") { !self.fakes.pids("cleanup").isEmpty }

        forwarder.disconnect()
        XCTAssertEqual(forwarder.status, .disconnected)
        let pid = try XCTUnwrap(fakes.pids("cleanup").first)
        await waitUntil("the cleanup's ssh outlived the disconnect") { !FakeCommands.isRunning(pid) }
        await waitUntilNoRemoteCommandIsInFlight()
        try? await Task.sleep(nanoseconds: 300_000_000)
        XCTAssertTrue(fakes.pids("tunnel").isEmpty, "a tunnel started after the disconnect")
    }

    /// The cleanup used to be waited for without a limit: a link that died
    /// once ssh got through left the host connecting for good. At its limit
    /// it is stopped, and the tunnel starts as after any cleanup.
    func testACleanupThatHangsStillLetsTheTunnelStart() async throws {
        let forwarder = try makeForwarder(cleanup: "sleep 300", tunnel: "sleep 300", cleanupTimeout: 0.5)
        connect(forwarder)
        await waitUntil("the tunnel never started") { forwarder.status == .connected }
        let cleanup = try XCTUnwrap(fakes.pids("cleanup").first)
        await waitUntil("the cleanup that hung is still there") { !FakeCommands.isRunning(cleanup) }
        XCTAssertEqual(fakes.pids("tunnel").count, 1)
    }

    /// A tunnel deaf to SIGTERM is killed: it would keep the host's socket
    /// bound to a forward nobody reads.
    func testATunnelThatIgnoresSIGTERMIsKilledOnDisconnect() async throws {
        let forwarder = try makeForwarder(cleanup: "exit 0", tunnel: "trap '' TERM; while :; do sleep 1; done")
        connect(forwarder)
        await waitUntil("the tunnel never started") { forwarder.status == .connected }
        let pid = try XCTUnwrap(fakes.pids("tunnel").first)

        forwarder.disconnect()
        XCTAssertEqual(forwarder.status, .disconnected)
        await waitUntil("the tunnel outlived the disconnect") { !FakeCommands.isRunning(pid) }
    }

    /// A newer connect stops the older one's cleanup: only one tunnel starts.
    func testAReconnectStopsTheOlderCleanup() async throws {
        let forwarder = try makeForwarder(cleanup: "sleep 300", tunnel: "sleep 300")
        connect(forwarder)
        await waitUntil("the first cleanup never started") { self.fakes.pids("cleanup").count == 1 }
        connect(forwarder)
        await waitUntil("the second cleanup never started") { self.fakes.pids("cleanup").count == 2 }
        let first = fakes.pids("cleanup")[0]
        await waitUntil("the older cleanup's ssh is still there") { !FakeCommands.isRunning(first) }
        XCTAssertEqual(forwarder.status, .connecting)
    }
}
