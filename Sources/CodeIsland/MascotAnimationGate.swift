import AppKit
import SwiftUI

/// Central gate that decides whether the pixel mascots should keep driving
/// their per-frame `TimelineView` redraws.
///
/// Two things pin a CPU core when this is left unchecked (issue #225):
///  1. The notch panel is hidden / occluded but the mascot Canvas keeps
///     redrawing at ~20fps forever (worst with zero sessions, where the idle
///     mascot animates indefinitely).
///  2. After display sleep/wake the `TimelineView(.periodic(from: .now, by:))`
///     schedules are still anchored to their original reference date, so
///     SwiftUI tries to "catch up" every missed tick in a burst.
///
/// The gate solves both: `animationsActive` is false while the panel is hidden
/// or the machine is asleep (views render a static frame instead of looping),
/// and `epoch` is bumped on wake so the periodic schedules — keyed on the epoch
/// via `.id()` — get torn down and re-anchored to the *new* current time rather
/// than replaying the gap.
@MainActor
final class MascotAnimationGate: NSObject, ObservableObject {
    static let shared = MascotAnimationGate()

    /// Bumped whenever the system wakes so periodic schedules re-anchor to "now".
    @Published private(set) var epoch: Int = 0

    /// True while the panel window is on-screen / not occluded.
    @Published private(set) var isPanelVisible: Bool = true

    /// True while the display/system is awake.
    @Published private(set) var isAwake: Bool = true

    /// True when the island is collapsed and every session is idle — i.e. the
    /// mascot is asleep in a ~20pt strip and nothing is happening.
    @Published private(set) var isIdleSettled: Bool = false

    /// System Settings › Accessibility › Display › Reduce motion. Read in
    /// `start()`, so a test process (which never starts the gate) keeps
    /// animating whatever the machine running it is set to.
    @Published private(set) var reduceMotion: Bool = false

    /// Whether mascot per-frame animations should run right now.
    var animationsActive: Bool {
        Self.shouldAnimate(isVisible: isPanelVisible, isAwake: isAwake, isIdleSettled: isIdleSettled,
                           reduceMotion: reduceMotion)
    }

    private var observers: [NSObjectProtocol] = []
    private var isDisplayAwake: Bool = true
    private var isSessionActive: Bool = true
    private var isScreensaverRunning: Bool = false

    private override init() {
        super.init()
    }

    /// Pure decision used by `animationsActive` and unit tests. Animations only
    /// run while the panel is visible *and* the machine is awake — there is no
    /// point burning frames behind a hidden panel or during sleep.
    ///
    /// The third condition is the expensive one. A live `TimelineView` does not
    /// merely run its own schedule: it keeps SwiftUI's update machinery on a
    /// display link, and every cycle re-runs the whole panel's layout pass. That
    /// measured at ~7.6% CPU forever on an idle Mac, against ~2% with no live
    /// timeline — and *slowing* the schedule barely helped (4 fps still cost
    /// ~6.2%), because the cost is per display cycle, not per mascot frame.
    /// So when the island is collapsed and nothing is running, the mascot holds
    /// a static sleeping frame instead. Any state change — a session waking, the
    /// panel expanding on hover — re-enables it immediately. (#299)
    ///
    /// (A TimelineView whose entries are under about a quarter second apart
    /// updates on every display frame, whatever its schedule says. The mascots
    /// have since moved to FrameClock, which updates the island 20 times a
    /// second however many of them move (#381); a settled island still runs no
    /// clock at all.)
    ///
    /// With Reduce Motion on, the mascots hold their status pose instead of
    /// looping forever next to whatever the user is reading.
    static func shouldAnimate(isVisible: Bool, isAwake: Bool, isIdleSettled: Bool = false,
                              reduceMotion: Bool = false) -> Bool {
        isVisible && isAwake && !isIdleSettled && !reduceMotion
    }

