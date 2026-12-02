import Darwin
import Foundation
import os.log

/// What one short command on a remote host came to: its output and exit
/// status, or why it has none.
struct RemoteCommandResult: Sendable {
    /// Why a command has no exit status to go by.
    enum Interruption: Equatable, Sendable {
        /// Still running at its deadline (in seconds): the island stopped
        /// waiting for it, and stopped it.
        case timedOut(TimeInterval)
        /// What it ran for went away first — a Disconnect, a newer connect,
        /// Reinstall, quitting: it was stopped.
        case cancelled
        /// It could not be started.
        case launchFailed(String)
    }

    var stdout: String
    var stderr: String
    /// The command's exit status; -1 when it has none (`interruption`).
    var exitCode: Int32
    var interruption: Interruption? = nil

    var ok: Bool { interruption == nil && exitCode == 0 }
}

/// Runs one short command — ssh to a remote host, in practice — without
/// holding a thread while it runs, and with an answer guaranteed by its
/// deadline.
///
/// The command used to be waited for with `Process.waitUntilExit()` on a
/// thread of Swift's cooperative pool, its pipes read only once it had
/// exited (#394). A command that wrote more than a pipe holds stalled until
/// its timeout; the timeout only sent SIGTERM, and the answer still waited
/// for `waitUntilExit()` — which, on hosts that lost the network or slept,
/// never returned: each such wait kept a thread of a pool as wide as the
/// Mac has cores, the host's connect or install never ended, and Settings
/// showed "Connecting…" or the install spinner until the app quit.
///
/// Here the exit arrives as the process's termination handler, both pipes
/// are read as they are written (keeping the end of each, where a command's
/// answer is), and the caller's continuation is resumed exactly once, by
/// whichever comes first: the command exiting with its output in, its
/// deadline, or its task being cancelled. A command still running then is
/// stopped — SIGTERM to it and to what it started (its process group:
/// ssh's ProxyCommand, a ProxyJump's ssh), SIGKILL `terminateGrace` later
/// — while the caller already has its answer.
struct RemoteCommandRunner: Sendable {
    /// After the deadline or a cancel, how long SIGTERM is given before SIGKILL.
    var terminateGrace: TimeInterval = 2
    /// After SIGKILL, how long the pipes of a process that still does not
    /// exit go on being read before they are let go.
    var killGrace: TimeInterval = 3
    /// After the command exits, how long its output is still waited for: a
    /// process it started (a ProxyCommand, a ControlPersist master) can hold
    /// its pipes open long after it is gone.
    var drainGrace: TimeInterval = 1
    /// The most of each stream kept, from its end: what a remote command
    /// answers is its last line, after whatever a login shell printed.
    var captureLimit = 256 * 1024

    /// Runs `executable` with `arguments` (no shell) and `environment`
    /// (nil: this process's), stdin from /dev/null. Returns by `timeout`
    /// whatever the command does; cancelling the calling task returns at
    /// once, and the command is stopped either way.
    func run(
        _ executable: URL,
        arguments: [String],
        environment: [String: String]? = nil,
        timeout: TimeInterval
    ) async -> RemoteCommandResult {
        let run = RemoteCommandRun(
            runner: self,
            executable: executable,
            arguments: arguments,
            environment: environment,
            timeout: timeout
        )
        return await withTaskCancellationHandler {
            await withCheckedContinuation { run.start($0) }
        } onCancel: {
            run.cancel()
        }
    }

    /// Commands whose callers are still waiting, and processes started and
    /// not yet seen to exit, across every runner. Both come back to zero
    /// once each command has ended, or been stopped and killed: no thread
    /// waits on a command, and no process outlives what ran it.
    static var inFlight: (commands: Int, processes: Int) {
        RemoteCommandRun.census.counts
    }
}

/// One command, start to finish. Everything it does happens on its own
/// serial queue, so the exit, the output, the deadline and a cancel never
/// race each other.
private final class RemoteCommandRun: @unchecked Sendable {
    final class Census: @unchecked Sendable {
        private let lock = NSLock()
        private var commands = 0
        private var processes = 0

        func add(commands: Int = 0, processes: Int = 0) {
            lock.withLock {
                self.commands += commands
                self.processes += processes
            }
        }

        var counts: (commands: Int, processes: Int) {
            lock.withLock { (commands, processes) }
        }
    }

