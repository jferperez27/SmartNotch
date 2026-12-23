import XCTest
import Combine
@testable import SmartNotch

@MainActor
final class TimerServiceTests: XCTestCase {
    private var clock = Date(timeIntervalSince1970: 1_000_000)
    private func make() -> TimerService {
        let t = TimerService()
        t.now = { [unowned self] in clock }
        return t
    }

    func testCountdownRemainingAndProgress() {
        let t = make()
        t.startCountdown(100)
        clock.addTimeInterval(25)
        XCTAssertEqual(t.remaining(at: clock), 75, accuracy: 0.001)
        XCTAssertEqual(t.progress(at: clock), 0.25, accuracy: 0.001)
        XCTAssertTrue(t.isRunning)
    }

    func testPauseFreezesAndResumeContinues() {
        let t = make()
        t.startCountdown(100)
        clock.addTimeInterval(40)
        t.pause()
        clock.addTimeInterval(500)
        XCTAssertEqual(t.remaining(at: clock), 60, accuracy: 0.001, "time passing while paused doesn't count")
        XCTAssertFalse(t.isRunning)
        t.resume()
        clock.addTimeInterval(10)
        XCTAssertEqual(t.remaining(at: clock), 50, accuracy: 0.001)
    }

    func testCountdownFinishesOnceAndGoesIdle() {
        let t = make()
        var finished: [(TimerService.Stage, TimerService.Mode)] = []
        t.onFinish = { finished.append(($0, $1)) }
        t.startCountdown(10)
        clock.addTimeInterval(5); t.checkFinish()
        XCTAssertTrue(finished.isEmpty, "not yet")
        clock.addTimeInterval(6); t.checkFinish(); t.checkFinish()
        XCTAssertEqual(finished.count, 1)
        XCTAssertEqual(t.state.phase, .idle)
        XCTAssertFalse(t.isActive)
    }

    func testPomodoroCyclesFocusBreakAndLongBreakAfterFour() {
        let t = make()
        var stages: [TimerService.Stage] = []
        t.onFinish = { s, _ in stages.append(s) }
        t.startPomodoro()
        XCTAssertEqual(t.state.stage, .focus)
        XCTAssertEqual(t.state.total, 25 * 60)
        for round in 1...4 {
            clock.addTimeInterval(t.state.total + 1); t.checkFinish()                 // focus ends
            XCTAssertEqual(t.state.stage, round == 4 ? .longBreak : .shortBreak)
            XCTAssertEqual(t.state.total, round == 4 ? 15 * 60 : 5 * 60)
            clock.addTimeInterval(t.state.total + 1); t.checkFinish()                 // break ends
            XCTAssertEqual(t.state.stage, .focus)
        }
        XCTAssertEqual(t.state.completedFocusSessions, 4)
        XCTAssertEqual(stages.count, 8)
        XCTAssertTrue(t.isRunning, "pomodoro keeps going until reset")
    }

    func testPomodoroChainsFromRealEndSoDriftDoesNotAccumulate() {
        let t = make()
        t.startPomodoro()
        let firstEnd = t.state.endDate!
        clock.addTimeInterval(25 * 60 + 7)      // checked 7s late
        t.checkFinish()
        XCTAssertEqual(t.state.endDate, firstEnd.addingTimeInterval(5 * 60))
    }

    func testResetAndInvalidDuration() {
        let t = make()
        t.startCountdown(0)
        XCTAssertFalse(t.isActive)
        t.startCountdown(60); t.reset()
        XCTAssertEqual(t.state, TimerService.State())
        XCTAssertEqual(t.remaining(at: clock), 0)
    }
}

@MainActor
final class ActivityCenterTests: XCTestCase {
    func testSourceOnlyRunsWhileItsKindIsEnabled() {
        let center = ActivityCenter()
        let charging = MockActivitySource(), bt = MockActivitySource()
        center.register(.charging, source: charging)
        center.register(.bluetooth, source: bt)
        XCTAssertFalse(charging.isRunning, "registered but not enabled: nothing runs")
        center.setEnabled([.charging])
        XCTAssertTrue(charging.isRunning); XCTAssertFalse(bt.isRunning)
        center.setEnabled([.bluetooth])
        XCTAssertFalse(charging.isRunning); XCTAssertTrue(bt.isRunning)
        center.setEnabled([])
        XCTAssertFalse(bt.isRunning)
    }

