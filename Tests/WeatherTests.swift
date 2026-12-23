import XCTest
@testable import SmartNotch

final class WeatherRequestTests: XCTestCase {
    func testCoordinatesAreRoundedBeforeAnyRequest() {
        let c = Coordinate(latitude: 41.823_456, longitude: -71.412_987)
        XCTAssertEqual(c.latitude, 41.82); XCTAssertEqual(c.longitude, -71.41)
        let nws = NWSAlertSource.url(for: c).absoluteString
        XCTAssertEqual(nws, "https://api.weather.gov/alerts/active?point=41.82,-71.41")
        let om = OpenMeteoForecastProvider.url(for: c, unit: .fahrenheit).absoluteString
        XCTAssertTrue(om.contains("latitude=41.82&longitude=-71.41"), om)
        XCTAssertFalse(om.contains("41.823"))
        XCTAssertTrue(om.contains("minutely_15=precipitation"))
        XCTAssertEqual(WeatherHTTP.userAgent, "SmartNotch (macOS)")
    }

    func testRegionsAreChosenBySource() {
        let nws = NWSAlertSource()
        XCTAssertTrue(nws.covers(Coordinate(latitude: 35.47, longitude: -97.52)))    // Oklahoma
        XCTAssertTrue(nws.covers(Coordinate(latitude: 61.2, longitude: -149.9)))     // Alaska
        XCTAssertTrue(nws.covers(Coordinate(latitude: 18.47, longitude: -66.1)))     // Puerto Rico
        XCTAssertFalse(nws.covers(Coordinate(latitude: 48.85, longitude: 2.35)))     // Paris
        XCTAssertNil(SevereWeatherSources.source(for: Coordinate(latitude: -33.9, longitude: 151.2)))
        XCTAssertEqual(SevereWeatherSources.source(for: Coordinate(latitude: 39.1, longitude: -94.6))?.name, "National Weather Service")
    }
}

