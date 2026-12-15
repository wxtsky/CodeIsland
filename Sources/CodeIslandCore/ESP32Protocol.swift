import Foundation

/// Protocol contract for the Buddy LCD companion device.
///
/// BLE service / characteristics:
/// - Service:        `0000beef-0000-1000-8000-00805f9b34fb`
/// - Write (host→Buddy, WRITE + WRITE_NR): `0000beef-0001-1000-8000-00805f9b34fb`
/// - Notify (Buddy→host):          `0000beef-0002-1000-8000-00805f9b34fb`
///
/// Downlink agent frame (≤ 20 bytes):
///   byte[0] = sourceId (0..23, MascotID)
///   byte[1] = statusId (0..4, MascotStatusCode)
///   byte[2] = toolLen  (0..17)
///   byte[3..] = toolName UTF-8 (truncated to 17 bytes)
///
/// Downlink workspace frame (≤ 20 bytes):
///   byte[0] = 0xFC
///   byte[1] = workspaceLen (0..18)
///   byte[2..] = workspace UTF-8 (truncated to 18 bytes)
///
/// Downlink message preview frame (≤ 20 bytes):
///   byte[0] = 0xFB
///   byte[1] = messageIndex (0-based)
///   byte[2] = messageCount
///   byte[3] = flagsAndLen (bit7 = isUser, low7 = textLen)
///   byte[4..] = preview UTF-8 (truncated to 16 bytes)
///
/// Downlink rich text frame (≤ 20 bytes, sent only when the firmware
/// advertises `capabilityRichInfo`):
///   byte[0] = 0xEE
///   byte[1] = fieldId (0=model, 1=activity detail, 2=workspace)
///   byte[2] = segmentIndex (0-based)
///   byte[3] = segmentLen (0..16)
///   byte[4..] = printable-ASCII segment
///
/// Downlink quota frame (≤ 20 bytes, sent only with `capabilityRichInfo`):
///   byte[0] = 0xED
///   byte[1] = provider (0=Claude, 1=Codex)
///   byte[2] = windowCount (Claude 3: 5h/weekly/weekly-scoped;
///              Codex 2: 5h/weekly)
///   byte[3..] = windowCount × {percent (0xFF=unavailable),
///              resetMinutesHi, resetMinutesLo}
///   byte[3+3*windowCount] = labelLen (0..7)
///   byte[4+3*windowCount..] = ASCII label (scoped model name or Codex plan)
///
/// Brightness config frame:
///   byte[0] = 0xFE
///   byte[1] = brightness percentage (10..100)
///
/// Screen orientation config frame:
///   byte[0] = 0xFD
///   byte[1] = orientation (0=up, 1=down)
///
/// Downlink pair request frame (7 bytes):
///   byte[0] = 0xE0
///   byte[1..6] = hostId (6-byte stable identifier for this Mac)
///
/// Downlink unpair frame (7 bytes):
///   byte[0] = 0xE1
///   byte[1..6] = hostId
///
/// Uplink (button notify / notification action):
///   1 byte = currently displayed mascot sourceId (focus request), or
///   1 byte = control opcode (approve / deny / skip), or
///   1 byte = pairing response (0xE0 accepted, 0xE1 rejected, 0xE2 pending), or
///   2 bytes = firmware capabilities (0xE3, flags; bit0 = rich text + quota).
///
/// **Pairing security model:**
/// The application-layer pairing is NOT a cryptographic authentication mechanism.
/// BLE link-layer encryption (if configured) provides transport security. The 6-byte
/// `hostId` is a random stable identifier used solely to distinguish multiple Macs
/// attempting to drive the same Buddy — it prevents accidental conflicts in shared
/// office environments but does not resist an active attacker who can sniff BLE
/// traffic and replay the hostId. Physical confirmation (BOOT button press) is
/// required for initial pairing, providing a weak form of user-intent verification.
/// This is appropriate for a developer desk toy; do not rely on it for access control.
///
/// Buddy firmware exits AGENT mode after 60 s with no writes, so the host
/// should resend the current frame periodically (≥ every 30 s, 5 s is the
/// recommended sync interval).
public enum ESP32Protocol {
    public static let serviceUUID = "0000beef-0000-1000-8000-00805f9b34fb"
    public static let writeCharacteristicUUID = "0000beef-0001-1000-8000-00805f9b34fb"
    public static let notifyCharacteristicUUID = "0000beef-0002-1000-8000-00805f9b34fb"

