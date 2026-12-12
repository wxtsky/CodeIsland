import Foundation
import Darwin
import CodeIslandCore

/// A session a discovery scan found running, as AppState integrates it into
/// the cards (`AppState.integrateDiscovered`).
struct DiscoveredSession {
    let sessionId: String
    let cwd: String
    let tty: String?
    let model: String?
    let pid: pid_t?
    let modifiedAt: Date
    let recentMessages: [ChatMessage]
    var source: String = "claude"
    /// Absolute path to the JSONL transcript this session was discovered from.
    /// When non-nil and the session is still live, AppState registers a JSONLTailer
    /// so incremental assistant appends reach the UI without another full scan.
    var transcriptPath: String? = nil
    var parentSessionId: String? = nil
    var subagentStatus: String? = nil
    var agentType: String? = nil
    var agentNickname: String? = nil
    /// Optional status inferred by a provider-specific discovery path.
    var status: AgentStatus? = nil
    /// Native host bundle when discovery represents an app session.
    var termBundleId: String? = nil
    /// Provider's raw thread ID when the tracking key uses a namespace prefix.
    var providerSessionId: String? = nil
}

/// Session discovery: finds the agent sessions already running on this Mac,
/// from the process table and each agent's own session store, for sessions
/// whose hooks were missed or that started before CodeIsland. Every read
/// here is synchronous disk or process-table I/O, callable from any thread;
/// discovery scans run it off the main actor, and AppState integrates what
/// they find (`integrateDiscovered`).
///
/// Each agent family's scanner and transcript readers live in its own
/// namespace (`ClaudeDiscovery`, `CodexDiscovery`, …). This one holds the
/// scan over every enabled source, the roots the discovery watcher follows,
/// the reads made for one known session (its model, a native app's finished
/// turn) and the transcript helpers the families share.
enum SessionDiscovery {
    /// Evaluate `transform` at most once per element and return the first non-nil result.
    ///
    /// Unlike `sequence.lazy.compactMap(transform).first`, this never calls `transform`
    /// twice for the winning element (`startIndex` vs. subscript), avoiding a fatal nil
    /// unwrap trap when non-pure disk or timestamp lookups change between calls.
    static func firstMatch<S: Sequence, T>(in sequence: S, _ transform: (S.Element) -> T?) -> T? {
        for element in sequence {
            if let match = transform(element) {
                return match
            }
        }
        return nil
    }

    static func readModelForSession(sessionId: String, session: SessionSnapshot) -> String? {
        guard let source = SessionSnapshot.normalizedSupportedSource(session.source) else { return nil }
        let processStart = session.cliStartTime ?? session.cliPid.flatMap { ProcessTable.liveProcessIdentity(for: $0)?.startTime }

        switch source {
        case "claude":
            return ClaudeDiscovery.readModelFromTranscript(sessionId: sessionId, cwd: session.cwd)
        case "qoder", "qoder-cli":
            // ~/.qoder for the international build, ~/.qoder-cn for 国行 (#289).
            return firstMatch(in: FlatStoreDiscovery.qoderConfigRoots) { root in
                readModelFromProjectTranscript(
                    sessionId: sessionId,
                    cwd: session.cwd,
                    basePath: FileManager.default.homeDirectoryForCurrentUser.path + "/\(root)/projects",
                    projectEncoder: { $0.claudeProjectDirEncoded() },
                    reader: ClaudeDiscovery.readRecentFromTranscript(path:)
                )
            }

        case "droid":
            return readModelFromProjectTranscript(
                sessionId: sessionId,
                cwd: session.cwd,
                basePath: FileManager.default.homeDirectoryForCurrentUser.path + "/.factory/sessions",
                projectEncoder: { $0.claudeProjectDirEncoded() },
                reader: FlatStoreDiscovery.readRecentFromFactoryTranscript(path:)
            )
        case "codebuddy":
            return readModelFromProjectTranscript(
                sessionId: sessionId,
                cwd: session.cwd,
                basePath: FileManager.default.homeDirectoryForCurrentUser.path + "/.codebuddy/projects",
                projectEncoder: { $0.appProjectDirEncoded() },
                reader: FlatStoreDiscovery.readRecentFromCodeBuddyTranscript(path:)
            )
        case "codex":
            return CodexDiscovery.readModelFromCodexStore(cwd: session.cwd, processStart: processStart)
        case "gemini":
            return GeminiDiscovery.readModelFromGeminiStore(cwd: session.cwd, processStart: processStart)
        case "cursor", "cursor-cli":
            return CursorDiscovery.readModelFromCursorStore(cwd: session.cwd, processStart: processStart)
        case "copilot":
            return CopilotDiscovery.readModelFromCopilotStore(cwd: session.cwd, processStart: processStart)
        case "opencode":
            return OpenCodeDiscovery.readModelFromOpenCodeStore(cwd: session.cwd, processStart: processStart)
        case "mimo":
            // The plugin keys cards `mimo-<store session id>`. Read that row:
            // the desktop holds several conversations per folder, and a
            // subagent's card is a child row the cwd match skips.
            return OpenCodeDiscovery.readModelFromOpenCodeStore(
                cwd: session.cwd, processStart: processStart,
                dbPath: OpenCodeDiscovery.mimoDatabasePath(), rootSessionsOnly: true,
                storeSessionId: sessionId.hasPrefix("mimo-") ? String(sessionId.dropFirst("mimo-".count)) : nil
            )
        case "grok":
            return GrokDiscovery.readModelFromGrokStore(cwd: session.cwd, processStart: processStart)
        default:
            return nil
        }
    }

