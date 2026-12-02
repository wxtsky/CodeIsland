import Foundation
import os.log

@MainActor
final class SSHForwarder {
    enum Status: Equatable {
        case disconnected
        case connecting
        case connected
        case failed(String)
    }

    private(set) var status: Status = .disconnected {
        didSet {
            guard oldValue != status else { return }
            onStatusChange?(status)
        }
    }

    var onStatusChange: ((Status) -> Void)?

    nonisolated private static let log = Logger(subsystem: "com.codeisland", category: "SSHForwarder")

    private let ssh: RemoteSSH
    /// How long the cleanup before a tunnel may take: its ConnectTimeout
    /// bounds only reaching the host, not a link that dies after that.
    private let cleanupTimeout: TimeInterval
    /// How long a tunnel that is told to stop gets before SIGKILL.
    private let terminateGrace: TimeInterval
    private var process: Process?
    private var stderrPipe: Pipe?
    private var generation: UInt64 = 0
    /// The cleanup in flight before the tunnel starts: a disconnect or a
    /// newer connect stops it, and its ssh with it.
    private var cleanup: Task<Void, Never>?

    init(ssh: RemoteSSH = .system, cleanupTimeout: TimeInterval = 15, terminateGrace: TimeInterval = 3) {
        self.ssh = ssh
        self.cleanupTimeout = cleanupTimeout
        self.terminateGrace = terminateGrace
    }

    func connect(host: RemoteHost, localSocketPath: String, remoteSocketPath: String) {
        disconnect()

        let target = host.sshTarget
        guard !target.isEmpty, host.unsafeSSHField == nil else {
            status = .failed("invalid host")
            return
        }

        generation &+= 1
        let currentGeneration = generation
        status = .connecting

        // Remove any stale remote socket left over from a previous tunnel before
        // opening this one. macOS system SSH (LibreSSL) does not honour
        // StreamLocalBindUnlink=yes for -R forwarding, so a leftover socket causes
        // "remote port forwarding failed" on reconnect (#206). The cleanup is its
        // own short-lived ssh, run without holding any thread
        // (`RemoteCommandRunner`) and stopped at `cleanupTimeout`: it used to be
        // waited for with no limit, and a link that died after ssh had reached
        // the host left the host connecting for good (#394). The tunnel starts
        // once the cleanup has ended, however it ended, so the -R bind never
        // races the leftover socket.
        let cleanupArguments = Self.cleanupArguments(host: host, remoteSocketPath: remoteSocketPath)
        let cleanupEnvironment = Self.environment(for: host)
        let ssh = self.ssh
        let cleanupTimeout = self.cleanupTimeout
        cleanup = Task { [weak self] in
            let clock = ContinuousClock()
            let started = clock.now
            let result = await ssh.runner.run(
                ssh.executable,
                arguments: cleanupArguments,
                environment: cleanupEnvironment,
                timeout: cleanupTimeout
            )
            let ms = Int((started.duration(to: clock.now) / .milliseconds(1)).rounded())
            switch result.interruption {
            case .cancelled:
                // A disconnect or a newer connect took over.
                return
            case .timedOut:
                Self.log.error("remote \(host.id, privacy: .public) stale socket cleanup: no answer within \(RemoteInstaller.seconds(cleanupTimeout), privacy: .public) s, stopped")
            case .launchFailed:
                Self.log.error("remote \(host.id, privacy: .public) stale socket cleanup: ssh could not start")
            case nil:
                Self.log.notice("remote \(host.id, privacy: .public) stale socket cleanup: exit \(result.exitCode) after \(ms) ms")
            }
            // A newer connect()/disconnect() may have superseded this attempt
            // while the cleanup was in flight — bail if so.
            guard let self, !Task.isCancelled, self.generation == currentGeneration else { return }
            self.cleanup = nil
            guard case .connecting = self.status else { return }
            self.startTunnel(
                host: host,
                localSocketPath: localSocketPath,
                remoteSocketPath: remoteSocketPath,
                generation: currentGeneration
            )
        }
    }