final class WeatherParserTests: XCTestCase {
    static let nws = #"""
    {"type":"FeatureCollection","features":[
     {"properties":{"id":"urn:oid:2.49.0.1.840.0.aaa","event":"Tornado Warning","severity":"Extreme","status":"Actual",
       "messageType":"Alert","headline":"Tornado Warning issued","description":"Rotation near Riverton.\n","instruction":"Take cover now.",
       "areaDesc":"Riverton County","sent":"2026-05-04T15:05:00-05:00","expires":"2026-05-04T15:45:00-05:00","ends":"2026-05-04T15:45:00-05:00","references":[]}},
     {"properties":{"id":"urn:oid:2.49.0.1.840.0.bbb","event":"Tornado Warning","severity":"Extreme","status":"Test",
       "messageType":"Alert","description":"TEST","sent":"2026-05-04T15:05:00-05:00","references":[]}},
     {"properties":{"id":"urn:oid:2.49.0.1.840.0.ccc","event":"Flood Watch","severity":"Moderate","status":"Actual",
       "messageType":"Update","description":"Rivers rising.","sent":"2026-05-04T14:00:00-05:00","expires":"2026-05-05T06:00:00-05:00",
       "ends":null,"references":[{"identifier":"urn:oid:2.49.0.1.840.0.old","sender":"w-nws.webmaster@noaa.gov","sent":"2026-05-04T08:00:00-05:00"}]}}
    ]}
    """#

    func testNWSKeepsActualAlertsWithReferences() throws {
        let alerts = try NWSParser.parse(Data(Self.nws.utf8), source: "National Weather Service")
        XCTAssertEqual(alerts.map(\.id), ["urn:oid:2.49.0.1.840.0.aaa", "urn:oid:2.49.0.1.840.0.ccc"], "test messages dropped")
        XCTAssertEqual(alerts[0].description, "Rotation near Riverton.")
        XCTAssertEqual(alerts[0].until, NWSParser.date("2026-05-04T15:45:00-05:00"))
        XCTAssertEqual(alerts[1].references, ["urn:oid:2.49.0.1.840.0.old"])
        XCTAssertEqual(alerts[1].until, NWSParser.date("2026-05-05T06:00:00-05:00"), "no end: falls back to expiry")
    }

    func testOpenMeteo() throws {
        let json = #"""
        {"current":{"time":1700000000,"temperature_2m":53.6,"weather_code":61},
         "daily":{"time":[1699999200],"temperature_2m_max":[61.2],"temperature_2m_min":[44.0]},
         "minutely_15":{"time":[1700000000,1700000900],"precipitation":[0.0,null]}}
        """#
        let r = try OpenMeteoParser.parse(Data(json.utf8), unit: .fahrenheit, now: Date(timeIntervalSince1970: 1_700_000_100))
        XCTAssertEqual(r.temperature, 53.6); XCTAssertEqual(r.high, 61.2); XCTAssertEqual(r.low, 44.0)
        XCTAssertEqual(r.condition.text, "Rain")
        XCTAssertEqual(r.precipitation, [PrecipSlot(start: Date(timeIntervalSince1970: 1_700_000_000), millimetres: 0),
                                         PrecipSlot(start: Date(timeIntervalSince1970: 1_700_000_900), millimetres: 0)])
    }

    func testLevels() {
        XCTAssertEqual(WeatherAlertLevel.classify(event: "Tornado Warning", severity: "Severe"), .extreme)
        XCTAssertEqual(WeatherAlertLevel.classify(event: "Extreme Wind Warning", severity: "Extreme"), .extreme)
        XCTAssertEqual(WeatherAlertLevel.classify(event: "Severe Thunderstorm Warning", severity: "Severe"), .warning)
        XCTAssertEqual(WeatherAlertLevel.classify(event: "Flash Flood Warning", severity: "Severe"), .warning)
        XCTAssertEqual(WeatherAlertLevel.classify(event: "Tornado Watch", severity: "Extreme"), .watch, "rated Extreme by NWS, but not a warning")
        XCTAssertEqual(WeatherAlertLevel.classify(event: "Severe Thunderstorm Watch", severity: "Severe"), .watch)
        XCTAssertEqual(WeatherAlertLevel.classify(event: "Flood Watch", severity: "Severe"), .advisory)
        XCTAssertEqual(WeatherAlertLevel.watch.urgency, .quiet)
        XCTAssertNil(WeatherTakeover.plan(level: .watch, change: .new, enabled: true), "a watch never takes over or glows")
        XCTAssertEqual(WeatherAlertLevel.classify(event: "Wind Advisory", severity: "Minor"), .advisory)
        XCTAssertEqual(WeatherAlertLevel.extreme.urgency, .critical)
        XCTAssertEqual(WeatherAlertLevel.warning.urgency, .notice)
    }
}

final class SevereAlertTrackerTests: XCTestCase {
    let now = Date(timeIntervalSince1970: 5_000_000)
    func alert(_ id: String, until: TimeInterval = 3600, type: String = "Alert", refs: [String] = [], sent: TimeInterval = 0) -> WeatherAlert {
        WeatherAlert(id: id, event: "Severe Thunderstorm Warning", severity: "Severe", headline: nil, description: "", instruction: nil,
                     areas: nil, sent: now.addingTimeInterval(sent), expires: now.addingTimeInterval(until), ends: nil,
                     messageType: type, references: refs, source: "Test")
    }

    func testEachIdIsAnnouncedOnce() {
        var t = SevereAlertTracker()
        XCTAssertEqual(t.process([alert("a")], now: now).map(\.1), [.new])
        XCTAssertTrue(t.process([alert("a")], now: now.addingTimeInterval(180)).isEmpty)
        // Persisted memory survives a relaunch.
        var relaunched = SevereAlertTracker(seen: t.seen)
        XCTAssertTrue(relaunched.process([alert("a")], now: now.addingTimeInterval(360)).isEmpty)
    }

    func testExtensionsAndCancellationsAreAnnouncedOtherUpdatesAreNot() {
        var t = SevereAlertTracker()
        _ = t.process([alert("a", until: 3600)], now: now)
        let minor = t.process([alert("a2", until: 3600, type: "Update", refs: ["a"], sent: 60)], now: now.addingTimeInterval(180))
        XCTAssertTrue(minor.isEmpty, "same end time: a correction, not news")
        let ext = t.process([alert("a3", until: 7200, type: "Update", refs: ["a2"], sent: 120)], now: now.addingTimeInterval(360))
        XCTAssertEqual(ext.map(\.1), [.extended])
        let cancel = t.process([alert("a4", type: "Cancel", refs: ["a3"], sent: 180)], now: now.addingTimeInterval(540))
        XCTAssertEqual(cancel.map(\.1), [.cancelled])
    }

    func testIgnoresCancelsOfUnknownAndAlreadyExpired() {
        var t = SevereAlertTracker()
        XCTAssertTrue(t.process([alert("x", type: "Cancel", refs: ["never-seen"])], now: now).isEmpty)
        XCTAssertTrue(t.process([alert("old", until: -60)], now: now).isEmpty)
        // An update whose original we never saw (first launch mid-event) counts as new.
        XCTAssertEqual(t.process([alert("u", type: "Update", refs: ["before-launch"])], now: now).map(\.1), [.new])
    }

    func testMemoryIsPrunedAfterAlertsEnd() {
        var t = SevereAlertTracker()
        _ = t.process([alert("a", until: 3600)], now: now)
        _ = t.process([], now: now.addingTimeInterval(3600 + 86_400 + 1))
        XCTAssertTrue(t.seen.isEmpty)
    }

    func testChecksMoreOftenWhileSomethingIsInEffect() {
        var watch = alert("w"); watch.event = "Tornado Watch"; watch.severity = "Extreme"
        XCTAssertEqual(WeatherService.interval(for: [], now: now), 180)
        XCTAssertEqual(WeatherService.interval(for: [watch], now: now), 60)
        XCTAssertEqual(WeatherService.interval(for: [watch, alert("a")], now: now), 30)
        XCTAssertEqual(WeatherService.interval(for: [alert("old", until: -5)], now: now), 180)
        XCTAssertEqual(WeatherService.inEffect([watch], now: now, advisories: false).map(\.id), ["w"], "storm watches always listed")
    }

    func testInEffectListsNewestOfEachChainWorstFirst() {
        var tornado = alert("t"); tornado.event = "Tornado Warning"; tornado.severity = "Extreme"
        var watch = alert("w"); watch.event = "Flood Watch"; watch.severity = "Moderate"
        let list = [alert("a"), alert("a2", type: "Update", refs: ["a"]), tornado, watch, alert("c", type: "Cancel", refs: ["zzz"])]
        XCTAssertEqual(WeatherService.inEffect(list, now: now, advisories: false).map(\.id), ["t", "a2"])
        XCTAssertEqual(WeatherService.inEffect(list, now: now, advisories: true).map(\.id), ["t", "a2", "w"])
    }
}

final class RainSoonTests: XCTestCase {
    let now = Date(timeIntervalSince1970: 6_000_300)   // 5 minutes into a slot
    func slots(_ mm: [Double]) -> [PrecipSlot] {
        // Slot 0 starts one hour before the slot containing `now`.
        let base = Date(timeIntervalSince1970: 6_000_000 - 3600)
        return mm.enumerated().map { PrecipSlot(start: base.addingTimeInterval(Double($0.offset) * 900), millimetres: $0.element) }
    }
    // Index 4 is the current slot; 5 starts in 10 min, 6 in 25 min, 7 in 40 min.

    func testAnnouncesRainAfterADryStretchOncePerSpell() {
        var t = RainSoonTracker()
        let s = slots([0, 0, 0, 0, 0, 0.6, 1.2, 0.8, 0.4])
        XCTAssertEqual(t.evaluate(s, now: now), s[5].start)
        XCTAssertEqual(RainSoonTracker.minutesText(until: s[5].start, now: now), 10)
        XCTAssertNil(t.evaluate(s, now: now.addingTimeInterval(120)), "same spell")
        // It rains, pauses briefly, rains again: still the same spell.
        XCTAssertNil(t.evaluate(slots([0, 0, 0, 0, 0, 0, 0.3, 0, 0, 0]), now: now))
    }

    func testNothingWhileRainingOrRightAfterRainOrWhenFarOff() {
        var t = RainSoonTracker()
        XCTAssertNil(t.evaluate(slots([0, 0, 0, 0, 0.5, 0.5, 0.5]), now: now), "already raining")
        var u = RainSoonTracker()
        XCTAssertNil(u.evaluate(slots([0, 0, 0.4, 0, 0, 0.5]), now: now), "it rained 30 minutes ago: not a dry stretch")
        var v = RainSoonTracker()
        XCTAssertNil(v.evaluate(slots([0, 0, 0, 0, 0, 0, 0, 0.7]), now: now), "40 minutes away: not yet")
        XCTAssertNil(v.evaluate(slots([0, 0, 0, 0, 0, 0.05, 0.05]), now: now), "drizzle below threshold")
    }

    func testANewSpellAfterAGapIsAnnouncedAgain() {
        var t = RainSoonTracker()
        XCTAssertNotNil(t.evaluate(slots([0, 0, 0, 0, 0, 0.6]), now: now))
        XCTAssertNil(t.evaluate(slots([0, 0, 0, 0, 0, 0, 0, 0, 0]), now: now.addingTimeInterval(7200)), "dry ahead: spell over")
        XCTAssertNil(t.announcedSpell)
        XCTAssertNotNil(t.evaluate(slots([0, 0, 0, 0, 0, 0.6]), now: now))
    }
}

@MainActor
final class WeatherServiceTests: XCTestCase {
    private func service(_ source: MockSevereWeatherSource = MockSevereWeatherSource(), location: MockLocationProvider? = nil)
        -> (WeatherService, MockForecastProvider) {
        let location = location ?? MockLocationProvider()
        let defaults = UserDefaults(suiteName: "weather-tests-\(UUID().uuidString)")!
        let f = MockForecastProvider()
        return (WeatherService(forecast: f, sources: [source], location: location, defaults: defaults), f)
    }

    func testOffMeansNoPollingAndNoLocation() {
        let loc = MockLocationProvider()
        let (s, _) = service(location: loc)
        s.configure(.init(enabled: false))
        XCTAssertFalse(s.isPolling.alerts); XCTAssertFalse(s.isPolling.forecast)
        s.configure(.init(enabled: true, severeAlerts: false, rainSoon: false))
        XCTAssertFalse(s.isPolling.alerts); XCTAssertFalse(s.isPolling.forecast, "nothing polls unless a feature needs it")
        s.configure(.init(enabled: true, severeAlerts: true, rainSoon: true))
        XCTAssertTrue(s.isPolling.alerts); XCTAssertTrue(s.isPolling.forecast)
        s.configure(.init(enabled: true, severeAlerts: false, rainSoon: true))
        XCTAssertFalse(s.isPolling.alerts)
        s.configure(.init(enabled: false))
        XCTAssertFalse(s.isPolling.alerts); XCTAssertFalse(s.isPolling.forecast)
        XCTAssertEqual(s.status, .off)
    }

    func testAlertsAreAnnouncedOnceAndAdvisoriesOnlyWhenOn() async {
        let src = MockSevereWeatherSource()
        let (s, _) = service(src)
        var got: [(String, WeatherAlertLevel)] = []
        s.onAlert = { a, level, _ in got.append((a.event, level)) }
        s.configure(.init(enabled: true, severeAlerts: true, advisories: false, rainSoon: false))
        let future = Date().addingTimeInterval(3600)
        func a(_ id: String, _ event: String, _ sev: String) -> WeatherAlert {
            WeatherAlert(id: id, event: event, severity: sev, headline: nil, description: "", instruction: nil, areas: nil, sent: Date(),
                         expires: future, ends: nil, messageType: "Alert", references: [], source: "Mock")
        }
        src.alerts = [a("1", "Tornado Warning", "Extreme"), a("2", "Wind Advisory", "Minor")]
        await s.pollAlerts()
        await s.pollAlerts()
        XCTAssertEqual(got.map(\.0), ["Tornado Warning"])
        XCTAssertEqual(got.first?.1, .extreme)
        XCTAssertEqual(s.activeAlerts.map(\.id), ["1"], "advisory hidden while advisories are off")
        s.configure(.init(enabled: true, severeAlerts: true, advisories: true, rainSoon: false))
        src.alerts.append(a("3", "Flood Watch", "Moderate"))
        await s.pollAlerts()
        XCTAssertEqual(got.map(\.0), ["Tornado Warning", "Flood Watch"], "the advisory already seen while off stays quiet")
        XCTAssertEqual(s.activeAlerts.map(\.id).sorted(), ["1", "2", "3"])
        s.configure(.init(enabled: false))
    }

    func testTypedPlaceSkipsLocationAndDeniedLocationIsReported() async {
        let loc = MockLocationProvider()
        let (s, f) = service(location: loc)
        let place = SavedPlace(query: "80202", name: "Denver, CO", coordinate: Coordinate(latitude: 39.75, longitude: -104.99))
        s.configure(.init(enabled: true, mode: .place, place: place, severeAlerts: false, rainSoon: false))
        await s.refreshReportIfStale()
        XCTAssertEqual(s.coordinate, place.coordinate)
        XCTAssertEqual(loc.requests, 0, "a typed place never touches CoreLocation")
        XCTAssertNotNil(s.report)
        await s.refreshReportIfStale()
        XCTAssertEqual(f.calls, 1, "fresh enough: no second request")

        let denied = MockLocationProvider(); denied.access = .denied
        let (s2, _) = service(location: denied)
        s2.configure(.init(enabled: true, mode: .automatic, severeAlerts: false, rainSoon: false))
        await s2.refreshReport()
        XCTAssertEqual(s2.status, .locationDenied)
        XCTAssertNil(s2.report)
        s.configure(.init(enabled: false)); s2.configure(.init(enabled: false))
    }
}

final class WeatherConfigTests: XCTestCase {
    func testDefaultsAndRoundTrip() throws {
        let old = try ConfigMigrator.decode(Data(#"{"version":4,"extras":{"market":true}}"#.utf8))
        XCTAssertFalse(old.extras.weather)
        XCTAssertTrue(old.extras.severeWeatherAlerts); XCTAssertTrue(old.extras.severeWeatherSound)
        XCTAssertFalse(old.extras.weatherAdvisories); XCTAssertTrue(old.extras.rainSoonAlert)
        XCTAssertNil(old.extras.weatherPlace)
        var c = DisplayConfig()
        c.extras.weather = true; c.extras.weatherLocationMode = .place
        c.extras.weatherPlace = SavedPlace(query: "Riverton", name: "Riverton", coordinate: Coordinate(latitude: 40.1234, longitude: -95.5678))
        let back = try ConfigMigrator.decode(try ConfigMigrator.encode(c))
        XCTAssertEqual(back, c)
        XCTAssertEqual(back.extras.weatherPlace?.coordinate.latitude, 40.12)
    }
}

final class WeatherAlertPresentationTests: XCTestCase {
    func testCancelledAlertIsCalm() {
        let cancelled = TransientActivity.weatherAlert(event: "Tornado Warning", level: .extreme, change: .cancelled, until: nil)
        XCTAssertEqual(cancelled.urgency, .quiet, "a cancellation is good news, not a warning")
        XCTAssertFalse(cancelled.dismissesOnHover)
        let issued = TransientActivity.weatherAlert(event: "Tornado Warning", level: .extreme, change: .new, until: nil)
        XCTAssertEqual(issued.urgency, .critical)
    }
}

final class WeatherTakeoverTests: XCTestCase {
    func testPlans() {
        let tornado = WeatherTakeover.plan(level: .extreme, change: .new, enabled: true)
        XCTAssertEqual(tornado?.expandFor, .infinity, "stays open until seen")
        XCTAssertEqual(tornado?.glow, AlertGlow(urgency: .critical, pulsing: true))
        let storm = WeatherTakeover.plan(level: .warning, change: .extended, enabled: true)
        XCTAssertEqual(storm?.expandFor, 12)
        XCTAssertEqual(storm?.glow.urgency, .notice)
        XCTAssertNil(WeatherTakeover.plan(level: .extreme, change: .cancelled, enabled: true))
        XCTAssertNil(WeatherTakeover.plan(level: .advisory, change: .new, enabled: true))
        XCTAssertNil(WeatherTakeover.plan(level: .extreme, change: .new, enabled: false))
    }

    func testMergeKeepsTheStrongerGlow() {
        let red = AlertGlow(urgency: .critical, pulsing: false)
        XCTAssertEqual(WeatherTakeover.merge(red, AlertGlow(urgency: .notice, pulsing: true)), AlertGlow(urgency: .critical, pulsing: true))
        XCTAssertEqual(WeatherTakeover.merge(nil, red), red)
        XCTAssertEqual(WeatherTakeover.merge(AlertGlow(urgency: .notice, pulsing: false), red), red)
    }

    func testOpenEndedExpandWaitsForThePointer() {
        var m = NotchStateMachine()
        XCTAssertEqual(m.handle(.transientExpand(duration: .infinity)), [], "no timer for a tornado")
        XCTAssertEqual(m.phase, .expanded)
        m.handle(.hoverEntered)
        XCTAssertTrue(m.handle(.hoverExited).contains(.schedule(.collapse, after: m.timing.collapseDelay)))
    }

    func testNewConfigDefaults() throws {
        let c = try ConfigMigrator.decode(Data(#"{"version":4,"extras":{}}"#.utf8))
        XCTAssertTrue(c.extras.severeWeatherTakeover)
        XCTAssertTrue(c.extras.headerBattery)
    }
}

final class WiderWorkspaceTests: XCTestCase {
    func testOldSixColumnPagesStillFitAndDefaultHomeIsFull() {
        XCTAssertEqual(Workspace.columns, 8)
        let old = WorkspacePage(id: "p", title: "P", symbol: "square", items: [
            WorkspaceItem(id: "a", widget: .nowPlaying, size: .large), WorkspaceItem(id: "b", widget: .cpu, size: .small),
            WorkspaceItem(id: "c", widget: .memory, size: .small), WorkspaceItem(id: "d", widget: .clock, size: .small)])
        XCTAssertEqual(Workspace(pages: [old]).normalized().pages.first?.items.count, 4)
        XCTAssertEqual(Workspace.default.pages.first?.usedColumns, 8)
    }
}
