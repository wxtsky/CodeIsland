import AppKit
import ServiceManagement
import CodeIslandCore

enum AppVersion {
    /// Update this each release. Used as fallback when Info.plist is unavailable (debug builds).
    static let fallback = "1.0.24"

    static var current: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? fallback
    }
}

enum NotchHeightMode: String, CaseIterable {
    case matchNotch = "matchNotch"
    case matchMenuBar = "matchMenuBar"
    case custom = "custom"
}

enum DockEdge: String, CaseIterable, Equatable {
    case top = "top"
    case right = "right"
    case left = "left"

    var isSide: Bool { self != .top }
}

enum SettingsKey {
    // Language
    static let appLanguage = "appLanguage"                 // "system", "en", "zh", "zh-Hant", "de", "ja", "ko", "tr"

    // General - System
    static let launchAtLogin = "launchAtLogin"
    static let displayChoice = "displayChoice"             // "auto", "display:<UUID>" (DisplayChoice)
    static let dockEdge = "dockEdge"                       // "top", "right", "left" (DockEdge)
    static let sideVerticalPosition = "sideVerticalPosition" // 0.0 (top) ... 1.0 (bottom)
    static let sidePanelWidth = "sidePanelWidth"
    static let sidePanelHeight = "sidePanelHeight"
    static let allowHorizontalDrag = "allowHorizontalDrag"
    static let avoidMenuBarIcons = "avoidMenuBarIcons"
    static let panelHorizontalOffset = "panelHorizontalOffset"

    // General - Behavior
    static let hideInFullscreen = "hideInFullscreen"
    static let hideWhenNoSession = "hideWhenNoSession"
    static let smartSuppress = "smartSuppress"
    static let permissionOnlyMode = "permissionOnlyMode"  // the island opens by itself only for a decision
    static let collapseOnMouseLeave = "collapseOnMouseLeave"
    static let notchAnimationSpeed = "notchAnimationSpeed"
    static let autoCollapseAfterSessionJump = "autoCollapseAfterSessionJump"
    static let autoExpandOnPermission = "autoExpandOnPermission"
    static let autoExpandOnCompletion = "autoExpandOnCompletion"
    static let pluginSessionMode = "pluginSessionMode"  // "separate" | "merge" | "hide"
    // Read-only watch of Claude Desktop's Cowork / local Chat session store
    static let trackClaudeDesktopCowork = "trackClaudeDesktopCowork"
    // Opt-in Accessibility read of Google's Gemini app (GeminiDesktopMonitor)
    static let trackGeminiDesktop = "trackGeminiDesktop"
    static let hapticOnHover = "hapticOnHover"
    static let hapticIntensity = "hapticIntensity"      // 1=light, 2=medium, 3=strong
    static let hoverExpandDelay = "hoverExpandDelay"    // seconds the pointer rests before the island opens (0–1.0, zero opens immediately)
    static let showProjectName = "showProjectName"      // false = cards lead with the session title instead of the folder
    static let autoExpandOnQuestion = "autoExpandOnQuestion"
    static let sessionTimeout = "sessionTimeout"
    static let keepAwakeMode = "keepAwakeMode"  // KeepAwakeMode.rawValue

    // Display
    static let maxPanelHeight = "maxPanelHeight"
    static let maxVisibleSessions = "maxVisibleSessions"
    static let listOnlyClaudeDesktopSessions = "listOnlyClaudeDesktopSessions"  // hide Claude Code sessions run outside the desktop app
    static let sessionListDensity = "sessionListDensity"  // SessionListDensity raw value: "comfortable" | "compact"
    static let islandTheme = "islandTheme"  // IslandTheme raw value: "default" | "warm" | "mono" | "highContrast"
    static let contentFontSize = "contentFontSize"
    static let aiMessageLines = "aiMessageLines"
    static let showAgentDetails = "showAgentDetails"
    static let notchHeightMode = "notchHeightMode"
    static let customNotchHeight = "customNotchHeight"

    // Sound
    static let soundEnabled = "soundEnabled"
    static let soundVolume = "soundVolume"
    static let soundSessionStart = "soundSessionStart"
    static let soundTaskComplete = "soundTaskComplete"
    static let soundTaskError = "soundTaskError"
    static let soundApprovalNeeded = "soundApprovalNeeded"
    static let soundPromptSubmit = "soundPromptSubmit"
    static let soundBoot = "soundBoot"
    // Quiet hours — minutes since midnight; start > end spans midnight
    static let quietHoursEnabled = "quietHoursEnabled"
    static let quietHoursStart = "quietHoursStart"
    static let quietHoursEnd = "quietHoursEnd"
    // Follow-up reminders: minutes before re-announcing a waiting approval /
    // question / unseen completion; 0 = off (see FollowUpReminderController)
    static let followUpReminderMinutes = "followUpReminderMinutes"
    // Mute event sounds while the screen is locked or the screen saver runs;
    // displays that only went to sleep do not count (see SceneMuteState)
    static let autoMuteWhenAway = "autoMuteWhenAway"

