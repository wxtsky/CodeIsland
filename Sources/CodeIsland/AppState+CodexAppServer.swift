import Foundation
import AppKit
import SwiftUI
import CodeIslandCore
import OSLog

private let codexAppServerLog = Logger(subsystem: "com.codeisland", category: "CodexDesktopQuestions")

enum CodexAppServerExitStrategy: Equatable {
    case reconnectPreservingSessions
    case stopAndRemoveSessions
}

extension AppState {
    /// Session ID prefix applied to Codex threads surfaced via the app-server.
    /// Desktop app-server, rollout fallback, and state-DB discovery all use this
    /// prefix; Codex CLI keeps the raw UUID so the two modes remain distinct.
    nonisolated static let codexAppSessionPrefix = "codexapp:"
    // Plain `let` constants — nonisolated so NSWorkspace notification
    // handlers on background queues can read them without Swift 6
    // Sendable warnings.
    nonisolated static let codexAppBundleId = "com.openai.codex"
    /// Where newer ChatGPT releases keep the Codex binary, relative to the
    /// app bundle; older ones shipped it as `Contents/Resources/codex`.
    nonisolated static let bundledCodexCLIRelativePath = "Contents/Resources/codex-cli/CodexCLI.app/Contents/MacOS/codex"

    // MARK: - Public lifecycle

    /// Start watching `com.openai.codex` in NSWorkspace and, whenever it's
    /// running, maintain a JSON-RPC client connected to `codex app-server`.
    /// Idempotent — safe to call multiple times.
    func startCodexAppServerWatcher() {
        if codexAppServerObservers != nil { return }

        var observers: [NSObjectProtocol] = []
        let center = NSWorkspace.shared.notificationCenter

        observers.append(center.addObserver(
            forName: NSWorkspace.didLaunchApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] note in
            guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
                  app.bundleIdentifier == AppState.codexAppBundleId else { return }
            Task { @MainActor in self?.startCodexAppServerClientIfPossible() }
        })

