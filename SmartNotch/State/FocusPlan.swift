import Foundation

/// A Pomodoro session laid out on the clock: the stages so far, the current one, and the ones that
/// fit before the next meeting. `TimerService` moves on by the same rules (`next`), so the plan
/// drawn is the plan followed. Pure.
struct FocusPlan: Equatable {
    typealias Stage = TimerService.Stage

    struct Block: Equatable {
        enum Part: Equatable { case past, current, ahead }
        var stage: Stage
        var start: Date
        var end: Date
        var part: Part
    }

    var blocks: [Block]
    /// What the strip shows.
    var window: DateInterval
    /// The next meeting, if it is inside the window.
    var meeting: CalendarEvent?
    /// Focus rounds still to come after the current stage.
    var roundsAhead: Int
    /// "3 more rounds before Design review at 11:00 AM"
    var summary: String

    static let windowLength: TimeInterval = 130 * 60
    /// How much of the session so far stays in view.
    static let lookBack: TimeInterval = 40 * 60
    /// Less than this before a meeting isn't worth starting a round for.
    static let shortestRound: TimeInterval = 10 * 60
    static let shortestBreak: TimeInterval = 60

    // MARK: Rules

    /// The first meeting starting at or after `date`.
    static func nextMeeting(_ events: [CalendarEvent], at date: Date) -> CalendarEvent? {
        events.filter { !$0.isAllDay && !$0.isDeclined && $0.start >= date }.min { $0.start < $1.start }
    }

    /// How long a stage starting at `start` runs: its usual length, cut short by the meeting. Nil
    /// when what's left is too short to bother.
    static func length(of stage: Stage, from start: Date, config: TimerService.Config, meeting: CalendarEvent?) -> TimeInterval? {
        let usual = stage == .focus ? config.focus : stage == .shortBreak ? config.shortBreak : config.longBreak
        guard let gap = meeting?.start.timeIntervalSince(start), gap < usual else { return usual }
        return gap >= (stage == .focus ? shortestRound : shortestBreak) ? gap : nil
    }

    /// The stage after `stage`. `rounds` is the number of focus rounds completed; `counted` says
    /// whether the one that just ended was among them.
    static func next(after stage: Stage, rounds: Int, counted: Bool, at start: Date, config: TimerService.Config,
                     meeting: CalendarEvent?) -> (stage: Stage, length: TimeInterval)? {
        let long = counted && rounds % config.sessionsBeforeLongBreak == 0
        let next: Stage = stage != .focus ? .focus : long ? .longBreak : .shortBreak
        return length(of: next, from: start, config: config, meeting: meeting).map { (next, $0) }
    }

    // MARK: Layout

    static func make(_ state: TimerService.State, config: TimerService.Config, now: Date, events: [CalendarEvent],
                     time: (Date) -> String = { $0.formatted(.dateTime.hour().minute()) }) -> FocusPlan {
        let start = state.stageStart ?? now
        let end = state.phase == .paused ? now.addingTimeInterval(state.pausedRemaining) : max(now, state.endDate ?? now)
        let from = max(state.past.first?.start ?? start, now.addingTimeInterval(-lookBack))
        let window = DateInterval(start: from, duration: windowLength)

        var blocks = state.past.map { Block(stage: $0.stage, start: $0.start, end: $0.end, part: .past) }
        blocks.append(Block(stage: state.stage, start: start, end: end, part: .current))
        let meeting = nextMeeting(events, at: now).flatMap { $0.start < window.end ? $0 : nil }

        // Play the rest of the session forward.
        var stage = state.stage, at = end, rounds = state.completedFocusSessions, ahead = 0
        while at < window.end {
            if stage == .focus { rounds += 1 }
            guard let n = next(after: stage, rounds: rounds, counted: stage == .focus, at: at, config: config,
                               meeting: meeting.flatMap { $0.start >= at ? $0 : nil }) else { break }
            // Past the meeting is another day's plan.
            if let meeting, at >= meeting.start { break }
            stage = n.stage
            blocks.append(Block(stage: stage, start: at, end: at.addingTimeInterval(n.length), part: .ahead))
            if stage == .focus { ahead += 1 }
            at.addTimeInterval(n.length)
        }

        let summary: String
        if let meeting {
            let when = "\(meeting.title) at \(time(meeting.start))"
            if end > meeting.start { summary = "Runs into \(when)" }
            else if ahead > 0 { summary = "\(more(ahead)) before \(when)" }
            else { summary = (state.stage == .focus ? "Last round before " : "Then ") + when }
        } else {
            let per = config.sessionsBeforeLongBreak
            let left = per - state.completedFocusSessions % per - (state.stage == .focus ? 1 : 0)
            switch state.stage {
            case .longBreak: summary = "\(state.completedFocusSessions) rounds done"
            default: summary = left == 0 ? "Long break next" : "\(more(left)) before a long break"
            }
        }
        return FocusPlan(blocks: blocks.filter { $0.end > window.start && $0.start < window.end }, window: window,
                         meeting: meeting, roundsAhead: ahead, summary: summary)
    }

    private static func more(_ n: Int) -> String { "\(n) more round\(n == 1 ? "" : "s")" }

    /// Where a moment sits along the strip, 0…1.
    func position(_ date: Date) -> Double {
        min(1, max(0, date.timeIntervalSince(window.start) / window.duration))
    }

    /// Half hours inside the window, clear of its ends.
    func ticks(calendar: Calendar = .current) -> [Date] {
        guard let hour = calendar.dateInterval(of: .hour, for: window.start)?.start else { return [] }
        return (0...6).map { hour.addingTimeInterval(Double($0) * 1800) }.filter { (0.04...0.96).contains($0.timeIntervalSince(window.start) / window.duration) }
    }
}