    func testEventsPresentOnlyWhenEnabledAndReplaceEachOther() {
        let center = ActivityCenter()
        let src = MockActivitySource()
        center.register(.charging, source: src)
        center.setEnabled([.charging])
        src.emit(.charging(percent: 40))
        XCTAssertEqual(center.current, .charging(percent: 40))
        center.present(.bluetooth(name: "X", batteryPercent: nil))
        XCTAssertEqual(center.current, .charging(percent: 40), "disabled kind is refused")
        center.dismiss()
        XCTAssertNil(center.current)
    }

    func testTimerDoneAlwaysAllowedAndDisablingDismissesActivity() {
        let center = ActivityCenter()
        center.present(.timerDone(title: "Timer"))
        XCTAssertNotNil(center.current)
        center.dismiss()
        center.register(.focus, source: MockActivitySource())
        center.setEnabled([.focus])
        center.present(.focus(isOn: true, name: nil))
        center.setEnabled([])
        XCTAssertNil(center.current)
    }

    func testChangeCallbackAndAutoDismiss() async {
        let center = ActivityCenter()
        var states: [Bool] = []
        center.onChange = { states.append($0 != nil) }
        center.register(.charging, source: MockActivitySource())
        center.setEnabled([.charging])
        center.present(.charging(percent: 10))
        XCTAssertEqual(states, [true])
        center.dismiss()
        XCTAssertEqual(states, [true, false])
    }

    func testDurations() {
        XCTAssertEqual(TransientActivity.charging(percent: 1).duration, 2.2, accuracy: 0.01)
        XCTAssertGreaterThan(TransientActivity.bluetooth(name: "", batteryPercent: nil).duration, 3)
    }

    func testBluetoothBatteryPicksLowestPod() {
        XCTAssertEqual(BluetoothBattery.percent(from: ["BatteryPercentLeft": 80, "BatteryPercentRight": 55, "BatteryPercentCase": 20]), 55)
        XCTAssertEqual(BluetoothBattery.percent(from: ["BatteryPercentSingle": 64]), 64)
        XCTAssertNil(BluetoothBattery.percent(from: [:]))
        XCTAssertNil(BluetoothBattery.percent(from: ["BatteryPercent": 0]))
    }
}

final class MeetingLinkTests: XCTestCase {
    func testFindsLinksInNotesURLAndLocation() {
        XCTAssertEqual(MeetingLinkExtractor.link(from: [nil, "Join: https://acme.zoom.us/j/123?pwd=abc thanks", nil])?.host, "acme.zoom.us")
        XCTAssertEqual(MeetingLinkExtractor.link(from: ["https://meet.google.com/abc-defg-hij", nil, nil])?.host, "meet.google.com")
        XCTAssertEqual(MeetingLinkExtractor.link(from: [nil, nil, "https://teams.microsoft.com/l/meetup-join/xyz"])?.host, "teams.microsoft.com")
    }

    func testIgnoresOrdinaryLinksAndEmptyFields() {
        XCTAssertNil(MeetingLinkExtractor.link(from: ["https://example.com/agenda", "see https://docs.google.com/document/d/1", ""]))
        XCTAssertNil(MeetingLinkExtractor.link(from: [nil, nil, nil]))
        XCTAssertNil(MeetingLinkExtractor.link(from: ["no links at all"]))
        // Naming a meeting service somewhere in the link isn't the same as going there.
        XCTAssertNil(MeetingLinkExtractor.link(from: ["https://evil.example/join?next=https://zoom.us/j/1"]))
        XCTAssertNil(MeetingLinkExtractor.link(from: ["https://zoom.us.evil.example/j/1", "https://notzoom.us/j/1", "https://zoom.us@evil.example/j/1"]))
    }

