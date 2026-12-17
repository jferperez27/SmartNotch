import Foundation
import AppKit

/// Countdown + Pomodoro. No polling: a single sleeping task fires at the end time; the UI
/// derives the live remaining time from `endDate` with a TimelineView.
@MainActor
final class TimerService: ObservableObject {
    enum Mode: Equatable { case countdown, pomodoro }
    enum Phase: Equatable { case idle, running, paused }
    enum Stage: Equatable {
        case focus, shortBreak, longBreak
        var title: String { self == .focus ? "Focus" : self == .shortBreak ? "Short break" : "Long break" }
    }

    struct State: Equatable {
        var phase: Phase = .idle
        var mode: Mode = .countdown
        var stage: Stage = .focus
        var total: TimeInterval = 0
        /// Valid while running.
        var endDate: Date?
        /// Valid while paused.
        var pausedRemaining: TimeInterval = 0
        var completedFocusSessions = 0
    }

    struct Config: Equatable {
        var focus: TimeInterval = 25 * 60
        var shortBreak: TimeInterval = 5 * 60
        var longBreak: TimeInterval = 15 * 60
        var sessionsBeforeLongBreak = 4
    }

    @Published private(set) var state = State()
    var config = Config()
    var now: () -> Date = Date.init
    /// Called when a countdown/stage completes. `next` is set when a Pomodoro stage auto-advanced.
    var onFinish: ((_ finished: Stage, _ mode: Mode) -> Void)?
    private var task: Task<Void, Never>?

    var isActive: Bool { state.phase != .idle }
    var isRunning: Bool { state.phase == .running }

    func remaining(at date: Date) -> TimeInterval {
        switch state.phase {
        case .idle: return 0
        case .paused: return state.pausedRemaining
        case .running: return max(0, (state.endDate ?? date).timeIntervalSince(date))
        }
    }

    func progress(at date: Date) -> Double {
        guard state.total > 0 else { return 0 }
        return min(1, max(0, 1 - remaining(at: date) / state.total))
    }

    func startCountdown(_ seconds: TimeInterval) {
        guard seconds > 0 else { return }
        state = State(phase: .running, mode: .countdown, stage: .focus, total: seconds, endDate: now().addingTimeInterval(seconds))
        arm()
    }

    func startPomodoro() {
        state = State(phase: .running, mode: .pomodoro, stage: .focus, total: config.focus,
                      endDate: now().addingTimeInterval(config.focus))
        arm()
    }

    func pause() {
        guard state.phase == .running else { return }
        state.pausedRemaining = remaining(at: now())
        state.endDate = nil
        state.phase = .paused
        task?.cancel(); task = nil
    }

    func resume() {
        guard state.phase == .paused else { return }
        state.endDate = now().addingTimeInterval(state.pausedRemaining)
        state.phase = .running
        arm()
    }

    func reset() {
        task?.cancel(); task = nil
        state = State()
    }

    /// Called by the sleeping task; also callable directly (tests).
    func checkFinish() {
        guard state.phase == .running, let end = state.endDate, now() >= end else { return }
        let finishedStage = state.stage, mode = state.mode
        if mode == .pomodoro {
            var s = state
            if finishedStage == .focus {
                s.completedFocusSessions += 1
                let long = s.completedFocusSessions % config.sessionsBeforeLongBreak == 0
                s.stage = long ? .longBreak : .shortBreak
                s.total = long ? config.longBreak : config.shortBreak
            } else {
                s.stage = .focus
                s.total = config.focus
            }
            s.endDate = end.addingTimeInterval(s.total)   // chain from the real end so drift doesn't accumulate
            state = s
            arm()
        } else {
            state = State()
            task?.cancel(); task = nil
        }
        onFinish?(finishedStage, mode)
    }

    private func arm() {
        task?.cancel()
        guard let end = state.endDate else { return }
        let delay = max(0, end.timeIntervalSince(now()))
        task = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(delay * 1e9) + 20_000_000)
            guard !Task.isCancelled else { return }
            self?.checkFinish()
        }
    }
}
