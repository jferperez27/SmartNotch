import XCTest
@testable import SmartNotch

final class WakeTimelineTests: XCTestCase {
    func testMorningWakesOneEyeAtATimeThenSettles() {
        let w = WakeTimeline(welcomeBack: false, night: false)
        XCTAssertEqual(w.face(0.6).left, 0); XCTAssertEqual(w.face(0.6).right, 0)
        XCTAssertGreaterThan(w.face(1.02).left, 0.4)
        XCTAssertEqual(w.face(1.02).right, 0, accuracy: 0.001, "the second eye is still shut")
        XCTAssertEqual(w.face(1.9).left, 1, accuracy: 0.01)
        XCTAssertFalse(w.face(1.9).happy); XCTAssertTrue(w.face(2.5).happy)
        XCTAssertEqual(w.settle(w.settleAt), 0)
        XCTAssertEqual(w.travel(0), 1, "nothing to travel through in the morning")
        assertAtRest(w, events: 6)
    }

    func testEveningIsNeverWideAwakeAndHasStars() {
        let w = WakeTimeline(welcomeBack: false, night: true)
        for t in stride(from: 0, through: 2.4, by: 0.02) { XCTAssertLessThanOrEqual(w.face(t).left, 0.63) }
        XCTAssertGreaterThan(w.star(0, 1.5), 0.5)
        XCTAssertEqual(WakeTimeline(welcomeBack: false, night: false).star(0, 1.5), 0)
    }

    func testWelcomeBackMomentsAppearAsTheSunPassesThem() {
        let w = WakeTimeline(welcomeBack: true, night: false)
        for share in [0.1, 0.5, 0.9] {
            let passing = w.travelAt + WakeTimeline.travelTime * Ease.inOutInverse(share)
            XCTAssertEqual(w.travel(passing), share, accuracy: 0.001)
            XCTAssertEqual(w.moment(at: share, passing), 0)
            XCTAssertGreaterThan(w.moment(at: share, passing + 0.3), 0.8)
        }
        assertAtRest(w, events: 1)
    }

    /// Nothing may still be moving when the timeline stops drawing, or it would jump.
    private func assertAtRest(_ w: WakeTimeline, events: Int, line: UInt = #line) {
        let t = w.duration
        XCTAssertEqual(w.rise(t), 1, accuracy: 0.01, line: line)
        XCTAssertEqual(w.settle(t), 1, accuracy: 0.01, line: line)
        XCTAssertEqual(w.travel(t), 1, line: line)
        XCTAssertEqual(w.title(t), 1, accuracy: 0.01, line: line)
        XCTAssertEqual(w.details(t), 1, accuracy: 0.01, line: line)
        XCTAssertEqual(w.face(t).opacity, 0, line: line)
        for i in 0..<events { XCTAssertEqual(w.event(i, t), 1, accuracy: 0.03, "event \(i)", line: line) }
        if w.welcomeBack { XCTAssertEqual(w.moment(at: 1, t), 1, accuracy: 0.03, line: line) }
    }

    func testHelloIsAtRestBeforeItStopsDrawing() {
        let t = HelloTimeline.settled
        for k in [HelloTimeline.roll(t), HelloTimeline.greeting(t), HelloTimeline.swap(t), HelloTimeline.dot(2, t)] {
            XCTAssertEqual(k, 1, accuracy: 0.03)
        }
        XCTAssertLessThan(t, HelloTimeline.duration)
    }
}

