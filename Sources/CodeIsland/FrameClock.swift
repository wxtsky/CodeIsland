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
    let interval: TimeInterval
    let content: (TimeInterval) -> Content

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
            beat: FrameTicker.shared.beat(every: scrolling ? max(interval, Self.scrollingInterval) : interval),
            enabled: visibility?.isVisible ?? true,
            content: content
        )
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
    @State private var attachedBeat: FrameBeat?

    var body: some View {
        content(enabled ? beat.time : heldTime)
            // Attach/detach synchronously via view lifecycle instead of holding a
            // sleeping `.task { Task.sleep(3600s) }` per mounted clock, so idle
            // clocks allocate zero Tasks and zero dispatch_source_t timers.
            .onAppear {
                syncAttachment()
            }
            .onChange(of: Attachment(enabled: enabled, steps: beat.steps)) { _, _ in
                syncAttachment()
            }
            .onDisappear {
                detachIfNeeded()
            }
    }

    private func syncAttachment() {
        guard enabled else {
            detachIfNeeded()
            heldTime = Date.timeIntervalSinceReferenceDate
            return
        }
        if attachedBeat === beat { return }
        detachIfNeeded()
        beat.attach()
        attachedBeat = beat
    }

    private func detachIfNeeded() {
        guard let existing = attachedBeat else { return }
        existing.detach()
        attachedBeat = nil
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
        clocks = max(0, clocks - 1)
        FrameTicker.shared.stopIfIdle()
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
        guard beats.values.contains(where: { $0.clocks > 0 }) else { return }
        task = Task { [weak self] in
            while let self, self.beats.values.contains(where: { $0.clocks > 0 }), !Task.isCancelled {
                let wait = Self.step - Date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: Self.step)
                try? await Task.sleep(for: .seconds(max(0.001, wait)))
                guard !Task.isCancelled, self.beats.values.contains(where: { $0.clocks > 0 }) else { break }
                self.tick()
            }
            self?.task = nil
        }
    }

    fileprivate func stopIfIdle() {
        guard !beats.values.contains(where: { $0.clocks > 0 }) else { return }
        task?.cancel()
        task = nil
    }

    private func tick() {
        let now = Date.timeIntervalSinceReferenceDate
        let tick = Int((now / Self.step).rounded())
        for beat in beats.values where beat.clocks > 0 && tick % beat.steps == 0 {
            beat.now = now
        }
    }
}