    static let census = Census()
    private static let log = Logger(subsystem: "com.codeisland", category: "RemoteCommand")

    /// One of the command's pipes, read as it is written.
    private final class Output {
        let handle: FileHandle
        let source: DispatchSourceRead
        private let limit: Int
        private var data = Data()
        var isOpen = true

        init(handle: FileHandle, source: DispatchSourceRead, limit: Int) {
            self.handle = handle
            self.source = source
            self.limit = max(1, limit)
        }

        func append(_ bytes: UnsafeRawBufferPointer) {
            data.append(contentsOf: bytes)
            // Trimmed now and then, not on every read: the copy is paid
            // once per `limit` bytes.
            if data.count > 2 * limit {
                data = Data(data.suffix(limit))
            }
        }

        /// Lossy: one byte a login shell prints in another encoding must not
        /// hide the answer line after it.
        var text: String {
            String(decoding: data.suffix(limit), as: UTF8.self)
        }
    }

    private let queue = DispatchQueue(label: "com.codeisland.remote-command")
    private let runner: RemoteCommandRunner
    private let executable: URL
    private let arguments: [String]
    private let environment: [String: String]?
    private let timeout: TimeInterval

    // Touched only on `queue`.
    private var continuation: CheckedContinuation<RemoteCommandResult, Never>?
    private var cancelRequested = false
    private var answered = false
    private var process: Process?
    private var exitStatus: Int32?
    private var outputs: [Output] = []
    private var interruption: RemoteCommandResult.Interruption?
    private var stopping = false
    private var finished = false
    private var scratch = [UInt8](repeating: 0, count: 64 * 1024)
    /// Itself, from launch until the process is seen to exit: the timers and
    /// the handlers hold it weakly, and nothing else needs to.
    private var keepAlive: RemoteCommandRun?

    init(
        runner: RemoteCommandRunner,
        executable: URL,
        arguments: [String],
        environment: [String: String]?,
        timeout: TimeInterval
    ) {
        self.runner = runner
        self.executable = executable
        self.arguments = arguments
        self.environment = environment
        self.timeout = timeout
        Self.census.add(commands: 1)
    }

    func start(_ continuation: CheckedContinuation<RemoteCommandResult, Never>) {
        queue.async { self.launch(continuation) }
    }

    func cancel() {
        queue.async { self.cancelNow() }
    }

    // MARK: - On the queue

    private func launch(_ continuation: CheckedContinuation<RemoteCommandResult, Never>) {
        self.continuation = continuation
        // Cancelled before it started: nothing is started.
        guard !cancelRequested else {
            interruption = .cancelled
            answer()
            return
        }

        let process = Process()
        process.executableURL = executable
        process.arguments = arguments
        if let environment {
            process.environment = environment
        }
        process.standardInput = FileHandle.nullDevice
        let stdout = Pipe()
        let stderr = Pipe()
        process.standardOutput = stdout
        process.standardError = stderr
        process.terminationHandler = { [weak self] finished in
            let status = finished.terminationStatus
            self?.queue.async { self?.processExited(status) }
        }
        do {
            try process.run()
        } catch {
            process.terminationHandler = nil
            interruption = .launchFailed(error.localizedDescription)
            answer()
            return
        }
        self.process = process
        keepAlive = self
        Self.census.add(processes: 1)
        outputs = [read(stdout), read(stderr)]
        queue.asyncAfter(wallDeadline: .now() + max(0, timeout)) { [weak self] in
            self?.deadlinePassed()
        }
    }

    private func read(_ pipe: Pipe) -> Output {
        let handle = pipe.fileHandleForReading
        let fd = handle.fileDescriptor
        // Never blocks the queue: a read with nothing there returns EAGAIN.
        let flags = fcntl(fd, F_GETFL)
        if flags >= 0 {
            _ = fcntl(fd, F_SETFL, flags | O_NONBLOCK)
        }
        let source = DispatchSource.makeReadSource(fileDescriptor: fd, queue: queue)
        let output = Output(handle: handle, source: source, limit: runner.captureLimit)
        source.setEventHandler { [weak self, weak output] in
            guard let self, let output else { return }
            self.drain(output)
            if self.exitStatus != nil, self.outputs.allSatisfy({ !$0.isOpen }) {
                self.finish()
            }
        }
        // Runs after the last event handler has returned, so nothing reads
        // the descriptor once it is closed.
        source.setCancelHandler { [handle] in
            try? handle.close()
        }
        source.resume()
        return output
    }

