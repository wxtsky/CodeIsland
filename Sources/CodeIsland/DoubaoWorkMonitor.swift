import AppKit
import Darwin
import Foundation

enum DoubaoWork {
    static let bundleID = "com.work.pc.doubao"
    static let source = "doubao-work"
    static let displayName = "Doubao Work"
    static let sessionPrefix = "doubao-work:"
    private static let activityWindow: TimeInterval = 4 * 60 * 60
    private static let logDirectory = URL(fileURLWithPath: NSHomeDirectory())
        .appendingPathComponent("Library/Application Support/DoubaoWork/sdk_storage/log")

    struct Event: Equatable {
        enum Phase: Equatable { case started, completed, interrupted, failed, expired }

        let conversation: String
        let turn: Int64
        let phase: Phase

        var sessionID: String { DoubaoWork.sessionPrefix + conversation }

        var payload: [String: String] {
            let eventName: String
            switch phase {
            case .started: eventName = "UserPromptSubmit"
            case .completed: eventName = "Stop"
            case .interrupted: eventName = "Interrupt"
            case .failed: eventName = "StopFailure"
            case .expired: eventName = "SessionEnd"
            }
            return ["session_id": sessionID,
                    "hook_event_name": eventName, "_source": DoubaoWork.source,
                    "_term_bundle": DoubaoWork.bundleID]
        }

        // These are the sender-side lifecycle records. The renderer also logs
        // resumed receiver-side ends for the same reply, without its turn ID.
        static func parse(_ line: Data.SubSequence) -> Event? {
            guard containsLifecycleMarker(line),
                  let separator = line.range(of: reportMarker) else { return nil }
            let body = line[separator.upperBound...]
            let end = body.range(of: reportTrailer, options: .backwards)?.lowerBound ?? body.endIndex
            guard let report = try? JSONSerialization.jsonObject(with: body[..<end]) as? [String: Any],
                  let name = report["eventName"] as? String,
                  let meta = report["meta"] as? [String: Any],
                  meta["mode_type"] as? String == "work_task",
                  let conversation = meta["conversation_id"] as? String,
                  (6...32).contains(conversation.utf8.count),
                  conversation.utf8.allSatisfy({ (48...57).contains($0) }),
                  let turn = nonBooleanInt64(meta["query_send_timestamp"]), turn > 0 else { return nil }

            let phase: Phase
            switch name {
            case "on_message_session_start", "on_message_sending_start":
                phase = .started
            case "on_message_sending_end":
                switch scalar(meta["send_success"]) {
                case "1":
                    // A new conversation may only acquire its server ID on send.
                    phase = .started
                case "0":
                    phase = .failed
                default:
                    return nil
                }
            case "on_message_session_end":
                guard scalar(meta["resumed"]) != "1",
                      let success = scalar(meta["session_success"]), ["0", "1"].contains(success) else { return nil }
                if let cancel = scalar(meta["cancel_source"]), !cancel.isEmpty {
                    phase = .interrupted
                } else if success == "1", (scalar(meta["agent_error"]) ?? "0") == "0",
                          (scalar(meta["session_err"]) ?? "").isEmpty {
                    phase = .completed
                } else {
                    phase = .failed
                }
            default:
                return nil
            }
            return Event(conversation: conversation, turn: turn, phase: phase)
        }

        static func containsLifecycleMarker(_ data: Data.SubSequence) -> Bool {
            data.range(of: sessionMarker) != nil || data.range(of: sendingMarker) != nil
        }

        private static let sessionMarker = Data("\"eventName\":\"on_message_session_".utf8)
        private static let sendingMarker = Data("\"eventName\":\"on_message_sending_".utf8)
        private static let reportMarker = Data("[logifier-report]: ".utf8)
        private static let reportTrailer = Data("\", source: ".utf8)

        private static func scalar(_ value: Any?) -> String? {
            if let text = value as? String { return text }
            if let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID() {
                return number.stringValue
            }
            return nil
        }

        private static func nonBooleanInt64(_ value: Any?) -> Int64? {
            if let text = value as? String {
                return Int64(text.trimmingCharacters(in: .whitespacesAndNewlines))
            }
            if let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID() {
                return number.int64Value
            }
            return nil
        }
    }

    struct Tracker {
        private var latest: [String: Event] = [:]

        mutating func update(_ event: Event) -> Event? {
            if let previous = latest[event.conversation] {
                guard event.turn >= previous.turn else { return nil }
                if event.turn == previous.turn {
                    guard previous.phase == .started, event.phase != .started else { return nil }
                }
            }
            latest[event.conversation] = event
            return event
        }

        var active: [Event] { latest.values.filter { $0.phase == .started } }

        mutating func reset() -> [Event] {
            let ended = active.map { Event(conversation: $0.conversation, turn: $0.turn, phase: .expired) }
            latest.removeAll()
            return ended
        }