    public static let advertisedDeviceName = "Buddy"
    public static let maxToolNameBytes = 17
    public static let maxFrameBytes = 3 + maxToolNameBytes
    public static let maxWorkspaceNameBytes = 18
    public static let maxWorkspaceFrameBytes = 2 + maxWorkspaceNameBytes
    public static let maxMessagePreviewBytes = 16
    public static let maxMessagePreviewFrameBytes = 4 + maxMessagePreviewBytes
    /// A preview frame carries its index and the total in one byte each.
    public static let maxMessagePreviewSegments = 255
    public static let brightnessFrameMarker: UInt8 = 0xFE
    public static let orientationFrameMarker: UInt8 = 0xFD
    public static let workspaceFrameMarker: UInt8 = 0xFC
    public static let messagePreviewFrameMarker: UInt8 = 0xFB
    public static let modelFrameMarker: UInt8 = 0xF9
    public static let maxModelNameBytes = 18
    public static let statsFrameMarker: UInt8 = 0xFA
    public static let subagentFrameMarker: UInt8 = 0xF8
    public static let eventFrameMarker: UInt8 = 0xF7
    public static let timeHintFrameMarker: UInt8 = 0xF6
    public static let toolHistoryFrameMarker: UInt8 = 0xF5
    public static let maxToolHistoryNameBytes = 11
    public static let richTextFrameMarker: UInt8 = 0xEE
    public static let quotaFrameMarker: UInt8 = 0xED
    /// Uplink capability notification: `[0xE3, flags]`.
    public static let capabilityNotifyMarker: UInt8 = 0xE3
    /// Firmware flag: accepts rich text (full model/activity/workspace) and quota frames.
    public static let capabilityRichInfo: UInt8 = 0x01
    public static let maxRichTextSegmentBytes = 16
    public static let maxRichModelBytes = 48
    public static let maxRichActivityBytes = 64
    public static let maxRichWorkspaceBytes = 40
    public static let maxQuotaLabelBytes = 7
    public static let quotaUnavailablePercent: UInt8 = 0xFF
    public static let approveCurrentPermissionMarker: UInt8 = 0xF0
    public static let denyCurrentPermissionMarker: UInt8 = 0xF1
    public static let skipCurrentQuestionMarker: UInt8 = 0xF2

    // Pairing protocol (application-layer handshake over BLE write/notify).
    // Pairing/control opcodes use 0xE0–0xE3 on the uplink; 0xED/0xEE are
    // downlink-only extended info frames. MascotID raw values MUST stay below
    // 0xE0 to avoid collision with pair response parsing in BuddyUplinkEvent.
    public static let pairRequestMarker: UInt8 = 0xE0
    public static let unpairMarker: UInt8 = 0xE1
    public static let hostIdLength = 6
    public static let pairRequestFrameBytes = 1 + hostIdLength   // 0xE0 + 6-byte hostId
    public static let unpairFrameBytes = 1 + hostIdLength        // 0xE1 + 6-byte hostId
    // Uplink pairing responses (Buddy → Mac via notify)
    public static let pairAcceptedMarker: UInt8 = 0xE0
    public static let pairRejectedMarker: UInt8 = 0xE1
    public static let pairPendingMarker: UInt8 = 0xE2
    public static let pairResponseTimeoutSeconds: Double = 2.5
    public static let pairLegacyFallbackSeconds: Double = pairResponseTimeoutSeconds
    public static let pairConfirmTimeoutSeconds: Int = 30

    public static let minBrightnessPercent: UInt8 = 10
    public static let maxBrightnessPercent: UInt8 = 100
    public static let defaultBrightnessPercent: UInt8 = 70
    /// Firmware's Bluetooth inactivity timeout (ms). Host should stay well under this.
    public static let firmwareInactivityTimeoutMs: Int = 60_000

    public static func clampedBrightnessPercent(_ percent: Double) -> UInt8 {
        guard percent.isFinite else { return defaultBrightnessPercent }
        let rounded = Int(percent.rounded())
        let minValue = Int(minBrightnessPercent)
        let maxValue = Int(maxBrightnessPercent)
        return UInt8(min(max(rounded, minValue), maxValue))
    }
}

public enum BuddyControlCommand: UInt8, Equatable, Sendable {
    case approveCurrentPermission = 0xF0
    case denyCurrentPermission = 0xF1
    case skipCurrentQuestion = 0xF2
}

