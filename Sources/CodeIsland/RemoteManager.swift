import AppKit
import CodeIslandCore
import Foundation
import Network
import os.log

/// The ssh tunnel behind one remote host: `SSHForwarder`, or a stand-in in tests.
@MainActor
protocol RemoteTunnel: AnyObject {
    var onStatusChange: ((SSHForwarder.Status) -> Void)? { get set }
    func connect(host: RemoteHost, localSocketPath: String, remoteSocketPath: String)
    func disconnect()
}

extension SSHForwarder: RemoteTunnel {}

@MainActor
final class RemoteManager: ObservableObject {
    static let shared = RemoteManager()
    private static let log = Logger(subsystem: "com.codeisland", category: "RemoteManager")

    @Published private(set) var hosts: [RemoteHost] = []
    @Published private(set) var connectionStatus: [String: SSHForwarder.Status] = [:]
    @Published private(set) var installRunning: [String: Bool] = [:]
    @Published private(set) var lastMessage: [String: String] = [:]

    var onDisconnect: ((String) -> Void)?

    /// Where each host's hooks arrive on this Mac: a socket of the host's
    /// own, bound before its tunnel starts (``RemoteHookSockets``). The app
    /// sets it before ``startup()``; without it no host connects, for a
    /// forward may end only at a socket the island bound for its host.
    var hookSockets: (any RemoteHookSocketProviding)?

    private var forwarders: [String: any RemoteTunnel] = [:]
    // Per-user remote socket path resolved at connect time (#193). Keyed by host id;
    // reused by installHooks so the SSH -R forward and the remote hooks agree.
    private var remoteSocketPaths: [String: String] = [:]
    private let defaults: UserDefaults
    private let hostsKey = "remoteHosts"

    // Auto-reconnect (#92): when an ssh tunnel drops without the user asking for
    // it (laptop sleep / network blip / server bounce), retry with backoff
    // instead of leaving the host silently disconnected. Waking up and the
    // network coming back restart hosts that are still down (#375). Published
    // so Settings can tell a failed host that is still trying.
    @Published private var reconnectPolicy: RemoteReconnectPolicy
    private var reconnectTasks: [String: Task<Void, Never>] = [:]
    private var recoveryTask: Task<Void, Never>?
    private var workspaceObservers: [NSObjectProtocol] = []
    private var pathMonitor: NWPathMonitor?
    private var hasStarted = false

    /// One connect of one host, and what it set going: the check of the
    /// folder for the island's socket on the host before ssh starts, then
    /// the install once the tunnel is up. A Disconnect, a newer connect
    /// (Reinstall, a retry, a recovery), the connect failing, the host's
    /// removal and quitting end it, and with it the ssh those still have
    /// running (#394). A task that outlived its connect could only report
    /// on a tunnel that is gone, or keep the host connecting or installing
    /// with nothing behind it.
    private struct Connection {
        /// The connect's own: a report from an older one is old news.
        let token: UInt64
        var probe: Task<Void, Never>?
        var install: Task<Void, Never>?
        /// Stops the connect if it is still not up after `connectTimeout`.
        var deadline: Task<Void, Never>?
    }
    private var connections: [String: Connection] = [:]
    private var lastConnectToken: UInt64 = 0

    private let now: () -> Date
    private let makeTunnel: @MainActor () -> any RemoteTunnel
    private let probeSocketPath: (RemoteHost) async -> Result<String, RemoteSocketCheckFailure>
    private let installRemoteHooks: (RemoteHost, String) async -> RemoteInstallResult

    /// Everything after `reconnectPolicy` reaches ssh, the clock or the
    /// hosts' sockets; tests pass stand-ins.
    init(
        defaults: UserDefaults = .standard,
        reconnectPolicy: RemoteReconnectPolicy = RemoteReconnectPolicy(),
        hookSockets: (any RemoteHookSocketProviding)? = nil,
        now: @escaping () -> Date = Date.init,
        makeTunnel: @escaping @MainActor () -> any RemoteTunnel = { SSHForwarder() },
        probeSocketPath: @escaping (RemoteHost) async -> Result<String, RemoteSocketCheckFailure> = {
            await RemoteInstaller.prepareRemoteSocketPath(host: $0)
        },
        installRemoteHooks: @escaping (RemoteHost, String) async -> RemoteInstallResult = {
            await RemoteInstaller.installAll(host: $0, remoteSocketPath: $1)
        }
    ) {
        self.defaults = defaults
        self.reconnectPolicy = reconnectPolicy
        self.hookSockets = hookSockets
        self.now = now
        self.makeTunnel = makeTunnel
        self.probeSocketPath = probeSocketPath
        self.installRemoteHooks = installRemoteHooks
        load()
    }