final class ArrivalHelloTests: XCTestCase {
    var cal: Calendar = { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "America/Chicago")!; return c }()
    func t(_ h: Int, _ m: Int = 0) -> Date { cal.date(from: DateComponents(year: 2026, month: 12, day: 22, hour: h, minute: m))! }

    func testGreetingAndFacts() {
        XCTAssertEqual(ArrivalHello.short("Good evening, Alex"), "Evening, Alex")
        XCTAssertEqual(ArrivalHello.short("Welcome back"), "Welcome back")

        var b = MorningBrief(kind: .morning, title: "Good morning, Alex", subtitle: "")
        XCTAssertNil(ArrivalHello(brief: b, now: t(7), calendar: cal).fact)
        b.weather = .init(temperature: "41°", condition: "Clear", symbol: "sun.max", high: nil)
        XCTAssertEqual(ArrivalHello(brief: b, now: t(7), calendar: cal).fact, "Clear")
        b.recap = [RecapItem(kind: .messages, count: 2, detail: "Sam")]
        XCTAssertEqual(ArrivalHello(brief: b, now: t(7), calendar: cal).fact, "2 messages from Sam")
        b.remindersDue = ["Water the plants"]
        XCTAssertEqual(ArrivalHello(brief: b, now: t(7), calendar: cal).fact, "1 reminder due")
        // The first event still to come, not the one already under way.
        b.calendar = .init(count: 2, first: "Early", firstTime: t(6), freeStretches: [], next: nil,
                           spans: [.init(title: "Early", start: t(6), end: t(8)), .init(title: "Quarterly planning workshop", start: t(9, 30), end: t(10))])
        let h = ArrivalHello(brief: b, now: t(7), calendar: cal)
        XCTAssertTrue(h.fact?.hasPrefix("Quarterly plann… at ") == true, h.fact ?? "nil")
        XCTAssertFalse(h.night); XCTAssertTrue(ArrivalHello(brief: b, now: t(19), calendar: cal).night)
    }

    func testWelcomeBackCountsDownAndBadgesKindsOnce() {
        var b = MorningBrief(kind: .welcomeBack, title: "Welcome back", subtitle: "")
        b.away = 80 * 60
        b.recap = [RecapItem(kind: .messages, count: 2, detail: "Sam"), RecapItem(kind: .agentDone, count: 1, detail: "a"),
                   RecapItem(kind: .agentDone, count: 1, detail: "b"), RecapItem(kind: .mail, count: 1, detail: "x"), RecapItem(kind: .weather, count: 1, detail: "y")]
        b.calendar = .init(count: 1, first: nil, firstTime: nil, freeStretches: [], next: nil, nextTitle: "Design review", nextStart: t(15, 30))
        let h = ArrivalHello(brief: b, now: t(14, 32), calendar: cal)
        XCTAssertEqual(h.fact, "Design review in 58 min")
        XCTAssertEqual(h.missed, [.messages, .agentDone, .mail])
        let widths = TransientActivity.hello(h).wingWidths
        XCTAssertEqual(widths.left, widths.right, "stays centered under the camera")
        XCTAssertLessThanOrEqual(widths.left, ArrivalHello.maxWing)
        XCTAssertEqual(TransientActivity.hello(h).kind, .hello)
    }
}