public enum BuddyPairResponse: UInt8, Equatable, Sendable {
    case accepted = 0xE0
    case rejected = 0xE1
    case pending = 0xE2
}

public enum BuddyUplinkEvent: Equatable, Sendable {
    case focus(MascotID)
    case command(BuddyControlCommand)
    case pairResponse(BuddyPairResponse)
    case capabilities(UInt8)

    public init?(payload: Data) {
        guard let first = payload.first else { return nil }
        // Pair responses (0xE0–0xE2) are checked first. This is safe because
        // MascotID raw values are 0..23, well below the 0xE0 reserved range.
        // If MascotID ever grows past 0xDF this ordering MUST be revisited.
        if let pairResp = BuddyPairResponse(rawValue: first) {
            self = .pairResponse(pairResp)
            return
        }
        if first == ESP32Protocol.capabilityNotifyMarker {
            self = .capabilities(payload.dropFirst().first ?? 0)
            return
        }
        if let mascot = MascotID(rawValue: first) {
            self = .focus(mascot)
            return
        }
        if let command = BuddyControlCommand(rawValue: first) {
            self = .command(command)
            return
        }
        return nil
    }
}

/// Physical screen orientation for Buddy.
public enum BuddyScreenOrientation: String, CaseIterable, Identifiable, Sendable {
    case up
    case down

    public var id: String { rawValue }

    public var wireValue: UInt8 {
        switch self {
        case .up: return 0
        case .down: return 1
        }
    }

    public init(settingsValue: String?) {
        switch settingsValue {
        case Self.down.rawValue: self = .down
        default: self = .up
        }
    }

    public init(wireValue: UInt8) {
        switch wireValue {
        case 1: self = .down
        default: self = .up
        }
    }
}

/// Mascot slot on Buddy (0..23). The index is the on-wire `sourceId`.
/// Raw values MUST stay below 0xE0 (see ESP32Protocol pairing reserved range).
public enum MascotID: UInt8, CaseIterable, Sendable {
    case claude = 0
    case codex = 1
    case gemini = 2
    case cursor = 3
    case copilot = 4
    case trae = 5
    case qoder = 6
    case droid = 7            // "Factory Droid"
    case codebuddy = 8
    case stepfun = 9
    case opencode = 10
    case qwen = 11
    case antigravity = 12
    case workbuddy = 13
    case hermes = 14
    case kimi = 15
    case grok = 16
    case cline = 17
    case pi = 18
    case openclaw = 19
    case kiro = 20
    case minimax = 21
    case aiwork = 22
    case mimo = 23

    /// Canonical source name used throughout CodeIsland (matches
    /// `SessionSnapshot.supportedSources` keys).
    public var sourceName: String {
        switch self {
        case .claude:       return "claude"
        case .codex:        return "codex"
        case .gemini:       return "gemini"
        case .cursor:       return "cursor"
        case .copilot:      return "copilot"
        case .trae:         return "trae"
        case .qoder:        return "qoder"
        case .droid:        return "droid"
        case .codebuddy:    return "codebuddy"
        case .stepfun:      return "stepfun"
        case .opencode:     return "opencode"
        case .qwen:         return "qwen"
        case .antigravity:  return "google-antigravity"
        case .workbuddy:    return "workbuddy"
        case .hermes:       return "hermes"
        case .kimi:         return "kimi"
        case .grok:         return "grok"
        case .cline:        return "cline"
        case .pi:           return "pi"
        case .openclaw:     return "openclaw"
        case .kiro:         return "kiro"
        case .minimax:      return "minimax"
        case .aiwork:       return "aiwork"
        case .mimo:         return "mimo"
        }
    }