    private static func readModelFromProjectTranscript(
        sessionId: String,
        cwd: String?,
        basePath: String,
        projectEncoder: (String) -> String,
        reader: (String) -> (String?, [ChatMessage])
    ) -> String? {
        guard let cwd else { return nil }
        let path = "\(basePath)/\(projectEncoder(cwd))/\(sessionId).jsonl"
        return reader(path).0
    }

    static func nativeAppFinishedTurnTimestamp(
        sessionId: String,
        session: SessionSnapshot
    ) -> Date? {
        switch session.source {
        case "codex":
            return CodexDiscovery.codexLatestFinishedTurnTimestamp(sessionId: sessionId, session: session)
        case "qoder", "qoder-cli":
            return FlatStoreDiscovery.qoderLatestFinishedTurnTimestamp(sessionId: sessionId, session: session)
        case "codebuddy":
            return FlatStoreDiscovery.codeBuddyLatestFinishedTurnTimestamp(sessionId: sessionId, session: session)
        default:
            return nil
        }
    }

    static func findDiscoveredSessions(sources: Set<String>? = nil) -> [DiscoveredSession] {
        ProcessTable.withSnapshot { snapshot in
            let candidatePids = snapshot.pids
            var discovered: [DiscoveredSession] = []
            func shouldScan(_ source: String) -> Bool {
                if let sources, !sources.contains(source) { return false }
                return ConfigInstaller.isEnabled(source: source)
            }
            if shouldScan("claude") {
                discovered.append(contentsOf: ClaudeDiscovery.findActiveClaudeSessions(candidatePids: candidatePids))
            }
            if shouldScan("codex") {
                discovered.append(contentsOf: CodexDiscovery.findActiveCodexSessions(candidatePids: candidatePids))
            }
            if shouldScan("gemini") {
                discovered.append(contentsOf: GeminiDiscovery.findActiveGeminiSessions(candidatePids: candidatePids))
            }
            if shouldScan("qoder") {
                discovered.append(contentsOf: FlatStoreDiscovery.findActiveQoderSessions(candidatePids: candidatePids))
            }
            if shouldScan("codebuddy") {
                discovered.append(contentsOf: FlatStoreDiscovery.findActiveCodeBuddySessions(candidatePids: candidatePids))
            }
            if shouldScan("droid") {
                discovered.append(contentsOf: FlatStoreDiscovery.findActiveFactorySessions(candidatePids: candidatePids))
            }
            if shouldScan("cursor") {
                discovered.append(contentsOf: CursorDiscovery.findActiveCursorSessions(candidatePids: candidatePids))
            }
            if shouldScan("copilot") {
                discovered.append(contentsOf: CopilotDiscovery.findActiveCopilotSessions(candidatePids: candidatePids))
            }
            if shouldScan("opencode") {
                discovered.append(contentsOf: OpenCodeDiscovery.findActiveOpenCodeSessions(candidatePids: candidatePids))
            }
            if shouldScan("mimo") {
                discovered.append(contentsOf: OpenCodeDiscovery.findActiveMimoSessions(candidatePids: candidatePids))
            }
            if shouldScan("kimi") {
                discovered.append(contentsOf: KimiDiscovery.findActiveKimiSessions(candidatePids: candidatePids))
            }
            if shouldScan("grok") {
                discovered.append(contentsOf: GrokDiscovery.findActiveGrokSessions(candidatePids: candidatePids))
            }
            if shouldScan("cline") {
                discovered.append(contentsOf: ClineDiscovery.findActiveClineSessions(candidatePids: candidatePids))
            }
            return discovered
        }
    }

