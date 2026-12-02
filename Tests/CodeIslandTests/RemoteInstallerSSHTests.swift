import Darwin
import XCTest
@testable import CodeIsland

/// The installer's ssh commands against a stand-in ssh (`FakeCommands`)
/// that answers each step as a healthy host would — except the step a test
/// makes it hang on. No host is contacted (#394).
final class RemoteInstallerSSHTests: XCTestCase {
    private var fakes: FakeCommands!
    private let host = RemoteHost(name: "devbox", host: "devbox.invalid", user: "me")
    private let clock = ContinuousClock()

    override func setUpWithError() throws {
        fakes = try FakeCommands()
    }

    override func tearDown() {
        fakes.tearDown()
        super.tearDown()
    }

    /// A stand-in ssh: it notes each step it is asked for (by the remote
    /// command, its last argument), hangs on `hangOn`, and otherwise
    /// answers as a healthy host does. `chatter` bytes come first on
    /// stdout, as a talkative login shell's would.
    private func fakeSSH(hangOn: String? = nil, chatter: Int = 0, limits: RemoteSSH.Limits = RemoteSSH.Limits()) throws -> RemoteSSH {
        let steps = fakes.folder.appendingPathComponent("steps.log").path
        let script = try fakes.script("ssh", """
        for last; do :; done
        case "$last" in
          *codeisland-remote-hook.py*) step=upload-hook ;;
          *codeisland-opencode-remote.js*) step=upload-plugin ;;
          *"base64 -d | python3"*) step=configure ;;
          *) step=check ;;
        esac
        echo "$step" >> '\(steps)'
        if [ "$step" = '\(hangOn ?? "-")' ]; then
          echo $$ >> '\(fakes.pidFile("hung"))'
          sleep 300
        fi
        if [ \(chatter) -gt 0 ]; then head -c \(chatter) /dev/zero | tr '\\0' '.'; echo; fi
        case "$step" in
          check)
            echo 'CODEISLAND-SOCKET-FOLDER {"uid": 501, "folder": "/tmp/codeisland-501", "problem": null}'
            echo 'CODEISLAND-SOCKET-CHECK {"ok": true, "problem": null}' ;;
          configure) echo 'Claude Code hooks installed' ;;
        esac
        exit 0
        """)
        var ssh = RemoteSSH(executable: script)
        ssh.limits = limits
        ssh.runner.terminateGrace = 0.5
        return ssh
    }

    private var steps: [String] {
        let text = (try? String(contentsOf: fakes.folder.appendingPathComponent("steps.log"), encoding: .utf8)) ?? ""
        return text.split(whereSeparator: \.isNewline).map(String.init)
    }

    private func seconds(since start: ContinuousClock.Instant) -> Double {
        start.duration(to: clock.now) / .seconds(1)
    }

    func testAHealthyHostInstallsEveryStepInOrder() async throws {
        let result = await RemoteInstaller.installAll(host: host, remoteSocketPath: "/tmp/codeisland-501/island.sock", ssh: try fakeSSH())
        XCTAssertTrue(result.ok, result.message)
        XCTAssertEqual(result.message, "Claude Code hooks installed")
        XCTAssertEqual(steps, ["check", "upload-hook", "upload-plugin", "configure"])
        await waitUntilNoRemoteCommandIsInFlight()
    }

    /// A login shell that prints more than a pipe holds before the answer:
    /// the check used to stall on the full pipe until its deadline, and
    /// fail without the answer.
    func testTheSocketFolderCheckFindsItsAnswerAfterALoginShellsChatter() async throws {
        let start = clock.now
        let prepared = await RemoteInstaller.prepareRemoteSocketPath(host: host, ssh: try fakeSSH(chatter: 1_500_000))
        XCTAssertEqual(try prepared.get(), "/tmp/codeisland-501/island.sock")
        XCTAssertLessThan(seconds(since: start), 14, "it waited for its deadline")
    }

    /// The check before the tunnel hangs (a link that died after ssh got
    /// through): the connect fails at its limit, saying so, and the ssh
    /// that hung is gone.
    func testASocketFolderCheckThatHangsFailsAtItsLimitSayingSo() async throws {
        var limits = RemoteSSH.Limits()
        limits.probe = 0.5
        let start = clock.now
        let prepared = await RemoteInstaller.prepareRemoteSocketPath(host: host, ssh: try fakeSSH(hangOn: "check", limits: limits))
        XCTAssertLessThan(seconds(since: start), 5)
        guard case .failure(.unreachable(let detail)) = prepared else {
            return XCTFail("\(prepared)")
        }
        XCTAssertEqual(detail, "ssh did not finish within 0.5 s")
        // On a loaded machine the fake ssh can be stopped before it has even
        // written its pid; then it is already gone, which is what this checks.
        if let pid = fakes.pids("hung").first {
            await waitUntil("the ssh that hung is still there") { !FakeCommands.isRunning(pid) }
        }
        await waitUntilNoRemoteCommandIsInFlight()
    }