    /// Fold a CodeIsland source string (including aliases like `traecn`,
    /// `traecli`, `codybuddycn`, `factory`, `ag`) into one of the 24 slots
    /// supported by the Buddy firmware.
    public init?(sourceName: String?) {
        guard let raw = sourceName,
              let canonical = SessionSnapshot.normalizedSupportedSource(raw) else {
            return nil
        }
        switch canonical {
        case "claude":                               self = .claude
        case "codex":                                self = .codex
        case "gemini":                               self = .gemini
        case "cursor", "cursor-cli":                 self = .cursor
        case "copilot":                              self = .copilot
        case "trae", "traecn", "traecli":            self = .trae
        case "qoder", "qoder-cli", "qoderwork":      self = .qoder
        case "droid":                                self = .droid
        case "codebuddy", "codybuddycn":             self = .codebuddy
        case "stepfun":                              self = .stepfun
        case "opencode":                             self = .opencode
        case "qwen":                                 self = .qwen
        // Google Antigravity shows the AntiGravity character, as on the island.
        case "google-antigravity":                   self = .antigravity
        case "workbuddy":                            self = .workbuddy
        case "hermes":                               self = .hermes
        case "kimi":                                 self = .kimi
        case "grok":                                 self = .grok
        case "cline":                                self = .cline
        case "pi":                                   self = .pi
        case "openclaw":                             self = .openclaw
        case "kiro":                                 self = .kiro
        case "minimax":                              self = .minimax
        case "aiwork", "aiwork-cli":                 self = .aiwork
        case "mimo":                                 self = .mimo
        default:                                     return nil
        }
    }
}

/// On-wire status code. Matches the Buddy firmware's `statusToScene` table:
/// 0 → SLEEP, 1/2 → WORK (toolName is drawn), 3 → ALERT, 4 → QUESTION.
public enum MascotStatusCode: UInt8, Sendable {
    case idle = 0
    case processing = 1
    case running = 2
    case waitingApproval = 3
    case waitingQuestion = 4

    public init(_ status: AgentStatus) {
        switch status {
        case .idle:              self = .idle
        case .processing:        self = .processing
        case .running:           self = .running
        case .waitingApproval:   self = .waitingApproval
        case .waitingQuestion:   self = .waitingQuestion
        }
    }
}

/// Encoded frame ready to ship over the BLE write characteristic.
public struct MascotFramePayload: Equatable, Sendable {
    public let mascot: MascotID
    public let status: MascotStatusCode
    public let toolName: String?

    public init(mascot: MascotID, status: MascotStatusCode, toolName: String? = nil) {
        self.mascot = mascot
        self.status = status
        self.toolName = toolName
    }

    /// Build a frame from a canonical source string + CodeIsland AgentStatus.
    /// Returns `nil` if `source` doesn't fold to a known mascot slot.
    public init?(source: String?, status: AgentStatus, toolName: String? = nil) {
        guard let mascot = MascotID(sourceName: source) else { return nil }
        self.init(mascot: mascot, status: MascotStatusCode(status), toolName: toolName)
    }

    /// Serialize to the on-wire byte layout.
    /// Tool name is always UTF-8 and byte-truncated to `maxToolNameBytes`;
    /// the truncation may split a multi-byte codepoint — acceptable since the
    /// Buddy uses the bytes only for a marquee label.
    public func encode() -> Data {
        var data = Data()
        data.reserveCapacity(ESP32Protocol.maxFrameBytes)
        data.append(mascot.rawValue)
        data.append(status.rawValue)

        let toolBytes: [UInt8]
        if let toolName, !toolName.isEmpty {
            let raw = Array(toolName.utf8)
            if raw.count > ESP32Protocol.maxToolNameBytes {
                toolBytes = Array(raw.prefix(ESP32Protocol.maxToolNameBytes))
            } else {
                toolBytes = raw
            }
        } else {
            toolBytes = []
        }
        data.append(UInt8(toolBytes.count))
        data.append(contentsOf: toolBytes)
        return data
    }
}

public struct BuddyWorkspacePayload: Equatable, Sendable {
    public let workspaceName: String?

    public init(workspaceName: String?) {
        let trimmed = workspaceName?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.workspaceName = (trimmed?.isEmpty == false) ? trimmed : nil
    }

    public func encode() -> Data {
        var data = Data()
        data.reserveCapacity(ESP32Protocol.maxWorkspaceFrameBytes)
        data.append(ESP32Protocol.workspaceFrameMarker)
        let bytes = Self.truncatedUTF8Bytes(workspaceName, limit: ESP32Protocol.maxWorkspaceNameBytes)
        data.append(UInt8(bytes.count))
        data.append(contentsOf: bytes)
        return data
    }

    private static func truncatedUTF8Bytes(_ text: String?, limit: Int) -> [UInt8] {
        guard let text, !text.isEmpty else { return [] }
        return Array(text.utf8.prefix(limit))
    }
}

public struct BuddyMessagePreviewPayload: Equatable, Sendable {
    public let index: UInt8
    public let total: UInt8
    public let isUser: Bool
    public let text: String?