    // Session cards
    static let showGitBranch = "showGitBranch"
    static let showSessionRecap = "showSessionRecap"
    static let showModelLabel = "showModelLabel"

    // Token-usage footer (local Claude transcript aggregation)
    static let showUsageStats = "showUsageStats"

    // Claude plan limits (Anthropic usage endpoint via the Claude Code login)
    static let showClaudeQuota = "showClaudeQuota"
    static let claudeQuotaChip = "claudeQuotaChip"              // ClaudeQuotaChipMode raw value

    // Codex plan limits (read from Codex's local session logs)
    static let showCodexLimits = "showCodexLimits"

    // Completion notification: "expand" | "glance" | "off". Successor of the
    // boolean autoExpandOnCompletion — see AppState.completionStyle migration.
    static let completionNotificationStyle = "completionNotificationStyle"

    // Shortcuts (per-action: shortcut_{action}_enabled, shortcut_{action}_keyCode, shortcut_{action}_modifiers)
    static func shortcutEnabled(_ action: String) -> String { "shortcut_\(action)_enabled" }
    static func shortcutKeyCode(_ action: String) -> String { "shortcut_\(action)_keyCode" }
    static func shortcutModifiers(_ action: String) -> String { "shortcut_\(action)_modifiers" }

    // Custom sound paths (keyed by sound name, e.g. "soundCustomPath_8bit_start")
    static func soundCustomPath(_ soundName: String) -> String { "soundCustomPath_\(soundName)" }

    // Session rotation
    static let rotationInterval = "rotationInterval"

    // Advanced
    static let maxToolHistory = "maxToolHistory"
    /// Session cards: agent checklist progress (TaskCreate / TodoWrite / update_plan).
    static let showTaskProgress = "showTaskProgress"

    // Mascot
    static let mascotSpeed = "mascotSpeed"
    /// "classic" or "critter": how Claude's and Codex's mascots are drawn.
    static let mascotStyle = "mascotStyle"

    // Session grouping
    static let sessionGroupingMode = "sessionGroupingMode"

    // Tool status display
    static let showToolStatus = "showToolStatus"              // true = detailed, false = simple

    // Collapsed bar: one dot per session instead of the active/total count
    static let showSessionDots = "showSessionDots"

    // Island collapsed width scale (percentage: 50–150, default 100)
    static let collapsedWidthScale = "collapsedWidthScale"

    // Default mascot source when no sessions exist (falls back to this instead of always "claude")
    static let defaultSource = "defaultSource"

    // Buddy companion device
    static let esp32BridgeEnabled = "esp32BridgeEnabled"
    static let esp32HeartbeatSeconds = "esp32HeartbeatSeconds"
    static let buddyScreenBrightnessPercent = "buddyScreenBrightnessPercent"
    static let buddyScreenOrientation = "buddyScreenOrientation"
    static let selectedBuddyIdentifier = "selectedBuddyIdentifier"
    static let selectedBuddyName = "selectedBuddyName"

    // Apple companion (iPhone / StandBy / Apple Watch prototype)
    static let appleCompanionEnabled = "appleCompanionEnabled"
    static let appleCompanionHeartbeatSeconds = "appleCompanionHeartbeatSeconds"

    // Auto-approve tools (comma-separated tool names)
    static let autoApproveTools = "autoApproveTools"

    // Agents whose permission requests are approved without a prompt
    // (comma-separated sources) — for CLIs already running in their own
    // Turbo/YOLO/always-proceed mode (#283)
    static let autoApproveSources = "autoApproveSources"

    // Hook cwd exclusion (comma-separated substrings; cwd containing any drops the event)
    static let excludedHookCwdSubstrings = "excludedHookCwdSubstrings"

    // Claude Code config dir override (empty = auto-detect). Must match
    // ClaudeConfigPaths.preferenceKey — that resolver is the only reader.
    static let claudeConfigDir = "claude_config_dir"
    // Extra Claude Code / Codex / Grok config roots (JSON list, Settings → Hooks).
    // Must match ExtraConfigDirs.preferenceKey — CodeIslandCore reads it directly.
    static let extraConfigDirs = "extra_config_dirs_v1"

    // Webhook forwarding: POST hook events to an external URL
    static let webhookEnabled = "webhookEnabled"
    static let webhookURL = "webhookURL"
    static let webhookEventFilter = "webhookEventFilter"  // comma-separated allow-list; empty = forward all
    // Push notifications to a phone / chat (Bark, ntfy, DingTalk, Feishu, WeCom, Slack, Telegram)
    static let pushEnabled = "pushEnabled"
    static let pushOnlyWhenAway = "pushOnlyWhenAway"
    static let pushAwayIdleMinutes = "pushAwayIdleMinutes"
    static let pushSummaryLength = "pushSummaryLength"
    static let pushChannels = "pushChannels"  // JSON [PushChannelConfig]; empty = nothing configured
}

