import Observation
import SwiftUI

/// Redraws `content` once every `interval` seconds, and only then: the clock
/// behind the island's continuous motion (the mascots, the shimmer on a running
/// tool's name).
///
/// TimelineView and repeating animations can't be asked for that. A
/// `repeatForever` animation updates on every display frame, and so does a
/// TimelineView whose entries are less than about a quarter second apart,
/// whatever its schedule says. Inside the panel each of those updates laid the
/// whole island out again — the session cards, the header, the footer — 120
/// times a second on a ProMotion screen (#381).
///
/// Every clock runs off one timer (FrameTicker), so a tick is one wakeup and
/// one update of the island for everything due at it, however many mascots
/// and labels are moving. `interval` is rounded to a whole number of 20 fps
/// steps for that. `content` gets the time as seconds since the reference date.
struct FrameClock<Content: View>: View {
    @Environment(\.panelContentVisibility) private var visibility
    @Environment(\.isCollapsedBar) private var isCollapsedBar
    let interval: TimeInterval
    let content: (TimeInterval) -> Content

    /// The slowest a clock ticks on the collapsed bar, where the island spends
    /// its day: a tick costs the same however small what moves is, and a 20 pt
    /// sprite moves smoothly at 10 frames a second.
    static var collapsedInterval: TimeInterval { 0.10 }

    /// The slowest a clock ticks while the session list scrolls: every tick
    /// lays the panel out again, in the frames the scroll needs. The mascots
    /// in view keep moving, at half their usual rate.
    static var scrollingInterval: TimeInterval { 0.10 }

    init(interval: TimeInterval, @ViewBuilder content: @escaping (TimeInterval) -> Content) {
        self.interval = FrameTicker.steps(for: interval) * FrameTicker.step
        self.content = content
    }

    var body: some View {
        let scrolling = visibility?.isScrolling ?? false
        FrameClockFace(
            beat: FrameTicker.shared.beat(every: max(interval, isCollapsedBar ? Self.collapsedInterval : 0, scrolling ? Self.scrollingInterval : 0)),
            enabled: visibility?.isVisible ?? true,
            content: content
        )
    }
}

private struct CollapsedBarKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    /// Inside the closed island's bar.
    var isCollapsedBar: Bool {
        get { self[CollapsedBarKey.self] }
        set { self[CollapsedBarKey.self] = newValue }
    }
}

private struct FrameClockFace<Content: View>: View {
    private struct Attachment: Equatable {
        let enabled: Bool
        let steps: Int
    }

    let beat: FrameBeat
    let enabled: Bool
    let content: (TimeInterval) -> Content
    @State private var heldTime = Date.timeIntervalSinceReferenceDate

    var body: some View {
        content(enabled ? beat.time : heldTime)
            // The ticker runs while some clock is on screen, and stops with the
            // last one: a still island schedules nothing. A clock moving to
            // another rate leaves the old beat for the new one.
            .task(id: Attachment(enabled: enabled, steps: beat.steps)) {
                guard enabled else {
                    heldTime = Date.timeIntervalSinceReferenceDate
                    return
                }
                beat.attach()
                defer { beat.detach() }
                while !Task.isCancelled {
                    try? await Task.sleep(for: .seconds(3600))
                }
            }
    }
}

/// The time of the latest tick, for the clocks of one interval.
@MainActor
@Observable
final class FrameBeat {
    let steps: Int
    fileprivate(set) var now = Date.timeIntervalSinceReferenceDate
    @ObservationIgnored fileprivate var clocks = 0

    fileprivate init(steps: Int) {
        self.steps = steps
    }

    /// The latest tick's time — or the time now, for a beat no clock is
    /// attached to yet: its last tick may be long gone (a clock moving to
    /// another rate draws before it attaches).
    fileprivate var time: TimeInterval {
        let tick = now
        return clocks == 0 ? Date.timeIntervalSinceReferenceDate : tick
    }

    fileprivate func attach() {
        // A beat nobody watched holds the time of its last tick: a clock
        // moving to it would show that moment until the next tick.
        if clocks == 0 { now = Date.timeIntervalSinceReferenceDate }
        clocks += 1
        FrameTicker.shared.start()
    }

    fileprivate func detach() {
        clocks -= 1
    }
}

/// The single timer behind every FrameClock: 20 ticks a second, on a grid of
/// the reference date, while any clock is on screen.
@MainActor
final class FrameTicker {
    static let shared = FrameTicker()
    /// The grid every interval is rounded to: 20 fps.
    nonisolated static let step: TimeInterval = 0.05

    private var beats: [Int: FrameBeat] = [:]
    private var task: Task<Void, Never>?

    nonisolated static func steps(for interval: TimeInterval) -> Double {
        max(1, (interval / step).rounded())
    }

    /// Whether the ticker is running; it stops once no clock is attached.
    var isRunning: Bool { task != nil }

    func beat(every interval: TimeInterval) -> FrameBeat {
        let steps = Int(Self.steps(for: interval))
        if let beat = beats[steps] { return beat }
        let beat = FrameBeat(steps: steps)
        beats[steps] = beat
        return beat
    }

    fileprivate func start() {
        guard task == nil else { return }
        task = Task { [weak self] in
            while let self, self.beats.values.contains(where: { $0.clocks > 0 }), !Task.isCancelled {
                let wait = Self.step - Date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: Self.step)
                try? await Task.sleep(for: .seconds(wait))
                self.tick()
            }
            self?.task = nil
        }
    }

    private func tick() {
        let now = Date.timeIntervalSinceReferenceDate
        let tick = Int((now / Self.step).rounded())
        for beat in beats.values where beat.clocks > 0 && tick % beat.steps == 0 {
            beat.now = now
        }
    }
}
