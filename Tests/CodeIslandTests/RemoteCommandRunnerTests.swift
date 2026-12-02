import Darwin
import XCTest
@testable import CodeIsland

/// `RemoteCommandRunner` against stand-in commands (`FakeCommands`): one
/// that answers, one that fails, one that writes more than a pipe holds,
/// one that hangs, one that ignores SIGTERM, one that leaves a child
/// holding its pipes. Every run is answered — by the command, its deadline
/// or a cancel — and no process outlives it (#394).
final class RemoteCommandRunnerTests: XCTestCase {
    private var fakes: FakeCommands!
    private let clock = ContinuousClock()

    override func setUpWithError() throws {
        fakes = try FakeCommands()
    }

    override func tearDown() {
        fakes.tearDown()
        super.tearDown()
    }

    private func seconds(since start: ContinuousClock.Instant) -> Double {
        start.duration(to: clock.now) / .seconds(1)
    }

    func testACommandThatExitsIsAnsweredWithItsOutputAndStatus() async throws {
        let command = try fakes.script("answers", "echo out; echo err >&2; exit 0")
        let result = await RemoteCommandRunner().run(command, arguments: [], timeout: 30)
        XCTAssertTrue(result.ok)
        XCTAssertNil(result.interruption)
        XCTAssertEqual(result.exitCode, 0)
        XCTAssertEqual(result.stdout, "out\n")
        XCTAssertEqual(result.stderr, "err\n")
        await waitUntilNoRemoteCommandIsInFlight()
    }

    func testANonZeroExitIsReportedAsItIs() async throws {
        let command = try fakes.script("fails", "echo 'Permission denied (publickey).' >&2; exit 255")
        let result = await RemoteCommandRunner().run(command, arguments: [], timeout: 30)
        XCTAssertFalse(result.ok)
        XCTAssertNil(result.interruption, "it ended on its own")
        XCTAssertEqual(result.exitCode, 255)
        XCTAssertEqual(result.stderr, "Permission denied (publickey).\n")
    }