struct SettingsDefaults {
    static let displayChoice = "auto"
    static let dockEdge = DockEdge.top.rawValue
    static let sideVerticalPosition = 0.25
    static let sidePanelWidth = 300.0
    static let sidePanelHeight = 420.0
    static let allowHorizontalDrag = false
    static let avoidMenuBarIcons = true  // #219: dodge Bartender & friends on external screens
    static let panelHorizontalOffset = 0.0
    static let hideInFullscreen = true
    static let hideWhenNoSession = false
    static let smartSuppress = true
    static let permissionOnlyMode = false
    static let collapseOnMouseLeave = true
    static let notchAnimationSpeed = NotchAnimationSpeed.normal
    static let autoCollapseAfterSessionJump = false
    static let autoExpandOnPermission = true
    static let autoExpandOnCompletion = true
    static let pluginSessionMode = "separate"
    static let trackClaudeDesktopCowork = true
    static let trackGeminiDesktop = false
    static let hapticOnHover = false
    static let hapticIntensity = 1          // 1=light
    static let hoverExpandDelay = NotchHoverInteraction.expandDelay
    static let showProjectName = true
    static let autoExpandOnQuestion = true
    static let sessionTimeout = 30
    static let keepAwakeMode = KeepAwakeMode.off.rawValue

    static let maxPanelHeight = 560
    static let maxVisibleSessions = 5
    static let listOnlyClaudeDesktopSessions = false
    static let sessionListDensity = SessionListDensity.comfortable.rawValue
    static let islandTheme = IslandTheme.standard.rawValue
    static let contentFontSize = 11
    static let aiMessageLines = 1
    static let showAgentDetails = false
    static let notchHeightMode = NotchHeightMode.matchNotch.rawValue
    static let customNotchHeight = 37.0

    static let soundEnabled = false
    static let soundVolume = 50
    static let soundSessionStart = true
    static let soundTaskComplete = true
    static let soundTaskError = true
    static let soundApprovalNeeded = true
    static let soundPromptSubmit = false
    static let soundBoot = true
    static let quietHoursEnabled = false
    static let quietHoursStart = 22 * 60
    static let quietHoursEnd = 8 * 60
    static let followUpReminderMinutes = 0
    static let autoMuteWhenAway = true
    static let showGitBranch = true
    static let showSessionRecap = true
    static let showModelLabel = false
    static let showUsageStats = true
    static let showClaudeQuota = false
    static let claudeQuotaChip = "auto"
    static let showCodexLimits = false

    static let rotationInterval = 5

    static let maxToolHistory = 20
    static let showTaskProgress = true

    static let mascotSpeed = 100  // percentage: 0–300, 0 = silent
    static let mascotStyle = MascotStyle.classic.rawValue

    static let sessionGroupingMode = "all"

    static let showToolStatus = true

    static let showSessionDots = false

    static let collapsedWidthScale = 100  // percentage

    static let defaultSource = "claude"

    static let esp32BridgeEnabled = false
    static let esp32HeartbeatSeconds = 5.0
    static let buddyScreenBrightnessPercent = 70.0
    static let buddyScreenOrientation = "up"
    static let selectedBuddyIdentifier = ""
    static let selectedBuddyName = ""

    static let appleCompanionEnabled = false
    static let appleCompanionHeartbeatSeconds = 5.0

    // Default to no auto-approval — every tool call goes through the
    // approval flow and the user opts in per tool. The previous default
    // silently approved 9 internal agent tools (TaskCreate, TodoWrite,
    // EnterPlanMode etc.) which hid those calls from the panel.
    static let autoApproveTools = ""

    static let autoApproveSources = ""

    static let excludedHookCwdSubstrings = ""

    static let claudeConfigDir = ""
    static let extraConfigDirs = ""

    static let webhookEnabled = false
    static let webhookURL = ""
    static let webhookEventFilter = ""
    static let pushEnabled = false
    static let pushOnlyWhenAway = true
    static let pushAwayIdleMinutes = 5
    static let pushSummaryLength = PushMessageFormatter.defaultSummaryLimit
    static let pushChannels = ""
}

@MainActor
class SettingsManager {
    static let shared = SettingsManager()

    private let defaults = UserDefaults.standard