    func testMeetingLinksWrappedByMailFiltersStillCount() {
        let safe = "https://nam02.safelinks.protection.outlook.com/?url=https%3A%2F%2Fteams.microsoft.com%2Fl%2Fmeetup-join%2Fx&data=05"
        XCTAssertNotNil(MeetingLinkExtractor.link(from: [safe]))
        XCTAssertNotNil(MeetingLinkExtractor.link(from: ["https://www.google.com/url?q=https%3A%2F%2Facme.zoom.us%2Fj%2F1"]))
        XCTAssertNil(MeetingLinkExtractor.link(from: ["https://nam02.safelinks.protection.outlook.com/?url=https%3A%2F%2Fevil.example%2Fzoom.us"]))
        XCTAssertNotNil(MeetingLinkExtractor.link(from: ["https://app.slack.com/huddle/T1/C1"]))
        XCTAssertNil(MeetingLinkExtractor.link(from: ["https://acme.slack.com/archives/C1"]))
    }

    func testFirstMatchingFieldWins() {
        let url = MeetingLinkExtractor.link(from: ["https://meet.google.com/aaa-bbbb-ccc", "https://zoom.us/j/1"])
        XCTAssertEqual(url?.host, "meet.google.com")
    }

    func testRejectsNonWebSchemes() {
        XCTAssertNil(MeetingLinkExtractor.link(from: ["zoommtg://zoom.us/join?confno=123"]))
    }
}

final class CalendarLogicTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 2_000_000)
    private func event(_ id: String, startsIn s: TimeInterval, allDay: Bool = false) -> CalendarEvent {
        CalendarEvent(id: id, title: id, start: now.addingTimeInterval(s), end: now.addingTimeInterval(s + 1800), isAllDay: allDay)
    }

    func testImminentWindowBoundaries() {
        XCTAssertNil(CalendarLogic.imminent([event("far", startsIn: 16 * 60)], now: now))
        XCTAssertEqual(CalendarLogic.imminent([event("edge", startsIn: 15 * 60)], now: now)?.id, "edge")
        XCTAssertEqual(CalendarLogic.imminent([event("started", startsIn: -4 * 60)], now: now)?.id, "started")
        XCTAssertNil(CalendarLogic.imminent([event("stale", startsIn: -5 * 60 - 1)], now: now))
    }

    func testPicksEarliestAndSkipsAllDay() {
        let events = [event("later", startsIn: 600), event("allday", startsIn: 60, allDay: true), event("sooner", startsIn: 300)]
        XCTAssertEqual(CalendarLogic.imminent(events, now: now)?.id, "sooner")
    }

    func testNextBoundaryIsTheEarliestFutureTransition() {
        let e = [event("a", startsIn: 40 * 60)]
        XCTAssertEqual(CalendarLogic.nextBoundary(e, now: now), now.addingTimeInterval(25 * 60))
        XCTAssertEqual(CalendarLogic.nextBoundary(e, now: now.addingTimeInterval(30 * 60)), now.addingTimeInterval(45 * 60))
        XCTAssertNil(CalendarLogic.nextBoundary(e, now: now.addingTimeInterval(3600)))
    }

    func testCountdownText() {
        XCTAssertEqual(CalendarLogic.countdownText(until: now.addingTimeInterval(90), now: now), "in 2 min")
        XCTAssertEqual(CalendarLogic.countdownText(until: now.addingTimeInterval(30), now: now), "in 30s")
        XCTAssertEqual(CalendarLogic.countdownText(until: now.addingTimeInterval(-3), now: now), "now")
    }
}

@MainActor
final class CalendarServiceTests: XCTestCase {
    func testDisabledServiceNeverStartsProvider() {
        let mock = MockCalendarProvider()
        let svc = CalendarService(provider: mock)
        XCTAssertFalse(mock.isRunning)
        svc.setEnabled(true); XCTAssertTrue(mock.isRunning)
        svc.setEnabled(false); XCTAssertFalse(mock.isRunning)
    }