    func startup() {
        hasStarted = true
        // Before any host binds one: sockets a crash left behind.
        hookSockets?.removeStale()
        updateRecoveryTriggers()
        for host in hosts where host.autoConnect {
            connect(id: host.id)
        }
    }

    func shutdown() {
        hasStarted = false
        stopRecoveryTriggers()
        for host in hosts {
            disconnect(id: host.id)
        }
        hookSockets?.closeAll()
    }

    func addHost(_ host: RemoteHost) {
        hosts.append(host)
        save()
        updateRecoveryTriggers()
    }

    func updateHost(_ host: RemoteHost) {
        guard let index = hosts.firstIndex(where: { $0.id == host.id }) else { return }
        let previous = hosts[index]
        let wasConnected = (connectionStatus[host.id] == .connected)
        hosts[index] = host
        save()
        // The host's socket stamps its requests with its name.
        if previous.name != host.name {
            hookSockets?.rename(hostId: host.id, to: host.name)
        }
        // Only bounce the tunnel when a field the SSH connection depends on
        // changed. Local-only fields (name, cwdFilter — filtering happens in
        // HookServer, #240) must not interrupt live sessions. Who may use the
        // socket on the host is set by the tunnel and the hooks installed
        // after it connects.
        let connectionChanged = previous.host != host.host
            || previous.user != host.user
            || previous.port != host.port
            || previous.identityFile != host.identityFile
            || previous.authSocket != host.authSocket
            || previous.agentsRunAsOtherUsers != host.agentsRunAsOtherUsers
        if wasConnected && connectionChanged {
            reconnect(id: host.id)
        }
    }

    func removeHost(id: String) {
        disconnect(id: id)
        reconnectPolicy.forget(id)
        hosts.removeAll { $0.id == id }
        connectionStatus[id] = .disconnected
        installRunning[id] = false
        lastMessage[id] = nil
        save()
        updateRecoveryTriggers()
    }

    func reconnect(id: String) {
        disconnect(id: id)
        connect(id: id)
    }

    func connect(id: String) {
        // User-initiated connect (or autoConnect at startup): the host is wanted
        // from now on. Drops any pending retry and starts with a fresh backoff.
        apply(reconnectPolicy.userConnected(id), to: id)
    }

    /// Whether the user still wants this host connected. A failed host then
    /// keeps coming back on its own (retries, wake, network) until Disconnect.
    func wantsConnection(id: String) -> Bool {
        reconnectPolicy.wantsConnection(id)
    }

    /// Where the host stands in the reconnect cycle.
    func reconnectPhase(id: String) -> RemoteReconnectPolicy.Phase {
        reconnectPolicy.phase(of: id)
    }