    public init(index: UInt8, total: UInt8, isUser: Bool, text: String?) {
        self.index = index
        self.total = total
        self.isUser = isUser
        self.text = Self.normalizedPreviewText(text)
    }

    public init(index: Int, total: Int, isUser: Bool, text: String?) {
        self.init(index: UInt8(max(0, min(255, index))), total: UInt8(max(0, min(255, total))), isUser: isUser, text: text)
    }

    public func encode() -> Data {
        var data = Data()
        data.reserveCapacity(ESP32Protocol.maxMessagePreviewFrameBytes)
        data.append(ESP32Protocol.messagePreviewFrameMarker)
        data.append(index)
        data.append(total)
        let bytes = Array((text ?? "").utf8.prefix(ESP32Protocol.maxMessagePreviewBytes))
        let flags = (isUser ? 0x80 : 0x00) | UInt8(bytes.count)
        data.append(flags)
        data.append(contentsOf: bytes)
        return data
    }

    private static func normalizedPreviewText(_ text: String?) -> String? {
        guard let text,
              text.rangeOfCharacter(from: CharacterSet.whitespacesAndNewlines.inverted) != nil
        else {
            return nil
        }
        return text
    }
}

/// Encoded Buddy screen brightness config.
///
/// Kept as a 2-byte frame so older firmware treats it as an ignored short
/// payload instead of misreading it as an agent status update.
public struct BuddyBrightnessPayload: Equatable, Sendable {
    public let percent: UInt8

    public init(percent: Double) {
        self.percent = ESP32Protocol.clampedBrightnessPercent(percent)
    }

    public init(percent: UInt8) {
        self.percent = ESP32Protocol.clampedBrightnessPercent(Double(percent))
    }

    public func encode() -> Data {
        Data([ESP32Protocol.brightnessFrameMarker, percent])
    }
}

/// Encoded Buddy screen orientation config.
public struct BuddyScreenOrientationPayload: Equatable, Sendable {
    public let orientation: BuddyScreenOrientation

    public init(orientation: BuddyScreenOrientation) {
        self.orientation = orientation
    }

    public func encode() -> Data {
        Data([ESP32Protocol.orientationFrameMarker, orientation.wireValue])
    }
}

/// Model info frame for Buddy (0xF9).
public struct BuddyModelPayload: Equatable, Sendable {
    public let modelName: String?

    public init(modelName: String?) { self.modelName = modelName }

    public func encode() -> Data {
        var data = Data()
        data.append(ESP32Protocol.modelFrameMarker)
        let bytes = Array((modelName ?? "").utf8.prefix(ESP32Protocol.maxModelNameBytes))
        data.append(UInt8(bytes.count))
        data.append(contentsOf: bytes)
        return data
    }
}

/// Session stats frame for Buddy (0xFA).
public struct BuddyStatsPayload: Equatable, Sendable {
    public let activeSessionCount: UInt8
    public let totalSessionCount: UInt8
    public let toolCallCount: UInt16
    public let sessionDurationMinutes: UInt8

    public init(activeSessionCount: Int, totalSessionCount: Int,
                toolCallCount: Int, sessionDurationMinutes: Int) {
        self.activeSessionCount = UInt8(min(255, max(0, activeSessionCount)))
        self.totalSessionCount = UInt8(min(255, max(0, totalSessionCount)))
        self.toolCallCount = UInt16(min(65535, max(0, toolCallCount)))
        self.sessionDurationMinutes = UInt8(min(255, max(0, sessionDurationMinutes)))
    }

    public func encode() -> Data {
        Data([
            ESP32Protocol.statsFrameMarker,
            activeSessionCount,
            totalSessionCount,
            UInt8(toolCallCount >> 8),
            UInt8(toolCallCount & 0xFF),
            sessionDurationMinutes,
        ])
    }
}

/// Subagent count frame for Buddy (0xF8).
public struct BuddySubagentPayload: Equatable, Sendable {
    public let count: UInt8

    public init(count: Int) {
        self.count = UInt8(min(15, max(0, count)))
    }

    public func encode() -> Data {
        Data([ESP32Protocol.subagentFrameMarker, count])
    }
}

/// Event frame for Buddy (0xF7) — triggers transient animations.
public struct BuddyEventPayload: Equatable, Sendable {
    public let eventId: UInt8