    /// Launch the long-lived `ssh -N -R` tunnel process. Always invoked on the main
    /// actor, once the cleanup of any leftover remote socket has ended.
    private func startTunnel(host: RemoteHost, localSocketPath: String, remoteSocketPath: String, generation currentGeneration: UInt64) {
        let process = Process()
        process.executableURL = ssh.executable
        process.arguments = Self.tunnelArguments(host: host, localSocketPath: localSocketPath, remoteSocketPath: remoteSocketPath)
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        process.environment = Self.environment(for: host)

        let stderr = Pipe()
        process.standardError = stderr
        stderrPipe = stderr

        process.terminationHandler = { [weak self] proc in
            DispatchQueue.main.async {
                guard let self else { return }
                guard self.generation == currentGeneration else { return }
                // Release the stderr pipe/handler the moment the child exits. If we leave the
                // readabilityHandler registered, the closed FD keeps getting poked and the
                // handler is invoked in a tight loop, pinning CPU at 100% when ssh disconnects.
                self.stderrPipe?.fileHandleForReading.readabilityHandler = nil
                self.stderrPipe = nil
                self.process = nil
                if case .disconnected = self.status { return }
                let code = proc.terminationStatus
                Self.log.notice("remote \(host.id, privacy: .public) tunnel: ssh exited (\(code))")
                self.status = .failed("ssh exited (\(code))")
            }
        }

        do {
            try process.run()
            self.process = process
            startStderrMonitor(stderr, generation: currentGeneration)

            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self, weak process] in
                guard let self else { return }
                guard self.generation == currentGeneration else { return }
                guard let process else { return }
                if process.isRunning {
                    self.status = .connected
                } else if case .connecting = self.status {
                    self.status = .failed("ssh exited (\(process.terminationStatus))")
                }
            }
        } catch {
            self.process = nil
            self.stderrPipe = nil
            status = .failed("ssh launch failed")
        }
    }

    func disconnect() {
        // The cleanup before a tunnel, if it is still running, and its ssh.
        cleanup?.cancel()
        cleanup = nil
        stderrPipe?.fileHandleForReading.readabilityHandler = nil
        stderrPipe = nil

        if let process {
            status = .disconnected
            if process.isRunning {
                Self.stop(process, grace: terminateGrace)
            }
        } else {
            status = .disconnected
        }
        self.process = nil
    }

    /// Stops a tunnel: SIGTERM, then SIGKILL `grace` later if it is still
    /// there — to ssh and to what it started (its process group: a
    /// ProxyCommand, a ProxyJump's ssh). A tunnel left running would keep
    /// the host's socket there bound to a forward nobody reads.
    nonisolated private static func stop(_ process: Process, grace: TimeInterval) {
        let pid = process.processIdentifier
        guard pid > 0 else { return }
        // Process starts every child as the leader of a process group of
        // its own; a group of any other id is never this app's.
        killpg(pid, SIGTERM)
        process.terminate()
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + grace) {
            // Not once it has exited: its pid may be another's by now.
            guard process.isRunning else { return }
            log.notice("a tunnel ignored SIGTERM; sending SIGKILL")
            killpg(pid, SIGKILL)
            kill(pid, SIGKILL)
        }
    }

    /// Build SSH arguments that remove a stale remote socket file (#206):
    /// macOS system SSH (`/usr/bin/ssh`, LibreSSL build) ignores
    /// `StreamLocalBindUnlink=yes` for `-R` (remote) forwarding, so a socket
    /// a dropped tunnel left behind makes the reconnect fail with "remote
    /// port forwarding failed for listen path …". A quick `rm -f` over its
    /// own short-lived ssh sidesteps it.
    static func cleanupArguments(host: RemoteHost, remoteSocketPath: String) -> [String] {
        var args: [String] = [
            "-o", "BatchMode=yes",
            "-o", "ConnectTimeout=5",
        ] + RemoteInstaller.noMultiplexing + RemoteInstaller.noForwarding
        if let port = host.port {
            args += ["-p", String(port)]
        }
        let trimmedIdentity = host.identityFile.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedIdentity.isEmpty {
            args += ["-i", trimmedIdentity]
        }
        // `--` ends ssh's options: the host is never read as one. The path
        // is one word for the remote shell, and never an option of rm's.
        args += ["--", host.sshTarget, "rm", "-f", "--", RemoteInstaller.shellWord(remoteSocketPath)]
        return args
    }

    /// The long-lived tunnel's arguments: the host's `remoteSocketPath`
    /// forwarded to `localSocketPath`, which must be the socket the island
    /// bound for this host (``RemoteHookSockets``) — never the main one.
    ///
    /// The socket on the host is to be the SSH user's alone: another user
    /// there could otherwise send events, and hold requests, in this host's
    /// name. `remoteSocketPath` is in a folder only that user can enter,
    /// made and checked before the tunnel starts
    /// (``RemoteInstaller/prepareRemoteSocketPath(host:)``), so the socket's
    /// own mode does not matter — sshd makes it with its own
    /// `StreamLocalBindMask` anyway: the forward request carries a path and no
    /// mode, so the mask here only says what the host asked for. A host whose
    /// agents run as other users (``RemoteHost/agentsRunAsOtherUsers``) asks
    /// for one every user can reach: the check that follows each connect
    /// gives it that mode on the host, or closes the tunnel.
    static func tunnelArguments(host: RemoteHost, localSocketPath: String, remoteSocketPath: String) -> [String] {
        var args: [String] = [
            "-N",
            "-T",
            "-o", "BatchMode=yes",
            "-o", "ExitOnForwardFailure=yes",
            "-o", "ServerAliveInterval=15",
            "-o", "ServerAliveCountMax=2",
            "-o", "StreamLocalBindUnlink=yes",
            "-o", "StreamLocalBindMask=\(host.agentsRunAsOtherUsers ? "0000" : "0177")",
            // Never reuse or spawn a multiplexing master connection (#190): a shared
            // ControlMaster makes `ssh -N` hand the forward to the master and exit 0
            // immediately, which we'd misread as a failed tunnel. Force a dedicated
            // connection that stays alive for the lifetime of this forwarder.
            "-o", "ControlMaster=no",
            "-o", "ControlPath=none",
        ]

        if let port = host.port {
            args += ["-p", String(port)]
        }

        let trimmedIdentity = host.identityFile.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedIdentity.isEmpty {
            args += ["-i", trimmedIdentity]
        }

        args += ["-R", "\(remoteSocketPath):\(localSocketPath)"]
        // `--` ends ssh's options: the host is never read as one.
        args += ["--", host.sshTarget]
        return args
    }

    /// Merge the host-specific SSH_AUTH_SOCK (if any) into the spawn environment so
    /// agents fronted by a password manager (1Password, Bitwarden, etc.) can sign
    /// the handshake even when the GUI app didn't inherit the env var from a shell.
    /// See issue #81.
    nonisolated static func environment(
        for host: RemoteHost,
        base: [String: String] = ProcessInfo.processInfo.environment
    ) -> [String: String] {
        var env = base
        let trimmed = host.authSocket.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty {
            let expanded = (trimmed as NSString).expandingTildeInPath
            env["SSH_AUTH_SOCK"] = expanded
        }
        return env
    }

    private func startStderrMonitor(_ pipe: Pipe, generation: UInt64) {
        let handle = pipe.fileHandleForReading
        handle.readabilityHandler = { [weak self] fileHandle in
            let data = fileHandle.availableData
            guard !data.isEmpty else {
                // EOF — ssh closed stderr (it exited). Self-unhook so the dispatch
                // source can't re-invoke this handler in a tight loop (100% CPU) if
                // the terminationHandler cleanup is skipped, e.g. because self was
                // already released or the generation moved on. Same bug class as #278.
                fileHandle.readabilityHandler = nil
                return
            }
            guard let text = String(data: data, encoding: .utf8) else { return }
            let message = text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !message.isEmpty else { return }

            DispatchQueue.main.async {
                guard let self else { return }
                guard self.generation == generation else { return }
                if case .connecting = self.status {
                    self.status = .failed(message)
                }
            }
        }
    }
}