    func testImminentEventDetectedAndAnnouncedOnce() {
        let mock = MockCalendarProvider()
        let svc = CalendarService(provider: mock)
        var announced: [String] = []
        svc.onEventBecameImminent = { announced.append($0.title) }
        svc.setEnabled(true)
        mock.addEvent(inMinutes: 60, title: "Later")
        XCTAssertNil(svc.imminent)
        mock.addEvent(inMinutes: 10, title: "Standup")
        XCTAssertEqual(svc.imminent?.title, "Standup")
        XCTAssertNotNil(svc.imminent?.joinURL)
        mock.addEvent(inMinutes: 30, title: "Other")           // refresh again; same imminent event
        XCTAssertEqual(announced, ["Standup"])
    }

    func testDisablingClearsState() {
        let mock = MockCalendarProvider()
        let svc = CalendarService(provider: mock)
        svc.setEnabled(true)
        mock.addEvent(inMinutes: 5)
        svc.setEnabled(false)
        XCTAssertNil(svc.imminent)
        XCTAssertTrue(svc.events.isEmpty)
    }
}

final class MarketSessionTests: XCTestCase {
    private func ny(_ y: Int, _ m: Int, _ d: Int, _ h: Int, _ min: Int) -> Date {
        var c = Calendar(identifier: .gregorian); c.timeZone = MarketSession.timeZone
        return c.date(from: DateComponents(year: y, month: m, day: d, hour: h, minute: min))!
    }

    func testOpenDuringSession() {
        // Thursday 2026-10-01 10:30 NY
        guard case .open(let closesIn) = MarketSession.state(at: ny(2026, 10, 1, 10, 30)) else { return XCTFail() }
        XCTAssertEqual(closesIn, 5.5 * 3600, accuracy: 1)
    }

    func testBeforeOpenCountsDownToTodaysOpen() {
        guard case .closed(let opensIn) = MarketSession.state(at: ny(2026, 10, 1, 8, 0)) else { return XCTFail() }
        XCTAssertEqual(opensIn, 1.5 * 3600, accuracy: 1)
    }

    func testAfterCloseGoesToNextMorning() {
        guard case .closed(let opensIn) = MarketSession.state(at: ny(2026, 10, 1, 17, 0)) else { return XCTFail() }
        XCTAssertEqual(opensIn, 16.5 * 3600, accuracy: 1)
    }

    func testFridayEveningSkipsTheWeekend() {
        // Friday 2026-10-02 16:30 → Monday 2026-10-05 09:30
        guard case .closed(let opensIn) = MarketSession.state(at: ny(2026, 10, 2, 16, 30)) else { return XCTFail() }
        XCTAssertEqual(opensIn, ny(2026, 10, 5, 9, 30).timeIntervalSince(ny(2026, 10, 2, 16, 30)), accuracy: 1)
    }

    func testSaturdayIsClosed() {
        if case .open = MarketSession.state(at: ny(2026, 10, 3, 11, 0)) { XCTFail("Saturday is closed") }
    }

    func testCountdownText() {
        XCTAssertEqual(MarketSession.countdownText(45 * 60), "45m")
        XCTAssertEqual(MarketSession.countdownText(3 * 3600 + 12 * 60), "3h 12m")
        XCTAssertEqual(MarketSession.countdownText(50 * 3600), "2d 2h")
    }

    @MainActor func testMockProviderOnlyRunsWhenEnabled() {
        let q = MockQuoteProvider(); q.autoRun = false
        let svc = MarketService(provider: q)
        XCTAssertFalse(q.isRunning)
        svc.setEnabled(true)
        XCTAssertTrue(q.isRunning)
        XCTAssertEqual(svc.quote?.symbol, "MGC=F", "defaults to Micro Gold futures")
        q.tick(); q.tick()
        XCTAssertGreaterThanOrEqual(svc.history.count, 2)
        svc.setEnabled(false)
        XCTAssertFalse(q.isRunning)
        XCTAssertNil(svc.quote)
    }

    func testQuoteMath() {
        let q = Quote(symbol: "X", price: 110, previousClose: 100)
        XCTAssertEqual(q.change, 10); XCTAssertEqual(q.changePercent, 10, accuracy: 1e-9)
        XCTAssertEqual(Quote(symbol: "X", price: 1, previousClose: 0).changePercent, 0)
    }
}

