import XCTest
@testable import SmartNotch

final class ArrivalLogicTests: XCTestCase {
    var cal: Calendar = { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "America/Chicago")!; return c }()
    func t(_ day: Int, _ h: Int, _ m: Int = 0) -> Date {
        cal.date(from: DateComponents(year: 2026, month: 12, day: day, hour: h, minute: m))!
    }
    let s = ArrivalLogic.Settings()
    func decide(_ from: Date, _ to: Date, last: String? = nil, _ settings: ArrivalLogic.Settings? = nil) -> ArrivalCardKind {
        ArrivalLogic.decide(awaySince: from, now: to, lastMorningDay: last, settings: settings ?? s, calendar: cal)
    }

    func testLogicalDayStartsAtFive() {
        XCTAssertEqual(ArrivalLogic.logicalDay(t(17, 4, 59), dayStartHour: 5, calendar: cal), "2026-12-16")
        XCTAssertEqual(ArrivalLogic.logicalDay(t(17, 5), dayStartHour: 5, calendar: cal), "2026-12-17")
    }

    func testWorkingPastMidnightIsNotMorning() {
        // Locked at 12:30 AM for a coffee, back at 12:50: still "yesterday", and short.
        XCTAssertEqual(decide(t(17, 0, 30), t(17, 0, 50), last: "2026-12-16"), .none)
        // Locked at 1 AM, back at 3 AM (2 h, no day start crossed, night): nothing.
        XCTAssertEqual(decide(t(17, 1), t(17, 3), last: "2026-12-16"), .none)
    }

    func testWakingAtSevenAfterSleep() {
        XCTAssertEqual(decide(t(16, 23, 30), t(17, 7), last: "2026-12-16"), .morning)
        XCTAssertEqual(decide(t(16, 23, 30), t(17, 7), last: "2026-12-17"), .welcomeBack, "already shown today")
    }

    func testFirstUnlockAtOnePM() {
        XCTAssertEqual(decide(t(16, 19), t(17, 13), last: "2026-12-16"), .morning, "first unlock of the day, even in the afternoon")
        var noon = s; noon.morningOffAfterNoon = true
        XCTAssertEqual(decide(t(16, 19), t(17, 13), last: "2026-12-16", noon), .welcomeBack, "card off after noon")
        XCTAssertEqual(ArrivalLogic.greeting(at: t(17, 13), calendar: cal), "Good afternoon")
    }

    func testShortMorningNap() {
        // Morning card at 7; locked 8:00–8:30 → nothing; 8:00–9:00 → Welcome back, not a second morning.
        XCTAssertEqual(decide(t(17, 8), t(17, 8, 30), last: "2026-12-17"), .none)
        XCTAssertEqual(decide(t(17, 8), t(17, 9), last: "2026-12-17"), .welcomeBack)
        // Even a long nap the same day never repeats the morning card.
        XCTAssertEqual(decide(t(17, 8), t(17, 13), last: "2026-12-17"), .welcomeBack)
    }

    func testFourAMEdgeCase() {
        // Asleep 11 PM → 4 AM: the day hasn't started; it's night, so no card at all.
        XCTAssertEqual(decide(t(16, 23), t(17, 4), last: "2026-12-16"), .none)
        // Back at 4 AM after a day away entirely (no card yesterday): still not "this morning".
        XCTAssertEqual(decide(t(15, 20), t(17, 4), last: "2026-12-14"), .morning,
                       "a day start (yesterday 5 AM) fell while away, and yesterday's card never showed")
        // Up at 4:30, locked until 5:10 (40 min): crossed day start but too short.
        XCTAssertEqual(decide(t(17, 4, 30), t(17, 5, 10), last: "2026-12-16"), .none)
    }

    func testMinimumAwayAndSwitches() {
        XCTAssertEqual(decide(t(17, 3), t(17, 6), last: "2026-12-16"), .welcomeBack, "crossed 5 AM but only 3 h away")
        var off = s; off.morning = false; off.welcomeBack = false
        XCTAssertEqual(decide(t(16, 23), t(17, 7), off), .none)
        var hours = s; hours.dayStartHour = 7
        XCTAssertEqual(decide(t(16, 23), t(17, 6, 30), last: "2026-12-16", hours), .none, "day starts at 7 now")
    }

    func testTextHelpers() {
        XCTAssertEqual(ArrivalLogic.firstName("Alex Rivera"), "Alex")
        XCTAssertNil(ArrivalLogic.firstName(""))
        XCTAssertEqual(ArrivalLogic.durationText(45 * 60), "45 min")
        XCTAssertEqual(ArrivalLogic.durationText(80 * 60), "1 h 20 min")
        XCTAssertEqual(ArrivalLogic.durationText(9 * 3600 + 120), "9 h")
        XCTAssertEqual(ArrivalLogic.greeting(at: t(17, 6), calendar: cal), "Good morning")
        XCTAssertEqual(ArrivalLogic.greeting(at: t(17, 19), calendar: cal), "Good evening")
    }

    func testAwayLogSummary() {
        var log = AwayLog()
        for who in ["Sam", "Priya", "Sam"] { log.record(.message(from: who)) }
        log.record(.mail(from: "Riverton Library"))
        log.record(.agent(name: "build", state: .running))
        log.record(.agent(name: "build", state: .done))
        log.record(.agent(name: "docs", state: .waiting))
        log.record(.weather(event: "Wind Advisory")); log.record(.weather(event: "Wind Advisory"))
        XCTAssertEqual(log.summary, ["3 messages from Sam, Priya", "1 email from Riverton Library",
                                     "build finished", "docs is waiting for you", "Wind Advisory"])
        XCTAssertEqual(log.items.map(\.kind), [.messages, .mail, .agentDone, .agentWaiting, .weather])
        XCTAssertEqual(log.items.first?.count, 3)
        XCTAssertEqual(log.items.first?.detail, "Sam, Priya")
        for i in 0..<300 { log.record(.mail(from: "x\(i)")) }
        XCTAssertEqual(log.entries.count, AwayLog.limit)
    }
}