        observers.append(center.addObserver(
            forName: NSWorkspace.didTerminateApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] note in
            guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
                  app.bundleIdentifier == AppState.codexAppBundleId else { return }
            Task { @MainActor in self?.stopCodexAppServerClient() }
        })

        codexAppServerObservers = observers

        // Catch up with whatever state we booted into.
        if NSWorkspace.shared.runningApplications.contains(where: { $0.bundleIdentifier == AppState.codexAppBundleId }) {
            startCodexAppServerClientIfPossible()
        }
    }

    func stopCodexAppServerWatcher() {
        codexAppServerReconnectTask?.cancel()
        codexAppServerReconnectTask = nil
        codexAppServerReconnectAttempts = 0
        if let observers = codexAppServerObservers {
            let center = NSWorkspace.shared.notificationCenter
            for observer in observers { center.removeObserver(observer) }
            codexAppServerObservers = nil
        }
        stopCodexAppServerClient()
    }

    // MARK: - Client lifecycle

    private func startCodexAppServerClientIfPossible() {
        guard codexAppServerClient == nil else { return }
        let daemonPath = Self.codexDesktopDaemonSocketPath(
            environment: ProcessInfo.processInfo.environment, codexHome: ConfigInstaller.codexHome()
        )
        let executable = Self.codexAppServerExecutableURL()
        guard daemonPath != nil || executable != nil else {
            scheduleCodexAppServerReconnect()
            return
        }
        do {
            try connectCodexAppServer(executable: executable, daemonPath: daemonPath)
        } catch {
            scheduleCodexAppServerReconnect()
        }
    }

    private func connectCodexAppServer(executable: URL?, daemonPath: String?) throws {
        let client = CodexAppServerClient(
            executableURL: executable ?? URL(fileURLWithPath: CodexAppServerClient.defaultExecutablePath),
            daemonSocketPath: daemonPath
        )
        client.onMessage = { [weak self, weak client] message in
            // The client's default callback queue is the main queue. Dispatch
            // socket messages in order, including a pending request replay.
            MainActor.assumeIsolated {
                guard let self, let client, self.codexAppServerClient === client else { return }
                if self.codexDesktopQuestionSubscriptions?.admits(message) != false {
                    self.handleCodexAppServerMessage(message)
                }
            }
        }
        client.onExit = { [weak self, weak client] _ in
            Task { @MainActor in
                guard let self, let client,
                      self.codexAppServerClient === client else { return }
                self.handleCodexAppServerExit()
            }
        }

        do {
            try client.start()
            let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "dev"
            let initializeId = try client.initializeHandshake(
                clientName: "CodeIsland", clientVersion: version, experimentalAPI: daemonPath != nil
            )
            if daemonPath != nil {
                codexDesktopQuestionSubscriptions = CodexDesktopQuestionSubscriptions(client: client, initializeId: initializeId)
            }
        } catch {
            client.stop()
            throw error
        }
        codexAppServerClient = client
        codexAppServerConnectedAt = Date()
    }

    nonisolated static func codexDesktopDaemonSocketPath(environment: [String: String], codexHome: String) -> String? {
        guard environment["CODEX_APP_SERVER_USE_LOCAL_DAEMON"] == "1" else { return nil }
        return URL(fileURLWithPath: codexHome).appendingPathComponent("app-server-control/app-server-control.sock").path
    }

    nonisolated static func codexAppServerExitStrategy(
        hostRunning: Bool,
        watcherActive: Bool
    ) -> CodexAppServerExitStrategy {
        hostRunning && watcherActive
            ? .reconnectPreservingSessions
            : .stopAndRemoveSessions
    }

    private func handleCodexAppServerExit() {
        codexAppServerClient = nil
        codexDesktopQuestionSubscriptions = nil
        codexAppServerReconnectAttempts = Self.codexAppServerReconnectAttempts(
            after: codexAppServerReconnectAttempts,
            connectedFor: codexAppServerConnectedAt.map { Date().timeIntervalSince($0) } ?? 0
        )
        codexAppServerConnectedAt = nil
        let hostRunning = NSWorkspace.shared.runningApplications.contains {
            $0.bundleIdentifier == AppState.codexAppBundleId
        }
        switch Self.codexAppServerExitStrategy(
            hostRunning: hostRunning,
            watcherActive: codexAppServerObservers != nil
        ) {
        case .reconnectPreservingSessions:
            // Preserve state-backed cards, refresh immediately, and restore the
            // live JSON-RPC channel with capped exponential backoff.
            invalidateCodexAppServerQuestionsAfterDisconnect()
            discovery.requestCodexDesktopScan()
            scheduleCodexAppServerReconnect()
        case .stopAndRemoveSessions:
            codexAppServerReconnectTask?.cancel()
            codexAppServerReconnectTask = nil
            removeCodexAppServerSessions()
        }
    }

    /// A server->client request belongs to the exact client process that issued
    /// it and is not replayed onto a replacement connection. Remove only those
    /// dead-channel questions; hook-backed queues retain their continuations.
    func invalidateCodexAppServerQuestionsAfterDisconnect() {
        let affectedSessionIds = Set(questionQueue.compactMap { request in
            request.isCodexAppServer ? request.event.sessionId : nil
        })
        guard !affectedSessionIds.isEmpty else { return }
        questionQueue.removeAll { $0.isCodexAppServer }
        for sessionId in affectedSessionIds {
            guard sessions[sessionId]?.status == .waitingQuestion else { continue }
            sessions[sessionId]?.status = .processing
            sessions[sessionId]?.currentTool = nil
            sessions[sessionId]?.toolDescription = nil
        }
        showNextPending()
        refreshDerivedState()
    }

    private func scheduleCodexAppServerReconnect() {
        guard codexAppServerObservers != nil,
              codexAppServerReconnectTask == nil else { return }

        codexAppServerReconnectTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                guard let attempts = self?.codexAppServerReconnectAttempts else { return }
                try? await Task.sleep(nanoseconds: Self.codexAppServerReconnectDelay(afterAttempts: attempts))
                guard !Task.isCancelled, let self else { return }
                self.codexAppServerReconnectAttempts += 1
                guard self.codexAppServerObservers != nil else {
                    self.codexAppServerReconnectTask = nil
                    return
                }
                guard NSWorkspace.shared.runningApplications.contains(where: {
                    $0.bundleIdentifier == AppState.codexAppBundleId
                }) else {
                    self.codexAppServerReconnectTask = nil
                    self.removeCodexAppServerSessions()
                    return
                }

                self.startCodexAppServerClientIfPossible()
                if self.codexAppServerClient != nil {
                    self.codexAppServerReconnectTask = nil
                    return
                }
            }
        }
    }

    /// The wait before reconnect attempt `attempts + 1`: half a second,
    /// doubling to ten.
    nonisolated static func codexAppServerReconnectDelay(afterAttempts attempts: Int) -> UInt64 {
        let halfSecond: UInt64 = 500_000_000
        return min(halfSecond << UInt64(min(max(attempts, 0), 5)), 10_000_000_000)
    }

    /// A connection that lasted this long was a working one.
    nonisolated static let codexAppServerStableConnectionSeconds: TimeInterval = 30

    /// The attempts to count after a connection that lasted `connectedFor`.
    /// Only one that held starts the backoff over. Connecting looks like it
    /// worked at first (a spawned app-server starts, a daemon socket is
    /// there), so counting every connection as a success started the backoff
    /// over at half a second each time one then failed, for as long as Codex
    /// runs: a daemon that crashed and left its socket (refused, given up
    /// after five seconds), an upgrade it rejects, an app-server that exits
    /// on launch.
    nonisolated static func codexAppServerReconnectAttempts(after attempts: Int, connectedFor: TimeInterval) -> Int {
        connectedFor >= codexAppServerStableConnectionSeconds ? 0 : attempts
    }

    static func codexAppServerExecutableURL(
        runningBundleURLs: [URL] = NSWorkspace.shared.runningApplications.compactMap { app in
            app.bundleIdentifier == AppState.codexAppBundleId ? app.bundleURL : nil
        },
        fallbackPaths: [String] = [
            CodexAppServerClient.defaultExecutablePath,
            NSHomeDirectory() + "/Applications/Codex.app/Contents/Resources/codex",
            "/Applications/ChatGPT.app/" + AppState.bundledCodexCLIRelativePath,
            NSHomeDirectory() + "/Applications/ChatGPT.app/" + AppState.bundledCodexCLIRelativePath,
        ],
        fileManager: FileManager = .default
    ) -> URL? {
        var candidates: [URL] = []
        for bundleURL in runningBundleURLs {
            candidates.append(bundleURL.appendingPathComponent("Contents/Resources/codex"))
            candidates.append(bundleURL.appendingPathComponent(bundledCodexCLIRelativePath))
        }
        candidates.append(contentsOf: fallbackPaths.map { URL(fileURLWithPath: $0) })

        var seen = Set<String>()
        for candidate in candidates {
            let path = candidate.path
            guard seen.insert(path).inserted else { continue }
            if fileManager.isExecutableFile(atPath: path) {
                return candidate
            }
        }
        return nil
    }

    private func stopCodexAppServerClient() {
        codexAppServerReconnectTask?.cancel()
        codexAppServerReconnectTask = nil
        codexAppServerReconnectAttempts = 0
        codexAppServerConnectedAt = nil
        let client = codexAppServerClient
        codexAppServerClient = nil
        codexDesktopQuestionSubscriptions = nil
        client?.stop()
        removeCodexAppServerSessions()
    }

    private func removeCodexAppServerSessions() {
        let stale = sessions.keys.filter { $0.hasPrefix(AppState.codexAppSessionPrefix) }
        for id in stale {
            removeSession(id)
        }
    }

    // MARK: - Notification dispatch

    func handleCodexAppServerMessage(_ message: CodexJSONRPCMessage) {
        let params = message.raw["params"]?.asObject ?? [:]

        switch message.kind {
        case .notification(let method):
            switch method {
            case "thread/started":
                applyCodexThreadStartedNotification(params: params)
            case "thread/status/changed":
                applyCodexThreadStatusNotification(params: params)
            case "thread/closed":
                applyCodexThreadClosedNotification(params: params)
            case "serverRequest/resolved":
                applyCodexServerRequestResolvedNotification(params: params)
            default:
                break
            }
        case .request(let method, let id):
            // The Codex app-server surfaces plan-mode / free-form prompts as a
            // server->client *request* (not a notification). Hooks never see
            // these, so this is the only channel that carries the question text.
            switch method {
            case "item/tool/requestUserInput":
                applyCodexRequestUserInput(params: params, requestId: id)
            default:
                break
            }
        case .response, .error:
            break
        }
    }

    // MARK: - request_user_input (plan-mode / free-form questions)

    /// Handle a server->client `item/tool/requestUserInput` request by surfacing
    /// each question in CodeIsland's popup and wiring the answer back as a
    /// JSON-RPC response to `requestId`. See issue #209.
    private func applyCodexRequestUserInput(params: [String: AnyCodableLike], requestId: CodexRequestID) {
        guard let threadId = params["threadId"]?.asString else { return }
        let sessionId = AppState.codexAppSessionPrefix + threadId
        guard !questionQueue.contains(where: {
            $0.event.sessionId == sessionId && $0.codexRequestId == requestId
        }) else { return }

        guard case .array(let rawQuestions)? = params["questions"], !rawQuestions.isEmpty else { return }

        var askItems: [AskUserQuestionItem] = []
        var usedAnswerKeys = Set<String>()
        for entry in rawQuestions {
            guard let q = entry.asObject else { continue }
            let questionText = q["question"]?.asString ?? "Question"
            let header = q["header"]?.asString
            let isSecret = q["isSecret"]?.asBool ?? false

            var optionLabels: [String] = []
            var optionDescs: [String] = []
            if case .array(let opts)? = q["options"] {
                for opt in opts {
                    guard let o = opt.asObject else { continue }
                    optionLabels.append(o["label"]?.asString ?? "")
                    optionDescs.append(o["description"]?.asString ?? "")
                }
            }

            // answerKey = question.id (the wire key we must echo in the reply).
            // Fall back to a synthetic key and de-duplicate to keep the wizard's
            // position->answerKey mapping unambiguous.
            var answerKey = q["id"]?.asString ?? questionText
            if answerKey.isEmpty { answerKey = questionText }
            if usedAnswerKeys.contains(answerKey) {
                var suffix = 2
                while usedAnswerKeys.contains("\(answerKey)_\(suffix)") { suffix += 1 }
                answerKey = "\(answerKey)_\(suffix)"
            }
            usedAnswerKeys.insert(answerKey)

            let payload = QuestionPayload(
                question: questionText,
                options: optionLabels.isEmpty ? nil : optionLabels,
                descriptions: optionDescs.contains(where: { !$0.isEmpty }) ? optionDescs : nil,
                header: header,
                isSecret: isSecret
            )
            askItems.append(AskUserQuestionItem(payload: payload, answerKey: answerKey, multiSelect: false))
        }

        guard !askItems.isEmpty else { return }
        reviveRemovedSession(sessionId)

        // Make sure the session exists so the popup has context to render.
        if sessions[sessionId] == nil {
            var snapshot = SessionSnapshot(startTime: Date())
            snapshot.source = "codex"
            snapshot.termBundleId = AppState.codexAppBundleId
            snapshot.providerSessionId = threadId
            sessions[sessionId] = snapshot
        }
        sessions[sessionId]?.status = .waitingQuestion
        sessions[sessionId]?.lastActivity = Date()

        // Build the synthetic HookEvent carrying the correct sessionId so the
        // existing queue / drain / showNextPending plumbing routes it correctly.
        let event = AppState.makeCodexAppServerQuestionEvent(sessionId: sessionId)

        // Reply closure: write a JSON-RPC response back to the captured request id.
        let client = codexAppServerClient
        let resolution = QuestionResolution.codexAppServer { [weak client] answersByKey in
            guard let client else { return }
            let result = AppState.codexRequestUserInputResult(answersByKey: answersByKey)
            do {
                try client.sendResponse(id: requestId, result: result)
                codexAppServerLog.info(" Submitted a response on the Codex Desktop connection")
            } catch {
                codexAppServerLog.error(" Could not send the selected answer to Codex Desktop")
            }
        }

        let askState = AskUserQuestionState(items: askItems, answers: [:])
        let request = QuestionRequest(
            event: event,
            question: askItems[0].payload,
            resolution: resolution,
            isFromPermission: false,
            askUserQuestionState: askState,
            codexRequestId: requestId
        )
        questionQueue.append(request)
        // First of a burst, as in `handleQuestion`.
        let firstOfBurst = nextVisibleQuestion?.id == request.id
        let attention = decideAttention(
            .questionQueued(firstOfBurst: firstOfBurst, smartSuppressible: false),
            sessionId: sessionId
        )
        pushQuestionQueued(request, sessionId: sessionId, push: attention.push)

        if firstOfBurst {
            activeSessionId = sessionId
            if Self.autoExpandOnQuestion() {
                withAnimation(NotchAnimation.open) {
                    surface = .questionCard(sessionId: sessionId)
                }
            }
        }
        playAttentionSound(attention, sessionId: sessionId)
        refreshDerivedState()
    }

    /// Codex resolved the request in its own TUI (or otherwise) — drop the
    /// matching queued question WITHOUT replying (the server already moved on).
    private func applyCodexServerRequestResolvedNotification(params: [String: AnyCodableLike]) {
        guard let threadId = params["threadId"]?.asString else { return }
        let requestId: CodexRequestID
        switch params["requestId"] {
        case .int(let value): requestId = .int(value)
        case .string(let value): requestId = .string(value)
        default: return
        }
        let sessionId = AppState.codexAppSessionPrefix + threadId
        let before = questionQueue.count
        questionQueue.removeAll { $0.event.sessionId == sessionId && $0.codexRequestId == requestId }
        guard questionQueue.count != before else { return }

        if sessions[sessionId]?.status == .waitingQuestion,
           !questionQueue.contains(where: { $0.event.sessionId == sessionId }) {
            sessions[sessionId]?.status = .processing
        }
        showNextPending()
        refreshDerivedState()
    }

    /// Build the `ToolRequestUserInputResponse`-shaped result for a reply to a
    /// Codex `item/tool/requestUserInput` request:
    ///   `{ "answers": { <questionId>: { "answers": [<chosen>] } } }`
    /// `nil` answers (skip / abandon) produce an empty `answers` object so the
    /// server can move on without crashing on a missing key.
    static func codexRequestUserInputResult(answersByKey: [String: [String]]?) -> [String: Any] {
        var answers: [String: Any] = [:]
        if let answersByKey {
            for (key, values) in answersByKey {
                answers[key] = ["answers": values]
            }
        }
        return ["answers": answers]
    }

    /// Synthesize a HookEvent that only carries the sessionId. Codex app-server
    /// questions don't originate from a hook payload, but the question queue keys
    /// everything off `event.sessionId`, so we mint a minimal envelope.
    static func makeCodexAppServerQuestionEvent(sessionId: String) -> HookEvent {
        let payload: [String: Any] = [
            "hook_event_name": "Notification",
            "session_id": sessionId,
        ]
        // This JSON always parses, but fall back defensively rather than force-unwrap.
        if let data = try? JSONSerialization.data(withJSONObject: payload),
           let event = HookEvent(from: data) {
            return event
        }
        let escaped = sessionId.replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
        let fallback = #"{"hook_event_name":"Notification","session_id":"\#(escaped)"}"#
        return HookEvent(from: Data(fallback.utf8))!
    }

    private func applyCodexThreadStartedNotification(params: [String: AnyCodableLike]) {
        guard let thread = params["thread"]?.asObject else { return }
        guard let threadId = thread["id"]?.asString else { return }
        if let cwd = thread["cwd"]?.asString, !cwd.isEmpty,
           HookServer.cwdMatchesAnyPattern(cwd, patternsCSV: SettingsManager.shared.excludedHookCwdSubstrings) {
            return
        }
        let sessionId = AppState.codexAppSessionPrefix + threadId
        guard shouldAdmitRemovedSession(sessionId, evidence: .activeWork) else { return }
        closedCodexAppThreads.removeValue(forKey: threadId)

        var snapshot = sessions[sessionId] ?? SessionSnapshot(startTime: Date())
        snapshot.source = "codex"
        snapshot.termBundleId = AppState.codexAppBundleId
        snapshot.providerSessionId = threadId
        if let cwd = thread["cwd"]?.asString, !cwd.isEmpty {
            snapshot.cwd = cwd
        }
        if let preview = thread["preview"]?.asString, !preview.isEmpty {
            snapshot.lastUserPrompt = preview
        }
        if let name = thread["name"]?.asString, !name.isEmpty {
            snapshot.sessionTitle = name
            invalidateProviderTitleReads(for: sessionId)
        }
        if let path = thread["path"]?.asString, !path.isEmpty {
            snapshot.transcriptPath = path
        }

        let waitBefore = displayOnlyWaitKind(forSession: sessionId)
        applyCodexThreadStatus(&snapshot, status: thread["status"]?.asObject)
        snapshot.lastActivity = Date()
        sessions[sessionId] = snapshot
        noteDisplayOnlyWait(sessionId: sessionId, was: waitBefore)
        attachTranscriptTailerIfNeeded(sessionId: sessionId)
        refreshDerivedState()
    }

    /// A `waitingOnApproval` / `waitingOnUserInput` flag the island holds no
    /// request for is a display-only wait. It only reminds: the matching hook
    /// request or `requestUserInput` may be queued a moment later, and its
    /// push is the one that carries the command or the questions.
    private func applyCodexThreadStatusNotification(params: [String: AnyCodableLike]) {
        guard let threadId = params["threadId"]?.asString else { return }
        let sessionId = AppState.codexAppSessionPrefix + threadId
        guard var snapshot = sessions[sessionId] else { return }

        let waitBefore = displayOnlyWaitKind(forSession: sessionId)
        applyCodexThreadStatus(&snapshot, status: params["status"]?.asObject)
        snapshot.lastActivity = Date()
        sessions[sessionId] = snapshot
        noteDisplayOnlyWait(sessionId: sessionId, was: waitBefore)
        refreshDerivedState()
    }

    private func applyCodexThreadClosedNotification(params: [String: AnyCodableLike]) {
        guard let threadId = params["threadId"]?.asString else { return }
        let sessionId = AppState.codexAppSessionPrefix + threadId
        closedCodexAppThreads[threadId] = Date()
        removeSession(sessionId)
    }

    /// Map a ThreadStatus union onto our flat AgentStatus enum. Shared between the
    /// initial `thread/started` payload (which embeds the status) and the incremental
    /// `thread/status/changed` notification.
    static func applyCodexThreadStatus(
        _ snapshot: inout SessionSnapshot,
        status: [String: AnyCodableLike]?
    ) {
        guard let typeLabel = status?["type"]?.asString else { return }
        switch typeLabel {
        case "active":
            let flags: [AnyCodableLike]
            if case .array(let a) = status?["activeFlags"] ?? .null { flags = a } else { flags = [] }
            let flagStrings = flags.compactMap { $0.asString }
            if flagStrings.contains("waitingOnApproval") {
                snapshot.status = .waitingApproval
            } else if flagStrings.contains("waitingOnUserInput") {
                snapshot.status = .waitingQuestion
            } else {
                snapshot.status = .running
                snapshot.currentTool = nil
                snapshot.toolDescription = nil
            }
        case "idle":
            snapshot.status = .idle
            snapshot.currentTool = nil
            snapshot.toolDescription = nil
        case "systemError", "notLoaded":
            snapshot.status = .idle
        default:
            break
        }
    }

    // Instance method kept for convenience on call sites that already have `self`.
    fileprivate func applyCodexThreadStatus(
        _ snapshot: inout SessionSnapshot,
        status: [String: AnyCodableLike]?
    ) {
        AppState.applyCodexThreadStatus(&snapshot, status: status)
    }
}