    public static let start    = BuddyEventPayload(eventId: 0)
    public static let complete = BuddyEventPayload(eventId: 1)
    public static let error    = BuddyEventPayload(eventId: 2)
    public static let approval = BuddyEventPayload(eventId: 3)
    public static let submit   = BuddyEventPayload(eventId: 4)

    public init(eventId: UInt8) { self.eventId = eventId }

    public func encode() -> Data {
        Data([ESP32Protocol.eventFrameMarker, eventId])
    }
}

/// Time hint frame for Buddy (0xF6).
public struct BuddyTimeHintPayload: Equatable, Sendable {
    public let hour: UInt8

    public init(hour: Int) {
        self.hour = UInt8(min(23, max(0, hour)))
    }

    public func encode() -> Data {
        Data([ESP32Protocol.timeHintFrameMarker, hour])
    }
}

/// Tool history entry frame for Buddy (0xF5).
public struct BuddyToolHistoryPayload: Equatable, Sendable {
    public let index: UInt8
    public let success: Bool
    public let toolName: String

    public init(index: Int, success: Bool, toolName: String) {
        self.index = UInt8(min(255, max(0, index)))
        self.success = success
        self.toolName = toolName
    }

    public func encode() -> Data {
        var data = Data()
        data.append(ESP32Protocol.toolHistoryFrameMarker)
        data.append(index)
        let nameBytes = Array(toolName.utf8.prefix(ESP32Protocol.maxToolHistoryNameBytes))
        let flags = (success ? 0x80 : 0x00) | UInt8(nameBytes.count)
        data.append(flags)
        data.append(contentsOf: nameBytes)
        return data
    }
}

/// Tool history clear frame for Buddy (0xF5, index 0, len 0).
public struct BuddyToolHistoryClearPayload: Equatable, Sendable {
    public init() {}

    public func encode() -> Data {
        Data([ESP32Protocol.toolHistoryFrameMarker, 0, 0])
    }
}

/// Rich text fields carried by segmented `0xEE` frames on firmwares that
/// advertise `ESP32Protocol.capabilityRichInfo`.
public enum BuddyTextField: UInt8, CaseIterable, Equatable, Sendable {
    case model = 0
    case activity = 1
    case workspace = 2

    public var maxBytes: Int {
        switch self {
        case .model: return ESP32Protocol.maxRichModelBytes
        case .activity: return ESP32Protocol.maxRichActivityBytes
        case .workspace: return ESP32Protocol.maxRichWorkspaceBytes
        }
    }
}

/// Shapes text for the Buddy's ASCII bitmap font: keeps printable ASCII,
/// folds newlines/tabs/non-ASCII runs into single spaces, trims, and caps
/// the UTF-8 byte count.
public enum BuddyDeviceText {
    public static func asciiSafe(_ text: String?, maxBytes: Int) -> String {
        guard let text, maxBytes > 0 else { return "" }
        var out = ""
        var count = 0
        var pendingSpace = false
        for scalar in text.unicodeScalars {
            let printable = scalar.value >= 0x20 && scalar.value <= 0x7E
            if !printable || scalar == " " {
                if !out.isEmpty { pendingSpace = true }
                continue
            }
            if pendingSpace {
                if count + 1 > maxBytes { break }
                out.append(" ")
                count += 1
                pendingSpace = false
            }
            if count + 1 > maxBytes { break }
            out.unicodeScalars.append(scalar)
            count += 1
        }
        return out
    }
}

/// Segmented printable-ASCII text for the extended Buddy frames.
public struct BuddyRichTextPayload: Equatable, Sendable {
    public let field: BuddyTextField
    public let text: String

    public init(field: BuddyTextField, text: String?) {
        self.field = field
        self.text = BuddyDeviceText.asciiSafe(text, maxBytes: field.maxBytes)
    }

    public func encodeSegments() -> [Data] {
        let bytes = Array(text.utf8)
        if bytes.isEmpty {
            return [Data([ESP32Protocol.richTextFrameMarker, field.rawValue, 0, 0])]
        }
        var segments: [Data] = []
        var index: UInt8 = 0
        var offset = 0
        while offset < bytes.count {
            let end = min(offset + ESP32Protocol.maxRichTextSegmentBytes, bytes.count)
            let chunk = bytes[offset..<end]
            var frame = Data([
                ESP32Protocol.richTextFrameMarker,
                field.rawValue,
                index,
                UInt8(chunk.count),
            ])
            frame.append(contentsOf: chunk)
            segments.append(frame)
            offset = end
            index &+= 1
        }
        return segments
    }
}