        mutating func expire(now: Date = Date()) -> [Event] {
            let cutoff = Int64((now.timeIntervalSince1970 - DoubaoWork.activityWindow) * 1000)
            let expired = active.filter { $0.turn < cutoff }
            latest = latest.filter { $0.value.turn >= cutoff }
            return expired.map { Event(conversation: $0.conversation, turn: $0.turn, phase: .expired) }
        }
    }

    /// The client rotates its frontend log. Drain the old file once before
    /// switching, and keep an incomplete line until the next append.
    struct Reader {
        var directory: URL
        private var cursor: Cursor?
        private(set) var initialized = false

        init(directory: URL) { self.directory = directory }

        mutating func read() -> (history: [Event], live: [Event]) {
            let logs = recentLogs()
            guard let newest = logs.last else { return ([], []) }
            if !initialized {
                return (recover(from: logs, newest: newest), [])
            }
            let limit = 2 * 1024 * 1024
            let step = cursor?.read(limit: limit) ?? (events: [], opened: false)
            guard (cursor?.hasUnreadBytes != true || !step.opened),
                  let current = cursor?.url,
                  let next = logs.first(where: { Self.isEarlier(current, than: $0) }) else {
                return ([], step.events)
            }
            cursor = Cursor(url: next)
            let nextStep = cursor?.read(limit: limit) ?? (events: [], opened: false)
            return ([], step.events + nextStep.events)
        }