    /// Reads what `output`'s pipe holds now. A bounded number of reads per
    /// call, so a command that writes without pause cannot keep its deadline
    /// from being seen.
    private func drain(_ output: Output) {
        guard output.isOpen else { return }
        let fd = output.handle.fileDescriptor
        for _ in 0..<16 {
            let count = scratch.withUnsafeMutableBytes { buffer in
                Darwin.read(fd, buffer.baseAddress, buffer.count)
            }
            if count > 0 {
                scratch.withUnsafeBytes { output.append(UnsafeRawBufferPointer(rebasing: $0[0..<count])) }
                continue
            }
            if count < 0 && errno == EINTR { continue }
            if count < 0 && (errno == EAGAIN || errno == EWOULDBLOCK) { return }
            // End of file, or the pipe broke.
            close(output)
            return
        }
    }

    private func close(_ output: Output) {
        guard output.isOpen else { return }
        output.isOpen = false
        output.source.cancel()
    }

    private func processExited(_ status: Int32) {
        guard exitStatus == nil else { return }
        exitStatus = status
        Self.census.add(processes: -1)
        process?.terminationHandler = nil
        if outputs.allSatisfy({ !$0.isOpen }) {
            finish()
            return
        }
        // What it wrote last may still be in the pipes, or something it
        // started may hold them open: waited for a moment, not for that.
        queue.asyncAfter(wallDeadline: .now() + runner.drainGrace) { [weak self] in
            self?.finish()
        }
    }

    /// The command has exited and its output is in, or no longer waited
    /// for: the caller gets it, and the run lets go of everything.
    private func finish() {
        guard exitStatus != nil, !finished else { return }
        finished = true
        for output in outputs where output.isOpen {
            drain(output)
            close(output)
        }
        answer()
        process = nil
        keepAlive = nil
    }

    private func deadlinePassed() {
        guard !answered, exitStatus == nil else { return }
        interruption = .timedOut(timeout)
        answer()
        stop()
    }

    private func cancelNow() {
        cancelRequested = true
        // Not started yet: `launch` sees the cancel and starts nothing.
        guard continuation != nil, !answered else { return }
        interruption = .cancelled
        answer()
        stop()
    }

    /// Resumes the caller, once: with the output so far and how the command
    /// ended.
    private func answer() {
        guard !answered, let continuation else { return }
        answered = true
        self.continuation = nil
        Self.census.add(commands: -1)
        let result = RemoteCommandResult(
            stdout: outputs.first?.text ?? "",
            stderr: outputs.count > 1 ? outputs[1].text : "",
            exitCode: interruption == nil ? (exitStatus ?? -1) : -1,
            interruption: interruption
        )
        continuation.resume(returning: result)
    }

    /// Stops a command that is still running: SIGTERM to it and its process
    /// group, SIGKILL `terminateGrace` later. One that is not gone
    /// `killGrace` after that is beyond any signal; its pipes are let go,
    /// and its exit is still watched for.
    private func stop() {
        guard !stopping, exitStatus == nil, process != nil else { return }
        stopping = true
        send(SIGTERM)
        queue.asyncAfter(wallDeadline: .now() + runner.terminateGrace) { [weak self] in
            guard let self, self.exitStatus == nil else { return }
            Self.log.notice("a remote command ignored SIGTERM; sending SIGKILL")
            self.send(SIGKILL)
            self.queue.asyncAfter(wallDeadline: .now() + self.runner.killGrace) { [weak self] in
                guard let self, self.exitStatus == nil, let process = self.process else { return }
                if !process.isRunning {
                    // Gone, though its exit was never reported.
                    self.processExited(process.terminationStatus)
                    return
                }
                Self.log.fault("a remote command survived SIGKILL; its output is no longer read")
                for output in self.outputs where output.isOpen {
                    self.close(output)
                }
            }
        }
    }

    private func send(_ signal: Int32) {
        // Not to a process already reaped: its pid may be another's by now.
        guard exitStatus == nil, let process, process.isRunning else { return }
        let pid = process.processIdentifier
        guard pid > 0 else { return }
        // Process starts every child as the leader of a process group of
        // its own, so this reaches what the command started too; and a
        // group of any other id is never this app's.
        killpg(pid, signal)
        kill(pid, signal)
    }
}