    private func connectInternal(id: String) {
        guard let host = hosts.first(where: { $0.id == id }) else {
            reconnectPolicy.forget(id)
            return
        }
        // A host without an id would get a socket that names no host: its
        // hooks' requests would pass for this Mac's.
        guard !HookOrigin.isBlankHostId(host.id) else {
            reconnectPolicy.connectAborted(id)
            let message = L10n.shared["remote_host_id_blank"]
            connectionStatus[id] = .failed(message)
            lastMessage[id] = message
            return
        }
        guard !host.sshTarget.isEmpty else {
            reconnectPolicy.connectAborted(id)
            connectionStatus[id] = .failed("invalid host")
            lastMessage[id] = "invalid host"
            return
        }
        // A field ssh would read as an option of its own never reaches it.
        if let field = host.unsafeSSHField {
            reconnectPolicy.connectAborted(id)
            let message = String(format: L10n.shared["remote_ssh_field_unsafe"], field)
            connectionStatus[id] = .failed(message)
            lastMessage[id] = message
            return
        }

        // The host's hooks arrive on a socket bound for it now, which names
        // the host to everything they reach (HookOrigin); its tunnel ends
        // there and nowhere else. Without one, nothing is forwarded.
        let opened = hookSockets?.open(for: host)
            ?? .failure(.cannotListen(path: RemoteHookSockets.defaultFolders().directory))
        let localSocketPath: String
        switch opened {
        case .success(let path):
            localSocketPath = path
        case .failure(let failure):
            failWithoutSocket(host, failure)
            return
        }

        let forwarder = forwarders[id] ?? makeTunnel()
        forwarders[id] = forwarder
        forwarder.onStatusChange = { [weak self, weak forwarder] status in
            Task { @MainActor in
                // Late news from a tunnel that Disconnect already dropped (its
                // own .disconnected included) must not overwrite what replaced it.
                guard let self, let forwarder, self.forwarders[host.id] === forwarder else { return }
                self.handleStatusChange(status, for: host)
            }
        }

        // An older connect of the host still running ends here: its probe or
        // its install stops, and the ssh it is waiting on.
        endConnection(id)
        lastConnectToken &+= 1
        let token = lastConnectToken
        connections[id] = Connection(token: token)
        connectionStatus[id] = .connecting
        lastMessage[id] = host.displayAddress

        // Whatever holds it up — the probe, the cleanup before the tunnel,
        // ssh starting — the connect ends: up, failed, or stopped here.
        let limit = reconnectPolicy.config.connectTimeout
        connections[id]?.deadline = Task {
            try? await Task.sleep(for: .seconds(limit))
            guard !Task.isCancelled, self.connections[id]?.token == token else { return }
            self.connectTimedOut(host, after: limit)
        }

        connections[id]?.probe = Task {
            // The folder the island's socket goes in on the host, made and
            // checked before anything is forwarded there.
            let prepared = await probeSocketPath(host)
            // The probe takes seconds. A Disconnect meanwhile must not be
            // followed by a tunnel nothing can stop any more, and of two
            // overlapping connects only the newer one starts ssh.
            // Still this connect's, so the socket it bound is still the
            // host's: a Disconnect closes it, a newer connect binds anew.
            guard !Task.isCancelled, self.connections[id]?.token == token,
                  self.forwarders[id] === forwarder else { return }
            self.connections[id]?.probe = nil
            switch prepared {
            case .success(let remoteSocketPath):
                self.remoteSocketPaths[host.id] = remoteSocketPath
                forwarder.connect(host: host, localSocketPath: localSocketPath, remoteSocketPath: remoteSocketPath)
            case .failure(let failure):
                self.failRemoteSocket(host, failure)
            }
        }
    }

    /// Ends the host's connect: its probe and its install stop, and with
    /// them the ssh they have running.
    private func endConnection(_ id: String) {
        guard let connection = connections.removeValue(forKey: id) else { return }
        connection.probe?.cancel()
        connection.install?.cancel()
        connection.deadline?.cancel()
        installRunning[id] = false
    }

    /// The connect is still not up after `limit`: it is stopped, and the
    /// host fails as a tunnel that failed does, so the reconnect policy
    /// brings it back — instead of "Connecting…" with nothing behind it,
    /// which no wake or network change would have retried (#394).
    private func connectTimedOut(_ host: RemoteHost, after limit: TimeInterval) {
        // Up or failed already, it would have no deadline: the status shown
        // can read "disconnected" for a moment while a reused tunnel resets.
        guard reconnectPolicy.phase(of: host.id) == .connecting else { return }
        Self.log.error("remote \(host.id, privacy: .public) still connecting after \(RemoteInstaller.seconds(limit), privacy: .public) s: stopped")
        let seconds = Int(limit.rounded(.up))
        failConnect(host, message: String(format: L10n.shared["remote_connect_timed_out"], seconds))
    }

    /// The island's socket on the host is not one only the SSH user can
    /// reach, or could not be checked: nothing is forwarded there, and a
    /// tunnel already up is stopped. The host fails with the reason and is
    /// retried as a tunnel that failed is.
    private func failRemoteSocket(_ host: RemoteHost, _ failure: RemoteSocketCheckFailure) {
        Self.log.error("remote \(host.id, privacy: .public) socket on the host: \(String(describing: failure), privacy: .public)")
        failConnect(host, message: failure.message(L10n.shared))
    }

    /// Ends the host's connect, stops its tunnel and closes its socket on
    /// this Mac; the host fails with `message` and is retried as a tunnel
    /// that failed is.
    private func failConnect(_ host: RemoteHost, message: String) {
        endConnection(host.id)
        forwarders[host.id]?.disconnect()
        forwarders[host.id] = nil
        hookSockets?.close(hostId: host.id)
        remoteSocketPaths[host.id] = nil
        handleStatusChange(.failed(message), for: host)
    }

    /// The host could not have a socket of its own: it does not connect,
    /// and says why. A tunnel it still had is stopped — it led to a socket
    /// that is gone. Tried again on a wake, the network coming back, or
    /// Connect.
    private func failWithoutSocket(_ host: RemoteHost, _ failure: RemoteHookSocketFailure) {
        let message = failure.message(L10n.shared)
        Self.log.error("remote \(host.id, privacy: .public) has no socket: \(String(describing: failure), privacy: .public)")
        reconnectPolicy.connectAborted(host.id)
        endConnection(host.id)
        forwarders[host.id]?.disconnect()
        forwarders[host.id] = nil
        connectionStatus[host.id] = .failed(message)
        lastMessage[host.id] = message
        installRunning[host.id] = false
        onDisconnect?(host.id)
    }

