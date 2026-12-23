import Foundation
import AppKit

/// Countdown, stopwatch and Pomodoro. No polling: a single sleeping task fires at the end time; the
/// UI derives the live time from `endDate` (or `startDate`) with a TimelineView.
@MainActor
final class TimerService: ObservableObject {
    enum Mode: Equatable { case countdown, pomodoro, stopwatch }
    enum Phase: Equatable { case idle, running, paused }
    enum Stage: Equatable {
        case focus, shortBreak, longBreak
        var title: String { self == .focus ? "Focus" : self == .shortBreak ? "Short break" : "Long break" }
    }

    /// A Pomodoro stage that is over, as it really went.
    struct Span: Equatable {
        var stage: Stage
        var start: Date
        var end: Date
    }

    struct State: Equatable {
        var phase: Phase = .idle
        var mode: Mode = .countdown
        var stage: Stage = .focus
        var total: TimeInterval = 0
        /// Valid while counting down.
        var endDate: Date?
        /// Valid while a countdown is paused.
        var pausedRemaining: TimeInterval = 0
        /// Stopwatch: when it would have started, had it never been paused. Valid while running.
        var startDate: Date?
        /// Stopwatch: valid while paused.
        var pausedElapsed: TimeInterval = 0
        var completedFocusSessions = 0
        /// Pomodoro: when the current stage began, and the stages before it.
        var stageStart: Date?
        var past: [Span] = []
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
    /// Called when a countdown/stage completes on its own.
    var onFinish: ((_ finished: Stage, _ mode: Mode) -> Void)?
    /// The first meeting at or after a date; focus rounds stop for it.
    var nextMeeting: (Date) -> CalendarEvent? = { _ in nil }
    /// Where today's focused time is kept (nil: in memory only).
    var defaults: UserDefaults? { didSet { loadFocus() } }
    private var focusDay: Date?
    private var focusSeconds: TimeInterval = 0
    private var task: Task<Void, Never>?

    init(defaults: UserDefaults? = nil) {
        self.defaults = defaults
        loadFocus()
    }

    var isActive: Bool { state.phase != .idle }
    var isRunning: Bool { state.phase == .running }

    /// Time left on a countdown or stage; 0 for a stopwatch.
    func remaining(at date: Date) -> TimeInterval {
        guard state.mode != .stopwatch else { return 0 }
        switch state.phase {
        case .idle: return 0
        case .paused: return state.pausedRemaining
        case .running: return max(0, (state.endDate ?? date).timeIntervalSince(date))
        }
    }

    /// Time on the stopwatch; 0 in the other modes.
    func elapsed(at date: Date) -> TimeInterval {
        guard state.mode == .stopwatch else { return 0 }
        switch state.phase {
        case .idle: return 0
        case .paused: return state.pausedElapsed
        case .running: return max(0, date.timeIntervalSince(state.startDate ?? date))
        }
    }

    /// The time to show, in whole seconds: counting down rounds up, counting up rounds down.
    func shown(at date: Date) -> TimeInterval {
        state.mode == .stopwatch ? elapsed(at: date).rounded(.down) : remaining(at: date).rounded(.up)
    }

    /// Share of the timer that is over. A stopwatch goes round once a minute.
    func progress(at date: Date) -> Double {
        if state.mode == .stopwatch { return elapsed(at: date).truncatingRemainder(dividingBy: 60) / 60 }
        guard state.total > 0 else { return 0 }
        return min(1, max(0, 1 - remaining(at: date) / state.total))
    }

    func startCountdown(_ seconds: TimeInterval) {
        guard seconds > 0 else { return }
        bankFocus()
        state = State(phase: .running, mode: .countdown, stage: .focus, total: seconds, endDate: now().addingTimeInterval(seconds))
        arm()
    }

    func startStopwatch() {
        bankFocus()
        task?.cancel(); task = nil
        state = State(phase: .running, mode: .stopwatch, startDate: now())
    }