    private init() {
        defaults.register(defaults: [
            SettingsKey.displayChoice: SettingsDefaults.displayChoice,
            SettingsKey.dockEdge: SettingsDefaults.dockEdge,
            SettingsKey.sideVerticalPosition: SettingsDefaults.sideVerticalPosition,
            SettingsKey.sidePanelWidth: SettingsDefaults.sidePanelWidth,
            SettingsKey.sidePanelHeight: SettingsDefaults.sidePanelHeight,
            SettingsKey.allowHorizontalDrag: SettingsDefaults.allowHorizontalDrag,
            SettingsKey.avoidMenuBarIcons: SettingsDefaults.avoidMenuBarIcons,
            SettingsKey.panelHorizontalOffset: SettingsDefaults.panelHorizontalOffset,
            SettingsKey.hideInFullscreen: SettingsDefaults.hideInFullscreen,
            SettingsKey.hideWhenNoSession: SettingsDefaults.hideWhenNoSession,
            SettingsKey.smartSuppress: SettingsDefaults.smartSuppress,
            SettingsKey.permissionOnlyMode: SettingsDefaults.permissionOnlyMode,
            SettingsKey.collapseOnMouseLeave: SettingsDefaults.collapseOnMouseLeave,
            SettingsKey.notchAnimationSpeed: SettingsDefaults.notchAnimationSpeed,
            SettingsKey.autoCollapseAfterSessionJump: SettingsDefaults.autoCollapseAfterSessionJump,
            SettingsKey.autoExpandOnPermission: SettingsDefaults.autoExpandOnPermission,
            SettingsKey.autoExpandOnCompletion: SettingsDefaults.autoExpandOnCompletion,
            SettingsKey.pluginSessionMode: SettingsDefaults.pluginSessionMode,
            SettingsKey.trackClaudeDesktopCowork: SettingsDefaults.trackClaudeDesktopCowork,
            SettingsKey.trackGeminiDesktop: SettingsDefaults.trackGeminiDesktop,
            SettingsKey.hapticOnHover: SettingsDefaults.hapticOnHover,
            SettingsKey.hapticIntensity: SettingsDefaults.hapticIntensity,
            SettingsKey.hoverExpandDelay: SettingsDefaults.hoverExpandDelay,
            SettingsKey.showProjectName: SettingsDefaults.showProjectName,
            SettingsKey.autoExpandOnQuestion: SettingsDefaults.autoExpandOnQuestion,
            SettingsKey.sessionTimeout: SettingsDefaults.sessionTimeout,
            SettingsKey.keepAwakeMode: SettingsDefaults.keepAwakeMode,
            SettingsKey.maxPanelHeight: SettingsDefaults.maxPanelHeight,
            SettingsKey.maxVisibleSessions: SettingsDefaults.maxVisibleSessions,
            SettingsKey.listOnlyClaudeDesktopSessions: SettingsDefaults.listOnlyClaudeDesktopSessions,
            SettingsKey.sessionListDensity: SettingsDefaults.sessionListDensity,
            SettingsKey.islandTheme: SettingsDefaults.islandTheme,
            SettingsKey.contentFontSize: SettingsDefaults.contentFontSize,
            SettingsKey.aiMessageLines: SettingsDefaults.aiMessageLines,
            SettingsKey.showAgentDetails: SettingsDefaults.showAgentDetails,
            SettingsKey.notchHeightMode: SettingsDefaults.notchHeightMode,
            SettingsKey.customNotchHeight: SettingsDefaults.customNotchHeight,
            SettingsKey.soundEnabled: SettingsDefaults.soundEnabled,
            SettingsKey.soundVolume: SettingsDefaults.soundVolume,
            SettingsKey.soundSessionStart: SettingsDefaults.soundSessionStart,
            SettingsKey.soundTaskComplete: SettingsDefaults.soundTaskComplete,
            SettingsKey.soundTaskError: SettingsDefaults.soundTaskError,
            SettingsKey.soundApprovalNeeded: SettingsDefaults.soundApprovalNeeded,
            SettingsKey.soundPromptSubmit: SettingsDefaults.soundPromptSubmit,
            SettingsKey.soundBoot: SettingsDefaults.soundBoot,
            SettingsKey.quietHoursEnabled: SettingsDefaults.quietHoursEnabled,
            SettingsKey.quietHoursStart: SettingsDefaults.quietHoursStart,
            SettingsKey.quietHoursEnd: SettingsDefaults.quietHoursEnd,
            SettingsKey.followUpReminderMinutes: SettingsDefaults.followUpReminderMinutes,
            SettingsKey.autoMuteWhenAway: SettingsDefaults.autoMuteWhenAway,
            SettingsKey.showGitBranch: SettingsDefaults.showGitBranch,
            SettingsKey.showSessionRecap: SettingsDefaults.showSessionRecap,
            SettingsKey.showModelLabel: SettingsDefaults.showModelLabel,
            SettingsKey.showUsageStats: SettingsDefaults.showUsageStats,
            SettingsKey.showClaudeQuota: SettingsDefaults.showClaudeQuota,
            SettingsKey.claudeQuotaChip: SettingsDefaults.claudeQuotaChip,
            SettingsKey.showCodexLimits: SettingsDefaults.showCodexLimits,
            SettingsKey.rotationInterval: SettingsDefaults.rotationInterval,
            SettingsKey.maxToolHistory: SettingsDefaults.maxToolHistory,
            SettingsKey.showTaskProgress: SettingsDefaults.showTaskProgress,
            SettingsKey.mascotSpeed: SettingsDefaults.mascotSpeed,
            SettingsKey.mascotStyle: SettingsDefaults.mascotStyle,
            SettingsKey.sessionGroupingMode: SettingsDefaults.sessionGroupingMode,
            SettingsKey.showToolStatus: SettingsDefaults.showToolStatus,
            SettingsKey.showSessionDots: SettingsDefaults.showSessionDots,
            SettingsKey.collapsedWidthScale: SettingsDefaults.collapsedWidthScale,
            SettingsKey.esp32BridgeEnabled: SettingsDefaults.esp32BridgeEnabled,
            SettingsKey.esp32HeartbeatSeconds: SettingsDefaults.esp32HeartbeatSeconds,
            SettingsKey.buddyScreenBrightnessPercent: SettingsDefaults.buddyScreenBrightnessPercent,
            SettingsKey.buddyScreenOrientation: SettingsDefaults.buddyScreenOrientation,
            SettingsKey.selectedBuddyIdentifier: SettingsDefaults.selectedBuddyIdentifier,
            SettingsKey.selectedBuddyName: SettingsDefaults.selectedBuddyName,
            SettingsKey.appleCompanionEnabled: SettingsDefaults.appleCompanionEnabled,
            SettingsKey.appleCompanionHeartbeatSeconds: SettingsDefaults.appleCompanionHeartbeatSeconds,
            SettingsKey.defaultSource: SettingsDefaults.defaultSource,
            SettingsKey.autoApproveTools: SettingsDefaults.autoApproveTools,
            SettingsKey.autoApproveSources: SettingsDefaults.autoApproveSources,
            SettingsKey.excludedHookCwdSubstrings: SettingsDefaults.excludedHookCwdSubstrings,
            SettingsKey.claudeConfigDir: SettingsDefaults.claudeConfigDir,
            SettingsKey.extraConfigDirs: SettingsDefaults.extraConfigDirs,
            SettingsKey.webhookEnabled: SettingsDefaults.webhookEnabled,
            SettingsKey.webhookURL: SettingsDefaults.webhookURL,
            SettingsKey.webhookEventFilter: SettingsDefaults.webhookEventFilter,
            SettingsKey.pushEnabled: SettingsDefaults.pushEnabled,
            SettingsKey.pushOnlyWhenAway: SettingsDefaults.pushOnlyWhenAway,
            SettingsKey.pushAwayIdleMinutes: SettingsDefaults.pushAwayIdleMinutes,
            SettingsKey.pushSummaryLength: SettingsDefaults.pushSummaryLength,
            SettingsKey.pushChannels: SettingsDefaults.pushChannels,
        ])
        Self.renameRetiredSources(in: defaults)
    }