@MainActor
final class ShelfStoreTests: XCTestCase {
    private var root: URL!
    private var source: URL!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("sn-shelf-\(UUID().uuidString)")
        source = root.appendingPathComponent("src")
        try FileManager.default.createDirectory(at: source, withIntermediateDirectories: true)
    }
    override func tearDown() { try? FileManager.default.removeItem(at: root) }

    private func makeFile(_ name: String, _ text: String = "data") throws -> URL {
        let u = source.appendingPathComponent(name)
        try text.write(to: u, atomically: true, encoding: .utf8)
        return u
    }

    func testAddCopiesFilesSoOriginalCanMove() throws {
        let store = ShelfStore(directory: root.appendingPathComponent("shelf"))
        let f = try makeFile("report.pdf", "hello")
        store.add([f])
        XCTAssertEqual(store.items.map(\.name), ["report.pdf"])
        try FileManager.default.removeItem(at: f)
        XCTAssertEqual(try String(contentsOf: store.url(for: store.items[0])), "hello", "shelf holds its own copy")
    }

    func testPersistsAcrossRelaunch() throws {
        let dir = root.appendingPathComponent("shelf")
        let a = ShelfStore(directory: dir)
        a.add([try makeFile("a.txt"), try makeFile("b.txt")])
        let b = ShelfStore(directory: dir)
        XCTAssertEqual(b.items.map(\.name), ["a.txt", "b.txt"])
    }

    func testMissingFilesArePrunedOnLoad() throws {
        let dir = root.appendingPathComponent("shelf")
        let a = ShelfStore(directory: dir)
        a.add([try makeFile("gone.txt"), try makeFile("kept.txt")])
        try FileManager.default.removeItem(at: a.url(for: a.items[0]).deletingLastPathComponent())
        XCTAssertEqual(ShelfStore(directory: dir).items.map(\.name), ["kept.txt"])
    }

    func testRemoveAndClearDeleteFromDisk() throws {
        let store = ShelfStore(directory: root.appendingPathComponent("shelf"))
        store.add([try makeFile("1.txt"), try makeFile("2.txt")])
        let first = store.items[0]
        let firstURL = store.url(for: first)
        store.remove(first)
        XCTAssertFalse(FileManager.default.fileExists(atPath: firstURL.path))
        XCTAssertEqual(store.items.count, 1)
        store.clear()
        XCTAssertTrue(store.items.isEmpty)
    }

    func testSameNameFilesDontCollide() throws {
        let store = ShelfStore(directory: root.appendingPathComponent("shelf"))
        let one = try makeFile("same.txt", "one")
        let other = root.appendingPathComponent("other"); try FileManager.default.createDirectory(at: other, withIntermediateDirectories: true)
        let two = other.appendingPathComponent("same.txt"); try "two".write(to: two, atomically: true, encoding: .utf8)
        store.add([one, two])
        XCTAssertEqual(try store.urls.map { try String(contentsOf: $0) }, ["one", "two"])
    }

    func testUnreadableSourceIsSkippedNotFatal() {
        let store = ShelfStore(directory: root.appendingPathComponent("shelf"))
        store.add([root.appendingPathComponent("does-not-exist.txt")])
        XCTAssertTrue(store.items.isEmpty)
    }
}

@MainActor
final class ExtrasPlannerTests: XCTestCase {
    func testRunningTimerClaimsRightWingEvenUnderMediaOnlyRule() {
        let c = DisplayConfig().applying(preset: .ambient)       // wingsOnlyWhilePlaying, nothing playing
        XCTAssertFalse(WingPlanner.plan(config: c, state: RuntimeState()).isLive)
        let p = WingPlanner.plan(config: c, state: RuntimeState(timerRunning: true))
        XCTAssertEqual(p.right, .timer)
        XCTAssertTrue(p.rightLive)
        XCTAssertFalse(p.leftLive)
    }

