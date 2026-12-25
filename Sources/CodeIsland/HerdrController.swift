import Foundation
import CodeIslandCore

struct HerdrRoutingIdentity: Equatable {
    enum ProtocolKind: Equatable {
        /// Legacy `herdr` TUI (`HERDR_ENV=1`, `HERDR_PANE_ID`, `HERDR_SOCKET_PATH`).
        case legacy
        /// Herdr desktop / `herdr-core` (`HC_TERMINAL_ID`, `HC_TERMINAL_SOCKET`).
        case desktop
    }

    let kind: ProtocolKind
    let paneId: String
    let socketPath: String
    let binaryPath: String?

    init(paneId: String, socketPath: String, binaryPath: String?) {
        self.kind = .legacy
        self.paneId = paneId
        self.socketPath = socketPath
        self.binaryPath = binaryPath
    }

    init(desktopTerminalId: String, socketPath: String) {
        self.kind = .desktop
        self.paneId = desktopTerminalId
        self.socketPath = socketPath
        self.binaryPath = nil
    }
}

enum HerdrController {
    /// Bundle identifier of Herdr.app (`/Applications/Herdr.app`).
    static let desktopBundleId = "dev.herdr.app"

    typealias Runner = (
        _ path: String,
        _ args: [String],
        _ env: [String: String],
        _ timeout: TimeInterval
    ) -> Data?

    /// Where Herdr is asked about this session — nil when it must not be.
    /// A remote session's pane belongs to the Herdr on its own host, so
    /// nothing here is ever run for it, whatever its hooks carried.
    static func identity(from session: SessionSnapshot) -> HerdrRoutingIdentity? {
        guard !session.isRemote else { return nil }
        if session.hasLegacyHerdrRoute {
            let pane = session.herdrPaneId?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            // The pane id goes to the binary as an argument; one that starts
            // like an option would be read as one.
            guard !pane.hasPrefix("-") else { return nil }
            let socket = session.herdrSocketPath?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let binary = session.herdrBinaryPath?.trimmingCharacters(in: .whitespacesAndNewlines)
            return HerdrRoutingIdentity(
                paneId: pane,
                socketPath: socket,
                binaryPath: binary?.isEmpty == false ? binary : nil
            )
        }
        if session.hasHerdrCoreRoute {
            let terminalId = session.herdrCoreTerminalId?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            guard !terminalId.hasPrefix("-") else { return nil }
            let socket = session.herdrCoreSocketPath?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return HerdrRoutingIdentity(desktopTerminalId: terminalId, socketPath: socket)
        }
        return nil
    }

    /// A remote session's terminal as this Mac's Herdr desktop shows it. Runs
    /// the local `herdr-app` only, on an address limited to that host's own
    /// terminals; nothing else the remote hook sent is used.
    static func remoteIdentity(from session: SessionSnapshot) -> HerdrRoutingIdentity? {
        guard let address = session.remoteHerdrAddress else { return nil }
        return HerdrRoutingIdentity(desktopTerminalId: address, socketPath: "")
    }

    /// No socket for a remote terminal: `herdr-app` talks to its own window.
    private static func desktopEnvironment(_ identity: HerdrRoutingIdentity) -> [String: String] {
        identity.socketPath.isEmpty ? [:] : ["HC_TERMINAL_SOCKET": identity.socketPath]
    }

    static func shouldRoute(_ session: SessionSnapshot) -> Bool {
        !session.isRemote
            && session.hostHarness == nil
            && session.tmuxPane?.isEmpty != false
            && session.zellijPaneId?.isEmpty != false
            && identity(from: session) != nil
    }

    static func focus(
        _ identity: HerdrRoutingIdentity,
        isExecutable: (String) -> Bool = FileManager.default.isExecutableFile(atPath:),
        runner: Runner = productionRunner
    ) -> Bool {
        guard let executable = executable(for: identity, isExecutable: isExecutable) else { return false }
        switch identity.kind {
        case .legacy:
            return runner(
                executable,
                ["agent", "focus", identity.paneId],
                ["HERDR_SOCKET_PATH": identity.socketPath],
                2
            ) != nil
        case .desktop:
            guard let data = runner(
                executable,
                ["do", "agent.focus", "--terminal", identity.paneId],
                desktopEnvironment(identity),
                2
            ) else { return false }
            return !responseHasError(data)
        }
    }