final class MorningBriefTests: XCTestCase {
    var cal: Calendar = { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "America/Chicago")!; return c }()
    func t(_ h: Int, _ m: Int = 0, day: Int = 17) -> Date { cal.date(from: DateComponents(year: 2026, month: 12, day: day, hour: h, minute: m))! }
    func ev(_ title: String, _ h: Int, _ m: Int, minutes: Double, allDay: Bool = false, declined: Bool = false) -> CalendarEvent {
        CalendarEvent(id: title, title: title, start: t(h, m), end: t(h, m).addingTimeInterval(minutes * 60), location: nil, joinURL: nil,
                      isAllDay: allDay, isDeclined: declined)
    }

    func testMorningCalendarSummary() {
        let events = [ev("Standup", 9, 30, minutes: 15), ev("Review", 11, 0, minutes: 60), ev("Holiday", 0, 0, minutes: 1440, allDay: true),
                      ev("Skipped", 10, 0, minutes: 30, declined: true), ev("Tomorrow", 9, 0, minutes: 30).with(day: 18, cal)]
        let c = MorningBriefBuilder.calendar(events, now: t(7), dayStartHour: 5, kind: .morning, calendar: cal)
        XCTAssertEqual(c?.count, 2)
        XCTAssertEqual(c?.first, "Standup")
        XCTAssertEqual(c?.freeStretches.count, 1, "12–6 PM is free; 9:45–11 is too short")
        XCTAssertNil(MorningBriefBuilder.calendar([], now: t(7), dayStartHour: 5, kind: .morning, calendar: cal))
    }

    func testFreeStretches() {
        let free = MorningBriefBuilder.freeStretches([ev("A", 9, 0, minutes: 60), ev("B", 13, 0, minutes: 60)], now: t(8), calendar: cal)
        XCTAssertEqual(free.count, 2, "10–1 and 2–6")
        XCTAssertTrue(MorningBriefBuilder.freeStretches([ev("All day", 9, 0, minutes: 540)], now: t(8), calendar: cal).isEmpty)
    }

    func testTimelineSpansAndWindow() {
        let c = MorningBriefBuilder.calendar([ev("Standup", 9, 30, minutes: 15), ev("Late call", 19, 0, minutes: 30)],
                                             now: t(7), dayStartHour: 5, kind: .morning, calendar: cal)
        XCTAssertEqual(c?.spans.map(\.title), ["Standup", "Late call"])
        let w = MorningBriefBuilder.timelineWindow(c?.spans ?? [], now: t(7), calendar: cal)
        XCTAssertEqual(w.lowerBound, t(8), "8 AM by default")
        XCTAssertEqual(w.upperBound, t(20), "widened to the 7:30 PM end, rounded up to the hour")
        let early = MorningBriefBuilder.timelineWindow([MorningBrief.Span(title: "Gym", start: t(6, 15), end: t(7))], now: t(5), calendar: cal)
        XCTAssertEqual(early.lowerBound, t(6))
        XCTAssertEqual(early.upperBound, t(18))
    }

    func testWelcomeBackShowsNextEvent() {
        let c = MorningBriefBuilder.calendar([ev("Past", 9, 0, minutes: 30), ev("Design review", 15, 0, minutes: 30)],
                                             now: t(13), dayStartHour: 5, kind: .welcomeBack, calendar: cal)
        XCTAssertTrue(c?.next?.hasPrefix("Next: Design review at") == true)
        XCTAssertEqual(c?.nextTitle, "Design review")
        XCTAssertEqual(c?.nextStart, t(15))
        XCTAssertNil(MorningBriefBuilder.calendar([], now: t(13), dayStartHour: 5, kind: .welcomeBack, calendar: cal))
    }

    func testEndOfDayAndBattery() {
        XCTAssertEqual(MorningBriefBuilder.endOfDay(t(7), dayStartHour: 5, calendar: cal), t(5, day: 18))
        XCTAssertEqual(MorningBriefBuilder.endOfDay(t(2, day: 18), dayStartHour: 5, calendar: cal), t(5, day: 18))
        let low = BatteryStats(percent: 14.6, isCharging: false, isPluggedIn: false, minutesRemaining: nil)
        XCTAssertEqual(MorningBriefBuilder.battery(low, lowAt: 20), 15)
        XCTAssertNil(MorningBriefBuilder.battery(BatteryStats(percent: 14, isCharging: true, isPluggedIn: true, minutesRemaining: nil), lowAt: 20))
        XCTAssertNil(MorningBriefBuilder.battery(BatteryStats(percent: 64, isCharging: false, isPluggedIn: false, minutesRemaining: nil), lowAt: 20))
    }
}