    func testTimerWingNotDuplicatedWhenAlreadyAssigned() {
        var c = DisplayConfig(); c.slots.leftWing = .timer
        let p = WingPlanner.plan(config: c, state: RuntimeState(timerRunning: true))
        XCTAssertEqual(p.left, .timer)
        XCTAssertNotEqual(p.right, .timer)
    }

    func testDisabledFeaturesNeverGoLive() {
        var c = DisplayConfig(); c.rules.wingsOnlyWhilePlaying = false
        c.slots.leftWing = .timer; c.slots.rightWing = .nextEvent
        c.extras.timer = false; c.extras.calendar = false
        let p = WingPlanner.plan(config: c, state: RuntimeState(timerRunning: true, eventImminent: true))
        XCTAssertFalse(p.isLive)
        c.slots.rightWing = .market
        XCTAssertFalse(WingPlanner.plan(config: c, state: RuntimeState()).rightLive, "market is off by default")
        c.extras.market = true
        XCTAssertTrue(WingPlanner.plan(config: c, state: RuntimeState()).rightLive)
    }

    func testActivityOverridesWingWidthsAndIsLive() {
        let c = DisplayConfig().applying(preset: .minimal)
        let a = TransientActivity.bluetooth(name: "AirPods", batteryPercent: 80)
        let p = WingPlanner.plan(config: c, state: RuntimeState(activity: a))
        XCTAssertTrue(p.isLive)
        XCTAssertEqual(p.leftWidth, a.wingWidths.left)
        XCTAssertEqual(p.rightWidth, a.wingWidths.right)
    }

    func testEventWingRequiresImminentEvent() {
        var c = DisplayConfig(); c.slots.leftWing = .nextEvent; c.extras.calendar = true
        XCTAssertFalse(WingPlanner.plan(config: c, state: RuntimeState()).leftLive)
        XCTAssertTrue(WingPlanner.plan(config: c, state: RuntimeState(eventImminent: true)).leftLive)
    }

    func testPermissionGatedExtrasAreOptIn() {
        let e = DisplayConfig().extras
        XCTAssertFalse(e.calendar); XCTAssertFalse(e.bluetoothActivity); XCTAssertFalse(e.focusActivity)
        XCTAssertTrue(e.shelf); XCTAssertTrue(e.timer); XCTAssertTrue(e.chargingActivity)
        XCTAssertFalse(e.market)
    }

    func testDefaultTabsCoverEveryFeatureAndAreFilteredByToggles() {
        var c = DisplayConfig()
        XCTAssertEqual(visiblePageIDs(c), ["home", "nowPlaying", "stats", "agents", "shelf", "timer"], "calendar is off by default")
        c.extras.shelf = false; c.extras.timer = false; c.extras.calendar = true
        XCTAssertEqual(visiblePageIDs(c), ["home", "nowPlaying", "stats", "agents", "calendar"])
    }
}