    static func isFocused(
        _ identity: HerdrRoutingIdentity,
        isExecutable: (String) -> Bool = FileManager.default.isExecutableFile(atPath:),
        runner: Runner = productionRunner
    ) -> Bool {
        guard let executable = executable(for: identity, isExecutable: isExecutable) else { return false }
        switch identity.kind {
        case .legacy:
            guard let data = runner(
                executable,
                ["agent", "get", identity.paneId],
                ["HERDR_SOCKET_PATH": identity.socketPath],
                1
            ),
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let result = json["result"] as? [String: Any],
                  let agent = result["agent"] as? [String: Any] else {
                return false
            }
            return agent["focused"] as? Bool == true
        case .desktop:
            guard let data = runner(
                executable,
                ["status"],
                desktopEnvironment(identity),
                1
            ) else { return false }
            return parseDesktopFocusedTerminalId(from: data) == identity.paneId
        }
    }

    /// The binary run for `identity`: for legacy Herdr, the one the pane's env
    /// named (when it is a `herdr` binary) else a well-known `herdr` install;
    /// for Herdr desktop, `herdr-app` from the app bundle or well-known PATH locations.
    static func executable(
        for identity: HerdrRoutingIdentity,
        isExecutable: (String) -> Bool = FileManager.default.isExecutableFile(atPath:)
    ) -> String? {
        switch identity.kind {
        case .legacy:
            if let captured = identity.binaryPath,
               isHerdrBinaryPath(captured),
               isExecutable(captured) {
                return captured
            }
            return [
                "/opt/homebrew/bin/herdr",
                "/usr/local/bin/herdr",
                NSHomeDirectory() + "/.local/bin/herdr",
                "/usr/bin/herdr",
            ].first(where: isExecutable)
        case .desktop:
            return [
                "/Applications/Herdr.app/Contents/MacOS/herdr-app",
                NSHomeDirectory() + "/Applications/Herdr.app/Contents/MacOS/herdr-app",
                "/opt/homebrew/bin/herdr-app",
                "/usr/local/bin/herdr-app",
                NSHomeDirectory() + "/.local/bin/herdr-app",
                "/usr/bin/herdr-app",
            ].first(where: isExecutable)
        }
    }

    /// The captured path arrives in a hook payload (`_herdr_bin_path`) and is
    /// run on its own, every time Smart Suppress looks at the session — so it
    /// is trusted for where Herdr is installed, never for what it is: only an
    /// absolute path to a file called `herdr` is accepted.
    static func isHerdrBinaryPath(_ path: String) -> Bool {
        path.hasPrefix("/") && (path as NSString).lastPathComponent == "herdr"
    }

    /// Checks whether a `herdr-app` JSON response carries an `"error"` field
    /// (e.g. `{"error":"no running terminal ..."}` on a stale terminal id).
    static func responseHasError(_ data: Data) -> Bool {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let error = json["error"] else {
            return false
        }
        if error is NSNull { return false }
        if let message = error as? String {
            return !message.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
        return true
    }

    /// Extracts the focused terminal id from `herdr-app status` JSON output.
    /// Accepts flat or `result`/`focused`-nested shapes while rejecting error payloads.
    static func parseDesktopFocusedTerminalId(from data: Data) -> String? {
        guard !responseHasError(data),
              let raw = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return nil
        }
        let root = (raw["result"] as? [String: Any])
            ?? (raw["data"] as? [String: Any])
            ?? raw

        func nonEmpty(_ value: Any?) -> String? {
            guard let text = value as? String else { return nil }
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? nil : trimmed
        }

        func terminalId(in dict: [String: Any]) -> String? {
            for key in ["terminal_id", "terminalId", "terminal", "id"] {
                if let id = nonEmpty(dict[key]) { return id }
            }
            for nestedKey in ["pane", "agent", "terminal"] {
                if let nested = dict[nestedKey] as? [String: Any] {
                    for key in ["terminal_id", "terminalId", "terminal", "id"] {
                        if let id = nonEmpty(nested[key]) { return id }
                    }
                }
            }
            return nil
        }

        for key in ["focused_terminal_id", "focusedTerminalId", "terminal_id", "terminalId", "terminal"] {
            if let id = nonEmpty(root[key]) { return id }
        }
        for key in ["focused", "active"] {
            if let dict = root[key] as? [String: Any], let id = terminalId(in: dict) {
                return id
            }
        }
        for key in ["pane", "agent"] {
            if let dict = root[key] as? [String: Any],
               dict["focused"] as? Bool != false,
               let id = terminalId(in: dict) {
                return id
            }
        }
        // `herdr-app status` itself: `"agent": "t2z"`, the terminal shown.
        return nonEmpty(root["agent"])
    }

    private static func productionRunner(
        path: String,
        args: [String],
        env: [String: String],
        timeout: TimeInterval
    ) -> Data? {
        ProcessRunner.run(path: path, args: args, env: env, timeout: timeout)
    }
}