    /// Begin observing system sleep/wake and the Reduce Motion setting. Idempotent.
    func start() {
        guard observers.isEmpty else { return }
        let wsCenter = NSWorkspace.shared.notificationCenter

        let sleepNames: [Notification.Name] = [
            NSWorkspace.willSleepNotification,
            NSWorkspace.screensDidSleepNotification,
        ]
        let wakeNames: [Notification.Name] = [
            NSWorkspace.didWakeNotification,
            NSWorkspace.screensDidWakeNotification,
        ]

        for name in sleepNames {
            observers.append(wsCenter.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in self?.setDisplayAwake(false) }
            })
        }
        for name in wakeNames {
            observers.append(wsCenter.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in self?.setDisplayAwake(true) }
            })
        }

        observers.append(wsCenter.addObserver(
            forName: NSWorkspace.sessionDidResignActiveNotification, object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.setSessionActive(false) }
        })
        observers.append(wsCenter.addObserver(
            forName: NSWorkspace.sessionDidBecomeActiveNotification, object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.setSessionActive(true) }
        })

        let distributed = DistributedNotificationCenter.default()
        for name in [
            "com.apple.screenIsLocked",
            "com.apple.screenIsUnlocked",
            "com.apple.screensaver.didstart",
            "com.apple.screensaver.didstop",
        ] {
            distributed.addObserver(
                self,
                selector: #selector(handleDistributedNotification(_:)),
                name: Notification.Name(name),
                object: nil,
                suspensionBehavior: .deliverImmediately
            )
        }

        setReduceMotion(NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
        observers.append(wsCenter.addObserver(
            forName: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.setReduceMotion(NSWorkspace.shared.accessibilityDisplayShouldReduceMotion) }
        })
    }

    /// Follow the Reduce Motion setting. Turning it off re-anchors the
    /// schedules like any other resume.
    func setReduceMotion(_ reduce: Bool) {
        guard reduceMotion != reduce else { return }
        reduceMotion = reduce
        if !reduce { epoch &+= 1 }
    }

    /// Report the panel's current on-screen visibility (called from the
    /// window controller whenever it orders the panel in or out).
    func setPanelVisible(_ visible: Bool) {
        guard isPanelVisible != visible else { return }
        isPanelVisible = visible
        // Coming back on-screen behaves like a wake for the render layer:
        // re-anchor so we don't replay frames accumulated while hidden.
        if visible { epoch &+= 1 }
    }

    /// Report whether the island is collapsed with nothing running. Coming back
    /// out of that state re-anchors the schedules, exactly like a wake.
    func setIdleSettled(_ settled: Bool) {
        guard isIdleSettled != settled else { return }
        isIdleSettled = settled
        if !settled { epoch &+= 1 }
    }

    private func setDisplayAwake(_ awake: Bool) {
        isDisplayAwake = awake
        reconcileAwakeState()
    }

    private func setSessionActive(_ active: Bool) {
        isSessionActive = active
        reconcileAwakeState()
    }

    private func setScreensaverRunning(_ running: Bool) {
        isScreensaverRunning = running
        reconcileAwakeState()
    }

    private func reconcileAwakeState() {
        setAwake(isDisplayAwake && isSessionActive && !isScreensaverRunning)
    }

    private func setAwake(_ awake: Bool) {
        guard isAwake != awake else { return }
        isAwake = awake
        // On wake, bump the epoch so schedules anchored to the old reference
        // date are discarded instead of catching up every missed periodic tick.
        if awake { epoch &+= 1 }
    }

    @objc private nonisolated func handleDistributedNotification(_ note: Notification) {
        let name = note.name.rawValue
        Task { @MainActor [weak self] in
            guard let self else { return }
            switch name {
            case "com.apple.screenIsLocked": self.setSessionActive(false)
            case "com.apple.screenIsUnlocked": self.setSessionActive(true)
            case "com.apple.screensaver.didstart": self.setScreensaverRunning(true)
            case "com.apple.screensaver.didstop": self.setScreensaverRunning(false)
            default: break
            }
        }
    }

    deinit {
        let wsCenter = NSWorkspace.shared.notificationCenter
        for observer in observers {
            wsCenter.removeObserver(observer)
        }
        DistributedNotificationCenter.default().removeObserver(self)
    }
}

// MARK: - Environment plumbing

private struct MascotAnimationsActiveKey: EnvironmentKey {
    static let defaultValue: Bool = true
}

private struct MascotAnimationEpochKey: EnvironmentKey {
    static let defaultValue: Int = 0
}

extension EnvironmentValues {
    /// Whether the mascot's per-frame redraw loops should run.
    var mascotAnimationsActive: Bool {
        get { self[MascotAnimationsActiveKey.self] }
        set { self[MascotAnimationsActiveKey.self] = newValue }
    }

    /// Identity bumped on wake / re-show so periodic schedules re-anchor.
    var mascotAnimationEpoch: Int {
        get { self[MascotAnimationEpochKey.self] }
        set { self[MascotAnimationEpochKey.self] = newValue }
    }
}