final class DayArcTests: XCTestCase {
    var cal: Calendar = { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "America/Chicago")!; return c }()
    func t(_ h: Int, _ m: Int = 0) -> Date { cal.date(from: DateComponents(year: 2026, month: 12, day: 22, hour: h, minute: m))! }
    func morning(_ events: [(String, Date)]) -> MorningBrief {
        var b = MorningBrief(kind: .morning, title: "", subtitle: "")
        b.calendar = .init(count: events.count, first: nil, firstTime: nil, freeStretches: [], next: nil,
                           spans: events.map { .init(title: $0.0, start: $0.1, end: $0.1.addingTimeInterval(1800)) })
        return b
    }

    func testMorningKeepsTimeOrderAndDropsCrowdedLabels() {
        let a = DayArc(brief: morning([("Standup", t(9)), ("1:1", t(9, 30)), ("Review", t(14)), ("Late call", t(20))]), now: t(7), width: 680, calendar: cal)
        XCTAssertEqual(a.events.map(\.u), a.events.map(\.u).sorted())
        XCTAssertLessThan(a.now, a.events[0].u)
        XCTAssertEqual(a.events.map(\.labelled), [true, false, true, true])
        XCTAssertLessThanOrEqual(a.events.last!.u, 1)
        // Short titles an hour and a half apart both fit; long ones don't.
        XCTAssertEqual(DayArc(brief: morning([("Standup", t(9, 30)), ("1:1", t(11))]), now: t(7), width: 680, calendar: cal).events.map(\.labelled), [true, true])
        XCTAssertEqual(DayArc(brief: morning([("Quarterly planning", t(9, 30)), ("Budget walkthrough", t(11))]), now: t(7), width: 680, calendar: cal).events.map(\.labelled), [true, false])
        XCTAssertTrue(DayArc(brief: morning([]), now: t(7), width: 680, calendar: cal).events.isEmpty)
    }

    func testLateEveningStillFits() {
        let a = DayArc(brief: morning([("Call", t(23, 30))]), now: t(22), width: 680, calendar: cal)
        XCTAssertTrue((0...1).contains(a.now)); XCTAssertTrue((0...1).contains(a.events[0].u))
        // Under way: a dot, but it doesn't take a label from what's next.
        let b = DayArc(brief: morning([("Now", t(8, 45)), ("Next", t(9, 15))]), now: t(9), width: 680, calendar: cal)
        XCTAssertEqual(b.events.map(\.labelled), [false, true])
    }

    func testWelcomeBackMergesCrowdedMomentsAndStaysClearOfTheSun() {
        var b = MorningBrief(kind: .welcomeBack, title: "", subtitle: "")
        b.away = 3600
        b.moments = [.init(kind: .messages, detail: "Sam", at: t(13, 5)), .init(kind: .messages, detail: "Priya", at: t(13, 7)),
                     .init(kind: .agentDone, detail: "build", at: t(13, 40)), .init(kind: .mail, detail: "Dana", at: t(13, 59)), .init(kind: .messages, detail: "Sam", at: t(14))]
        let a = DayArc(brief: b, now: t(14), width: 680, calendar: cal)
        XCTAssertEqual(a.moments.map(\.title), ["2 messages", "build", "2 things"])
        XCTAssertEqual(a.moments.map(\.kind), [.messages, .agentDone, nil])
        for (x, y) in zip(a.moments, a.moments.dropFirst()) { XCTAssertGreaterThanOrEqual((y.u - x.u) * 680, Double(DayArc.badgeSpacing)) }
        XCTAssertLessThanOrEqual(a.moments.last!.u * 680, a.now * 680 - 29)
        // Neighbouring labels never overlap, whatever their share of the room.
        for i in 1..<a.moments.count {
            let gap = (a.moments[i].u - a.moments[i - 1].u) * 680
            XCTAssertLessThan(Double(a.momentRoom(i, width: 680) + a.momentRoom(i - 1, width: 680)) / 2, gap)
        }
        // A flood stays readable.
        b.moments = (0..<100).map { .init(kind: .mail, detail: "x", at: t(13).addingTimeInterval(Double($0) * 36)) }
        let flood = DayArc(brief: b, now: t(14), width: 680, calendar: cal).moments
        XCTAssertLessThanOrEqual(flood.count, 6); XCTAssertEqual(flood.map(\.items.count).reduce(0, +), 100)
    }

    func testAwayLogMoments() {
        var log = AwayLog()
        log.record(.agent(name: "build", state: .waiting), at: t(13))
        log.record(.message(from: "Sam"), at: t(13, 5))
        log.record(.weather(event: "Wind Advisory"), at: t(13, 6)); log.record(.weather(event: "Wind Advisory"), at: t(13, 20))
        log.record(.agent(name: "build", state: .done), at: t(13, 30))
        XCTAssertEqual(log.moments, [AwayMoment(kind: .messages, detail: "Sam", at: t(13, 5)), AwayMoment(kind: .weather, detail: "Wind Advisory", at: t(13, 6)),
                                     AwayMoment(kind: .agentDone, detail: "build", at: t(13, 30))])
        for i in 0..<150 { log.record(.mail(from: "\(i)"), at: t(14).addingTimeInterval(Double(i))) }
        XCTAssertEqual(log.moments.count, AwayLog.limit)
        XCTAssertEqual(log.moments.first?.at, t(14).addingTimeInterval(50), "times stay in step when old entries drop")
        log.clear(); XCTAssertTrue(log.moments.isEmpty)
    }
}

final class CommandTapTests: XCTestCase {
    private func run(_ samples: [(Bool, Bool, UInt32, TimeInterval)]) -> [Bool] {
        var tap = CommandTap()
        return samples.map { tap.feed(.init(command: $0.0, otherModifiers: $0.1, inputs: $0.2, time: $0.3)) }
    }
    func testOnlyACleanTapCounts() {
        XCTAssertEqual(run([(false, false, 5, 0), (true, false, 5, 0.1), (true, false, 5, 0.15), (false, false, 5, 0.2)]).last, true)
        XCTAssertEqual(run([(false, false, 5, 0), (true, false, 5, 0.1), (true, false, 6, 0.15), (false, false, 6, 0.2)]).last, false, "⌘C")
        XCTAssertEqual(run([(false, false, 5, 0), (true, false, 5, 0.1), (false, false, 6, 0.2)]).last, false, "a key between samples")
        XCTAssertEqual(run([(false, false, 5, 0), (true, false, 5, 0.1), (true, true, 5, 0.15), (true, false, 5, 0.18), (false, false, 5, 0.2)]).last, false, "⌘⇧")
        XCTAssertEqual(run([(false, false, 5, 0), (true, false, 5, 0.1), (false, false, 5, 0.9)]).last, false, "held")
        XCTAssertEqual(run([(true, false, 5, 0), (false, false, 5, 0.1)]).last, false, "already down")
    }
}