    func disconnect(id: String) {
        cancelScheduledReconnect(id: id)
        // An explicit Disconnect: no retry, wake or network change brings the
        // host back until the user connects again.
        reconnectPolicy.userDisconnected(id)
        endConnection(id)
        forwarders[id]?.disconnect()
        forwarders[id] = nil
        hookSockets?.close(hostId: id)
        remoteSocketPaths[id] = nil
        connectionStatus[id] = .disconnected
        installRunning[id] = false
        onDisconnect?(id)
    }

    private func handleStatusChange(_ status: SSHForwarder.Status, for host: RemoteHost) {
        connectionStatus[host.id] = status

        switch status {
        case .connected:
            endDeadline(host.id)
            reconnectPolicy.tunnelConnected(host.id, now: now())
            cancelScheduledReconnect(id: host.id)
            startInstall(for: host)
        case .failed(let message):
            endDeadline(host.id)
            // The tunnel the install was for is gone; the retry installs anew.
            stopInstall(host.id)
            lastMessage[host.id] = message
            onDisconnect?(host.id)
            // Only Auto-connect hosts retry on a timer, so a typo in a manual
            // host isn't retried over and over (#92).
            let autoRetry = hosts.first(where: { $0.id == host.id })?.autoConnect ?? false
            let step = reconnectPolicy.tunnelFailed(host.id, autoRetry: autoRetry, now: now())
            Self.log.notice("remote \(host.id, privacy: .public) failed (\(message)): \(String(describing: step), privacy: .public)")
            apply(step, to: host.id)
        case .disconnected:
            // User-initiated disconnects go through disconnect(id:), which
            // drops the tunnel before its report arrives; this is the tunnel
            // resetting itself at the start of a retry.
            stopInstall(host.id)
            onDisconnect?(host.id)
        case .connecting:
            break
        }
    }

    // MARK: - Retries

    /// Carries out what the reconnect policy decided for one host.
    private func apply(_ step: RemoteReconnectPolicy.Step, to id: String) {
        let l10n = L10n.shared
        switch step {
        case .none:
            break
        case .connect:
            cancelScheduledReconnect(id: id)
            connectInternal(id: id)
        case .retry(let delay, let attempt):
            lastMessage[id] = String(format: l10n["remote_retry_in"], Int(delay), attempt, reconnectPolicy.config.fastAttempts)
            scheduleRetry(id: id, after: delay)
        case .retrySlowly(let delay, let failures):
            lastMessage[id] = String(format: l10n["remote_retry_slow"], failures, max(1, Int(delay / 60)))
            scheduleRetry(id: id, after: delay)
        case .waitForNetwork(let recheck):
            lastMessage[id] = l10n["remote_waiting_network"]
            scheduleRetry(id: id, after: recheck)
        }
    }

    private func scheduleRetry(id: String, after delay: TimeInterval) {
        cancelScheduledReconnect(id: id)
        reconnectTasks[id] = Task { [weak self] in
            try? await Task.sleep(for: .seconds(delay))
            // Cancelled and checked on the main actor, so a timer that was
            // replaced or cancelled never gets past this line.
            guard !Task.isCancelled, let self else { return }
            self.reconnectTasks[id] = nil
            self.apply(self.reconnectPolicy.retryDue(id), to: id)
        }
    }

    private func cancelScheduledReconnect(id: String) {
        reconnectTasks[id]?.cancel()
        reconnectTasks[id] = nil
    }

    // MARK: - Wake and network recovery (#375)

    /// Only run `NWPathMonitor` and wake observers while started AND at least
    /// one remote host is configured — zero Network.framework overhead otherwise.
    private func updateRecoveryTriggers() {
        if hasStarted && !hosts.isEmpty {
            startRecoveryTriggers()
        } else {
            stopRecoveryTriggers()
        }
    }