public enum BuddyQuotaProvider: UInt8, Equatable, Sendable {
    case claude = 0
    case codex = 1

    public var maxWindows: Int {
        switch self {
        case .claude: return 3
        case .codex: return 2
        }
    }
}

/// One subscription limit window: used percentage (0xFF = unavailable) and
/// minutes until reset (0 = unknown/already reset).
public struct BuddyQuotaWindow: Equatable, Sendable {
    public let percent: UInt8
    public let resetMinutes: UInt16

    public static let unavailable = BuddyQuotaWindow(
        percent: ESP32Protocol.quotaUnavailablePercent,
        resetMinutes: 0
    )

    public var isAvailable: Bool { percent != ESP32Protocol.quotaUnavailablePercent }

    public init(percent: UInt8, resetMinutes: UInt16) {
        self.percent = percent
        self.resetMinutes = resetMinutes
    }

    public init(percent: Double?, resetsAt: Date?, now: Date = Date()) {
        guard let percent, percent.isFinite else {
            self = .unavailable
            return
        }
        let maxPercent = Int(ESP32Protocol.quotaUnavailablePercent) - 1
        let clamped = min(maxPercent, max(0, Int(percent.rounded())))
        var minutes = 0
        if let resetsAt {
            let interval = resetsAt.timeIntervalSince(now)
            if interval > 0 {
                let roundedMinutes = Int((interval / 60.0).rounded(.up))
                minutes = min(Int(UInt16.max), max(1, roundedMinutes))
            }
        }
        self.percent = UInt8(clamped)
        self.resetMinutes = UInt16(minutes)
    }
}

/// Subscription quota frame for one provider (see protocol header).
public struct BuddyQuotaPayload: Equatable, Sendable {
    public let provider: BuddyQuotaProvider
    public let windows: [BuddyQuotaWindow]
    public let label: String?

    public init(provider: BuddyQuotaProvider, windows: [BuddyQuotaWindow], label: String? = nil) {
        self.provider = provider
        self.windows = Array(windows.prefix(provider.maxWindows))
        let sanitized = BuddyDeviceText.asciiSafe(label, maxBytes: ESP32Protocol.maxQuotaLabelBytes)
        self.label = sanitized.isEmpty ? nil : sanitized
    }

    public func encode() -> Data {
        var data = Data([ESP32Protocol.quotaFrameMarker, provider.rawValue, UInt8(windows.count)])
        for window in windows {
            data.append(window.percent)
            data.append(UInt8(window.resetMinutes >> 8))
            data.append(UInt8(window.resetMinutes & 0xFF))
        }
        let labelBytes = Array((label ?? "").utf8.prefix(ESP32Protocol.maxQuotaLabelBytes))
        data.append(UInt8(labelBytes.count))
        data.append(contentsOf: labelBytes)
        return data
    }
}

/// Pair request frame (Mac → Buddy, 0xE0).
/// `hostId` is a stable 6-byte identifier unique to this Mac instance.
public struct BuddyPairRequestPayload: Equatable, Sendable {
    public let hostId: Data

    public init(hostId: Data) {
        self.hostId = hostId.prefix(ESP32Protocol.hostIdLength)
    }

    public func encode() -> Data {
        var data = Data()
        data.reserveCapacity(ESP32Protocol.pairRequestFrameBytes)
        data.append(ESP32Protocol.pairRequestMarker)
        var padded = hostId.prefix(ESP32Protocol.hostIdLength)
        while padded.count < ESP32Protocol.hostIdLength { padded.append(0) }
        data.append(padded)
        return data
    }
}

/// Unpair frame (Mac → Buddy, 0xE1).
/// Sent before disconnecting when the user forgets a Buddy.
public struct BuddyUnpairPayload: Equatable, Sendable {
    public let hostId: Data

    public init(hostId: Data) {
        self.hostId = hostId.prefix(ESP32Protocol.hostIdLength)
    }

    public func encode() -> Data {
        var data = Data()
        data.reserveCapacity(ESP32Protocol.unpairFrameBytes)
        data.append(ESP32Protocol.unpairMarker)
        var padded = hostId.prefix(ESP32Protocol.hostIdLength)
        while padded.count < ESP32Protocol.hostIdLength { padded.append(0) }
        data.append(padded)
        return data
    }
}
