import Foundation
import CodeIslandCore

/// Holds the Mac awake while an agent is actually working. The activity tokens
/// are released by the OS when CodeIsland exits; keeping them here lets a mode
/// change or a session going idle stop the assertion immediately.
@MainActor
final class KeepAwakeAssertionController {
    static let shared = KeepAwakeAssertionController()

    typealias BeginActivity = (_ options: ProcessInfo.ActivityOptions, _ reason: String) -> NSObjectProtocol
    typealias EndActivity = (_ token: NSObjectProtocol) -> Void

    private static let reason = "CodeIsland: agent working"

    private let beginActivity: BeginActivity
    private let endActivity: EndActivity
    private var mode: KeepAwakeMode = .off
    private var working = false
    private var systemToken: NSObjectProtocol?
    private var displayToken: NSObjectProtocol?

    init(
        beginActivity: @escaping BeginActivity = { options, reason in
            ProcessInfo.processInfo.beginActivity(options: options, reason: reason)
        },
        endActivity: @escaping EndActivity = { token in
            ProcessInfo.processInfo.endActivity(token)
        }
    ) {
        self.beginActivity = beginActivity
        self.endActivity = endActivity
    }

    func configure(mode: KeepAwakeMode) {
        self.mode = mode
        apply()
    }

    func update(working: Bool) {
        self.working = working
        apply()
    }

    /// Called on termination. Idempotent.
    func stop() {
        mode = .off
        working = false
        apply()
    }

    private func apply() {
        let wanted = KeepAwakePolicy.activity(isWorking: working, mode: mode)
        setSystem(wanted.keepsSystemAwake)
        setDisplay(wanted.keepsDisplayAwake)
    }

    private func setSystem(_ wanted: Bool) {
        if wanted {
            guard systemToken == nil else { return }
            systemToken = beginActivity([.idleSystemSleepDisabled], Self.reason)
        } else {
            guard let token = systemToken else { return }
            systemToken = nil
            endActivity(token)
        }
    }

    private func setDisplay(_ wanted: Bool) {
        if wanted {
            guard displayToken == nil else { return }
            displayToken = beginActivity([.idleDisplaySleepDisabled], Self.reason)
        } else {
            guard let token = displayToken else { return }
            displayToken = nil
            endActivity(token)
        }
    }
}