    /// Watches for the Mac waking up and the network coming back. Idempotent.
    private func startRecoveryTriggers() {
        guard workspaceObservers.isEmpty && pathMonitor == nil else { return }
        let center = NSWorkspace.shared.notificationCenter
        // screensDidWake too: after a dark wake (Power Nap) the system is
        // already up when the lid opens, so the displays coming on may be the
        // only wake an app sees.
        for name in [NSWorkspace.didWakeNotification, NSWorkspace.screensDidWakeNotification] {
            workspaceObservers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.systemDidWake() }
            })
        }
        let monitor = NWPathMonitor()
        monitor.pathUpdateHandler = { [weak self] path in
            let satisfied = path.status == .satisfied
            MainActor.assumeIsolated { self?.networkPathChanged(satisfied: satisfied) }
        }
        monitor.start(queue: .main)
        pathMonitor = monitor
    }

    private func stopRecoveryTriggers() {
        recoveryTask?.cancel()
        recoveryTask = nil
        if let monitor = pathMonitor {
            monitor.cancel()
            pathMonitor = nil
        }
        if !workspaceObservers.isEmpty {
            let center = NSWorkspace.shared.notificationCenter
            for observer in workspaceObservers {
                center.removeObserver(observer)
            }
            workspaceObservers.removeAll()
        }
    }

    /// The Mac (or its displays) woke up: every wanted host gets a fresh
    /// backoff, and those still down reconnect once the network has settled.
    func systemDidWake() {
        reconnectPolicy.systemWoke()
        Self.log.notice("wake: recovering remote hosts")
        scheduleRecovery(after: reconnectPolicy.config.wakeSettle)
    }

    /// A report from the network path monitor.
    func networkPathChanged(satisfied: Bool) {
        let previous = reconnectPolicy.networkSatisfied
        let cameBack = reconnectPolicy.networkChanged(satisfied: satisfied)
        if previous != satisfied {
            Self.log.notice("network \(satisfied ? "up" : "down", privacy: .public)")
        }
        if cameBack {
            scheduleRecovery(after: reconnectPolicy.config.networkSettle)
        }
    }

    /// One recovery pass after `delay`. Another wake or network event in the
    /// meantime restarts the wait, so a burst of them makes a single pass.
    private func scheduleRecovery(after delay: TimeInterval) {
        recoveryTask?.cancel()
        recoveryTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(delay))
            guard !Task.isCancelled, let self else { return }
            self.recoveryTask = nil
            for (id, step) in self.reconnectPolicy.recover() {
                Self.log.notice("remote \(id, privacy: .public) recovery: \(String(describing: step), privacy: .public)")
                self.apply(step, to: id)
            }
        }
    }

    /// Installs the hooks over the tunnel this connect has just brought up.
    /// The host shows as installing for as long as this task runs, and no
    /// longer: the connect's end stops it, and so does its tunnel going.
    private func startInstall(for host: RemoteHost) {
        // Only where this connect prepared the folder for the socket.
        guard let token = connections[host.id]?.token,
              let remoteSocketPath = remoteSocketPaths[host.id] else { return }
        let tunnel = forwarders[host.id]
        connections[host.id]?.install?.cancel()
        installRunning[host.id] = true
        connections[host.id]?.install = Task {
            let result = await installRemoteHooks(host, remoteSocketPath)
            // Stopped (its connect ended, or its tunnel went) or replaced:
            // what it found is not this connect's news.
            guard !Task.isCancelled, self.connections[host.id]?.token == token else { return }
            self.installFinished(result, for: host, tunnel: tunnel)
        }
    }

    /// The connect is up, or has failed: it needs no deadline any more.
    private func endDeadline(_ id: String) {
        connections[id]?.deadline?.cancel()
        connections[id]?.deadline = nil
    }

    private func stopInstall(_ id: String) {
        connections[id]?.install?.cancel()
        connections[id]?.install = nil
        installRunning[id] = false
    }

    private func installFinished(_ result: RemoteInstallResult, for host: RemoteHost, tunnel: (any RemoteTunnel)?) {
        connections[host.id]?.install = nil
        installRunning[host.id] = false
        if let problem = result.socketProblem {
            // The tunnel leads to a socket nobody vouched for: it goes —
            // unless it has failed on its own meanwhile (and is being
            // retried).
            guard let tunnel, forwarders[host.id] === tunnel,
                  connectionStatus[host.id] == .connected else { return }
            failRemoteSocket(host, problem)
            return
        }
        lastMessage[host.id] = result.message
        if !result.ok {
            connectionStatus[host.id] = .failed(result.message)
        }
    }

    private func load() {
        guard let data = defaults.data(forKey: hostsKey),
              let decoded = try? JSONDecoder().decode([RemoteHost].self, from: data) else {
            hosts = []
            return
        }
        hosts = decoded
    }

    private func save() {
        guard let data = try? JSONEncoder().encode(hosts) else { return }
        defaults.set(data, forKey: hostsKey)
    }
}