    func testTheArgumentsAndEnvironmentReachTheCommand() async throws {
        let command = try fakes.script("echoes", #"printf '%s|' "$@"; printf '%s' "$FAKE_SAYS""#)
        let result = await RemoteCommandRunner().run(
            command,
            arguments: ["--", "a b", "c"],
            environment: ["FAKE_SAYS": "hello"],
            timeout: 30
        )
        XCTAssertEqual(result.stdout, "--|a b|c|hello")
    }

    /// The old runner read the pipes only after the command exited: a
    /// command that wrote more than a pipe holds (64 KiB) waited for a
    /// reader that never came, until its deadline. Both pipes are read as
    /// they fill, and the end of each — where the answer is — is kept.
    func testOutputOverAPipesWorthNeverStallsTheCommand() async throws {
        let command = try fakes.script("chatty", """
        head -c 2000000 /dev/zero | tr '\\0' 'x'
        head -c 1500000 /dev/zero | tr '\\0' 'y' >&2
        echo
        echo ANSWER
        """)
        var runner = RemoteCommandRunner()
        runner.captureLimit = 64 * 1024
        let start = clock.now
        let result = await runner.run(command, arguments: [], timeout: 60)
        XCTAssertLessThan(seconds(since: start), 20, "it waited for its deadline")
        XCTAssertTrue(result.ok, String(describing: result.interruption))
        XCTAssertTrue(result.stdout.hasSuffix("\nANSWER\n"), String(result.stdout.suffix(40)))
        XCTAssertLessThanOrEqual(result.stdout.utf8.count, 64 * 1024, "only the end is kept")
        XCTAssertTrue(result.stderr.hasSuffix("yyyy"))
        XCTAssertLessThanOrEqual(result.stderr.utf8.count, 64 * 1024)
    }

    func testACommandThatHangsIsAnsweredAtItsDeadlineAndStopped() async throws {
        let command = try fakes.script("hangs", "echo $$ > '\(fakes.pidFile("hangs"))'; echo 'still going' >&2; sleep 300")
        var runner = RemoteCommandRunner()
        runner.terminateGrace = 1
        let start = clock.now
        let result = await runner.run(command, arguments: [], timeout: 0.5)
        XCTAssertLessThan(seconds(since: start), 5)
        XCTAssertEqual(result.interruption, .timedOut(0.5))
        XCTAssertFalse(result.ok)
        XCTAssertEqual(result.exitCode, -1)
        // On a loaded machine the script can be stopped before it has even
        // written its pid; then it is already gone, which is what this checks.
        if let pid = fakes.pids("hangs").first {
            await waitUntil("the command outlived its deadline") { !FakeCommands.isRunning(pid) }
        }
        await waitUntilNoRemoteCommandIsInFlight()
    }

    /// A command deaf to SIGTERM (and its child, which inherits that) is
    /// killed `terminateGrace` later.
    func testACommandThatIgnoresSIGTERMIsKilled() async throws {
        let command = try fakes.script("deaf", """
        trap '' TERM
        echo $$ > '\(fakes.pidFile("deaf"))'
        while :; do sleep 1; done
        """)
        var runner = RemoteCommandRunner()
        runner.terminateGrace = 0.3
        let result = await runner.run(command, arguments: [], timeout: 0.5)
        XCTAssertEqual(result.interruption, .timedOut(0.5))
        // Stopped before it wrote its pid (a loaded machine), it never set
        // its trap either and SIGTERM took it; it is gone all the same.
        if let pid = fakes.pids("deaf").first {
            await waitUntil("SIGKILL never came") { !FakeCommands.isRunning(pid) }
        }
        await waitUntilNoRemoteCommandIsInFlight()
    }

    /// The task that waits is cancelled (a Disconnect): it gets its answer
    /// at once, and the command is stopped.
    func testCancellingAnswersAtOnceAndStopsTheCommand() async throws {
        let command = try fakes.script("cancelled", "echo $$ > '\(fakes.pidFile("cancelled"))'; sleep 300")
        let task = Task { await RemoteCommandRunner().run(command, arguments: [], timeout: 300) }
        await waitUntil("the command never started") { !self.fakes.pids("cancelled").isEmpty }
        let start = clock.now
        task.cancel()
        let result = try await awaitValue(of: task)
        XCTAssertLessThan(seconds(since: start), 3)
        XCTAssertEqual(result.interruption, .cancelled)
        let pid = try XCTUnwrap(fakes.pids("cancelled").first)
        await waitUntil("the command outlived its cancel") { !FakeCommands.isRunning(pid) }
        await waitUntilNoRemoteCommandIsInFlight()
    }

    func testACommandCancelledBeforeItStartsNeverStarts() async throws {
        let marker = fakes.folder.appendingPathComponent("started").path
        let command = try fakes.script("never", "touch '\(marker)'")
        let task = Task { () -> RemoteCommandResult in
            withUnsafeCurrentTask { $0?.cancel() }
            return await RemoteCommandRunner().run(command, arguments: [], timeout: 30)
        }
        let result = try await awaitValue(of: task)
        XCTAssertEqual(result.interruption, .cancelled)
        try? await Task.sleep(nanoseconds: 300_000_000)
        XCTAssertFalse(FileManager.default.fileExists(atPath: marker), "it was started")
        await waitUntilNoRemoteCommandIsInFlight()
    }

    /// Something the command started holds its pipes open after it exits (a
    /// ProxyCommand, a ControlPersist master): the answer comes
    /// `drainGrace` after the exit, not at the deadline, nor never.
    func testAChildHoldingThePipesDoesNotHoldTheAnswer() async throws {
        let command = try fakes.script("leaves", "sleep 30 & echo $! > '\(fakes.pidFile("leaves"))'; echo done")
        var runner = RemoteCommandRunner()
        runner.drainGrace = 0.2
        let start = clock.now
        let result = await runner.run(command, arguments: [], timeout: 60)
        XCTAssertLessThan(seconds(since: start), 20)
        XCTAssertTrue(result.ok)
        XCTAssertEqual(result.stdout, "done\n")
        await waitUntilNoRemoteCommandIsInFlight()
    }

    func testACommandThatCannotStartIsAnsweredNotThrown() async {
        let missing = fakes.folder.appendingPathComponent("no-such-ssh")
        let result = await RemoteCommandRunner().run(missing, arguments: [], timeout: 30)
        guard case .launchFailed = result.interruption else {
            return XCTFail("\(String(describing: result.interruption))")
        }
        XCTAssertFalse(result.ok)
        await waitUntilNoRemoteCommandIsInFlight()
    }

    /// Exit and deadline arrive together, many times over: each caller is
    /// resumed once (a second resume would trap), and nothing is left.
    func testEachRunIsAnsweredOnceWhenItsExitAndDeadlineMeet() async throws {
        let command = try fakes.script("racer", "sleep 0.2")
        var runner = RemoteCommandRunner()
        runner.terminateGrace = 0.2
        runner.drainGrace = 0.05
        let results = await withTaskGroup(of: RemoteCommandResult.self) { group in
            for _ in 0..<24 {
                group.addTask { await runner.run(command, arguments: [], timeout: 0.2) }
            }
            var all: [RemoteCommandResult] = []
            for await result in group { all.append(result) }
            return all
        }
        XCTAssertEqual(results.count, 24)
        for result in results {
            XCTAssertTrue(result.ok || result.interruption == .timedOut(0.2), "\(result)")
        }
        await waitUntilNoRemoteCommandIsInFlight()
    }
}
