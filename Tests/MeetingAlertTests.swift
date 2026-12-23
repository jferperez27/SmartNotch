import XCTest
@testable import SmartNotch

final class MeetingAlertLogicTests: XCTestCase {
    let now = Date(timeIntervalSince1970: 4_000_000)
    func ev(_ id: String, inMinutes m: Double, allDay: Bool = false, declined: Bool = false) -> CalendarEvent {
        CalendarEvent(id: id, title: id, start: now.addingTimeInterval(m * 60), end: now.addingTimeInterval(m * 60 + 1800),
                      location: nil, joinURL: nil, isAllDay: allDay, isDeclined: declined)
    }

    func testDueWithinLeadAndBeforeStart() {
        let lead: TimeInterval = 300
        XCTAssertNil(MeetingAlertLogic.due([ev("a", inMinutes: 6)], now: now, lead: lead, announced: []))
        XCTAssertEqual(MeetingAlertLogic.due([ev("a", inMinutes: 5)], now: now, lead: lead, announced: [])?.id, "a")
        XCTAssertEqual(MeetingAlertLogic.due([ev("a", inMinutes: 0.5)], now: now, lead: lead, announced: [])?.id, "a",
                       "woke up 30 s before: still worth a peek")
        XCTAssertNil(MeetingAlertLogic.due([ev("a", inMinutes: -1)], now: now, lead: lead, announced: []), "already started")
    }

    func testSkipsAllDayDeclinedAndAnnounced() {
        let events = [ev("allday", inMinutes: 2, allDay: true), ev("declined", inMinutes: 2, declined: true), ev("ok", inMinutes: 3)]
        XCTAssertEqual(MeetingAlertLogic.due(events, now: now, lead: 300, announced: [])?.id, "ok")
        XCTAssertNil(MeetingAlertLogic.due(events, now: now, lead: 300, announced: [MeetingAlertLogic.key(events[2])]))
        XCTAssertNil(CalendarLogic.imminent([events[1]], now: now), "declined events don't take over the peek either")
    }

    func testEarliestFirstAndRecurringOccurrencesAreDistinct() {
        let a = ev("series", inMinutes: 4), b = ev("other", inMinutes: 2)
        XCTAssertEqual(MeetingAlertLogic.due([a, b], now: now, lead: 300, announced: [])?.id, "other")
        var tomorrow = a; tomorrow.start = a.start.addingTimeInterval(86400)
        XCTAssertNotEqual(MeetingAlertLogic.key(a), MeetingAlertLogic.key(tomorrow))
    }

    func testNextCheckIsTheNextLeadCrossing() {
        let events = [ev("a", inMinutes: 20), ev("b", inMinutes: 12), ev("c", inMinutes: 3), ev("d", inMinutes: 8, declined: true)]
        XCTAssertEqual(MeetingAlertLogic.nextCheck(events, now: now, lead: 300), now.addingTimeInterval(7 * 60))
    }

    func testWebexAndTeamsLinksInEveryField() {
        XCTAssertEqual(MeetingLinkExtractor.link(from: ["https://acme.webex.com/meet/someone", nil, nil])?.host, "acme.webex.com")
        XCTAssertEqual(MeetingLinkExtractor.link(from: [nil, nil, "Room 4 / https://teams.live.com/meet/9999"])?.host, "teams.live.com")
    }
}

@MainActor
final class MeetingAlertServiceTests: XCTestCase {
    func testServiceAnnouncesOncePerOccurrenceOnlyWhenEnabled() {
        let mock = MockCalendarProvider()
        let service = CalendarService(provider: mock)
        let now = Date()
        service.now = { now }
        var got: [String] = []
        service.onMeetingSoon = { got.append($0.title) }
        service.setEnabled(true)
        mock.setEvents([CalendarEvent(id: "x", title: "Standup", start: now.addingTimeInterval(120), end: now.addingTimeInterval(900),
                                      location: nil, joinURL: nil)])
        XCTAssertEqual(got, [], "meeting alerts off (no lead)")
        service.meetingLead = 300
        XCTAssertEqual(got, ["Standup"])
        service.refresh(); mock.setEvents(mock.events)
        XCTAssertEqual(got, ["Standup"], "once per occurrence")
        service.setEnabled(false)
    }
}

final class MeetingConfigTests: XCTestCase {
    func testDefaults() throws {
        let c = try ConfigMigrator.decode(Data(#"{"version":4,"extras":{"calendar":true}}"#.utf8))
        XCTAssertTrue(c.extras.meetingAlert)
        XCTAssertEqual(c.extras.meetingLeadMinutes, 5)
    }
}

@MainActor
final class NotchCardTests: XCTestCase {
    func testCardMakesTheLayoutTallAndPickingAPageClearsIt() {
        let model = ExpandedModel()
        let e = CalendarEvent(id: "x", title: "Review", start: Date(), end: Date(), location: nil, joinURL: nil)
        model.card = .meeting(e)
        XCTAssertEqual(model.currentHeight, .tall)
        XCTAssertFalse(model.currentTakesKeyboard)
        if let other = model.pages.first?.id { model.select(other) }
        XCTAssertNil(model.card)
    }
}
