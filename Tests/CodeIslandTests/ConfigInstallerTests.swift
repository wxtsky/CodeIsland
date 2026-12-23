import XCTest
@testable import CodeIsland
import CodeIslandCore
import Yams

final class ConfigInstallerTests: XCTestCase {
    private func yamlRootDict(_ yaml: String, file: StaticString = #filePath, line: UInt = #line) throws -> [String: Any] {
        let any = try XCTUnwrap(try Yams.load(yaml: yaml), file: file, line: line)
        if let d = any as? [String: Any] { return d }
        if let d = any as? [AnyHashable: Any] {
            var out: [String: Any] = [:]
            out.reserveCapacity(d.count)
            for (k, v) in d {
                guard let ks = k as? String else { continue }
                out[ks] = v
            }
            return out
        }
        XCTFail("YAML root is not a mapping", file: file, line: line)
        return [:]
    }

    private func yamlHooks(_ yaml: String, file: StaticString = #filePath, line: UInt = #line) throws -> [[String: Any]] {
        let root = try yamlRootDict(yaml, file: file, line: line)
        let hooksAny = try XCTUnwrap(root["hooks"], file: file, line: line)
        let hooks = try XCTUnwrap(hooksAny as? [Any], file: file, line: line)
        return hooks.compactMap { $0 as? [String: Any] }
    }

    func testQoderConfigIncludesPermissionRequestHook() throws {
        let cli = try XCTUnwrap(ConfigInstaller.allCLIs.first { $0.source == "qoder" })
        XCTAssertEqual(cli.format, .claude)
        XCTAssertEqual(cli.configPath, ".qoder/settings.json")
        let permission = try XCTUnwrap(cli.events.first { $0.0 == "PermissionRequest" })
        XCTAssertEqual(permission.1, 86400)
        XCTAssertFalse(permission.2)
    }

    func testRemoveManagedHookEntriesAlsoPrunesLegacyVibeIslandHooks() throws {
        let hooks: [String: Any] = [
            "SessionEnd": [
                [
                    "hooks": [
                        [
                            "command": "/Users/test/.vibe-island/bin/vibe-island-bridge --source claude",
                            "type": "command",
                        ],
                    ],
                ],
                [
                    "matcher": "",
                    "hooks": [
                        [
                            "command": "~/.claude/hooks/codeisland-hook.sh",
                            "timeout": 5,
                            "type": "command",
                        ],
                    ],
                ],
                [
                    "matcher": "",
                    "hooks": [
                        [
                            "async": true,
                            "command": "~/.claude/hooks/bark-notify.sh",
                            "timeout": 10,
                            "type": "command",
                        ],
                    ],
                ],
            ],
        ]

        let cleaned = ConfigInstaller.removeManagedHookEntries(from: hooks)
        let sessionEnd = try XCTUnwrap(cleaned["SessionEnd"] as? [[String: Any]])

        XCTAssertEqual(sessionEnd.count, 1)
        let remainingHooks = try XCTUnwrap(sessionEnd.first?["hooks"] as? [[String: Any]])
        XCTAssertEqual(remainingHooks.count, 1)
        XCTAssertEqual(remainingHooks.first?["command"] as? String, "~/.claude/hooks/bark-notify.sh")
    }