    struct WatchRootEntry: Sendable {
        let source: String
        let path: String
        let resolvedPath: String

        init(source: String, path: String) {
            self.source = source
            self.path = path
            if let resolved = realpath(path, nil) {
                self.resolvedPath = String(cString: resolved)
                free(resolved)
            } else {
                self.resolvedPath = path
            }
        }

        func matches(_ changedPath: String) -> Bool {
            if changedPath == path || changedPath.hasPrefix(path + "/") { return true }
            if resolvedPath != path && (changedPath == resolvedPath || changedPath.hasPrefix(resolvedPath + "/")) {
                return true
            }
            return false
        }
    }

    static func discoveryWatchRootEntries() -> [WatchRootEntry] {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let candidates: [(String, String)] = [
            ("claude", ClaudeConfigPaths.projectsDir()),
            ("codex", "\(home)/.codex/sessions"),
            // $CODEX_HOME when CodeIsland itself was launched with one; the
            // same path as above otherwise (duplicates are dropped below).
            ("codex", "\(ConfigInstaller.codexHome())/sessions"),
            ("qoder", "\(home)/.qoder/projects"),
            ("codebuddy", "\(home)/.codebuddy/projects"),
            ("droid", "\(home)/.factory/sessions"),
            ("cursor", "\(home)/.cursor/projects"),
            ("copilot", "\(home)/.copilot/session-state"),
            ("opencode", "\(home)/.local/share/opencode"),
            ("mimo", "\(home)/.local/share/mimocode"),
            ("kimi", "\(home)/.kimi-code/sessions"),
            ("kimi", "\(home)/.kimi/sessions"),
            ("grok", "\(ConfigInstaller.grokHome())/sessions"),
        ]
            // ~/.gemini/tmp, and ~/.cache/.gemini/tmp for sandboxed runs.
            + GeminiDiscovery.runtimeRoots(home: home).map { ("gemini", "\($0)/tmp") }
        let fm = FileManager.default
        // By identity: an extra dir that is a primary one under another
        // spelling (symlink, case) must not be watched twice.
        var seenRoots = Set<String>()
        var entries: [WatchRootEntry] = (candidates + extraConfigDirWatchRoots()).compactMap { source, path -> WatchRootEntry? in
            guard ConfigInstaller.isEnabled(source: source), fm.fileExists(atPath: path),
                  seenRoots.insert(ExtraConfigDirs.identity(of: path)).inserted else { return nil }
            return WatchRootEntry(source: source, path: path)
        }
        if ConfigInstaller.isEnabled(source: "cline") {
            // Cline's SDK: each session's manifest and messages.
            let sdkSessions = "\(ClineDiscovery.clineDataRoot(home: home))/sessions"
            if fm.fileExists(atPath: sdkSessions) {
                entries.append(WatchRootEntry(source: "cline", path: sdkSessions))
            }
            let clineBase = ClineDiscovery.clineStorageRoot()
            for sub in ["state", "tasks"] {
                let p = "\(clineBase)/\(sub)"
                if fm.fileExists(atPath: p) {
                    entries.append(WatchRootEntry(source: "cline", path: p))
                }
            }
        }
        return entries
    }

    static func discoveryWatchRoots() -> [String] {
        discoveryWatchRootEntries().map(\.path)
    }

    /// Map FSEvents changed paths back to only the affected discovery provider(s).
    /// Returns `nil` when a full scan is required (no paths, or an unrecognized path).
    static func affectedSources(forChangedPaths paths: [String], watchEntries: [WatchRootEntry]) -> Set<String>? {
        guard !paths.isEmpty, !watchEntries.isEmpty else { return nil }
        var matched: Set<String> = []
        for path in paths {
            var foundForPath = false
            for entry in watchEntries where entry.matches(path) {
                matched.insert(entry.source)
                foundForPath = true
            }
            if !foundForPath {
                return nil
            }
        }
        return matched.isEmpty ? nil : matched
    }