        private mutating func recover(from logs: [URL], newest: URL) -> [Event] {
            // The client can fill a 128 MiB log before a task finishes.
            var remaining = 512 * 1024 * 1024
            let cutoff = Date().addingTimeInterval(-DoubaoWork.activityWindow)
            var windows: [(url: URL, bytes: Int)] = []
            for url in logs.reversed() {
                guard let values = try? url.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey]),
                      let size = values.fileSize,
                      url == newest || values.contentModificationDate.map({ $0 >= cutoff }) == true else { continue }
                let bytes = min(size, remaining)
                windows.append((url, bytes))
                remaining -= bytes
                if remaining == 0 { break }
            }
            var history: [Event] = []
            for (url, bytes) in windows.reversed() {
                var file = Cursor(url: url)
                history += file.readHistory(limit: bytes)
                if url == newest { cursor = file }
            }
            // Only mark initialized once we anchored a cursor on `newest`;
            // falling back to offset 0 would replay historical completions as live.
            guard cursor != nil else { return [] }
            initialized = true
            return history
        }

        private static func isEarlier(_ left: URL, than right: URL) -> Bool {
            left.lastPathComponent.compare(right.lastPathComponent, options: .numeric) == .orderedAscending
        }

        private func recentLogs() -> [URL] {
            let files = (try? FileManager.default.contentsOfDirectory(
                at: directory, includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey], options: [.skipsHiddenFiles]
            )) ?? []
            return files.filter {
                let name = $0.lastPathComponent
                return name.hasPrefix("saman_frontend_") && name.hasSuffix(".log")
                    && (try? $0.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])).map {
                        $0.isRegularFile == true && $0.isSymbolicLink != true
                    } == true
            }.sorted { Self.isEarlier($0, than: $1) }
        }

        private struct Cursor {
            let url: URL
            var offset: UInt64 = 0
            var partial = Data()
            var discarding = false
            var fileID: UInt64?

            private static let maxPartialBytes = 1024 * 1024
            private static let chunkBytes = 2 * 1024 * 1024

            var hasUnreadBytes: Bool { (status()?.size ?? 0) > offset }

            mutating func readHistory(limit: Int) -> [Event] {
                let fd = open(url.path, O_RDONLY | O_NONBLOCK | O_NOFOLLOW | O_CLOEXEC)
                guard fd >= 0 else { return [] }
                let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
                defer { try? handle.close() }
                var attributes = stat()
                guard fstat(fd, &attributes) == 0,
                      (attributes.st_mode & S_IFMT) == S_IFREG, attributes.st_size >= 0 else { return [] }
                let fileSize = UInt64(attributes.st_size)
                fileID = UInt64(attributes.st_ino)
                offset = fileSize > UInt64(limit) ? fileSize - UInt64(limit) : 0
                discarding = offset > 0
                partial.removeAll()
                guard (try? handle.seek(toOffset: offset)) != nil else { return [] }

                var events: [Event] = []
                while offset < fileSize, !Task.isCancelled {
                    let remaining = Int(min(UInt64(Self.chunkBytes), fileSize - offset))
                    guard let bytes = try? handle.read(upToCount: remaining), !bytes.isEmpty else { break }
                    offset += UInt64(bytes.count)
                    events += consume(bytes)
                }
                return events
            }

            mutating func read(limit: Int) -> (events: [Event], opened: Bool) {
                guard limit > 0 else { return ([], true) }
                // A client can replace the path between enumeration and this read.
                let fd = open(url.path, O_RDONLY | O_NONBLOCK | O_NOFOLLOW | O_CLOEXEC)
                guard fd >= 0 else { return ([], false) }
                let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
                defer { try? handle.close() }
                var attributes = stat()
                guard fstat(fd, &attributes) == 0,
                      (attributes.st_mode & S_IFMT) == S_IFREG, attributes.st_size >= 0 else { return ([], false) }
                let file = (id: UInt64(attributes.st_ino), size: UInt64(attributes.st_size))
                if fileID != file.id || file.size < offset {
                    offset = 0
                    partial.removeAll()
                    discarding = false
                    fileID = file.id
                }
                guard file.size > offset, (try? handle.seek(toOffset: offset)) != nil,
                      let bytes = try? handle.read(upToCount: min(limit, Int(file.size - offset))),
                      !bytes.isEmpty else { return ([], true) }
                offset += UInt64(bytes.count)
                return (consume(bytes), true)
            }

            private mutating func consume(_ bytes: Data) -> [Event] {
                partial.append(bytes)
                guard let newline = partial.lastIndex(of: 10) else {
                    if partial.count > Self.maxPartialBytes {
                        discarding = true
                        partial.removeAll()
                    }
                    return []
                }
                let complete = partial[...newline]
                let events: [Event]
                if Event.containsLifecycleMarker(complete) {
                    var lines = complete.split(separator: 10, omittingEmptySubsequences: false)
                    if discarding && !lines.isEmpty { lines.removeFirst() }
                    events = lines.compactMap(Event.parse)
                } else {
                    events = []
                }
                discarding = false
                let trailing = partial[partial.index(after: newline)...]
                if trailing.count > Self.maxPartialBytes {
                    discarding = true
                    partial.removeAll()
                } else {
                    partial = Data(trailing)
                }
                return events
            }

            private func status() -> (id: UInt64, size: UInt64)? {
                guard let attributes = try? FileManager.default.attributesOfItem(atPath: url.path),
                      attributes[.type] as? FileAttributeType == .typeRegular,
                      let id = attributes[.systemFileNumber] as? NSNumber,
                      let size = attributes[.size] as? NSNumber else { return nil }
                return (id.uint64Value, size.uint64Value)
            }
        }
    }

    /// Seconds until the next log poll while Doubao Work runs: 1.5s while a
    /// task is active or Doubao Work is frontmost, 6s while idle in the background.
    static func pollInterval(appFrontmost: Bool, hasActiveTasks: Bool) -> TimeInterval {
        (appFrontmost || hasActiveTasks) ? 1.5 : 6.0
    }

    /// While Doubao Work isn't running this does zero polling: NSWorkspace's
    /// launch/terminate notifications wake it, matching GeminiDesktop.observe.
    static func observe(deliver: @escaping @Sendable ([Event], Bool) async -> Void) async {
        let (launches, signal) = AsyncStream<Void>.makeStream(bufferingPolicy: .bufferingNewest(1))
        let center = NSWorkspace.shared.notificationCenter
        let observers = [NSWorkspace.didLaunchApplicationNotification,
                         NSWorkspace.didTerminateApplicationNotification].map { name in
            center.addObserver(forName: name, object: nil, queue: nil) { note in
                let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
                if app?.bundleIdentifier == bundleID { signal.yield() }
            }
        }
        defer {
            observers.forEach(center.removeObserver)
            signal.finish()
        }

        var wake = launches.makeAsyncIterator()
        var reader = Reader(directory: logDirectory)
        var tracker = Tracker()
        var app: NSRunningApplication?
        var readPID: pid_t?

        while !Task.isCancelled {
            if app?.isTerminated ?? true {
                app = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID)
                    .first { !$0.isTerminated }
            }
            let pid = app?.processIdentifier
            if pid != readPID {
                // Doubao Work quit, crashed, or relaunched: clear any tasks
                // from the old process without ringing completion chimes.
                let removals = tracker.reset()
                if !removals.isEmpty, !Task.isCancelled { await deliver(removals, false) }
                reader = Reader(directory: logDirectory)
                readPID = pid
            }
            guard let app else {
                guard await wake.next() != nil else { return }
                continue
            }

            let (history, live) = reader.read()
            for event in history { _ = tracker.update(event) }
            if !history.isEmpty {
                _ = tracker.expire()
                let recovered = tracker.active
                if !recovered.isEmpty, !Task.isCancelled { await deliver(recovered, true) }
            }
            var events = live.compactMap { tracker.update($0) }
            events += tracker.expire()
            if !events.isEmpty, !Task.isCancelled { await deliver(events, false) }

            let interval = pollInterval(appFrontmost: app.isActive, hasActiveTasks: !tracker.active.isEmpty)
            try? await Task.sleep(nanoseconds: UInt64(interval * 1_000_000_000))
        }
    }
}
