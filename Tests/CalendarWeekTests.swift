import XCTest
@testable import SmartNotch

final class CalendarWeekTests: XCTestCase {
    private let cal: Calendar = { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "America/New_York")!; return c }()

    private func at(_ day: Int, _ hour: Int, _ minute: Int = 0) -> Date {
        cal.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour, minute: minute))!
    }
    private func event(_ title: String, _ start: Date, _ minutes: Double, declined: Bool = false, allDay: Bool = false) -> CalendarEvent {
        CalendarEvent(id: title, title: title, start: start, end: start.addingTimeInterval(minutes * 60), isAllDay: allDay, isDeclined: declined)
    }
    private func week(_ e: [CalendarEvent], now: Date) -> CalendarWeek { CalendarWeek(e, now: now, calendar: cal) }
    private func status(_ w: CalendarWeek, _ at: Date? = nil, now: Date) -> CalendarWeek.Status {
        w.status(at: at, now: now, time: { [cal] in "\(cal.component(.hour, from: $0)):\(String(format: "%02d", cal.component(.minute, from: $0)))" },
                 day: { [cal] in "Dec \(cal.component(.day, from: $0))" })
    }

    func testSevenCalendarDaysAcrossAClockChange() {
        let days = CalendarWeek.days(from: cal.date(from: DateComponents(year: 2026, month: 10, day: 30, hour: 15))!, calendar: cal)
        XCTAssertEqual(days.count, 7)
        XCTAssertTrue(days.allSatisfy { cal.startOfDay(for: $0.start) == $0.start })
        XCTAssertEqual(days[2].duration, 25 * 3600, "Nov 1 has an extra hour")
    }

    func testStatusAtNow() {
        let now = at(22, 10, 48)
        let events = [event("Review", at(22, 11, 30), 60), event("Lunch", at(22, 13), 45), event("Dentist", at(23, 9), 60)]
        let s = status(week(events, now: now), now: now)
        XCTAssertEqual(s.headline, "Free until 11:30")
        XCTAssertEqual(s.detail, "Review is next, in 42 min")
        let on = status(week(events, now: at(22, 12)), now: at(22, 12))
        XCTAssertEqual(on.headline, "Review")
        XCTAssertEqual(on.detail, "Until 12:30, then Lunch at 13:00")
        let done = status(week(events, now: at(22, 20)), now: at(22, 20))
        XCTAssertEqual(done.headline, "Nothing else today")
        XCTAssertEqual(done.detail, "Next: Dentist, Dec 23 9:00")
        XCTAssertNil(done.event)
    }

    func testStatusElsewhereSaysWhichMoment() {
        let now = at(22, 10), w = week([event("Dentist", at(23, 9), 60)], now: now)
        XCTAssertEqual(status(w, at(23, 8, 30), now: now).detail, "Dec 23 8:30. Next: Dentist")
        XCTAssertEqual(status(w, at(23, 9), now: now).headline, "Dentist", "an event is on from its first minute")
        XCTAssertEqual(status(w, at(23, 9, 35), now: now).detail, "Dec 23 9:35. Until 10:00")
        XCTAssertEqual(status(w, at(23, 10), now: now).headline, "Nothing after this", "and over at its last")
        XCTAssertEqual(status(w, at(24, 9), now: now).headline, "Nothing planned")
    }

    func testDeclinedAndAllDayStayOffTheTape() {
        let w = week([event("No", at(22, 11), 60, declined: true), event("Birthday", at(23, 0), 1440, allDay: true)], now: at(22, 10))
        XCTAssertTrue(w.blocks().isEmpty)
        XCTAssertTrue(w.allDay(on: 0).isEmpty)
        XCTAssertEqual(w.allDay(on: 1).map(\.title), ["Birthday"])
        XCTAssertTrue(w.allDay(on: 2).isEmpty, "ends at midnight")
    }

    func testOverlapsShareTheTapeAndNeighboursDoNot() {
        let b = week([event("A", at(22, 9), 90), event("B", at(22, 10), 60), event("C", at(22, 10, 30), 60), event("D", at(22, 11, 30), 30)],
                     now: at(22, 8)).blocks()
        XCTAssertEqual(b.map(\.lane), [0, 1, 0, 0])
        XCTAssertEqual(b.map(\.lanes), [2, 2, 2, 1])
    }

    func testPickingADayOpensBeforeItsFirstEvent() {
        let w = week([event("Dentist", at(23, 9), 60), event("Early", at(24, 0, 10), 30)], now: at(22, 10))
        XCTAssertEqual(w.opening(of: 1), at(23, 8, 30))
        XCTAssertEqual(w.opening(of: 2), at(24, 0), "never the day before")
        XCTAssertEqual(w.opening(of: 3), at(25, 9))
        XCTAssertEqual(w.dayIndex(of: w.clamped(at(31, 0))), 6)
        XCTAssertEqual(w.clamped(at(20, 0)), at(22, 0))
    }

    @MainActor func testOnlyTheWeekHoldsLaterEvents() {
        let mock = MockCalendarProvider(), service = CalendarService(provider: mock)
        var now = at(22, 10)
        service.now = { now }
        service.setEnabled(true)
        mock.setEvents([event("Dentist", at(23, 9), 60), event("Workshop", at(26, 13), 60)])
        XCTAssertEqual(service.events.map(\.title), ["Dentist"], "the wings and Home don't call Saturday next")
        XCTAssertEqual(service.week.count, 2)
        let due = CalendarLogic.nextSoon(service.week, now: now)
        XCTAssertNotNil(due)
        now = due!
        service.refresh()
        XCTAssertEqual(service.events.last?.title, "Workshop")
        service.setEnabled(false)
        XCTAssertTrue(service.week.isEmpty)
    }
}