    /// The default-mascot picker is keyed by source: a choice saved under a
    /// spelling that is no longer a source of its own ("antigravity", which
    /// now names Google Antigravity) takes the source's name, so the picker
    /// still shows it chosen.
    nonisolated static func renameRetiredSources(in defaults: UserDefaults) {
        if defaults.string(forKey: SettingsKey.defaultSource) == "antigravity" {
            defaults.set("google-antigravity", forKey: SettingsKey.defaultSource)
        }
    }

    var launchAtLogin: Bool {
        get { SMAppService.mainApp.status == .enabled }
        set {
            do {
                if newValue { try SMAppService.mainApp.register() }
                else { try SMAppService.mainApp.unregister() }
            } catch {
                // Login item update may fail silently in sandboxed environments
            }
        }
    }

    var displayChoice: String {
        get { defaults.string(forKey: SettingsKey.displayChoice) ?? SettingsDefaults.displayChoice }
        set { defaults.set(newValue, forKey: SettingsKey.displayChoice) }
    }

    var dockEdge: DockEdge {
        get { DockEdge(rawValue: defaults.string(forKey: SettingsKey.dockEdge) ?? SettingsDefaults.dockEdge) ?? .top }
        set { defaults.set(newValue.rawValue, forKey: SettingsKey.dockEdge) }
    }

    var sideVerticalPosition: Double {
        get {
            let raw = defaults.object(forKey: SettingsKey.sideVerticalPosition) as? Double ?? SettingsDefaults.sideVerticalPosition
            guard raw.isFinite else { return SettingsDefaults.sideVerticalPosition }
            return min(max(raw, 0.0), 1.0)
        }
        set {
            let clamped = newValue.isFinite ? min(max(newValue, 0.0), 1.0) : SettingsDefaults.sideVerticalPosition
            defaults.set(clamped, forKey: SettingsKey.sideVerticalPosition)
        }
    }

