import XCTest
@testable import SmartNotch

final class ChartQuoteParserTests: XCTestCase {
    // Trimmed from a real MGC=F response.
    private let fixture = #"""
    {"chart":{"result":[{"meta":{"symbol":"MGC=F","currency":"USD","regularMarketPrice":4195.3,
      "chartPreviousClose":4170.1,"instrumentType":"FUTURE","shortName":"Micro Gold Futures,Dec-2026"},
      "indicators":{"quote":[{"close":[4190.0,null,4194.0,4196.9,4195.3]}]}}],"error":null}}
    """#

    func testParsesFuturesQuote() throws {
        let r = try XCTUnwrap(ChartQuoteParser.parse(Data(fixture.utf8), requestedSymbol: "MGC=F"))
        XCTAssertEqual(r.quote.symbol, "MGC=F")
        XCTAssertEqual(r.quote.price, 4195.3, accuracy: 1e-9)
        XCTAssertEqual(r.quote.previousClose, 4170.1, accuracy: 1e-9)
        XCTAssertEqual(r.quote.change, 25.2, accuracy: 1e-6)
        XCTAssertTrue(r.quote.isFuture)
        XCTAssertEqual(r.quote.name, "Micro Gold Futures,Dec-2026")
        XCTAssertEqual(r.closes, [4190.0, 4194.0, 4196.9, 4195.3], "nulls dropped")
    }

    func testEquityAndMissingPreviousClose() throws {
        let json = #"{"chart":{"result":[{"meta":{"symbol":"AAPL","regularMarketPrice":200,"instrumentType":"EQUITY"}}]}}"#
        let r = try XCTUnwrap(ChartQuoteParser.parse(Data(json.utf8), requestedSymbol: "AAPL"))
        XCTAssertFalse(r.quote.isFuture)
        XCTAssertEqual(r.quote.previousClose, 200, "falls back to price when no previous close")
        XCTAssertTrue(r.closes.isEmpty)
    }

    func testRejectsErrorsAndGarbage() {
        XCTAssertNil(ChartQuoteParser.parse(Data(#"{"chart":{"result":null,"error":{"code":"Not Found"}}}"#.utf8), requestedSymbol: "X"))
        XCTAssertNil(ChartQuoteParser.parse(Data("<html>".utf8), requestedSymbol: "X"))
    }

    func testDisplaySymbol() {
        XCTAssertEqual(Quote.displaySymbol("MGC=F"), "MGC")
        XCTAssertEqual(Quote.displaySymbol("^GSPC"), "GSPC")
        XCTAssertEqual(Quote.displaySymbol("aapl"), "AAPL")
    }
}

final class FuturesSessionTests: XCTestCase {
    private func et(_ y: Int, _ m: Int, _ d: Int, _ h: Int, _ min: Int = 0) -> Date {
        var c = Calendar(identifier: .gregorian); c.timeZone = MarketSession.timeZone
        return c.date(from: DateComponents(year: y, month: m, day: d, hour: h, minute: min))!
    }

    // 2026-10-12 is a Monday.
    func testOpenDuringTheWeekIncludingNights() {
        XCTAssertTrue(FuturesSession.isOpen(at: et(2026, 10, 13, 3)), "3am Tuesday: Globex is open overnight")
        XCTAssertTrue(FuturesSession.isOpen(at: et(2026, 10, 13, 12)))
        XCTAssertTrue(FuturesSession.isOpen(at: et(2026, 10, 13, 22)))
    }

    func testDailyMaintenanceHalt() {
        XCTAssertFalse(FuturesSession.isOpen(at: et(2026, 10, 13, 17, 30)))
        guard case .closed(let opensIn) = FuturesSession.state(at: et(2026, 10, 13, 17, 30)) else { return XCTFail() }
        XCTAssertEqual(opensIn, 30 * 60, accuracy: 1, "reopens at 18:00")
    }

    func testWeekend() {
        XCTAssertFalse(FuturesSession.isOpen(at: et(2026, 10, 16, 17, 30)), "Friday after 5pm")
        XCTAssertFalse(FuturesSession.isOpen(at: et(2026, 10, 17, 12)), "Saturday")
        XCTAssertFalse(FuturesSession.isOpen(at: et(2026, 10, 18, 17)), "Sunday before 6pm")
        XCTAssertTrue(FuturesSession.isOpen(at: et(2026, 10, 18, 18, 5)), "Sunday open")
        guard case .closed(let opensIn) = FuturesSession.state(at: et(2026, 10, 17, 12)) else { return XCTFail() }
        XCTAssertEqual(opensIn, 30 * 3600, accuracy: 1, "Saturday noon → Sunday 18:00")
    }

    func testClosesAtDailyHalt() {
        guard case .open(let closesIn) = FuturesSession.state(at: et(2026, 10, 13, 16, 0)) else { return XCTFail() }
        XCTAssertEqual(closesIn, 3600, accuracy: 1)
    }
}

@MainActor
final class MarketWiringTests: XCTestCase {
    private func cfg(market: Bool = true) -> DisplayConfig {
        var c = DisplayConfig()
        c.rules.wingsOnlyWhilePlaying = false
        c.extras.market = market
        return c
    }

    func testRotationAloneStartsTheMarket() {
        var c = cfg()
        c.slots.leftWing = .cpu; c.slots.rightWing = .rotating
        c.behavior.rotationItems = [.memory, .market]
        let p = WingPlanner.plan(config: c, state: RuntimeState())
        XCTAssertTrue(AppContext.marketNeeded(c, p), "market in a live rotation needs quotes")
        c.behavior.rotationItems = [.memory]
        XCTAssertFalse(AppContext.marketNeeded(c, WingPlanner.plan(config: c, state: RuntimeState())))
    }

    func testFeatureOffNeverFetches() {
        var c = cfg(market: false)
        c.slots.rightWing = .market
        XCTAssertFalse(AppContext.marketNeeded(c, WingPlanner.plan(config: c, state: RuntimeState())))
    }

    func testMarketIsOfferedInRotation() {
        XCTAssertTrue(RotationItemsEditor.candidates.contains(.market))
    }

    func testChangingSymbolRestartsProvider() {
        let mock = MockQuoteProvider(); mock.autoRun = false
        let svc = MarketService(provider: mock)
        svc.setEnabled(true)
        XCTAssertEqual(svc.quote?.symbol, "MGC=F")
        svc.configure(symbol: "gc=f")
        XCTAssertEqual(svc.symbol, "GC=F")
        XCTAssertEqual(svc.quote?.symbol, "GC=F", "restarted on the new symbol")
    }

    func testSymbolRoundTrips() throws {
        var c = DisplayConfig()
        XCTAssertEqual(c.extras.marketSymbol, "MGC=F")
        c.extras.marketSymbol = "SI=F"
        XCTAssertEqual(try ConfigMigrator.decode(try ConfigMigrator.encode(c)).extras.marketSymbol, "SI=F")
    }
}
