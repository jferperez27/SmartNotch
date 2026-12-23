import XCTest
@testable import SmartNotch

final class TileLogicTests: XCTestCase {
    private var utc: Calendar { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "UTC")!; return c }
    private func at(_ h: Int, _ m: Int = 0, day: Int = 22) -> Date { utc.date(from: DateComponents(year: 2026, month: 12, day: day, hour: h, minute: m))! }
    private func event(_ id: String, _ from: Date, _ to: Date, allDay: Bool = false, declined: Bool = false) -> CalendarEvent {
        CalendarEvent(id: id, title: id, start: from, end: to, isAllDay: allDay, isDeclined: declined)
    }

    func testMemoryBlocksFillInOrderAndMatchWhatIsUsed() {
        let gb = UInt64(1) << 30
        let m = MemoryStats(total: 16 * gb, app: 6 * gb, wired: 2 * gb, compressed: gb)
        let b = TileLogic.memoryBlocks(m)
        XCTAssertEqual(b, Array(repeating: .app, count: 6) + [.wired, .wired, .compressed] + Array(repeating: .free, count: 7))
        XCTAssertEqual(TileLogic.memoryFree(m), 7 * gb)
        XCTAssertEqual(TileLogic.memoryBlocks(MemoryStats()), Array(repeating: .free, count: 16), "no reading yet")
    }

    func testTrafficLevels() {
        XCTAssertEqual([0, 999, 1000, 20_000, 200_000, 5e6, 5e7, 5e9].map(TileLogic.trafficLevel), [0, 0, 1, 2, 3, 4, 5, 5])
    }

    func testGemHasEveryTriangleOnceFromTheCenterOut() {
        for n in 1...3 { XCTAssertEqual(TileLogic.gem(n).count, 6 * n * n) }
        let gem = TileLogic.gem(3)
        let d = gem.map { t in hypot(t.points.map(\.x).reduce(0, +) / 3, t.points.map(\.y).reduce(0, +) / 3) }
        XCTAssertLessThan(d.first!, d.last!)
        XCTAssertEqual(d.first!, d.min()!, accuracy: 0.001)
        XCTAssertEqual(d.last!, d.max()!, accuracy: 0.001)
        XCTAssertTrue(gem.allSatisfy { $0.points.allSatisfy { hypot($0.x, $0.y) <= 1.0001 } })
    }

    func testSkyCrossesOnceADayAndOnceANight() {
        XCTAssertEqual(TileLogic.sky(at: at(5), calendar: utc).u, 0, accuracy: 0.001)
        XCTAssertEqual(TileLogic.sky(at: at(11, 30), calendar: utc).u, 0.5, accuracy: 0.001)
        XCTAssertFalse(TileLogic.sky(at: at(17, 59), calendar: utc).night)
        for h in [18, 23, 0, 4] {
            let s = TileLogic.sky(at: at(h), calendar: utc)
            XCTAssertTrue(s.night); XCTAssertTrue((0...1).contains(s.u), "\(h)h: \(s.u)")
        }
        XCTAssertGreaterThan(TileLogic.sky(at: at(1), calendar: utc).u, TileLogic.sky(at: at(23), calendar: utc).u)
    }

    func testAgendaSaysHowLongYouAreFree() {
        let a = TileLogic.agenda([event("lunch", at(12), at(13)), event("trip", at(0), at(23), allDay: true),
                                  event("no", at(10, 30), at(11), declined: true)], now: at(10), calendar: utc)
        XCTAssertEqual(a.headline, "Free for 2h 0m")
        XCTAssertEqual(a.next?.id, "lunch"); XCTAssertNil(a.current)
        XCTAssertEqual(a.blocks.count, 1)
        XCTAssertEqual(a.blocks[0].from, 2.0 / 6, accuracy: 0.001)
    }

    func testBackToBackEventsAreOneBusyStretch() {
        let a = TileLogic.agenda([event("a", at(9), at(10, 30)), event("b", at(10, 30), at(11)), event("c", at(12), at(13))], now: at(10), calendar: utc)
        XCTAssertEqual(a.headline, "Busy for 1h 0m")
        XCTAssertEqual(a.current?.id, "a"); XCTAssertEqual(a.next?.id, "b")
        XCTAssertEqual(a.blocks.first?.from, 0)
    }

    func testAnEventTomorrowDoesNotCountAsToday() {
        let a = TileLogic.agenda([event("standup", at(9, day: 23), at(10, day: 23))], now: at(14), calendar: utc)
        XCTAssertEqual(a.headline, "Nothing else today"); XCTAssertTrue(a.blocks.isEmpty)
        XCTAssertEqual(a.next?.id, "standup", "still named, with its day")
    }

    func testPullingTheTape() {
        XCTAssertEqual(TileLogic.wound(from: 0, by: -10 * TileLogic.tapePitch), 10)
        XCTAssertEqual(TileLogic.wound(from: 5, by: 100 * TileLogic.tapePitch), 0, "can't go below zero")
        XCTAssertEqual(TileLogic.wound(from: 0, by: -10_000), TileLogic.tapeMax)
    }

    func testPriceScaleAlwaysIncludesTheClose() {
        let s = TileLogic.priceScale([110, 120], close: 100)
        XCTAssertEqual(s.close, 0); XCTAssertEqual(s.prices, [0.5, 1])
        XCTAssertEqual(TileLogic.priceScale([5, 5], close: 5).prices, [0.5, 0.5])
    }

    func testWords() {
        XCTAssertEqual(TileLogic.withoutPeriod("5:09 PM"), "5:09")
        XCTAssertEqual(TileLogic.withoutPeriod("17:09"), "17:09")
        var b = BatteryStats(percent: 50, isCharging: false, isPluggedIn: false, minutesRemaining: 90)
        XCTAssertEqual(TileLogic.batteryWord(b), "1h 30m left")
        b.isCharging = true; XCTAssertEqual(TileLogic.batteryWord(b), "Full in 1h 30m")
        b.minutesRemaining = nil; XCTAssertEqual(TileLogic.batteryWord(b), "Charging")
        b.isCharging = false; b.isPluggedIn = true; XCTAssertEqual(TileLogic.batteryWord(b), "Plugged in")
    }

    @MainActor func testATileOpensItsFullPageNotTheOneItIsOn() {
        let m = ExpandedModel()
        m.setPages([WorkspacePage(id: "home", title: "", symbol: "", items: [WorkspaceItem(id: "a", widget: .agents, size: .large)]),
                    WorkspacePage(id: "agents", title: "", symbol: "", items: [WorkspaceItem(id: "b", widget: .agents, size: .full)])])
        XCTAssertTrue(m.openFull(.agents)); XCTAssertEqual(m.currentPage?.id, "agents")
        XCTAssertFalse(m.openFull(.calendar)); XCTAssertEqual(m.currentPage?.id, "agents", "nothing to open: stay")
    }
}