    var sidePanelWidth: Double {
        get {
            let raw = defaults.object(forKey: SettingsKey.sidePanelWidth) as? Double ?? SettingsDefaults.sidePanelWidth
            guard raw.isFinite else { return SettingsDefaults.sidePanelWidth }
            return min(max(raw, Double(SideDockLayout.sideExpandedMinWidth)), Double(SideDockLayout.sideExpandedMaxWidth))
        }
        set {
            let clamped = newValue.isFinite
                ? min(max(newValue, Double(SideDockLayout.sideExpandedMinWidth)), Double(SideDockLayout.sideExpandedMaxWidth))
                : SettingsDefaults.sidePanelWidth
            defaults.set(clamped, forKey: SettingsKey.sidePanelWidth)
        }
    }

    var sidePanelHeight: Double {
        get {
            let raw = defaults.object(forKey: SettingsKey.sidePanelHeight) as? Double ?? SettingsDefaults.sidePanelHeight
            guard raw.isFinite else { return SettingsDefaults.sidePanelHeight }
            return min(max(raw, Double(SideDockLayout.sideExpandedMinHeight)), Double(SideDockLayout.sideExpandedMaxHeight))
        }
        set {
            let clamped = newValue.isFinite
                ? min(max(newValue, Double(SideDockLayout.sideExpandedMinHeight)), Double(SideDockLayout.sideExpandedMaxHeight))
                : SettingsDefaults.sidePanelHeight
            defaults.set(clamped, forKey: SettingsKey.sidePanelHeight)
        }
    }

    var allowHorizontalDrag: Bool {
        get { defaults.bool(forKey: SettingsKey.allowHorizontalDrag) }
        set { defaults.set(newValue, forKey: SettingsKey.allowHorizontalDrag) }
    }

    var avoidMenuBarIcons: Bool {
        get { defaults.bool(forKey: SettingsKey.avoidMenuBarIcons) }
        set { defaults.set(newValue, forKey: SettingsKey.avoidMenuBarIcons) }
    }

    var panelHorizontalOffset: Double {
        get { defaults.double(forKey: SettingsKey.panelHorizontalOffset) }
        set { defaults.set(newValue, forKey: SettingsKey.panelHorizontalOffset) }
    }

    var hideInFullscreen: Bool {
        get { defaults.bool(forKey: SettingsKey.hideInFullscreen) }
        set { defaults.set(newValue, forKey: SettingsKey.hideInFullscreen) }
    }

    var hideWhenNoSession: Bool {
        get { defaults.bool(forKey: SettingsKey.hideWhenNoSession) }
        set { defaults.set(newValue, forKey: SettingsKey.hideWhenNoSession) }
    }

    var smartSuppress: Bool {
        get { defaults.bool(forKey: SettingsKey.smartSuppress) }
        set { defaults.set(newValue, forKey: SettingsKey.smartSuppress) }
    }

    var permissionOnlyMode: Bool {
        get { defaults.bool(forKey: SettingsKey.permissionOnlyMode) }
        set { defaults.set(newValue, forKey: SettingsKey.permissionOnlyMode) }
    }

    var collapseOnMouseLeave: Bool {
        get { defaults.bool(forKey: SettingsKey.collapseOnMouseLeave) }
        set { defaults.set(newValue, forKey: SettingsKey.collapseOnMouseLeave) }
    }

    var notchAnimationSpeed: Double {
        get { NotchAnimationSpeed.clamped(defaults.double(forKey: SettingsKey.notchAnimationSpeed)) }
        set { defaults.set(NotchAnimationSpeed.clamped(newValue), forKey: SettingsKey.notchAnimationSpeed) }
    }

    var hapticOnHover: Bool {
        get { defaults.bool(forKey: SettingsKey.hapticOnHover) }
        set { defaults.set(newValue, forKey: SettingsKey.hapticOnHover) }
    }

    var hapticIntensity: Int {
        get { defaults.integer(forKey: SettingsKey.hapticIntensity) }
        set { defaults.set(newValue, forKey: SettingsKey.hapticIntensity) }
    }

    var sessionTimeout: Int {
        get { defaults.integer(forKey: SettingsKey.sessionTimeout) }
        set { defaults.set(newValue, forKey: SettingsKey.sessionTimeout) }
    }

    var keepAwakeMode: KeepAwakeMode {
        get { KeepAwakeMode(rawValue: defaults.string(forKey: SettingsKey.keepAwakeMode) ?? SettingsDefaults.keepAwakeMode) ?? .off }
        set { defaults.set(newValue.rawValue, forKey: SettingsKey.keepAwakeMode) }
    }

    var maxPanelHeight: Int {
        get { defaults.integer(forKey: SettingsKey.maxPanelHeight) }
        set { defaults.set(newValue, forKey: SettingsKey.maxPanelHeight) }
    }

    var sessionListDensity: SessionListDensity {
        get { SessionListDensity(storedValue: defaults.string(forKey: SettingsKey.sessionListDensity)) }
        set { defaults.set(newValue.rawValue, forKey: SettingsKey.sessionListDensity) }
    }

    var islandTheme: IslandTheme {
        get { IslandTheme(storedValue: defaults.string(forKey: SettingsKey.islandTheme)) }
        set { defaults.set(newValue.rawValue, forKey: SettingsKey.islandTheme) }
    }