private extension CalendarEvent {
    func with(day: Int, _ cal: Calendar) -> CalendarEvent {
        var e = self
        e.start = cal.date(byAdding: .day, value: day - cal.component(.day, from: start), to: start)!
        e.end = e.start.addingTimeInterval(end.timeIntervalSince(start))
        return e
    }
}

@MainActor
final class ArrivalServiceTests: XCTestCase {
    func testListensOnlyWhileOnRecordsOnlyWhileAwayAndShowsMorningOncePerDay() {
        let presence = MockPresenceMonitor()
        let defaults = UserDefaults(suiteName: "arrival-\(UUID().uuidString)")!
        let s = ArrivalService(presence: presence, defaults: defaults)
        var cal = Calendar(identifier: .gregorian); cal.timeZone = TimeZone(identifier: "America/Chicago")!
        s.calendar = cal
        let t = { (d: Int, h: Int) in cal.date(from: DateComponents(year: 2026, month: 12, day: d, hour: h))! }
        var shown: [(ArrivalCardKind, [String])] = []
        s.onArrival = { kind, _, log in shown.append((kind, log.summary)) }
        XCTAssertFalse(presence.isRunning)
        s.setEnabled(true)
        XCTAssertTrue(presence.isRunning)

        s.record(.message(from: "Sam"))   // not away: not recorded
        presence.leave(at: t(16, 23))
        presence.leave(at: t(17, 1))       // a later "away" (screens off after lock) keeps the first time
        s.record(.message(from: "Priya"))
        presence.returnBack(at: t(17, 7))
        presence.returnBack(at: t(17, 7))  // unlock and wake both report it: one card
        XCTAssertEqual(shown.map(\.0), [.morning])
        XCTAssertEqual(shown.first?.1, ["1 message from Priya"])
        XCTAssertEqual(s.lastMorningDay, "2026-12-17")

        // Relaunch: the persisted day stops a second morning card.
        let again = ArrivalService(presence: presence, defaults: defaults)
        again.calendar = cal
        var kinds: [ArrivalCardKind] = []
        again.onArrival = { k, _, _ in kinds.append(k) }
        again.setEnabled(true)
        presence.leave(at: t(17, 8)); presence.returnBack(at: t(17, 14))
        XCTAssertEqual(kinds, [.welcomeBack])
        again.setEnabled(false)
        XCTAssertFalse(presence.isRunning)
    }
}

final class TransientExpandTests: XCTestCase {
    func testOpensThenFallsBackUnlessHovered() {
        var m = NotchStateMachine()
        XCTAssertEqual(m.handle(.transientExpand(duration: 10)), [.schedule(.transientPeekEnd, after: 10)])
        XCTAssertEqual(m.phase, .expanded)
        m.handle(.timerFired(.transientPeekEnd))
        XCTAssertEqual(m.phase, .idle)
        // Hovered while open: stays until the pointer leaves.
        m.handle(.transientExpand(duration: 10))
        let fx = m.handle(.hoverEntered)
        XCTAssertTrue(fx.contains(.cancel(.transientPeekEnd)))
        m.handle(.timerFired(.transientPeekEnd))
        XCTAssertEqual(m.phase, .expanded)
        XCTAssertTrue(m.handle(.hoverExited).contains(.schedule(.collapse, after: m.timing.collapseDelay)))
        m.handle(.timerFired(.collapse))
        XCTAssertEqual(m.phase, .idle)
    }
}

final class ArrivalConfigTests: XCTestCase {
    func testDefaults() throws {
        let c = try ConfigMigrator.decode(Data(#"{"version":4,"extras":{}}"#.utf8))
        XCTAssertTrue(c.extras.morningCard); XCTAssertEqual(c.extras.dayStartHour, 5)
        XCTAssertEqual(c.extras.morningMinAwayHours, 4); XCTAssertFalse(c.extras.morningOffAfterNoon)
        XCTAssertFalse(c.extras.morningReminders)
        XCTAssertTrue(c.extras.welcomeBack); XCTAssertEqual(c.extras.welcomeBackMinutes, 45)
    }
}