    func testFlatExternalHooksPassEventFlagToBridge() throws {
        let fm = FileManager.default
        let tempDir = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tempDir) }

        let configPath = tempDir.appendingPathComponent("hooks.json").path
        let cli = CLIConfig(
            name: "Cursor",
            source: "cursor",
            configPath: configPath,
            configKey: "hooks",
            format: .flat,
            events: [("afterAgentResponse", 5, false)]
        )

        XCTAssertTrue(ConfigInstaller.installExternalHooks(cli: cli, fm: fm))

        let data = try XCTUnwrap(fm.contents(atPath: configPath))
        let root = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let hooks = try XCTUnwrap(root["hooks"] as? [String: Any])
        let entries = try XCTUnwrap(hooks["afterAgentResponse"] as? [[String: Any]])
        let command = try XCTUnwrap(entries.first?["command"] as? String)
        XCTAssertTrue(command.contains("codeisland-bridge --source cursor"))
        XCTAssertTrue(command.contains("--event afterAgentResponse"))
    }

    func testTraecliJsonExternalHooksPassEventFlagToBridge() throws {
        let fm = FileManager.default
        let tempDir = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tempDir) }

        let configPath = tempDir.appendingPathComponent("hooks.json").path
        let cli = CLIConfig(
            name: "Custom TraeCli",
            source: "traecli",
            configPath: configPath,
            configKey: "hooks",
            format: .traecli,
            events: [("stop", 5, false)]
        )

        XCTAssertTrue(ConfigInstaller.installExternalHooks(cli: cli, fm: fm))

        let data = try XCTUnwrap(fm.contents(atPath: configPath))
        let root = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let hooks = try XCTUnwrap(root["hooks"] as? [String: Any])
        let entries = try XCTUnwrap(hooks["stop"] as? [[String: Any]])
        let command = try XCTUnwrap(entries.first?["command"] as? String)
        XCTAssertTrue(command.contains("codeisland-bridge --source traecli"))
        XCTAssertTrue(command.contains("--event stop"))
    }

    func testReinstallingUnchangedExternalHooksLeavesTheFileAlone() throws {
        let fm = FileManager.default
        let tempDir = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tempDir) }

        let configPath = tempDir.appendingPathComponent("settings.json").path
        let cli = CLIConfig(
            name: "Qwen Code",
            source: "qwen",
            configPath: configPath,
            configKey: "hooks",
            format: .claude,
            events: [("PreToolUse", 5, false), ("PostToolUse", 5, false), ("Stop", 5, false)]
        )
        XCTAssertTrue(ConfigInstaller.installExternalHooks(cli: cli, fm: fm))

        // What another launch wrote: the same document with its keys in
        // another order (each process orders our dictionaries differently).
        let installed = try XCTUnwrap(fm.contents(atPath: configPath))
        var root = try XCTUnwrap(JSONSerialization.jsonObject(with: installed) as? [String: Any])
        let reordered = try JSONSerialization.data(withJSONObject: root, options: [.prettyPrinted, .sortedKeys])
        try reordered.write(to: URL(fileURLWithPath: configPath))
        let past = Date(timeIntervalSince1970: 1_000_000_000)
        try fm.setAttributes([.modificationDate: past], ofItemAtPath: configPath)

        XCTAssertTrue(ConfigInstaller.installExternalHooks(cli: cli, fm: fm))
        XCTAssertEqual(fm.contents(atPath: configPath), reordered)
        XCTAssertEqual(try fm.attributesOfItem(atPath: configPath)[.modificationDate] as? Date, past)

        // A file that is missing something still gets it back.
        var hooks = try XCTUnwrap(root["hooks"] as? [String: Any])
        hooks["Stop"] = nil
        root["hooks"] = hooks
        try JSONSerialization.data(withJSONObject: root, options: [.prettyPrinted]).write(to: URL(fileURLWithPath: configPath))
        try fm.setAttributes([.modificationDate: past], ofItemAtPath: configPath)

        XCTAssertTrue(ConfigInstaller.installExternalHooks(cli: cli, fm: fm))
        let repaired = try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(fm.contents(atPath: configPath))) as? [String: Any])
        XCTAssertNotNil((repaired["hooks"] as? [String: Any])?["Stop"])
        XCTAssertNotEqual(try fm.attributesOfItem(atPath: configPath)[.modificationDate] as? Date, past)
    }

    func testCodexSessionEndTimeoutRespectsTeardownCapAndRepairsStaleConfig() throws {
        let fm = FileManager.default
        let tempDir = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tempDir) }

        let staleConfig = """
        {
          "hooks": {
            "SessionEnd": [
              {
                "hooks": [
                  {
                    "type": "command",
                    "command": "/Users/test/.codeisland/codeisland-bridge --source codex",
                    "timeout": 5
                  }
                ]
              }
            ]
          }
        }
        """
        let configPath = tempDir.appendingPathComponent("hooks.json")
        try staleConfig.write(to: configPath, atomically: true, encoding: .utf8)

        var codex = try XCTUnwrap(ConfigInstaller.allCLIs.first { $0.source == "codex" })
        let tempPath = tempDir.path
        codex.rootOverride = { tempPath }

        let configuredTimeout = try XCTUnwrap(codex.events.first { $0.0 == "SessionEnd" }?.1)
        XCTAssertEqual(configuredTimeout, 3)
        XCTAssertTrue(ConfigInstaller.installExternalHooks(cli: codex, fm: fm))

        let data = try Data(contentsOf: configPath)
        let root = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let hooks = try XCTUnwrap(root["hooks"] as? [String: Any])
        let sessionEnd = try XCTUnwrap(hooks["SessionEnd"] as? [[String: Any]])
        let hookList = try XCTUnwrap(sessionEnd.first?["hooks"] as? [[String: Any]])
        XCTAssertEqual(hookList.first?["timeout"] as? Int, 3)
    }

    func testCodexRegistersEverySupportedLifecycleEvent() throws {
        let codex = try XCTUnwrap(ConfigInstaller.allCLIs.first { $0.source == "codex" })
        let configured = Set(codex.events.map { $0.0 })
        let expected: Set<String> = [
            "PreToolUse", "PermissionRequest", "PostToolUse", "PreCompact",
            "PostCompact", "SessionStart", "SessionEnd", "SubagentStart",
            "SubagentStop", "UserPromptSubmit", "Stop", "Interrupt",
        ]

        XCTAssertEqual(configured, expected)
    }

    func testTraeIDEHooksUseOfficialNestedSchema() throws {
        let fm = FileManager.default
        let tempDir = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tempDir) }

        let configPath = tempDir.appendingPathComponent("hooks.json").path
        let cli = CLIConfig(
            name: "Trae",
            source: "trae",
            configPath: configPath,
            configKey: "hooks",
            format: .traeIDE,
            events: [("UserPromptSubmit", 5, false)]
        )

        XCTAssertTrue(ConfigInstaller.installExternalHooks(cli: cli, fm: fm))

        let data = try XCTUnwrap(fm.contents(atPath: configPath))
        let root = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(root["version"] as? Int, 1)
        let hooks = try XCTUnwrap(root["hooks"] as? [String: Any])
        let entries = try XCTUnwrap(hooks["UserPromptSubmit"] as? [[String: Any]])
        let entry = try XCTUnwrap(entries.first)
        XCTAssertEqual(entry["matcher"] as? String, "*")
        XCTAssertEqual(entry["loop_limit"] as? Int, 5)
        let hookList = try XCTUnwrap(entry["hooks"] as? [[String: Any]])
        let hook = try XCTUnwrap(hookList.first)
        XCTAssertEqual(hook["type"] as? String, "command")
        XCTAssertEqual(hook["timeout"] as? Int, 5)
        let command = try XCTUnwrap(hook["command"] as? String)
        XCTAssertTrue(command.contains("codeisland-bridge --source trae"))
        XCTAssertTrue(command.contains("--event UserPromptSubmit"))
    }

    /// Both TRAE editions document the same six Claude-style events
    /// (docs.trae.ai/ide/hook-configuration-reference and
    /// docs.trae.cn/ide_hook-configuration-reference), so the international
    /// and CN built-ins share `.traeIDE` and differ only by config root.
    func testBuiltInTraeEditionsInstallTheDocumentedTraeCodeEvents() throws {
        let documented = ["SessionStart", "UserPromptSubmit", "PreToolUse", "PostToolUse", "Stop", "Notification"]
        XCTAssertEqual(ConfigInstaller.defaultEvents(for: .traeIDE).map { $0.0 }, documented)

        for (source, path) in [("trae", ".trae/hooks.json"), ("traecn", ".trae-cn/hooks.json")] {
            let cli = try XCTUnwrap(ConfigInstaller.allCLIs.first { $0.source == source }, source)
            XCTAssertEqual(cli.configPath, path, source)
            XCTAssertEqual(cli.format.storageValue, HookFormat.traeIDE.storageValue, source)
            XCTAssertEqual(cli.events.map { $0.0 }, documented, source)
            // Notification is async in TRAE and its stdout is ignored, so a
            // long "blocking" timeout would only hold a bridge process open.
            XCTAssertTrue(cli.events.allSatisfy { $0.1 == 5 }, source)
        }
    }

    /// `.flat` is Cursor's own schema and must keep its camelCase events now
    /// that `.traeIDE` no longer shares them.
    func testFlatFormatKeepsCursorEventsSeparateFromTraeIDE() throws {
        let flat = ConfigInstaller.defaultEvents(for: .flat).map { $0.0 }
        XCTAssertEqual(flat, [
            "beforeSubmitPrompt", "beforeShellExecution", "afterShellExecution",
            "beforeReadFile", "afterFileEdit", "beforeMCPExecution",
            "afterMCPExecution", "afterAgentThought", "afterAgentResponse", "stop",
        ])
        let trae = Set(ConfigInstaller.defaultEvents(for: .traeIDE).map { $0.0 })
        XCTAssertTrue(trae.isDisjoint(with: flat))

        let cursor = try XCTUnwrap(ConfigInstaller.allCLIs.first { $0.source == "cursor" })
        XCTAssertEqual(cursor.events.map { $0.0 }, flat)
    }

    /// Upgrading from the Cursor-style list must not leave dead CodeIsland
    /// entries under keys TraeCode never fires, while the user's own hooks
    /// (under any key) survive.
    func testTraeIDEInstallDropsLegacyCursorStyleEntries() throws {
        let fm = FileManager.default
        let tempDir = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tempDir) }

        let bridge = "\(NSHomeDirectory())/.codeisland/codeisland-bridge --source traecn"
        let configPath = tempDir.appendingPathComponent("hooks.json").path
        let legacy = """
        {
          "hooks": {
            "beforeReadFile": [
              {"matcher": "*", "loop_limit": 5, "hooks": [{"type": "command", "command": "\(bridge) --event beforeReadFile", "timeout": 5}]}
            ],
            "stop": [
              {"command": "\(bridge) --event stop"}
            ],
            "beforeSubmitPrompt": [
              {"matcher": "*", "loop_limit": 5, "hooks": [{"type": "command", "command": "\(bridge) --event beforeSubmitPrompt", "timeout": 5}]},
              {"hooks": [{"type": "command", "command": "/usr/local/bin/user-prompt-hook"}]}
            ],
            "Stop": [
              {"loop_limit": 3, "hooks": [{"type": "command", "command": "/usr/local/bin/user-stop", "timeout": 60}]}
            ]
          }
        }
        """
        try legacy.write(toFile: configPath, atomically: true, encoding: .utf8)

        let cli = CLIConfig(
            name: "Trae CN",
            source: "traecn",
            configPath: configPath,
            configKey: "hooks",
            format: .traeIDE,
            events: ConfigInstaller.defaultEvents(for: .traeIDE)
        )
        XCTAssertTrue(ConfigInstaller.installExternalHooks(cli: cli, fm: fm))

        let data = try XCTUnwrap(fm.contents(atPath: configPath))
        let root = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(root["version"] as? Int, 1)
        let hooks = try XCTUnwrap(root["hooks"] as? [String: Any])

        func commands(_ key: String) -> [String] {
            (hooks[key] as? [[String: Any]] ?? []).flatMap { entry -> [String] in
                if let list = entry["hooks"] as? [[String: Any]] {
                    return list.compactMap { $0["command"] as? String }
                }
                return [entry["command"] as? String].compactMap { $0 }
            }
        }

        XCTAssertNil(hooks["beforeReadFile"])
        XCTAssertNil(hooks["stop"])
        XCTAssertEqual(commands("beforeSubmitPrompt"), ["/usr/local/bin/user-prompt-hook"])

        for (event, _, _) in cli.events {
            let ours = commands(event).filter { $0.contains("codeisland-bridge") }
            XCTAssertEqual(ours, ["\(bridge) --event \(event)"], event)
        }
        XCTAssertTrue(commands("Stop").contains("/usr/local/bin/user-stop"))
    }

    func testTraeCLINextUsesTraeXHooksSchema() throws {
        let cli = try XCTUnwrap(ConfigInstaller.allCLIs.first { $0.source == "traecli-next" })

        XCTAssertEqual(cli.configPath, ".trae/cli/hooks.json")
        XCTAssertEqual(cli.format.storageValue, HookFormat.nested.storageValue)
        XCTAssertEqual(cli.bridgeSourceOverride, "traecli")

        let eventNames = cli.events.map { $0.0 }
        XCTAssertTrue(eventNames.contains("PreToolUse"))
        XCTAssertTrue(eventNames.contains("PermissionRequest"))
        XCTAssertTrue(eventNames.contains("PostToolUseFailure"))
        XCTAssertFalse(eventNames.contains("beforeReadFile"))
    }

    func testTraeCLINextInstallUsesSupportedEventsAndCleansLegacyIDEEvents() throws {
        let fm = FileManager.default
        let tempDir = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let configDir = tempDir.appendingPathComponent(".trae/cli")
        try fm.createDirectory(at: configDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tempDir) }

        let configPath = configDir.appendingPathComponent("hooks.json").path
        let legacy = """
        {
          "hooks": {
            "beforeReadFile": [
              {
                "matcher": "*",
                "loop_limit": 5,
                "hooks": [
                  {
                    "type": "command",
                    "command": "\(NSHomeDirectory())/.codeisland/codeisland-bridge --source trae --event beforeReadFile",
                    "timeout": 5
                  }
                ]
              }
            ],
            "Stop": [
              {
                "hooks": [
                  {
                    "type": "command",
                    "command": "/usr/local/bin/user-stop",
                    "timeout": 5
                  }
                ]
              }
            ]
          }
        }
        """
        try legacy.write(toFile: configPath, atomically: true, encoding: .utf8)

        let cli = CLIConfig(
            name: "Trae CLI Next",
            source: "traecli-next",
            configPath: configPath,
            configKey: "hooks",
            format: .nested,
            events: [
                ("PreToolUse", 5, false),
                ("PermissionRequest", 86400, false),
                ("Stop", 5, false),
            ],
            bridgeSourceOverride: "traecli"
        )

        XCTAssertTrue(ConfigInstaller.installExternalHooks(cli: cli, fm: fm))

        let data = try XCTUnwrap(fm.contents(atPath: configPath))
        let root = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let hooks = try XCTUnwrap(root["hooks"] as? [String: Any])
        XCTAssertNil(hooks["beforeReadFile"])
        XCTAssertNotNil(hooks["PreToolUse"])
        XCTAssertNotNil(hooks["PermissionRequest"])

        let preToolUse = try XCTUnwrap(hooks["PreToolUse"] as? [[String: Any]])
        let hookList = try XCTUnwrap(preToolUse.first?["hooks"] as? [[String: Any]])
        let command = try XCTUnwrap(hookList.first?["command"] as? String)
        XCTAssertTrue(command.contains("codeisland-bridge --source traecli"))
        XCTAssertTrue(command.contains("--event PreToolUse"))

        let stopEntries = try XCTUnwrap(hooks["Stop"] as? [[String: Any]])
        XCTAssertTrue(stopEntries.contains {
            (($0["hooks"] as? [[String: Any]])?.first?["command"] as? String) == "/usr/local/bin/user-stop"
        })
    }

    func testTraeIDEInstallMigratesOldFlatCodeIslandEntry() throws {
        let fm = FileManager.default
        let tempDir = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tempDir) }

        let configPath = tempDir.appendingPathComponent("hooks.json").path
        let old = """
        {
          "hooks": {
            "beforeSubmitPrompt": [
              {"command": "\(NSHomeDirectory())/.codeisland/codeisland-bridge --source trae --event beforeSubmitPrompt"},
              {"command": "/usr/local/bin/user-hook"}
            ]
          }
        }
        """
        try old.write(toFile: configPath, atomically: true, encoding: .utf8)

        let cli = CLIConfig(
            name: "Trae",
            source: "trae",
            configPath: configPath,
            configKey: "hooks",
            format: .traeIDE,
            events: [("beforeSubmitPrompt", 5, false)]
        )

        XCTAssertTrue(ConfigInstaller.installExternalHooks(cli: cli, fm: fm))

        let data = try XCTUnwrap(fm.contents(atPath: configPath))
        let root = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(root["version"] as? Int, 1)
        let hooks = try XCTUnwrap(root["hooks"] as? [String: Any])
        let entries = try XCTUnwrap(hooks["beforeSubmitPrompt"] as? [[String: Any]])
        let codeIslandEntries = entries.filter { entry in
            if let command = entry["command"] as? String {
                return command.contains("codeisland-bridge")
            }
            if let hookList = entry["hooks"] as? [[String: Any]] {
                return hookList.contains { ($0["command"] as? String ?? "").contains("codeisland-bridge") }
            }
            return false
        }
        XCTAssertEqual(codeIslandEntries.count, 1)
        XCTAssertTrue(entries.contains { ($0["command"] as? String) == "/usr/local/bin/user-hook" })
    }

    // MARK: - Kimi Code CLI TOML hooks

    func testRemoveKimiHooksPreservesNonCodeIslandBlocks() {
        let toml = """
        default_model = "kimi-k2-5"

        [[hooks]]
        event = "Stop"
        command = "/Users/test/.codeisland/codeisland-bridge --source kimi"
        timeout = 5

        [[mcpServers]]
        name = "test"
        command = "npx"

        [[hooks]]
        event = "UserPromptSubmit"
        command = "echo hello"
        timeout = 1
        """

        let cleaned = ConfigInstaller.removeKimiHooks(from: toml)
        XCTAssertFalse(cleaned.contains("codeisland-bridge"))
        XCTAssertTrue(cleaned.contains("[[mcpServers]]"))
        XCTAssertTrue(cleaned.contains("echo hello"))
        XCTAssertTrue(cleaned.contains("default_model"))
    }

    /// Our table ends at its last key = value line: a note the user wrote
    /// after it is theirs and stays, with the spacing around it.
    func testRemoveKimiHooksKeepsTheUsersNoteAfterOurTable() {
        let toml = """
        default_model = "kimi-k2-5"

        [[hooks]]
        event = "Stop"
        command = "/Users/test/.codeisland/codeisland-bridge --source kimi"
        timeout = 5

        # The MCP server below needs the VPN.
        [[mcpServers]]
        name = "test"

        [[hooks]]
        event = "SessionEnd"
        command = "/Users/test/.codeisland/codeisland-bridge --source kimi"
        timeout = 5
        # Last edited by hand.
        """

        XCTAssertEqual(ConfigInstaller.removeKimiHooks(from: toml), """
        default_model = "kimi-k2-5"

        # The MCP server below needs the VPN.
        [[mcpServers]]
        name = "test"
        # Last edited by hand.
        """)
    }

    /// Installing again leaves the user's lines as they were, ours once.
    func testReinstallingKimiHooksKeepsTheUsersLines() throws {
        let fm = FileManager.default
        let dir = fm.temporaryDirectory.appendingPathComponent("kimi-note-\(UUID().uuidString)")
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: dir) }
        let path = dir.appendingPathComponent("config.toml").path
        let mine = "default_model = \"kimi-k2-5\"\n\n[[mcpServers]]\nname = \"test\"\n"
        fm.createFile(atPath: path, contents: Data(mine.utf8))
        let cli = CLIConfig(
            name: "Kimi Code CLI", source: "kimi", configPath: path, configKey: "hooks",
            format: .kimi, events: ConfigInstaller.defaultEvents(for: .kimi)
        )
        XCTAssertTrue(ConfigInstaller.installKimiHooks(cli: cli, fm: fm))
        let note = "\n# Last edited by hand.\n"
        try (String(contentsOfFile: path, encoding: .utf8) + note).write(toFile: path, atomically: true, encoding: .utf8)
        XCTAssertTrue(ConfigInstaller.installKimiHooks(cli: cli, fm: fm))
        XCTAssertTrue(ConfigInstaller.installKimiHooks(cli: cli, fm: fm))

        let contents = try String(contentsOfFile: path, encoding: .utf8)
        XCTAssertTrue(contents.hasPrefix(mine + "\n# Last edited by hand.\n\n[[hooks]]"), contents)
        XCTAssertEqual(contents.components(separatedBy: "[[hooks]]").count - 1, ConfigInstaller.kimiEvents(for: cli).count)
        ConfigInstaller.uninstallHooks(cli: cli, fm: fm)
        XCTAssertEqual(try String(contentsOfFile: path, encoding: .utf8), mine + "\n# Last edited by hand.")
    }

    func testContentsContainsKimiHookDetectsInstalledEvent() {
        let toml = """
        [[hooks]]
        event = "PreToolUse"
        command = "/Users/test/.codeisland/codeisland-bridge --source kimi"
        timeout = 5
        matcher = ".*"

        [[hooks]]
        event = "Stop"
        command = "/Users/test/.codeisland/codeisland-bridge --source kimi"
        timeout = 5
        """

        XCTAssertTrue(ConfigInstaller.contentsContainsKimiHook(toml, event: "PreToolUse"))
        XCTAssertTrue(ConfigInstaller.contentsContainsKimiHook(toml, event: "Stop"))
        XCTAssertFalse(ConfigInstaller.contentsContainsKimiHook(toml, event: "SessionStart"))
    }

    func testKimiHomePrefersKimiCodeOverLegacy() throws {
        let fm = FileManager.default
        let tempHome = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at: tempHome, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tempHome) }

        // Simulate HOME via NSHomeDirectory is not overridable easily; exercise
        // path helpers against the real home by checking relative naming only.
        let modern = ConfigInstaller.kimiCodeHome()
        let legacy = ConfigInstaller.kimiLegacyHome()
        XCTAssertTrue(modern.hasSuffix("/.kimi-code"))
        XCTAssertTrue(legacy.hasSuffix("/.kimi"))
        XCTAssertNotEqual(modern, legacy)

        // When ~/.kimi-code exists on this machine (kimi-code install), presence
        // and preferred home must point at the modern root.
        if fm.fileExists(atPath: modern) {
            XCTAssertTrue(ConfigInstaller.kimiPresenceDetected())
            XCTAssertEqual(ConfigInstaller.kimiHome(), modern)
            XCTAssertTrue(ConfigInstaller.cliExists(source: "kimi"))
            XCTAssertEqual(ConfigInstaller.displayKimiConfigPath(), "~/.kimi-code/config.toml")
        }
    }

    func testKimiHookFormatEvents() {
        let events = ConfigInstaller.defaultEvents(for: .kimi)
        let eventNames = events.map { $0.0 }
        XCTAssertTrue(eventNames.contains("UserPromptSubmit"))
        XCTAssertTrue(eventNames.contains("PreToolUse"))
        XCTAssertTrue(eventNames.contains("PostToolUse"))
        XCTAssertTrue(eventNames.contains("PostToolUseFailure"))
        XCTAssertFalse(
            eventNames.contains("PermissionRequest"),
            "the shared table is what kimi-cli takes too; Kimi Code's own hooks come from kimiEvents(for:)"
        )
        XCTAssertTrue(eventNames.contains("Stop"))
        XCTAssertTrue(eventNames.contains("SessionStart"))
        XCTAssertTrue(eventNames.contains("SessionEnd"))
        XCTAssertTrue(eventNames.contains("Notification"))
        XCTAssertTrue(eventNames.contains("PreCompact"))

        let notificationTimeout = events.first { $0.0 == "Notification" }?.1
        XCTAssertEqual(notificationTimeout, 600, "Kimi max timeout is 600")
    }

    /// Hermetic integration test: uses a temporary directory instead of touching
    /// ~/.kimi-code/config.toml (or legacy ~/.kimi/config.toml).
    func testInstallKimiHooksIntegration() throws {
        let fm = FileManager.default
        let tempDir = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tempDir) }

        let configPath = tempDir.appendingPathComponent("config.toml").path
        let originalScalar = "hooks = [\"UserPromptSubmit\"]\n"
        fm.createFile(atPath: configPath, contents: originalScalar.data(using: .utf8))

        let cli = CLIConfig(
            name: "Kimi Code CLI",
            source: "kimi",
            configPath: configPath,
            configKey: "hooks",
            format: .kimi,
            events: ConfigInstaller.defaultEvents(for: .kimi)
        )

        // Install hooks
        XCTAssertTrue(ConfigInstaller.installKimiHooks(cli: cli, fm: fm))

        // Verify file contents
        let data = try XCTUnwrap(fm.contents(atPath: configPath))
        let installed = try XCTUnwrap(String(data: data, encoding: .utf8))

        XCTAssertTrue(installed.contains("[[hooks]]"))
        XCTAssertTrue(installed.contains("event = \"PreToolUse\""))
        XCTAssertTrue(installed.contains("event = \"Stop\""))
        XCTAssertTrue(installed.contains("codeisland-bridge --source kimi"))
        XCTAssertFalse(installed.contains("\nhooks = "), "Scalar hooks key should be commented out to avoid TOML duplicate key error")
        XCTAssertTrue(installed.contains("# hooks ="), "Legacy scalar hooks should be preserved as comments")

        // Uninstall and verify legacy hooks are restored
        ConfigInstaller.uninstallHooks(cli: cli, fm: fm)
        let uninstalledData = try XCTUnwrap(fm.contents(atPath: configPath))
        let uninstalled = try XCTUnwrap(String(data: uninstalledData, encoding: .utf8))

        XCTAssertTrue(uninstalled.contains("hooks = [\"UserPromptSubmit\"]"), "Legacy scalar hooks should be restored after uninstall")
        XCTAssertFalse(uninstalled.contains("codeisland-bridge"), "CodeIsland hooks should be removed after uninstall")
    }

    /// Migrated users may keep hooks under ~/.kimi while ~/.kimi-code/config.toml
    /// has none. Status must follow the preferred (install) path only — not ANY home.
    func testKimiHooksInstalledIgnoresLegacyWhenPreferredPathLacksHooks() throws {
        let fm = FileManager.default
        let tempDir = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tempDir) }

        let modernPath = tempDir.appendingPathComponent("modern-config.toml").path
        let legacyPath = tempDir.appendingPathComponent("legacy-config.toml").path
        // Preferred home config: present but no CodeIsland hooks.
        fm.createFile(atPath: modernPath, contents: Data("model = \"kimi\"\n".utf8))

        let events = ConfigInstaller.defaultEvents(for: .kimi)
        let legacyCli = CLIConfig(
            name: "Kimi Code CLI",
            source: "kimi",
            configPath: legacyPath,
            configKey: "hooks",
            format: .kimi,
            events: events
        )
        XCTAssertTrue(ConfigInstaller.installKimiHooks(cli: legacyCli, fm: fm))
        XCTAssertTrue(
            ConfigInstaller.isKimiHooksInstalled(at: legacyPath, cli: legacyCli, fm: fm),
            "Sanity: legacy path with hooks reports installed"
        )
        XCTAssertFalse(
            ConfigInstaller.isKimiHooksInstalled(at: modernPath, cli: legacyCli, fm: fm),
            "Preferred path without hooks must not report installed just because legacy has hooks"
        )
    }

    /// Locks status to a single install-target path (no modern∪legacy OR).
    func testKimiHooksStatusConfigPathsIsExactlyCliFullPath() {
        let preferred = "/tmp/hermetic-kimi-code/config.toml"
        let cli = CLIConfig(
            name: "Kimi Code CLI",
            source: "kimi",
            configPath: preferred,
            configKey: "hooks",
            format: .kimi,
            events: ConfigInstaller.defaultEvents(for: .kimi)
        )
        let paths = ConfigInstaller.kimiHooksStatusConfigPaths(for: cli)
        XCTAssertEqual(paths, [preferred])
        XCTAssertEqual(paths.count, 1, "Status must never OR multiple kimi homes")
        XCTAssertFalse(
            paths.contains { $0.hasSuffix("/.kimi/config.toml") && $0 != preferred },
            "Must not quietly include legacy home alongside preferred path"
        )
    }

    func testKimiHooksInstalledTrueWhenPreferredPathHasHooks() throws {
        let fm = FileManager.default
        let tempDir = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tempDir) }

        let configPath = tempDir.appendingPathComponent("config.toml").path
        let events = ConfigInstaller.defaultEvents(for: .kimi)
        let cli = CLIConfig(
            name: "Kimi Code CLI",
            source: "kimi",
            configPath: configPath,
            configKey: "hooks",
            format: .kimi,
            events: events
        )
        XCTAssertTrue(ConfigInstaller.installKimiHooks(cli: cli, fm: fm))
        XCTAssertTrue(ConfigInstaller.isKimiHooksInstalled(at: configPath, cli: cli, fm: fm))
    }

    func testMergeCocoHooksAppendsHooksSectionWhenMissing() {
        let original = "model:\n    name: GPT-5.4\n"

        let merged = ConfigInstaller.mergeTraecliHooks(into: original)

        let hooks = try! yamlHooks(merged)
        XCTAssertEqual(hooks.count, 1)
        let cmd = hooks.first?["command"] as? String
        XCTAssertTrue(cmd?.contains("codeisland-bridge --source traecli") ?? false)

        // Managed block should be a SINGLE hook with multiple matchers. TraeCli may de-dup by
        // (type + command), so emitting one hook per event can drop most events.
        let matchers = hooks.first?["matchers"] as? [Any]
        let events = (matchers ?? []).compactMap { ($0 as? [String: Any])?["event"] as? String }
        XCTAssertTrue(events.contains("permission_request"))
        XCTAssertTrue(events.contains("pre_tool_use"))
        XCTAssertTrue(events.contains("post_tool_use"))
        XCTAssertTrue(events.contains("stop"))
    }

    func testMergeCocoHooksReplacesExistingManagedBlockWithoutTouchingUserHooks() {
        let original = """
hooks:
  - type: command
    command: 'echo user-hook'
    matchers:
      - event: stop
  - type: command
    command: '\(NSHomeDirectory())/.codeisland/codeisland-bridge --source traecli'
    timeout: '86400s'
    matchers:
      - event: session_start
      - event: session_end
      - event: user_prompt_submit
      - event: pre_tool_use
      - event: post_tool_use
      - event: post_tool_use_failure
      - event: permission_request
      - event: notification
      - event: subagent_start
      - event: subagent_stop
      - event: stop
      - event: pre_compact
      - event: post_compact
"""

        let merged = ConfigInstaller.mergeTraecliHooks(into: original)

        let hooks = try! yamlHooks(merged)
        let commands = hooks.compactMap { $0["command"] as? String }
        XCTAssertTrue(commands.contains("echo user-hook"))

        // New managed block should still contain a traecli bridge command.
        XCTAssertEqual(commands.filter { $0.contains("codeisland-bridge") && $0.contains("--source traecli") }.count, 1)
        XCTAssertEqual(hooks.count, 2)
    }

    func testMergeTraecliHooksRemovesQuotedBridgeCommandToAvoidDuplicates() {
        let bridge = "\(NSHomeDirectory())/.codeisland/codeisland-bridge"
        let original = """
hooks:
  - type: command
    command: '\"\(bridge)\" --source traecli'
    timeout: '86400s'
    matchers:
      - event: session_start
      - event: session_end
      - event: user_prompt_submit
      - event: pre_tool_use
      - event: post_tool_use
      - event: post_tool_use_failure
      - event: permission_request
      - event: notification
      - event: subagent_start
      - event: subagent_stop
      - event: stop
      - event: pre_compact
      - event: post_compact
"""

        let merged = ConfigInstaller.mergeTraecliHooks(into: original)

        let hooks = try! yamlHooks(merged)
        let commands = hooks.compactMap { $0["command"] as? String }
        XCTAssertEqual(commands.filter { $0.contains("codeisland-bridge") }.count, 1)
        XCTAssertEqual(commands.filter { $0.contains("--source traecli") }.count, 1)
    }

    func testMergeTraecliHooksHandlesHooksFlowSequenceWithoutBreakingYAML() {
        let original = "model: GPT-5.4\nhooks: []\n"
        let merged = ConfigInstaller.mergeTraecliHooks(into: original)

        // Should rewrite hooks into a list and inject our managed hook.
        let hooks = try! yamlHooks(merged)
        let commands = hooks.compactMap { $0["command"] as? String }
        XCTAssertEqual(commands.filter { $0.contains("--source traecli") }.count, 1)
    }

    func testMergeTraecliHooksNormalizesMixedIndentationToValidYAML() {
        // Simulate a user file with 4-space indented list items, which previously could
        // become invalid YAML when we injected a 2-space indented managed block.
        let original = """
model:
    name: GPT-5.4
hooks:
    - type: command
      command: echo user-hook
      matchers:
        - event: stop
"""

        let merged = ConfigInstaller.mergeTraecliHooks(into: original)
        // Must be parseable and must contain both user + managed hook.
        let hooks = try! yamlHooks(merged)
        let commands = hooks.compactMap { $0["command"] as? String }
        XCTAssertTrue(commands.contains("echo user-hook"))
        XCTAssertEqual(commands.filter { $0.contains("codeisland-bridge") && $0.contains("--source traecli") }.count, 1)
        XCTAssertEqual(hooks.count, 2)
    }

    func testMergeTraecliHooksIsIdempotent() {
        let original = "model: GPT-5.4\n"
        let once = ConfigInstaller.mergeTraecliHooks(into: original)
        let twice = ConfigInstaller.mergeTraecliHooks(into: once)
        XCTAssertEqual(once, twice)
    }

    func testMergeTraecliHooksPreservesUserCommentsAndKeyOrder() throws {
        let original = """
        # top-level comment about my config
        model: GPT-5.4
        # comment before hooks
        hooks:
          - type: command
            command: 'echo my-hook'  # inline comment
            matchers:
              - event: stop
        # trailing comment

        """

        let merged = ConfigInstaller.mergeTraecliHooks(into: original)

        // Surgical path must keep all three comments verbatim.
        XCTAssertTrue(merged.contains("# top-level comment about my config"),
                      "Top-level comment was stripped — surgical path likely fell through to Yams round-trip")
        XCTAssertTrue(merged.contains("# comment before hooks"))
        XCTAssertTrue(merged.contains("# inline comment"))
        XCTAssertTrue(merged.contains("# trailing comment"))

        // Original key `model:` must come before `hooks:` (Yams.dump would sort alphabetically).
        let modelIdx = try XCTUnwrap(merged.range(of: "model:")?.lowerBound)
        let hooksIdx = try XCTUnwrap(merged.range(of: "hooks:")?.lowerBound)
        XCTAssertLessThan(modelIdx, hooksIdx)

        // And both the user hook and the managed hook must be present + valid YAML.
        let hooks = try yamlHooks(merged)
        let commands = hooks.compactMap { $0["command"] as? String }
        XCTAssertTrue(commands.contains("echo my-hook"))
        XCTAssertEqual(commands.filter { $0.contains("--source traecli") }.count, 1)
    }

    func testMergeTraecliHooksRemovesManagedBlockEvenWithTrailingComments() {
        let original = """
hooks:
  - type: command # keep
    command: '\(NSHomeDirectory())/.codeisland/codeisland-bridge --source traecli'
    timeout: '86400s'
    matchers:
      - event: session_start
      - event: session_end
      - event: user_prompt_submit
      - event: pre_tool_use
      - event: post_tool_use
      - event: post_tool_use_failure
      - event: permission_request
      - event: notification
      - event: subagent_start
      - event: subagent_stop
      - event: stop
      - event: pre_compact
      - event: post_compact
  - type: command
    command: 'echo user-hook'
    matchers:
      - event: stop
"""

        let merged = ConfigInstaller.mergeTraecliHooks(into: original)

        let hooks = try! yamlHooks(merged)
        let commands = hooks.compactMap { $0["command"] as? String }
        XCTAssertTrue(commands.contains("echo user-hook"))
        XCTAssertEqual(commands.filter { $0.contains("--source traecli") }.count, 1)
    }

    func testRemoveManagedTraecliHooksDeletesHookWhenCommandMatches() {
        let original = """
hooks:
  # any legacy marker/comment line should be removed with the hook
  # CODEISLAND_MANAGED_TRAECLI_HOOK_BEGIN
  - type: command
    command: '\(NSHomeDirectory())/.codeisland/codeisland-bridge --source traecli'
    matchers:
      - event: stop
  # CODEISLAND_MANAGED_TRAECLI_HOOK_END
  # trailing comment should also be removed
"""

        let cleaned = ConfigInstaller.removeManagedTraecliHooks(from: original)

        XCTAssertFalse(cleaned.contains("codeisland-bridge --source traecli"))
        XCTAssertFalse(cleaned.contains("CODEISLAND_MANAGED_TRAECLI_HOOK"))
        XCTAssertFalse(cleaned.contains("trailing comment"))
    }

    func testRemoveManagedTraecliHooksDoesNotDeleteOtherCommands() {
        let original = """
hooks:
  - type: command
    command: 'echo user-hook'
    matchers:
      - event: stop
"""

        let cleaned = ConfigInstaller.removeManagedTraecliHooks(from: original)
        XCTAssertEqual(cleaned, original)
    }

    // MARK: - Hermes (#226)

    /// Hermes `hooks:` is a MAP of event -> [ {command, timeout} ], not a list.
    private func hermesHooksMap(_ yaml: String, file: StaticString = #filePath, line: UInt = #line) throws -> [String: [[String: Any]]] {
        let root = try yamlRootDict(yaml, file: file, line: line)
        let hooksAny = try XCTUnwrap(root["hooks"], file: file, line: line)
        guard let map = hooksAny as? [String: Any] else {
            // Yams may surface a [AnyHashable: Any]
            if let m = hooksAny as? [AnyHashable: Any] {
                var out: [String: [[String: Any]]] = [:]
                for (k, v) in m {
                    guard let ks = k as? String, let arr = v as? [Any] else { continue }
                    out[ks] = arr.compactMap { $0 as? [String: Any] }
                }
                return out
            }
            XCTFail("hooks is not a mapping", file: file, line: line)
            return [:]
        }
        var out: [String: [[String: Any]]] = [:]
        for (k, v) in map {
            guard let arr = v as? [Any] else { continue }
            out[k] = arr.compactMap { $0 as? [String: Any] }
        }
        return out
    }

    func testMergeHermesHooksAppendsMapWhenMissing() throws {
        let original = "model: hermes-4\n"

        let merged = ConfigInstaller.mergeHermesHooks(into: original)

        // User key preserved.
        XCTAssertTrue(merged.contains("model: hermes-4"))

        let hooks = try hermesHooksMap(merged)
        // Every status event registered under snake_case keys.
        for event in [
            "pre_tool_call", "post_tool_call", "pre_llm_call", "post_llm_call",
            "on_session_start", "on_session_end", "on_session_finalize", "subagent_stop",
        ] {
            let entries = try XCTUnwrap(hooks[event], "missing event \(event)")
            let cmd = entries.first?["command"] as? String
            XCTAssertTrue(cmd?.contains("codeisland-bridge --source hermes") ?? false,
                          "event \(event) command was \(String(describing: cmd))")
            // Timeout is a plain int (seconds), <= Hermes max of 300.
            let timeout = entries.first?["timeout"] as? Int
            XCTAssertNotNil(timeout)
            XCTAssertLessThanOrEqual(timeout ?? 999, 300)
        }
        // Must NOT use Claude-style settings.json shape (no nested "hooks"/"matcher").
        XCTAssertFalse(merged.contains("PermissionRequest"))
        XCTAssertFalse(merged.contains("UserPromptSubmit"))
    }

    func testMergeHermesHooksIsIdempotent() throws {
        let once = ConfigInstaller.mergeHermesHooks(into: "")
        let twice = ConfigInstaller.mergeHermesHooks(into: once)
        let hooks = try hermesHooksMap(twice)
        // Re-running must not duplicate our managed entry.
        let entries = try XCTUnwrap(hooks["pre_tool_call"])
        let ours = entries.filter { ($0["command"] as? String)?.contains("--source hermes") ?? false }
        XCTAssertEqual(ours.count, 1)
    }

    func testMergeHermesHooksPreservesUserHooksAndDropsStaleManaged() throws {
        let bridge = "\(NSHomeDirectory())/.codeisland/codeisland-bridge"
        let original = """
        hooks:
          pre_tool_call:
            - command: 'echo user-hook'
              timeout: 10
            - command: '\(bridge) --source hermes'
              timeout: 5
        hooks_auto_accept: false
        """

        let merged = ConfigInstaller.mergeHermesHooks(into: original)

        let hooks = try hermesHooksMap(merged)
        let preTool = try XCTUnwrap(hooks["pre_tool_call"])
        let commands = preTool.compactMap { $0["command"] as? String }
        // User hook preserved.
        XCTAssertTrue(commands.contains("echo user-hook"))
        // Exactly one of our managed entries (the stale one was replaced, not duplicated).
        XCTAssertEqual(commands.filter { $0.contains("codeisland-bridge") && $0.contains("--source hermes") }.count, 1)
        // Sibling user key preserved.
        XCTAssertEqual(try yamlRootDict(merged)["hooks_auto_accept"] as? Bool, false)
    }

    func testRemoveManagedHermesHooksDropsOnlyOurEntries() throws {
        let bridge = "\(NSHomeDirectory())/.codeisland/codeisland-bridge"
        let original = """
        hooks:
          pre_tool_call:
            - command: 'echo user-hook'
              timeout: 10
            - command: '\(bridge) --source hermes'
              timeout: 5
          on_session_start:
            - command: '\(bridge) --source hermes'
              timeout: 5
        """

        let cleaned = ConfigInstaller.removeManagedHermesHooks(from: original)

        XCTAssertFalse(cleaned.contains("codeisland-bridge --source hermes"))
        XCTAssertTrue(cleaned.contains("echo user-hook"))
        // on_session_start had only our entry — that event key is dropped entirely.
        let hooks = try? hermesHooksMap(cleaned)
        XCTAssertNil(hooks?["on_session_start"])
    }

    func testRemoveManagedHermesHooksLeavesUnrelatedConfigUntouched() {
        let original = "hooks:\n  pre_tool_call:\n    - command: 'echo user-hook'\n      timeout: 10\n"
        let cleaned = ConfigInstaller.removeManagedHermesHooks(from: original)
        // Nothing of ours present -> unchanged.
        XCTAssertEqual(cleaned, original)
    }

    func testRemoteInstallerConfigureScriptInstallsHermesAsYaml() {
        // #226: remote install must write ~/.hermes/config.yaml (YAML), NOT settings.json.
        let host = RemoteHost(id: "host-1", name: "devbox", host: "example.com")
        let script = RemoteInstaller.configureRemoteHooksScript(host: host)

        XCTAssertTrue(script.contains("def install_hermes():"))
        XCTAssertTrue(script.contains(#"hermes_root / "config.yaml""#))
        XCTAssertTrue(script.contains("HERMES_EVENTS"))
        XCTAssertTrue(script.contains(#""pre_tool_call""#))
        XCTAssertTrue(script.contains(#""on_session_start""#))
        // Turn start / end carry the prompt and the reply (#364).
        XCTAssertTrue(script.contains(#""pre_llm_call""#))
        XCTAssertTrue(script.contains(#""post_llm_call""#))
        XCTAssertTrue(script.contains(#""on_session_finalize""#))
        XCTAssertTrue(script.contains("_merge_hermes_hooks"))
        XCTAssertTrue(script.contains(#""Hermes ok""#))
        XCTAssertTrue(script.contains("install_hermes()"))
        // The old Claude-fork settings.json path must be gone.
        XCTAssertFalse(script.contains(#"hermes_root / "settings.json""#))
    }

    func testRemoteInstallerConfigureScriptDoesNotContainTraecliTypos() {
        let host = RemoteHost(id: "host-1", name: "devbox", host: "example.com")

        let script = RemoteInstaller.configureRemoteHooksScript(host: host)

        // Ensure the Trae CLI hook block is present and contains session lifecycle events.
        XCTAssertTrue(script.contains("TRAECLI_EVENTS"))
        XCTAssertTrue(script.contains("\"session_start\""))
        XCTAssertTrue(script.contains("\"session_end\""))
        // The generated source editor writes the current Codex feature name;
        // RemoteCodexTomlHooksTests execute its scoped legacy migration.
        XCTAssertTrue(script.contains("hooks = true"))
        XCTAssertFalse(script.contains("codex_hooks = true"))
        // Ensure remote TraeCli YAML merge has indentation repair to avoid invalid YAML.
        XCTAssertTrue(script.contains("def _normalize_traecli_hooks_list_indentation"))
    }

    func testRemoteInstallerConfigureScriptInstallsOpencodePlugin() {
        let host = RemoteHost(id: "host-1", name: "devbox", host: "example.com")

        let script = RemoteInstaller.configureRemoteHooksScript(host: host)

        XCTAssertTrue(script.contains("def install_opencode():"))
        XCTAssertTrue(script.contains("codeisland-opencode-remote.js"))
        XCTAssertTrue(script.contains(#""OpenCode ok""#))
        XCTAssertTrue(script.contains("install_opencode()"))
        XCTAssertTrue(script.contains(#""file://" + str(plugin_path)"#))
    }

    func testRemoteInstallerConfigureScriptInstallsHermes() {
        // #176/#226: Hermes must be configured on remote hosts via its real YAML
        // config (~/.hermes/config.yaml), not the old settings.json layout.
        let host = RemoteHost(id: "host-1", name: "devbox", host: "example.com")

        let script = RemoteInstaller.configureRemoteHooksScript(host: host)

        XCTAssertTrue(script.contains("def install_hermes():"))
        XCTAssertTrue(script.contains(#"home / ".hermes""#))
        // Hermes runs hooks without a shell, so not command_for()'s shell form.
        XCTAssertTrue(script.contains("cmd = hermes_command()"))
        XCTAssertFalse(script.contains(#"command_for("hermes")"#))
        XCTAssertTrue(script.contains(#""Hermes ok""#))
        XCTAssertTrue(script.contains("install_hermes()"))
    }

    func testRemoteOpencodePluginCarriesRemoteHostIdentity() throws {
        let host = RemoteHost(id: #"host-"quoted""#, name: "devbox\nwest", host: "example.com")
        let source = """
        const SOCKET_PATH = process.env.CODEISLAND_SOCKET_PATH || "/tmp/codeisland.sock";
        const REMOTE_HOST_ID = process.env.CODEISLAND_REMOTE_HOST_ID || "";
        const REMOTE_HOST_NAME = process.env.CODEISLAND_REMOTE_HOST_NAME || "";
        """

        let plugin = RemoteInstaller.remoteOpencodePluginForInstall(source: source, host: host)

        XCTAssertTrue(plugin.contains(#"const SOCKET_PATH = "/tmp/codeisland.sock";"#))
        XCTAssertTrue(plugin.contains(#"const REMOTE_HOST_ID = "host-\"quoted\"";"#))
        XCTAssertTrue(plugin.contains(#"const REMOTE_HOST_NAME = "devbox\nwest";"#))
    }

    func testRemoteInstallerConfigureScriptInjectsPerUserSocketPath() {
        // #193: on a shared remote host the hook command must point at a uid-scoped
        // socket path so different OS users don't collide on /tmp/codeisland.sock.
        let host = RemoteHost(id: "host-1", name: "devbox", host: "example.com")

        let script = RemoteInstaller.configureRemoteHooksScript(host: host, remoteSocketPath: "/tmp/codeisland-1000/island.sock")

        XCTAssertTrue(script.contains(#"socket_path = "/tmp/codeisland-1000/island.sock""#))
        XCTAssertTrue(script.contains(#""CODEISLAND_SOCKET_PATH=" + shlex.quote(socket_path)"#))
        XCTAssertFalse(script.contains("CODEISLAND_SOCKET_PATH=/tmp/codeisland.sock"))
    }

    func testRemoteInstallerConfigureScriptFallsBackToLegacySocketPath() {
        // A script made without a path names the shared one hooks used
        // before #193; nothing is forwarded there any more.
        let host = RemoteHost(id: "host-1", name: "devbox", host: "example.com")

        let script = RemoteInstaller.configureRemoteHooksScript(host: host)

        XCTAssertTrue(script.contains(#"socket_path = "/tmp/codeisland.sock""#))
    }

    func testRemoteOpencodePluginIsToldTheSocketOwnerWhereAgentsRunAsOtherUsers() throws {
        let shipped = try XCTUnwrap(RemoteInstaller.remoteOpencodePluginSource())
        let shared = RemoteHost(id: "host-1", name: "devbox", host: "example.com", agentsRunAsOtherUsers: true)
        let socketPath = RemoteInstaller.remoteSocketPath(forUID: "1000")
        let installed = RemoteInstaller.remoteOpencodePluginForInstall(source: shipped, host: shared, remoteSocketPath: socketPath)
        XCTAssertTrue(installed.contains(#"const SOCKET_OWNER_UID = "1000";"#))
        XCTAssertFalse(installed.contains("process.env.CODEISLAND_SOCKET_OWNER_UID"), "never the agent's environment's")

        // Not where agents run as the SSH user, nor for a path that names no
        // user: the plugin then uses only its own user's socket.
        let own = RemoteHost(id: "host-1", name: "devbox", host: "example.com")
        XCTAssertTrue(RemoteInstaller.remoteOpencodePluginForInstall(source: shipped, host: own, remoteSocketPath: socketPath)
            .contains(#"const SOCKET_OWNER_UID = "";"#))
        XCTAssertTrue(RemoteInstaller.remoteOpencodePluginForInstall(source: shipped, host: shared, remoteSocketPath: "/tmp/codeisland.sock")
            .contains(#"const SOCKET_OWNER_UID = "";"#))
    }

    func testRemoteOpencodePluginInjectsPerUserSocketPath() {
        // #193
        let host = RemoteHost(id: "host-1", name: "devbox", host: "example.com")
        let source = #"const SOCKET_PATH = process.env.CODEISLAND_SOCKET_PATH || "/tmp/codeisland.sock";"#

        let plugin = RemoteInstaller.remoteOpencodePluginForInstall(source: source, host: host, remoteSocketPath: "/tmp/codeisland-1000/island.sock")

        XCTAssertTrue(plugin.contains(#"const SOCKET_PATH = "/tmp/codeisland-1000/island.sock";"#))
    }

    func testRemoteInstallerConfigureScriptInstallsCustomClaudeCLI() throws {
        // #192: custom CLIs (claude/nested format) should also get hooks installed on remote hosts.
        let host = RemoteHost(id: "host-1", name: "devbox", host: "example.com")
        let custom = CLIConfig(
            name: "MyCLI", source: "mycli",
            configPath: ".mycli/settings.json", configKey: "hooks",
            format: .claude,
            events: [("UserPromptSubmit", 5, true), ("Stop", 5, true)]
        )

        let script = RemoteInstaller.configureRemoteHooksScript(host: host, customCLIs: [custom])

        XCTAssertTrue(script.contains("def install_custom():"))
        XCTAssertTrue(script.contains(#""source": "mycli""#))
        XCTAssertTrue(script.contains(#""config_path": ".mycli/settings.json""#))
        XCTAssertTrue(script.contains(#""format": "claude""#))
        XCTAssertTrue(script.contains("install_opencode()] + install_custom()"))
        try assertPythonCompiles(script)
    }

    func testRemoteInstallerConfigureScriptSkipsUnsupportedCustomFormat() {
        // #192: flat (Cursor-style) hooks need a --event flag the remote hook can't
        // supply, so they are skipped remotely — the install list must come out
        // empty. #342: the name is still passed along so the status line can say so.
        let host = RemoteHost(id: "host-1", name: "devbox", host: "example.com")
        let flat = CLIConfig(
            name: "CursorLike", source: "cursorlike",
            configPath: ".cl/settings.json", configKey: "hooks",
            format: .flat,
            events: [("beforeSubmitPrompt", 5, false)]
        )

        let script = RemoteInstaller.configureRemoteHooksScript(host: host, customCLIs: [flat])

        XCTAssertFalse(script.contains("cursorlike"))
        XCTAssertTrue(script.contains("custom_clis = []"))
        XCTAssertTrue(script.contains(#"unsupported_custom_clis = ["CursorLike"]"#))
    }

    func testRemoteInstallerConfigureScriptWithNoCustomCLIsIsEmptyList() {
        let host = RemoteHost(id: "host-1", name: "devbox", host: "example.com")

        let script = RemoteInstaller.configureRemoteHooksScript(host: host, customCLIs: [])

        XCTAssertTrue(script.contains("custom_clis = []"))
        XCTAssertTrue(script.contains("def install_custom():"))
    }

    func testRemoteTraecliPermissionRequestRoutesAsPermissionAndUsesRemoteSessionNamespace() async throws {
        let payload: [String: Any] = [
            "hook_event_name": "permission_request",
            "session_id": "sess-123",
            "_source": "traecli",
            "_remote_host_id": "host-1",
            "_remote_host_name": "devbox",
            "tool_name": "Bash",
            "tool_input": [
                "command": "ls",
                "description": "List files"
            ],
        ]
        let data = try JSONSerialization.data(withJSONObject: payload)
        let event = try XCTUnwrap(HookEvent(from: data))

        XCTAssertEqual(event.sessionId, "remote:host-1:sess-123")
        let kind = await MainActor.run { HookServer.routeKind(for: event) }
        XCTAssertEqual(kind, .permission)
    }

    func testRemoteOpencodePermissionRequestRoutesWithRemoteNamespace() async throws {
        let payload: [String: Any] = [
            "hook_event_name": "PermissionRequest",
            "session_id": "opencode-sess-123",
            "_source": "opencode",
            "_remote_host_id": "host-1",
            "_remote_host_name": "devbox",
            "tool_name": "Bash",
            "tool_input": [
                "command": "ls"
            ],
            "_opencode_request_id": "req-1",
        ]
        let data = try JSONSerialization.data(withJSONObject: payload)
        let event = try XCTUnwrap(HookEvent(from: data))

        XCTAssertEqual(event.sessionId, "remote:host-1:opencode-sess-123")
        let kind = await MainActor.run { HookServer.routeKind(for: event) }
        XCTAssertEqual(kind, .permission)
    }

    func testRemoteInstallerConfigureScriptKeepsPythonNewlineEscapesAndCompiles() throws {
        let host = RemoteHost(id: "host-1", name: "devbox", host: "example.com")

        let script = RemoteInstaller.configureRemoteHooksScript(host: host)

        XCTAssertTrue(script.contains("return \"\\n\".join(lines)"))
        XCTAssertTrue(script.contains("normalized = contents.replace(\"\\r\\n\", \"\\n\")"))
        XCTAssertTrue(script.contains("if not merged.endswith(\"\\n\"):"))
        try assertPythonCompiles(script)
    }

    private func assertPythonCompiles(_ script: String, file: StaticString = #filePath, line: UInt = #line) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
        process.arguments = ["-c", "import sys; compile(sys.stdin.read(), '<stdin>', 'exec')"]

        let stdin = Pipe()
        let stdout = Pipe()
        let stderr = Pipe()
        process.standardInput = stdin
        process.standardOutput = stdout
        process.standardError = stderr

        try process.run()
        stdin.fileHandleForWriting.write(Data(script.utf8))
        try stdin.fileHandleForWriting.close()
        process.waitUntilExit()

        let errorOutput = String(data: stderr.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
        XCTAssertEqual(process.terminationStatus, 0, errorOutput, file: file, line: line)
    }

    // MARK: - Opencode config merge (issue #89 — do not clobber user-authored config)

    func testMergeOpencodePluginRefCreatesMinimalConfigWhenFileAbsent() throws {
        let merged = try XCTUnwrap(
            ConfigInstaller.mergeOpencodePluginRef(
                originalContents: nil,
                pluginRef: "file:///tmp/codeisland.js",
                identifier: "codeisland"
            )
        )
        let json = try XCTUnwrap(try JSONSerialization.jsonObject(with: Data(merged.utf8)) as? [String: Any])
        XCTAssertEqual(json["$schema"] as? String, "https://opencode.ai/config.json")
        XCTAssertEqual(json["plugin"] as? [String], ["file:///tmp/codeisland.js"])
    }

    func testMergeOpencodePluginRefPreservesUnrelatedKeysAndOtherPlugins() throws {
        let original = """
        {
          "model": "anthropic/claude-sonnet-4",
          "theme": "tokyonight",
          "plugin": ["file:///user/other-plugin.js"],
          "autoshare": false
        }
        """
        let merged = try XCTUnwrap(
            ConfigInstaller.mergeOpencodePluginRef(
                originalContents: original,
                pluginRef: "file:///tmp/codeisland.js",
                identifier: "codeisland"
            )
        )
        let json = try XCTUnwrap(try JSONSerialization.jsonObject(with: Data(merged.utf8)) as? [String: Any])
        XCTAssertEqual(json["model"] as? String, "anthropic/claude-sonnet-4")
        XCTAssertEqual(json["theme"] as? String, "tokyonight")
        XCTAssertEqual(json["autoshare"] as? Bool, false)
        let plugins = try XCTUnwrap(json["plugin"] as? [String])
        XCTAssertTrue(plugins.contains("file:///user/other-plugin.js"))
        XCTAssertTrue(plugins.contains("file:///tmp/codeisland.js"))
    }

    func testMergeOpencodePluginRefDeduplicatesOurOwnRefs() throws {
        let original = """
        {
          "plugin": [
            "file:///old/codeisland.js",
            "file:///some/vibe-island.js",
            "file:///user/other.js"
          ]
        }
        """
        let merged = try XCTUnwrap(
            ConfigInstaller.mergeOpencodePluginRef(
                originalContents: original,
                pluginRef: "file:///new/codeisland.js",
                identifier: "codeisland"
            )
        )
        let json = try XCTUnwrap(try JSONSerialization.jsonObject(with: Data(merged.utf8)) as? [String: Any])
        let plugins = try XCTUnwrap(json["plugin"] as? [String])
        XCTAssertEqual(plugins.filter { $0.contains("codeisland") }.count, 1)
        XCTAssertFalse(plugins.contains { $0.contains("vibe-island") })
        XCTAssertTrue(plugins.contains("file:///user/other.js"))
        XCTAssertTrue(plugins.contains("file:///new/codeisland.js"))
    }

    func testMergeOpencodePluginRefReturnsNilOnMalformedJSON() {
        // Unterminated object — installer MUST refuse to overwrite instead of
        // nuking the user's config.
        let malformed = "{\n  \"model\": \"sonnet\",\n  \"plugin\": [\n"
        XCTAssertNil(
            ConfigInstaller.mergeOpencodePluginRef(
                originalContents: malformed,
                pluginRef: "file:///tmp/codeisland.js",
                identifier: "codeisland"
            )
        )
    }

    func testMergeOpencodePluginRefReturnsNilWhenRootIsNotAnObject() {
        // User accidentally wrote a top-level array instead of object.
        let array = "[\"not\", \"an\", \"object\"]"
        XCTAssertNil(
            ConfigInstaller.mergeOpencodePluginRef(
                originalContents: array,
                pluginRef: "file:///tmp/codeisland.js",
                identifier: "codeisland"
            )
        )
    }

    func testRemoveOpencodePluginRefKeepsUserKeysAndOtherPlugins() throws {
        let original = """
        {
          "model": "sonnet",
          "plugin": ["file:///tmp/codeisland.js", "file:///user/other.js"]
        }
        """
        let cleaned = try XCTUnwrap(
            ConfigInstaller.removeOpencodePluginRef(
                originalContents: original,
                identifier: "codeisland"
            )
        )
        let json = try XCTUnwrap(try JSONSerialization.jsonObject(with: Data(cleaned.utf8)) as? [String: Any])
        XCTAssertEqual(json["model"] as? String, "sonnet")
        XCTAssertEqual(json["plugin"] as? [String], ["file:///user/other.js"])
    }

    func testRemoveOpencodePluginRefReturnsNilOnMalformedJSON() {
        XCTAssertNil(
            ConfigInstaller.removeOpencodePluginRef(
                originalContents: "{ not valid json",
                identifier: "codeisland"
            )
        )
    }

    func testRemoveOpencodePluginRefReturnsNilWhenFileAbsent() {
        XCTAssertNil(
            ConfigInstaller.removeOpencodePluginRef(
                originalContents: nil,
                identifier: "codeisland"
            )
        )
    }

    // MARK: - Minimal-diff merge preserves user formatting (#105 / #106 / #119)

    func testMergeOpencodePluginRefPreservesJSONCCommentsAndKeyOrder() throws {
        let original = """
        {
          // Default model
          "model": "github-copilot/gpt-5.4",
          "permission": {
            "bash": "allow"
          },
          "plugin": ["file:///old/other-plugin.js"]
        }

        """ // trailing blank line emulates user's EOF newline
        let merged = try XCTUnwrap(
            ConfigInstaller.mergeOpencodePluginRef(
                originalContents: original,
                pluginRef: "file:///tmp/codeisland.js",
                identifier: "codeisland"
            )
        )
        // Comment survives.
        XCTAssertTrue(merged.contains("// Default model"), "JSONC comment must survive minimal-diff merge")
        // Slashes not escaped.
        XCTAssertFalse(merged.contains("\\/"), "Slashes must not be escaped as \\/")
        // Key order: model → permission → plugin (unchanged from original)
        let modelIdx = try XCTUnwrap(merged.range(of: "\"model\""))
        let permIdx = try XCTUnwrap(merged.range(of: "\"permission\""))
        let pluginIdx = try XCTUnwrap(merged.range(of: "\"plugin\""))
        XCTAssertTrue(modelIdx.lowerBound < permIdx.lowerBound)
        XCTAssertTrue(permIdx.lowerBound < pluginIdx.lowerBound)
        // New plugin ref added, old other-plugin kept.
        XCTAssertTrue(merged.contains("file:///tmp/codeisland.js"))
        XCTAssertTrue(merged.contains("file:///old/other-plugin.js"))
    }

    func testMergeOpencodePluginRefPreservesUnrelatedEnvAndApiKey() throws {
        // #119: ANTHROPIC_API_KEY and other env entries must NOT vanish across an install.
        let original = """
        {
          "env": {
            "ANTHROPIC_API_KEY": "sk-super-secret",
            "MAX_MCP_OUTPUT_TOKENS": "200000"
          },
          "autoMemoryEnabled": false,
          "plugin": []
        }
        """
        let merged = try XCTUnwrap(
            ConfigInstaller.mergeOpencodePluginRef(
                originalContents: original,
                pluginRef: "file:///tmp/codeisland.js",
                identifier: "codeisland"
            )
        )
        XCTAssertTrue(merged.contains("\"ANTHROPIC_API_KEY\": \"sk-super-secret\""),
                      "User's API key must survive the install")
        XCTAssertTrue(merged.contains("\"MAX_MCP_OUTPUT_TOKENS\": \"200000\""))
        XCTAssertTrue(merged.contains("\"autoMemoryEnabled\": false"))
        XCTAssertTrue(merged.contains("file:///tmp/codeisland.js"))
    }

    func testRemoveOpencodePluginRefPreservesOriginalFormatting() throws {
        let original = """
        {
          "model": "sonnet",
          "plugin": ["file:///tmp/codeisland.js", "file:///user/other.js"],
          "autoshare": false
        }

        """
        let cleaned = try XCTUnwrap(
            ConfigInstaller.removeOpencodePluginRef(
                originalContents: original,
                identifier: "codeisland"
            )
        )
        XCTAssertTrue(cleaned.contains("\"model\": \"sonnet\""))
        XCTAssertTrue(cleaned.contains("file:///user/other.js"))
        XCTAssertFalse(cleaned.contains("file:///tmp/codeisland.js"))
        XCTAssertFalse(cleaned.contains("\\/"), "No slash escaping")
    }

    func testNewerBundledOpenCodePluginIsNotRolledBack() throws {
        XCTAssertGreaterThan(
            try XCTUnwrap(ConfigInstaller.opencodePluginVersionNumber(in: "// version: v14\n")),
            try XCTUnwrap(ConfigInstaller.opencodePluginVersionNumber(in: "// version: v13\n"))
        )
    }

    func testSameOpenCodePluginVersionIsNotConsideredNewer() throws {
        XCTAssertEqual(
            try XCTUnwrap(ConfigInstaller.opencodePluginVersionNumber(in: "// version: v13\n")),
            try XCTUnwrap(ConfigInstaller.opencodePluginVersionNumber(in: "// version: v13\n"))
        )
    }
    // MARK: - pi extension

    func testInstallPiExtensionWritesBundledExtensionWhenPiAgentDirExists() throws {
        let fm = FileManager.default
        let tempDir = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let piAgentDir = tempDir.appendingPathComponent(".pi/agent")
        let piExtensionDir = piAgentDir.appendingPathComponent("extensions")
        let piExtensionPath = piExtensionDir.appendingPathComponent("codeisland.ts")
        try fm.createDirectory(at: piAgentDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tempDir) }

        XCTAssertTrue(ConfigInstaller.installPiExtension(
            piAgentDir: piAgentDir.path,
            piExtensionDir: piExtensionDir.path,
            piExtensionPath: piExtensionPath.path,
            fm: fm
        ))

        let contents = try String(contentsOf: piExtensionPath)
        XCTAssertTrue(contents.contains("CodeIsland pi extension"))
        XCTAssertTrue(contents.contains("// version: v8"))
        XCTAssertTrue(contents.contains("__codeislandAllowedToolCalls"))
        XCTAssertTrue(contents.contains("@earendil-works/pi-coding-agent"))
        // pi-subagents children name their parent's card (#378).
        XCTAssertTrue(contents.contains("PI_SUBAGENT_PARENT_SESSION"))
        XCTAssertTrue(contents.contains(DeclaredSubsession.parentKey))
        // A turn ends once, when pi settles (#386).
        XCTAssertTrue(contents.contains("agent_settled"))
        // rpiv-ask-user-question questionnaires are mirrored into the island.
        XCTAssertTrue(contents.contains("rpiv:ask-user:prompt"))
        XCTAssertTrue(contents.contains("rpiv:ask-user:answer"))
        XCTAssertTrue(ConfigInstaller.isPiExtensionInstalled(piExtensionPath: piExtensionPath.path, fm: fm))
    }

    /// A v4 install rings for every pi-subagents child (#378); it must be
    /// replaced, not left as a healthy install.
    func testV4PiExtensionIsRewrittenToTheParentAwareVersion() throws {
        let fm = FileManager.default
        let tempDir = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let piAgentDir = tempDir.appendingPathComponent(".pi/agent")
        let piExtensionDir = piAgentDir.appendingPathComponent("extensions")
        let piExtensionPath = piExtensionDir.appendingPathComponent("codeisland.ts")
        try fm.createDirectory(at: piExtensionDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tempDir) }
        try "// CodeIsland pi extension\n// version: v4\n".write(to: piExtensionPath, atomically: true, encoding: .utf8)

        XCTAssertFalse(ConfigInstaller.isPiExtensionInstalled(piExtensionPath: piExtensionPath.path, fm: fm))
        XCTAssertTrue(ConfigInstaller.installPiExtension(
            piAgentDir: piAgentDir.path,
            piExtensionDir: piExtensionDir.path,
            piExtensionPath: piExtensionPath.path,
            fm: fm
        ))
        XCTAssertTrue(ConfigInstaller.isPiExtensionInstalled(piExtensionPath: piExtensionPath.path, fm: fm))
        XCTAssertTrue(try String(contentsOf: piExtensionPath).contains("_parent_session_id"))
    }

    /// A v6 install rings at every run of a pi turn, a parent yielding to its
    /// subagent included (#386); it must be replaced, not left as healthy.
    func testV6PiExtensionIsRewrittenToTheSettleAwareVersion() throws {
        let fm = FileManager.default
        let tempDir = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let piAgentDir = tempDir.appendingPathComponent(".pi/agent")
        let piExtensionDir = piAgentDir.appendingPathComponent("extensions")
        let piExtensionPath = piExtensionDir.appendingPathComponent("codeisland.ts")
        try fm.createDirectory(at: piExtensionDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tempDir) }
        try "// CodeIsland pi extension\n// version: v6\n".write(to: piExtensionPath, atomically: true, encoding: .utf8)

        XCTAssertFalse(ConfigInstaller.isPiExtensionInstalled(piExtensionPath: piExtensionPath.path, fm: fm))
        XCTAssertTrue(ConfigInstaller.installPiExtension(
            piAgentDir: piAgentDir.path,
            piExtensionDir: piExtensionDir.path,
            piExtensionPath: piExtensionPath.path,
            fm: fm
        ))
        XCTAssertTrue(ConfigInstaller.isPiExtensionInstalled(piExtensionPath: piExtensionPath.path, fm: fm))
        XCTAssertTrue(try String(contentsOf: piExtensionPath).contains("agent_settled"))
    }

    /// A v7 install knows nothing of rpiv-ask-user-question's questions; it
    /// must be replaced, not left as healthy.
    func testV7PiExtensionIsRewrittenWithTheQuestionBridge() throws {
        let fm = FileManager.default
        let tempDir = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let piAgentDir = tempDir.appendingPathComponent(".pi/agent")
        let piExtensionDir = piAgentDir.appendingPathComponent("extensions")
        let piExtensionPath = piExtensionDir.appendingPathComponent("codeisland.ts")
        try fm.createDirectory(at: piExtensionDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tempDir) }
        try "// CodeIsland pi extension\n// version: v7\n".write(to: piExtensionPath, atomically: true, encoding: .utf8)

        XCTAssertFalse(ConfigInstaller.isPiExtensionInstalled(piExtensionPath: piExtensionPath.path, fm: fm))
        XCTAssertTrue(ConfigInstaller.installPiExtension(
            piAgentDir: piAgentDir.path,
            piExtensionDir: piExtensionDir.path,
            piExtensionPath: piExtensionPath.path,
            fm: fm
        ))
        XCTAssertTrue(ConfigInstaller.isPiExtensionInstalled(piExtensionPath: piExtensionPath.path, fm: fm))
        XCTAssertTrue(try String(contentsOf: piExtensionPath).contains("rpiv:ask-user:prompt"))
    }

    func testInstallPiExtensionSkipsWhenPiAgentDirIsMissing() throws {
        let fm = FileManager.default
        let tempDir = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let piAgentDir = tempDir.appendingPathComponent(".pi/agent")
        let piExtensionDir = piAgentDir.appendingPathComponent("extensions")
        let piExtensionPath = piExtensionDir.appendingPathComponent("codeisland.ts")
        defer { try? fm.removeItem(at: tempDir) }

        XCTAssertTrue(ConfigInstaller.installPiExtension(
            piAgentDir: piAgentDir.path,
            piExtensionDir: piExtensionDir.path,
            piExtensionPath: piExtensionPath.path,
            fm: fm
        ))
        XCTAssertFalse(fm.fileExists(atPath: piExtensionPath.path))
    }

    func testUninstallPiExtensionOnlyRemovesCodeIslandExtension() throws {
        let fm = FileManager.default
        let tempDir = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let piExtensionPath = tempDir.appendingPathComponent("codeisland.ts")
        let userExtensionPath = tempDir.appendingPathComponent("user.ts")
        try fm.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tempDir) }
        try "// CodeIsland pi extension\n// version: v1\n".write(to: piExtensionPath, atomically: true, encoding: .utf8)
        try "// user extension\n".write(to: userExtensionPath, atomically: true, encoding: .utf8)

        ConfigInstaller.uninstallPiExtension(piExtensionPath: piExtensionPath.path, fm: fm)

        XCTAssertFalse(fm.fileExists(atPath: piExtensionPath.path))
        XCTAssertTrue(fm.fileExists(atPath: userExtensionPath.path))
    }

    func testUninstallPiExtensionPreservesUserFileAtSamePath() throws {
        let fm = FileManager.default
        let tempDir = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let piExtensionPath = tempDir.appendingPathComponent("codeisland.ts")
        try fm.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tempDir) }
        try "// user-managed file\n".write(to: piExtensionPath, atomically: true, encoding: .utf8)

        ConfigInstaller.uninstallPiExtension(piExtensionPath: piExtensionPath.path, fm: fm)

        XCTAssertTrue(fm.fileExists(atPath: piExtensionPath.path))
        XCTAssertFalse(ConfigInstaller.isPiExtensionInstalled(piExtensionPath: piExtensionPath.path, fm: fm))
    }

    func testOutdatedPiExtensionRequiresRepair() throws {
        let fm = FileManager.default
        let tempDir = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let piExtensionPath = tempDir.appendingPathComponent("codeisland.ts")
        try fm.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tempDir) }
        try "// CodeIsland pi extension\n// version: old\n".write(to: piExtensionPath, atomically: true, encoding: .utf8)

        XCTAssertFalse(ConfigInstaller.isPiExtensionInstalled(piExtensionPath: piExtensionPath.path, fm: fm))
    }

    /// A v7 pi / v11 OMP install sends a failed turn as a plain Stop, and the
    /// island rings "done" for it (#404); both are replaced, not left healthy.
    func testPiAndOmpInstallsThatReportFailedTurnsAsFinishedAreReplaced() throws {
        let fm = FileManager.default
        let tempDir = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? fm.removeItem(at: tempDir) }
        let piAgentDir = tempDir.appendingPathComponent(".pi/agent")
        let piExtensionDir = piAgentDir.appendingPathComponent("extensions")
        let piExtensionPath = piExtensionDir.appendingPathComponent("codeisland.ts")
        let ompAgentDir = tempDir.appendingPathComponent(".omp/agent")
        let ompExtensionDir = ompAgentDir.appendingPathComponent("extensions")
        let ompExtensionPath = ompExtensionDir.appendingPathComponent("codeisland.ts")
        try fm.createDirectory(at: piExtensionDir, withIntermediateDirectories: true)
        try fm.createDirectory(at: ompExtensionDir, withIntermediateDirectories: true)
        try "// CodeIsland pi extension\n// version: v7\n".write(to: piExtensionPath, atomically: true, encoding: .utf8)
        try "// CodeIsland pi extension\n// version: v11\n// OMP-compatible install\n"
            .write(to: ompExtensionPath, atomically: true, encoding: .utf8)

        XCTAssertFalse(ConfigInstaller.isPiExtensionInstalled(piExtensionPath: piExtensionPath.path, fm: fm))
        XCTAssertFalse(ConfigInstaller.isOmpExtensionInstalled(ompExtensionPath: ompExtensionPath.path, fm: fm))
        XCTAssertTrue(ConfigInstaller.installPiExtension(
            piAgentDir: piAgentDir.path,
            piExtensionDir: piExtensionDir.path,
            piExtensionPath: piExtensionPath.path,
            fm: fm
        ))
        XCTAssertTrue(ConfigInstaller.installOmpExtension(
            ompAgentDir: ompAgentDir.path,
            ompExtensionDir: ompExtensionDir.path,
            ompExtensionPath: ompExtensionPath.path,
            fm: fm
        ))
        XCTAssertTrue(ConfigInstaller.isPiExtensionInstalled(piExtensionPath: piExtensionPath.path, fm: fm))
        XCTAssertTrue(ConfigInstaller.isOmpExtensionInstalled(ompExtensionPath: ompExtensionPath.path, fm: fm))
        XCTAssertTrue(try String(contentsOf: piExtensionPath).contains("\"StopFailure\""))
        XCTAssertTrue(try String(contentsOf: ompExtensionPath).contains("\"StopFailure\""))
    }

    func testOutdatedOmpExtensionsAreRewrittenToCurrentVersion() throws {
        let fm = FileManager.default
        let tempDir = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let ompAgentDir = tempDir.appendingPathComponent(".omp/agent")
        let ompExtensionDir = ompAgentDir.appendingPathComponent("extensions")
        let ompExtensionPath = ompExtensionDir.appendingPathComponent("codeisland.ts")
        try fm.createDirectory(at: ompExtensionDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tempDir) }

        for version in ["v2", "v3", "v4", "v5", "v6", "v7", "v8", "v9", "v10", "v11"] {
            try """
            // CodeIsland pi extension
            // version: \(version)
            import type { ExtensionAPI } from "@oh-my-pi/pi-coding-agent/extensibility/extensions/types";
            """.write(to: ompExtensionPath, atomically: true, encoding: .utf8)

            XCTAssertFalse(
                ConfigInstaller.isOmpExtensionInstalled(
                    ompExtensionPath: ompExtensionPath.path,
                    fm: fm
                ),
                "The \(version) extension is stale and must be replaced."
            )
            XCTAssertTrue(
                ConfigInstaller.installOmpExtension(
                    ompAgentDir: ompAgentDir.path,
                    ompExtensionDir: ompExtensionDir.path,
                    ompExtensionPath: ompExtensionPath.path,
                    fm: fm
                )
            )

            let rewritten = try String(contentsOf: ompExtensionPath)
            XCTAssertTrue(rewritten.contains("// version: v12"))
            XCTAssertTrue(
                ConfigInstaller.isOmpExtensionInstalled(
                    ompExtensionPath: ompExtensionPath.path,
                    fm: fm
                )
            )
        }
    }

    func testInstallOmpExtensionWritesBundledExtensionWhenOmpAgentDirExists() throws {
        let fm = FileManager.default
        let tempDir = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let ompAgentDir = tempDir.appendingPathComponent(".omp/agent")
        let ompExtensionDir = ompAgentDir.appendingPathComponent("extensions")
        let ompExtensionPath = ompExtensionDir.appendingPathComponent("codeisland.ts")
        try fm.createDirectory(at: ompAgentDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tempDir) }

        XCTAssertTrue(ConfigInstaller.installOmpExtension(
            ompAgentDir: ompAgentDir.path,
            ompExtensionDir: ompExtensionDir.path,
            ompExtensionPath: ompExtensionPath.path,
            fm: fm
        ))

        let contents = try String(contentsOf: ompExtensionPath)
        XCTAssertTrue(contents.contains("CodeIsland pi extension"))
        XCTAssertTrue(contents.contains("// version: v12"))
        XCTAssertTrue(contents.contains("@oh-my-pi/pi-coding-agent"))
        XCTAssertFalse(contents.contains("@earendil-works/pi-coding-agent"))
        // OMP subagents name their parent's card (#378).
        XCTAssertTrue(contents.contains(DeclaredSubsession.parentKey))
        // A turn ends at the run OMP does not go on from (#386).
        XCTAssertTrue(contents.contains("willContinue"))
        XCTAssertTrue(ConfigInstaller.isOmpExtensionInstalled(ompExtensionPath: ompExtensionPath.path, fm: fm))
    }

    func testInstallOmpExtensionSkipsWhenOmpAgentDirIsMissing() throws {
        let fm = FileManager.default
        let tempDir = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let ompAgentDir = tempDir.appendingPathComponent(".omp/agent")
        let ompExtensionDir = ompAgentDir.appendingPathComponent("extensions")
        let ompExtensionPath = ompExtensionDir.appendingPathComponent("codeisland.ts")
        defer { try? fm.removeItem(at: tempDir) }

        XCTAssertTrue(ConfigInstaller.installOmpExtension(
            ompAgentDir: ompAgentDir.path,
            ompExtensionDir: ompExtensionDir.path,
            ompExtensionPath: ompExtensionPath.path,
            fm: fm
        ))
        XCTAssertFalse(fm.fileExists(atPath: ompExtensionPath.path))
    }

    func testUninstallOmpExtensionPreservesUserFileAtSamePath() throws {
        let fm = FileManager.default
        let tempDir = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let ompExtensionPath = tempDir.appendingPathComponent("codeisland.ts")
        try fm.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tempDir) }
        try "// user-managed file\n".write(to: ompExtensionPath, atomically: true, encoding: .utf8)

        ConfigInstaller.uninstallOmpExtension(ompExtensionPath: ompExtensionPath.path, fm: fm)

        XCTAssertTrue(fm.fileExists(atPath: ompExtensionPath.path))
        XCTAssertFalse(ConfigInstaller.isOmpExtensionInstalled(ompExtensionPath: ompExtensionPath.path, fm: fm))
    }
}