    static func isSubagentWorktree(_ cwd: String) -> Bool {
        cwd.contains("/.claude/worktrees/agent-") || cwd.contains("/.git/worktrees/agent-")
    }

    static func findMostRecentJSONLFile(
        in directory: String,
        after processStart: Date?,
        fm: FileManager
    ) -> (path: String, modified: Date)? {
        guard let files = try? fm.contentsOfDirectory(atPath: directory) else { return nil }

        var bestPath: String?
        var bestDate = Date.distantPast
        for file in files where file.hasSuffix(".jsonl") {
            let fullPath = "\(directory)/\(file)"
            guard let attrs = try? fm.attributesOfItem(atPath: fullPath),
                  let modified = attrs[.modificationDate] as? Date,
                  modified > bestDate else { continue }
            if let start = processStart, modified < start.addingTimeInterval(-10) {
                continue
            }
            bestPath = fullPath
            bestDate = modified
        }

        guard let bestPath else { return nil }
        return (bestPath, bestDate)
    }

    static func readFirstLineData(path: String, maxBytes: Int = 512 * 1024) -> Data? {
        guard maxBytes > 0, let handle = FileHandle(forReadingAtPath: path) else { return nil }
        defer { try? handle.close() }

        var data = Data()
        var stepSize = 4096
        while data.count < maxBytes {
            let toRead = min(stepSize, maxBytes - data.count)
            guard let chunk = try? handle.read(upToCount: toRead), !chunk.isEmpty else { break }
            if let newline = chunk.firstIndex(of: UInt8(ascii: "\n")) {
                data.append(chunk[..<newline])
                break
            }
            data.append(chunk)
            stepSize = 64 * 1024
        }
        return data.isEmpty ? nil : data
    }

    static func readFirstLine(path: String, maxBytes: Int = 512 * 1024) -> String? {
        guard let data = readFirstLineData(path: path, maxBytes: maxBytes) else { return nil }
        return String(data: data, encoding: .utf8)
    }

    static func firstStringRecursively(in value: Any, key: String) -> String? {
        if let dict = value as? [String: Any] {
            if let string = dict[key] as? String,
               !string.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                return string
            }
            for child in dict.values {
                if let found = firstStringRecursively(in: child, key: key) {
                    return found
                }
            }
        } else if let array = value as? [Any] {
            for child in array {
                if let found = firstStringRecursively(in: child, key: key) {
                    return found
                }
            }
        }
        return nil
    }

    static func extractTextContent(from rawContent: Any?) -> String? {
        if let text = rawContent as? String, !text.isEmpty {
            return text
        }
        if let items = rawContent as? [[String: Any]] {
            for item in items {
                if let text = item["text"] as? String, !text.isEmpty {
                    return text
                }
                if let output = item["output"] as? [String: Any],
                   let text = output["text"] as? String, !text.isEmpty {
                    return text
                }
            }
        }
        return nil
    }

    static func readTranscriptTailData(path: String, maxBytes: UInt64 = 65536) -> Data? {
        guard maxBytes > 0, let handle = FileHandle(forReadingAtPath: path) else { return nil }
        defer { try? handle.close() }

        guard let fileSize = try? handle.seekToEnd() else { return nil }
        let readSize: UInt64 = min(fileSize, maxBytes)
        guard readSize > 0,
              (try? handle.seek(toOffset: fileSize - readSize)) != nil,
              let data = try? handle.read(upToCount: Int(readSize)) else { return nil }
        return data
    }

    static func readTranscriptTail(path: String, maxBytes: UInt64 = 65536) -> String? {
        guard let data = readTranscriptTailData(path: path, maxBytes: maxBytes) else { return nil }
        return String(data: data, encoding: .utf8)
    }

    private static let isoFormatterLock = NSLock()
    private static let isoFractionalFormatter: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter
    }()
    private static let isoPlainFormatter: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        return formatter
    }()

    static func parseISO8601Timestamp(_ value: String) -> Date? {
        isoFormatterLock.lock()
        defer { isoFormatterLock.unlock() }
        return isoFractionalFormatter.date(from: value) ?? isoPlainFormatter.date(from: value)
    }
}