@MainActor
final class ExtrasCostNothingWhenOffTests: XCTestCase {
    private var dir: URL!
    override func setUpWithError() throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("sn-extras-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }
    override func tearDown() { try? FileManager.default.removeItem(at: dir) }

    private struct Rig {
        let ctx: AppContext
        let cal: MockCalendarProvider, quotes: MockQuoteProvider
        let charging: MockActivitySource, bt: MockActivitySource, focus: MockActivitySource
    }

    private func rig() -> Rig {
        let cal = MockCalendarProvider(), quotes = MockQuoteProvider(); quotes.autoRun = false
        let ch = MockActivitySource(), bt = MockActivitySource(), fo = MockActivitySource()
        let stats = MockStatsProvider(); stats.autoRun = false
        let ctx = AppContext(configURL: dir.appendingPathComponent("c.json"), mediaProvider: MockMediaProvider(),
                             statsProvider: stats, sharingDetector: MockSharingDetector(),
                             calendarProvider: cal, quoteProvider: quotes, shelfDirectory: dir.appendingPathComponent("shelf"),
                             activitySources: [.charging: ch, .bluetooth: bt, .focus: fo])
        return Rig(ctx: ctx, cal: cal, quotes: quotes, charging: ch, bt: bt, focus: fo)
    }

    private func allOff() -> DisplayConfig {
        var c = DisplayConfig()
        c.extras = DisplayConfig.Extras()
        c.extras.shelf = false; c.extras.calendar = false; c.extras.timer = false
        c.extras.chargingActivity = false; c.extras.bluetoothActivity = false; c.extras.focusActivity = false; c.extras.market = false
        c.extras.agents = false
        return c
    }

    func testEverythingOffMeansNothingRuns() {
        let r = rig()
        r.ctx.applyConfig(allOff())
        XCTAssertFalse(r.cal.isRunning)
        XCTAssertFalse(r.quotes.isRunning)
        XCTAssertFalse(r.charging.isRunning); XCTAssertFalse(r.bt.isRunning); XCTAssertFalse(r.focus.isRunning)
        XCTAssertNil(r.ctx.shelf, "no shelf store, no disk access")
        XCTAssertFalse(FileManager.default.fileExists(atPath: dir.appendingPathComponent("shelf").path))
        XCTAssertEqual(visiblePageIDs(allOff()), ["home", "nowPlaying", "stats"])
    }

    func testEachExtraStartsWithItsToggleAndStopsWhenSwitchedOff() {
        let r = rig()
        var c = allOff()
        r.ctx.applyConfig(c)

        c.extras.calendar = true; r.ctx.applyConfig(c); XCTAssertTrue(r.cal.isRunning)
        c.extras.calendar = false; r.ctx.applyConfig(c); XCTAssertFalse(r.cal.isRunning)

        c.extras.chargingActivity = true; r.ctx.applyConfig(c); XCTAssertTrue(r.charging.isRunning); XCTAssertFalse(r.bt.isRunning)
        c.extras.chargingActivity = false; r.ctx.applyConfig(c); XCTAssertFalse(r.charging.isRunning)

        c.extras.bluetoothActivity = true; c.extras.focusActivity = true; r.ctx.applyConfig(c)
        XCTAssertTrue(r.bt.isRunning); XCTAssertTrue(r.focus.isRunning)
        c.extras.bluetoothActivity = false; c.extras.focusActivity = false; r.ctx.applyConfig(c)
        XCTAssertFalse(r.bt.isRunning); XCTAssertFalse(r.focus.isRunning)

        c.extras.shelf = true; r.ctx.applyConfig(c); XCTAssertNotNil(r.ctx.shelf)
        c.extras.shelf = false; r.ctx.applyConfig(c); XCTAssertNil(r.ctx.shelf)
    }

    func testMarketRunsOnlyWhenEnabledAndPlacedInASlot() {
        let r = rig()
        var c = allOff()
        c.extras.market = true
        r.ctx.applyConfig(c)
        XCTAssertFalse(r.quotes.isRunning, "enabled but no slot uses it")
        c.slots.rightWing = .market
        r.ctx.applyConfig(c)
        XCTAssertTrue(r.quotes.isRunning)
        c.extras.market = false
        r.ctx.applyConfig(c)
        XCTAssertFalse(r.quotes.isRunning)
    }

    func testDisablingTimerStopsARunningTimer() {
        let r = rig()
        var c = allOff(); c.extras.timer = true
        r.ctx.applyConfig(c)
        r.ctx.timer.startCountdown(60)
        XCTAssertTrue(r.ctx.timer.isActive)
        c.extras.timer = false
        r.ctx.applyConfig(c)
        XCTAssertFalse(r.ctx.timer.isActive)
    }

    func testShelfItemsSurviveToggleOffAndOn() throws {
        let r = rig()
        var c = allOff(); c.extras.shelf = true
        r.ctx.applyConfig(c)
        let f = dir.appendingPathComponent("keep.txt"); try "x".write(to: f, atomically: true, encoding: .utf8)
        r.ctx.shelf?.add([f])
        c.extras.shelf = false; r.ctx.applyConfig(c)
        c.extras.shelf = true; r.ctx.applyConfig(c)
        XCTAssertEqual(r.ctx.shelf?.items.map(\.name), ["keep.txt"], "the shelf persists on disk across toggles")
    }
}