    /// An upload that hangs ends the install at its limit, with the reason,
    /// instead of spinning forever; nothing after it runs.
    func testAnUploadThatHangsEndsTheInstallSayingWhy() async throws {
        var limits = RemoteSSH.Limits()
        limits.upload = 0.5
        let start = clock.now
        let result = await RemoteInstaller.installAll(
            host: host,
            remoteSocketPath: "/tmp/codeisland-501/island.sock",
            ssh: try fakeSSH(hangOn: "upload-hook", limits: limits)
        )
        XCTAssertLessThan(seconds(since: start), 5)
        XCTAssertFalse(result.ok)
        XCTAssertNil(result.socketProblem)
        XCTAssertEqual(result.message, "Upload failed: ssh did not finish within 0.5 s")
        XCTAssertEqual(steps, ["check", "upload-hook"])
        await waitUntilNoRemoteCommandIsInFlight()
    }

    /// The install's task is cancelled (a Disconnect, Reinstall): the ssh it
    /// is waiting on is stopped, and no later step starts another.
    func testCancellingAnInstallStopsItsSSHAndStartsNoOther() async throws {
        let ssh = try fakeSSH(hangOn: "upload-hook")
        let host = self.host
        let task = Task { await RemoteInstaller.installAll(host: host, remoteSocketPath: "/tmp/codeisland-501/island.sock", ssh: ssh) }
        await waitUntil("the upload never started") { !self.fakes.pids("hung").isEmpty }
        task.cancel()
        let result = try await awaitValue(of: task)
        XCTAssertFalse(result.ok)
        let pid = try XCTUnwrap(fakes.pids("hung").first)
        await waitUntil("the upload's ssh outlived the cancel") { !FakeCommands.isRunning(pid) }
        await waitUntilNoRemoteCommandIsInFlight()
        XCTAssertEqual(steps, ["check", "upload-hook"], "a step started after the cancel")
    }

    /// The host's SSH agent socket (#81) reaches every ssh the island runs
    /// for it, not only the tunnel: the check before the tunnel runs first,
    /// and without the agent a host that needs it never got past it.
    func testTheChecksAndTheInstallUseTheHostsSSHAgent() async throws {
        let seen = fakes.folder.appendingPathComponent("agent.log").path
        let script = try fakes.script("ssh", """
        echo "$SSH_AUTH_SOCK" >> '\(seen)'
        echo 'CODEISLAND-SOCKET-FOLDER {"uid": 501, "folder": "/tmp/codeisland-501", "problem": null}'
        echo 'CODEISLAND-SOCKET-CHECK {"ok": true, "problem": null}'
        """)
        let ssh = RemoteSSH(executable: script)
        let host = RemoteHost(name: "devbox", host: "devbox.invalid", user: "me", authSocket: "~/.bitwarden-ssh-agent.sock")
        let agent = (NSHomeDirectory() as NSString).appendingPathComponent(".bitwarden-ssh-agent.sock")

        _ = try await RemoteInstaller.prepareRemoteSocketPath(host: host, ssh: ssh).get()
        let installed = await RemoteInstaller.installAll(host: host, remoteSocketPath: "/tmp/codeisland-501/island.sock", ssh: ssh)
        XCTAssertTrue(installed.ok, installed.message)
        let agents = try String(contentsOfFile: seen, encoding: .utf8).split(whereSeparator: \.isNewline).map(String.init)
        XCTAssertEqual(agents, Array(repeating: agent, count: 5), "check, socket check, two uploads, install")
    }

    /// A socket check that was stopped never vouches for the socket, and is
    /// not tried again.
    func testAStoppedSocketCheckNeverVouchesForTheSocket() async throws {
        let ssh = try fakeSSH(hangOn: "check")
        let host = self.host
        let task = Task { await RemoteInstaller.verifyRemoteSocket(host: host, remoteSocketPath: "/tmp/codeisland-501/island.sock", ssh: ssh) }
        await waitUntil("the check never started") { !self.fakes.pids("hung").isEmpty }
        task.cancel()
        let problem = try await awaitValue(of: task)
        XCTAssertNotNil(problem, "a stopped check vouched for the socket")
        XCTAssertEqual(steps, ["check"], "a stopped check was tried again")
        await waitUntilNoRemoteCommandIsInFlight()
    }
}
