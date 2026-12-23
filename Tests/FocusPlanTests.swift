import XCTest
@testable import SmartNotch

@MainActor
final class FocusPlanTests: XCTestCase {
    private let t0 = Date(timeIntervalSince1970: 1_000_000)
    private var clock = Date(timeIntervalSince1970: 1_000_000)
    private let m: TimeInterval = 60

    private func make(meetingAt minutes: Double? = nil, defaults: UserDefaults? = nil) -> TimerService {
        clock = t0
        let t = TimerService(defaults: defaults)
        t.now = { [unowned self] in clock }
        let events = minutes.map { [meeting($0)] } ?? []
        t.nextMeeting = { FocusPlan.nextMeeting(events, at: $0) }
        return t
    }

    private func meeting(_ minutes: Double) -> CalendarEvent {
        CalendarEvent(id: "m", title: "Design review", start: t0 + minutes * m, end: t0 + (minutes + 30) * m)
    }

    private func plan(_ t: TimerService, _ events: [CalendarEvent] = []) -> FocusPlan {
        FocusPlan.make(t.state, config: t.config, now: clock, events: events, time: { _ in "11:00" })
    }

    // MARK: Plan

    func testPlanStopsAtTheMeetingAndCountsRounds() {
        let t = make(meetingAt: 74)
        t.startPomodoro()
        let p = plan(t, [meeting(74)])
        XCTAssertEqual(p.blocks.map(\.stage), [.focus, .shortBreak, .focus, .shortBreak, .focus])
        XCTAssertEqual(p.blocks.last?.end, t0 + 74 * m, "the last round is cut to end at the meeting")
        XCTAssertEqual(p.roundsAhead, 2)
        XCTAssertEqual(p.summary, "2 more rounds before Design review at 11:00")
    }

    func testARoundTooShortIsLeftOut() {
        let t = make(meetingAt: 35)
        t.startPomodoro()
        let p = plan(t, [meeting(35)])
        XCTAssertEqual(p.blocks.map(\.stage), [.focus, .shortBreak], "five minutes isn't a round")
        XCTAssertEqual(p.summary, "Last round before Design review at 11:00")
    }

    func testPlanWithoutMeetingsLeadsToTheLongBreak() {
        let t = make()
        t.startPomodoro()
        let p = plan(t)
        XCTAssertNil(p.meeting)
        XCTAssertEqual(p.summary, "3 more rounds before a long break")
        XCTAssertEqual(p.blocks.first { $0.stage == .longBreak }?.start, t0 + 115 * m)
    }

    func testRunningOverTheMeetingIsSaid() {
        let t = make(meetingAt: 27)
        t.startPomodoro(); t.add(5 * m)
        XCTAssertEqual(plan(t, [meeting(27)]).summary, "Runs into Design review at 11:00")
    }

    func testTheServiceFollowsThePlanItDrew() {
        let t = make(meetingAt: 74)
        t.startPomodoro()
        let drawn = plan(t, [meeting(74)]).blocks
        for b in drawn {
            XCTAssertEqual(t.state.stage, b.stage)
            XCTAssertEqual(t.state.endDate, b.end)
            clock = b.end; t.checkFinish()
        }
        XCTAssertFalse(t.isActive, "the session is over when the meeting starts")
    }

    func testDeclinedAndAllDayEventsDontCount() {
        var declined = meeting(20), allDay = meeting(10)
        declined.isDeclined = true; allDay.isAllDay = true
        XCTAssertNil(FocusPlan.nextMeeting([declined, allDay], at: t0))
    }

    // MARK: Service

    func testStopwatchCountsUpAndSkipsPauses() {
        let t = make()
        t.startStopwatch()
        clock += 90
        XCTAssertEqual(t.shown(at: clock), 90)
        XCTAssertEqual(t.progress(at: clock), 0.5, accuracy: 0.001)
        t.pause(); clock += 500
        XCTAssertEqual(t.elapsed(at: clock), 90, accuracy: 0.001)
        t.resume(); clock += 10
        XCTAssertEqual(t.elapsed(at: clock), 100, accuracy: 0.001)
        t.checkFinish()
        XCTAssertTrue(t.isRunning, "a stopwatch never finishes")
    }

    func testAddingTimeWhileRunningAndPaused() {
        let t = make()
        t.startCountdown(100); t.add(60)
        XCTAssertEqual(t.remaining(at: clock), 160, accuracy: 0.001)
        t.pause(); t.add(60); t.resume()
        XCTAssertEqual(t.remaining(at: clock), 220, accuracy: 0.001)
    }

    func testSkippedRoundDoesntCountTowardsTheLongBreak() {
        let t = make()
        t.startPomodoro(); clock += 60; t.skip()
        XCTAssertEqual(t.state.stage, .shortBreak)
        XCTAssertEqual(t.state.completedFocusSessions, 0)
        t.pause(); t.skip()
        XCTAssertEqual(t.state.stage, .focus)
        XCTAssertTrue(t.isRunning)
        XCTAssertEqual(t.remaining(at: clock), 25 * m, accuracy: 0.001)
    }

    func testSleepingThroughTheBreakEndsTheSession() {
        let t = make()
        var finished = 0
        t.onFinish = { _, _ in finished += 1 }
        t.startPomodoro()
        clock += 8 * 3600; t.checkFinish()
        XCTAssertFalse(t.isActive)
        XCTAssertEqual(finished, 1, "one chime, not a night's worth")
        XCTAssertEqual(t.focusedToday(at: clock), 25 * m, accuracy: 0.001)
    }

    func testFocusedTodayIsKeptAndIgnoresBreaksAndPauses() {
        let suite = "focus-tests-\(UUID().uuidString)", d = UserDefaults(suiteName: suite)!
        defer { d.removePersistentDomain(forName: suite) }
        let t = make(defaults: d)
        t.startPomodoro(); clock += 600; t.pause(); clock += 300
        XCTAssertEqual(t.focusedToday(at: clock), 600, accuracy: 0.001)
        t.skip(); clock += 120; t.reset()
        XCTAssertEqual(TimerService(defaults: d).focusedToday(at: clock), 600, accuracy: 0.001, "breaks don't count, and it survives a relaunch")
        XCTAssertEqual(TimerService(defaults: d).focusedToday(at: clock + 2 * 86_400), 0)
    }
}