final class OpensOnHoverTests: XCTestCase {
    func testHoverSkipsThePeekAndOpensEvenWhenHoverOnlyPeeks() {
        var m = NotchStateMachine(timing: HoverTiming(peekDwell: 0.12, expandDwell: 0.35, collapseDelay: 0.4, hoverExpands: false))
        m.opensOnHover = true
        XCTAssertEqual(m.handle(.hoverEntered), [.cancel(.collapse), .cancel(.transientPeekEnd), .schedule(.expandDwell, after: 0.12)])
        m.handle(.timerFired(.expandDwell))
        XCTAssertEqual(m.phase, .expanded)
        m.handle(.hoverExited); m.handle(.timerFired(.collapse))
        m.opensOnHover = false
        XCTAssertTrue(m.handle(.hoverEntered).contains(.schedule(.peekDwell, after: 0.12)), "back to normal afterwards")
        m.handle(.timerFired(.expandDwell))
        XCTAssertEqual(m.phase, .idle)
    }
}

/// The hello, the full greeting and the replay rules, through the real app context.
@MainActor
final class ArrivalFlowTests: XCTestCase {
    private var dir: URL!
    private var ctx: AppContext!
    override func setUpWithError() throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("sn-arrival-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let stats = MockStatsProvider(); stats.autoRun = false
        let quotes = MockQuoteProvider(); quotes.autoRun = false
        ctx = AppContext(configURL: dir.appendingPathComponent("c.json"), mediaProvider: MockMediaProvider(autoplay: false),
                         statsProvider: stats, sharingDetector: MockSharingDetector(), calendarProvider: MockCalendarProvider(),
                         quoteProvider: quotes, shelfDirectory: dir.appendingPathComponent("shelf"), activitySources: [:])
        var c = DisplayConfig(); c.extras.morningCard = true; c.extras.welcomeBack = true
        ctx.applyConfig(c)
    }
    override func tearDown() { ctx.resetCards(); ctx = nil; try? FileManager.default.removeItem(at: dir) }

    private func brief() -> MorningBrief { MorningBrief(kind: .morning, title: "Good morning", subtitle: "Tuesday") }
    private var settled: Bool? { if case .arrival(let b)? = ctx.expanded.card { return b.settled } else { return nil } }
    private func open(secondsAgo s: TimeInterval) { ctx.notchOpening(); ctx.arrivalOpened(on: nil, at: Date().addingTimeInterval(-s)) }

    func testHelloShowsAndTheGreetingWaits() {
        ctx.presentArrival(brief())
        XCTAssertEqual(ctx.activity.current?.kind, .hello)
        XCTAssertTrue(ctx.arrivalWaiting)
        ctx.notchOpening(); ctx.notchClosed()   // only peeked
        XCTAssertTrue(ctx.arrivalWaiting, "a peek isn't seeing it")
        open(secondsAgo: 0)
        XCTAssertNotEqual(ctx.activity.current?.kind, .hello, "opening replaces the hello")
    }

    func testLeavingEarlyReplaysOnceThenItSettlesThenItGoes() {
        ctx.presentArrival(brief())
        open(secondsAgo: 1); ctx.notchClosed()
        XCTAssertEqual(settled, false); XCTAssertTrue(ctx.arrivalWaiting, "left early: plays again")
        open(secondsAgo: 1); ctx.notchClosed()
        XCTAssertEqual(settled, true, "never nags a third time"); XCTAssertFalse(ctx.arrivalWaiting)
        open(secondsAgo: 1); ctx.notchClosed()
        XCTAssertNil(ctx.expanded.card, "then the workspace is back")
    }

    func testWatchingItThroughSettlesIt() {
        ctx.presentArrival(brief())
        open(secondsAgo: WakeTimeline.seenAfter + 1); ctx.notchClosed()
        XCTAssertEqual(settled, true)
    }

    func testSettingsChangesKeepItAndClearingDropsIt() {
        ctx.presentArrival(brief())
        ctx.activity.dismiss()
        var c = DisplayConfig(); c.extras.morningCard = true; c.extras.chargingActivity = true
        ctx.applyConfig(c)
        XCTAssertTrue(ctx.arrivalWaiting, "changing settings doesn't lose it")
        ctx.resetCards()
        XCTAssertFalse(ctx.arrivalWaiting); XCTAssertNil(ctx.expanded.card)
    }
}