    var contentFontSize: Int {
        get { defaults.integer(forKey: SettingsKey.contentFontSize) }
        set { defaults.set(newValue, forKey: SettingsKey.contentFontSize) }
    }

    var showAgentDetails: Bool {
        get { defaults.bool(forKey: SettingsKey.showAgentDetails) }
        set { defaults.set(newValue, forKey: SettingsKey.showAgentDetails) }
    }

    var notchHeightMode: NotchHeightMode {
        get {
            let raw = defaults.string(forKey: SettingsKey.notchHeightMode) ?? SettingsDefaults.notchHeightMode
            return NotchHeightMode(rawValue: raw) ?? .matchNotch
        }
        set { defaults.set(newValue.rawValue, forKey: SettingsKey.notchHeightMode) }
    }

    var customNotchHeight: Double {
        get { defaults.double(forKey: SettingsKey.customNotchHeight) }
        set { defaults.set(newValue, forKey: SettingsKey.customNotchHeight) }
    }

    var maxToolHistory: Int {
        get { defaults.integer(forKey: SettingsKey.maxToolHistory) }
        set { defaults.set(newValue, forKey: SettingsKey.maxToolHistory) }
    }

    var rotationInterval: Int {
        get { defaults.integer(forKey: SettingsKey.rotationInterval) }
        set { defaults.set(newValue, forKey: SettingsKey.rotationInterval) }
    }

    var listOnlyClaudeDesktopSessions: Bool {
        get { defaults.bool(forKey: SettingsKey.listOnlyClaudeDesktopSessions) }
        set { defaults.set(newValue, forKey: SettingsKey.listOnlyClaudeDesktopSessions) }
    }

    var sessionGroupingMode: String {
        get { defaults.string(forKey: SettingsKey.sessionGroupingMode) ?? SettingsDefaults.sessionGroupingMode }
        set { defaults.set(newValue, forKey: SettingsKey.sessionGroupingMode) }
    }

    var defaultSource: String {
        get { defaults.string(forKey: SettingsKey.defaultSource) ?? SettingsDefaults.defaultSource }
        set { defaults.set(newValue, forKey: SettingsKey.defaultSource) }
    }

    /// All known auto-approvable tool names (for UI display).
    static let allAutoApproveTools: [(name: String, description: String)] = [
        ("TaskCreate", "Create task"),
        ("TaskUpdate", "Update task"),
        ("TaskGet", "Get task"),
        ("TaskList", "List tasks"),
        ("TaskOutput", "Get task output"),
        ("TaskStop", "Stop task"),
        ("TodoRead", "Read todos"),
        ("TodoWrite", "Write todos"),
        ("EnterPlanMode", "Enter plan mode"),
        ("ExitPlanMode", "Exit plan mode"),
    ]

    var autoApproveTools: Set<String> {
        get {
            let raw = defaults.string(forKey: SettingsKey.autoApproveTools) ?? SettingsDefaults.autoApproveTools
            return Set(raw.split(separator: ",").map(String.init))
        }
        set {
            defaults.set(newValue.sorted().joined(separator: ","), forKey: SettingsKey.autoApproveTools)
        }
    }

    /// Agent sources whose permission requests are approved without ever showing
    /// a card. For CLIs the user has already put in an always-proceed mode
    /// (Antigravity Turbo, Cursor YOLO, …), where a second confirmation on the
    /// island is exactly the interruption that mode exists to remove (#283).
    /// Stored as a comma-separated list of source ids; matched after
    /// `normalizedSupportedSource`, so aliases and raw spellings both work.
    var autoApproveSources: Set<String> {
        get {
            let raw = defaults.string(forKey: SettingsKey.autoApproveSources)
                ?? SettingsDefaults.autoApproveSources
            let entries = raw.split(separator: ",")
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
                .filter { !$0.isEmpty }
            return Set(entries.flatMap { entry -> [String] in
                guard let normalized = SessionSnapshot.normalizedSupportedSource(entry) else { return [entry] }
                return [entry, normalized]
            })
        }
        set {
            defaults.set(newValue.sorted().joined(separator: ","), forKey: SettingsKey.autoApproveSources)
        }
    }

    /// Comma-separated list of substrings; any hook event whose `cwd` contains
    /// any of them is silently dropped by `HookServer` (#125 plugin / claude-mem).
    var excludedHookCwdSubstrings: String {
        get { defaults.string(forKey: SettingsKey.excludedHookCwdSubstrings) ?? SettingsDefaults.excludedHookCwdSubstrings }
        set { defaults.set(newValue, forKey: SettingsKey.excludedHookCwdSubstrings) }
    }