    func startPomodoro() {
        bankFocus()
        let start = now()
        // Asked for by hand, so it runs even if a meeting is too close for a proper round.
        let total = FocusPlan.length(of: .focus, from: start, config: config, meeting: nextMeeting(start)) ?? config.focus
        state = State(phase: .running, mode: .pomodoro, stage: .focus, total: total,
                      endDate: start.addingTimeInterval(total), stageStart: start)
        arm()
    }

    func pause() {
        guard state.phase == .running else { return }
        if state.mode == .stopwatch {
            state.pausedElapsed = elapsed(at: now())
            state.startDate = nil
        } else {
            state.pausedRemaining = remaining(at: now())
            state.endDate = nil
        }
        state.phase = .paused
        task?.cancel(); task = nil
    }

    func resume() {
        guard state.phase == .paused else { return }
        if state.mode == .stopwatch {
            state.startDate = now().addingTimeInterval(-state.pausedElapsed)
            state.phase = .running
            return
        }
        state.endDate = now().addingTimeInterval(state.pausedRemaining)
        state.phase = .running
        arm()
    }

    /// Gives the running or paused countdown (or stage) more time.
    func add(_ seconds: TimeInterval) {
        guard isActive, state.mode != .stopwatch, seconds > 0 else { return }
        state.total += seconds
        if isRunning {
            state.endDate = state.endDate?.addingTimeInterval(seconds)
            arm()
        } else {
            state.pausedRemaining += seconds
        }
    }

    /// Ends the current Pomodoro stage now and starts the next. A focus round cut short doesn't
    /// count towards the long break.
    func skip() {
        guard isActive, state.mode == .pomodoro else { return }
        advance(at: now(), finished: false)
    }

    func reset() {
        bankFocus()
        task?.cancel(); task = nil
        state = State()
    }

    /// Called by the sleeping task; also callable directly (tests).
    func checkFinish() {
        guard state.phase == .running, let end = state.endDate, now() >= end else { return }
        let finishedStage = state.stage, mode = state.mode
        if mode == .pomodoro {
            advance(at: end, finished: true)   // chain from the real end so drift doesn't accumulate
        } else {
            state = State()
            task?.cancel(); task = nil
        }
        onFinish?(finishedStage, mode)
    }

    private func advance(at end: Date, finished: Bool) {
        bankFocus()
        var s = state
        s.past.append(Span(stage: s.stage, start: s.stageStart ?? end, end: end))
        let round = finished && s.stage == .focus
        if round { s.completedFocusSessions += 1 }
        let next = FocusPlan.next(after: s.stage, rounds: s.completedFocusSessions, counted: round, at: end,
                                  config: config, meeting: nextMeeting(end))
        // Nothing fits before the meeting, or the Mac slept through the whole next stage: stop here.
        guard let next, end.addingTimeInterval(next.length) > now() else {
            task?.cancel(); task = nil
            state = State()
            return
        }
        s.phase = .running
        s.stage = next.stage
        s.total = next.length
        s.pausedRemaining = 0
        s.stageStart = end
        s.endDate = end.addingTimeInterval(next.length)
        state = s
        arm()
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

    // MARK: Focused today

    private static let dayKey = "timer.focusDay", secondsKey = "timer.focusSeconds"

    /// Time spent in focus rounds today, the current one included.
    func focusedToday(at date: Date) -> TimeInterval {
        let kept = focusDay.map { Calendar.current.isDate($0, inSameDayAs: date) } == true ? focusSeconds : 0
        return kept + currentFocus(at: date)
    }

    private func currentFocus(at date: Date) -> TimeInterval {
        guard isActive, state.mode == .pomodoro, state.stage == .focus else { return 0 }
        return max(0, state.total - remaining(at: date))
    }

    /// Keeps the focus time of the stage that is about to end.
    private func bankFocus() {
        let date = now(), spent = currentFocus(at: date)
        guard spent > 0 else { return }
        focusSeconds = focusedToday(at: date)
        focusDay = date
        defaults?.set(date, forKey: Self.dayKey)
        defaults?.set(focusSeconds, forKey: Self.secondsKey)
    }

    private func loadFocus() {
        focusDay = defaults?.object(forKey: Self.dayKey) as? Date
        focusSeconds = defaults?.double(forKey: Self.secondsKey) ?? 0
    }
}