    /// Explicit Claude Code config dir. Empty means auto-detect — see `ClaudeConfigPaths`.
    /// Needed because a Finder-launched app inherits no `$CLAUDE_CONFIG_DIR`.
    var claudeConfigDir: String {
        get { defaults.string(forKey: SettingsKey.claudeConfigDir) ?? SettingsDefaults.claudeConfigDir }
        set { defaults.set(newValue, forKey: SettingsKey.claudeConfigDir) }
    }
}

// MARK: - Shortcut Actions

struct ShortcutBinding {
    let keyCode: UInt16
    let modifiers: NSEvent.ModifierFlags

    var displayString: String {
        var parts: [String] = []
        if modifiers.contains(.control) { parts.append("⌃") }
        if modifiers.contains(.option) { parts.append("⌥") }
        if modifiers.contains(.shift) { parts.append("⇧") }
        if modifiers.contains(.command) { parts.append("⌘") }
        parts.append(Self.keyCodeToString(keyCode))
        return parts.joined()
    }

    static func keyCodeToString(_ code: UInt16) -> String {
        let map: [UInt16: String] = [
            0: "A", 1: "S", 2: "D", 3: "F", 4: "H", 5: "G", 6: "Z", 7: "X",
            8: "C", 9: "V", 11: "B", 12: "Q", 13: "W", 14: "E", 15: "R",
            16: "Y", 17: "T", 18: "1", 19: "2", 20: "3", 21: "4", 22: "6",
            23: "5", 24: "=", 25: "9", 26: "7", 27: "-", 28: "8", 29: "0",
            30: "]", 31: "O", 32: "U", 33: "[", 34: "I", 35: "P", 37: "L",
            38: "J", 39: "'", 40: "K", 41: ";", 42: "\\", 43: ",", 44: "/",
            45: "N", 46: "M", 47: ".", 49: "Space", 50: "`",
            96: "F5", 97: "F6", 98: "F7", 99: "F3", 100: "F8",
            101: "F9", 109: "F10", 111: "F12", 103: "F11",
            118: "F4", 120: "F2", 122: "F1",
        ]
        return map[code] ?? "?"
    }
}

enum ShortcutAction: String, CaseIterable, Identifiable {
    case togglePanel
    case approve
    case approveAlways
    case deny
    case skipQuestion
    case jumpToTerminal

    var id: String { rawValue }

    var defaultBinding: ShortcutBinding? {
        switch self {
        case .togglePanel:    return ShortcutBinding(keyCode: 34, modifiers: [.command, .shift]) // ⌘⇧I
        case .approve:        return ShortcutBinding(keyCode: 0,  modifiers: [.command, .shift]) // ⌘⇧A
        case .deny:           return ShortcutBinding(keyCode: 2,  modifiers: [.command, .shift]) // ⌘⇧D
        case .approveAlways:  return nil
        case .skipQuestion:   return nil
        case .jumpToTerminal: return nil
        }
    }

    var defaultEnabled: Bool {
        switch self {
        case .togglePanel: return true
        default: return false
        }
    }

    var isEnabled: Bool {
        let key = SettingsKey.shortcutEnabled(rawValue)
        if UserDefaults.standard.object(forKey: key) == nil { return defaultEnabled }
        return UserDefaults.standard.bool(forKey: key)
    }

    var binding: ShortcutBinding {
        let kcKey = SettingsKey.shortcutKeyCode(rawValue)
        let modKey = SettingsKey.shortcutModifiers(rawValue)
        let fallback = defaultBinding ?? ShortcutBinding(keyCode: 0, modifiers: [.command, .shift])
        let keyCode = UInt16(UserDefaults.standard.object(forKey: kcKey) != nil
            ? UserDefaults.standard.integer(forKey: kcKey)
            : Int(fallback.keyCode))
        let modRaw = UserDefaults.standard.object(forKey: modKey) != nil
            ? UInt(UserDefaults.standard.integer(forKey: modKey))
            : fallback.modifiers.rawValue
        return ShortcutBinding(
            keyCode: keyCode,
            modifiers: NSEvent.ModifierFlags(rawValue: modRaw).intersection(.deviceIndependentFlagsMask)
        )
    }

    func setBinding(keyCode: UInt16, modifiers: NSEvent.ModifierFlags) {
        UserDefaults.standard.set(Int(keyCode), forKey: SettingsKey.shortcutKeyCode(rawValue))
        UserDefaults.standard.set(Int(modifiers.rawValue), forKey: SettingsKey.shortcutModifiers(rawValue))
    }

    func setEnabled(_ enabled: Bool) {
        UserDefaults.standard.set(enabled, forKey: SettingsKey.shortcutEnabled(rawValue))
    }

    /// Returns the other action that conflicts with this one's binding, if any.
    func conflictingAction() -> ShortcutAction? {
        guard isEnabled else { return nil }
        let myBinding = binding
        for other in Self.allCases where other != self && other.isEnabled {
            let otherBinding = other.binding
            if otherBinding.keyCode == myBinding.keyCode && otherBinding.modifiers == myBinding.modifiers {
                return other
            }
        }
        return nil
    }
}
