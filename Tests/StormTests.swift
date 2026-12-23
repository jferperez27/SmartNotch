import XCTest
import MapKit
@testable import SmartNotch

final class StormTests: XCTestCase {
    let now = Date(timeIntervalSince1970: 1_798_000_000)

    private func alert(_ id: String = "a", _ event: String = "Tornado Warning", severity: String = "Extreme", refs: [String] = [],
                       until: TimeInterval = 2400, storm: StormDetails = StormDetails()) -> WeatherAlert {
        WeatherAlert(id: id, event: event, severity: severity, headline: nil, description: "Text.", instruction: nil, areas: nil, sent: now,
                     expires: now.addingTimeInterval(until), ends: nil, messageType: "Alert", references: refs, source: "Test", storm: storm)
    }

    func testParsesTheStormTagsAndOutline() throws {
        let json = #"""
        {"features":[{"geometry":{"type":"Polygon","coordinates":[[[-97.61,34.89],[-97.66,35],[-97.26,35.14],[-97.61,34.89]]]},
          "properties":{"id":"x","event":"Tornado Warning","severity":"Extreme","status":"Actual","messageType":"Alert",
          "parameters":{"eventMotionDescription":["2026-12-23T00:26:00-00:00...storm...249DEG...32KT...34.96,-97.57 34.5,-97.9"],
          "maxHailSize":["1.00"],"tornadoDetection":["RADAR INDICATED"],"maxWindGust":["60 MPH"]}}},
         {"geometry":null,"properties":{"id":"y","event":"Tornado Watch","severity":"Extreme","parameters":{"odd":7}}}]}
        """#
        let a = try NWSParser.parse(Data(json.utf8), source: "NWS")
        XCTAssertEqual(a.count, 2, "odd tags never lose an alert")
        XCTAssertEqual(a[0].outline.count, 4)
        XCTAssertEqual(a[0].outline[1], GeoPoint(latitude: 35, longitude: -97.66))
        XCTAssertEqual(a[0].storm.hailInches, 1); XCTAssertEqual(a[0].storm.gust, "60 mph"); XCTAssertEqual(a[0].storm.tornado, "RADAR INDICATED")
        let m = try XCTUnwrap(a[0].storm.motion)
        XCTAssertEqual(m.heading, 69, "the feed says where it comes from"); XCTAssertEqual(m.points.count, 2)
        XCTAssertEqual(m.kilometresPerHour, 59.3, accuracy: 0.1)
        XCTAssertTrue(a[1].outline.isEmpty); XCTAssertNil(a[1].storm.motion)
        XCTAssertNil(NWSParser.motion("garbage"))
    }

    func testStorySaysWhatToDoAndWhere() {
        let you = Coordinate(latitude: 35.01, longitude: -97.36)
        let motion = StormDetails.Motion(time: now.addingTimeInterval(-480), heading: 69, kilometresPerHour: 59.3, points: [GeoPoint(latitude: 34.96, longitude: -97.57)])
        let s = StormStory(alert(storm: .init(motion: motion, tornado: "RADAR INDICATED")), you: you, now: now)
        XCTAssertEqual(s.headline, "Take cover now")
        XCTAssertEqual(s.whereabouts, "Rotation about 7 mi west, moving east at 37 mph")
        XCTAssertTrue(s.basis?.hasPrefix("Rotation seen on radar. Position estimated") == true)
        let seen = StormStory(alert(storm: .init(motion: motion, tornado: "OBSERVED", damage: "CATASTROPHIC")), you: you, now: now)
        XCTAssertEqual(seen.label, "Tornado emergency"); XCTAssertTrue(seen.whereabouts?.hasPrefix("Tornado about") == true)
        let storm = StormStory(alert("s", "Severe Thunderstorm Warning", severity: "Severe", storm: .init(gust: "60 mph", hailInches: 1.75, tornado: "POSSIBLE")), you: you, now: now)
        XCTAssertEqual(storm.advice, "Stay away from windows. 60 mph gusts, 1.75 in hail. A tornado is possible.")
        let watch = StormStory(alert("w", "Tornado Watch"), you: you, now: now)
        XCTAssertTrue(watch.isWatch); XCTAssertNil(watch.whereabouts); XCTAssertNotEqual(watch.headline, s.headline)
    }

    func testAnAllClearNeverReadsAsAWarning() {
        var c = alert("c", refs: ["t"]); c.messageType = "Cancel"
        let s = StormStory(c, you: nil, now: now)
        XCTAssertEqual(s.headline, "Tornado warning cancelled"); XCTAssertFalse(s.isWarning); XCTAssertNil(s.whereabouts)
        let storm = alert("s", "Severe Thunderstorm Warning", severity: "Severe")
        XCTAssertEqual(StormStory.current([c], active: [storm], now: now).map(\.id), ["s"], "what is still in effect leads")
        XCTAssertEqual(StormStory.current([c], active: [], now: now).map(\.id), ["c"])
    }

    func testStormIsNotCarriedForwardForever() throws {
        let m = StormDetails.Motion(time: now, heading: 90, kilometresPerHour: 60, points: [GeoPoint(latitude: 35, longitude: -97)])
        let at15 = try XCTUnwrap(StormStory.position(m, near: nil, at: now.addingTimeInterval(900)))
        XCTAssertEqual(Geo.kilometres(m.points[0], at15), 15, accuracy: 0.1)
        XCTAssertEqual(StormStory.position(m, near: nil, at: now.addingTimeInterval(7200)), at15)
        XCTAssertEqual(StormStory.position(m, near: nil, at: now.addingTimeInterval(-60)), StormStory.position(m, near: nil, at: now))
    }

    func testCardFollowsUpdatesAndPutsTheWorstFirst() {
        let old = alert("t1"), update = alert("t2", refs: ["t1"]), storm = alert("s", "Severe Thunderstorm Warning", severity: "Severe"), watch = alert("w", "Tornado Watch")
        XCTAssertEqual(StormStory.current([storm, old], active: [watch, update, storm], now: now).map(\.id), ["t2", "s", "w"])
        let over = alert("t1", until: -10)
        XCTAssertEqual(StormStory.current([over, storm], active: [], now: now).map(\.id), ["s"])
        XCTAssertEqual(StormStory.current([over], active: [], now: now).map(\.id), ["t1"], "never an empty card")
        XCTAssertEqual(StormStory.remaining(until: now.addingTimeInterval(-10), now: now), "Ended")
        XCTAssertEqual(StormStory.remaining(until: now.addingTimeInterval(2310), now: now), "39 min")
        XCTAssertEqual(StormStory.remaining(until: now.addingTimeInterval(7500), now: now), "2 h 5 min")
    }

    func testViewportHoldsEverythingAndMatchesTheRadarImage() throws {
        let pts = [GeoPoint(latitude: 34.89, longitude: -97.61), GeoPoint(latitude: 35.14, longitude: -97.26), GeoPoint(latitude: 35.01, longitude: -97.36)]
        let v = try XCTUnwrap(RadarViewport.fitting(pts, minKilometres: 60))
        for p in pts { XCTAssertTrue(CGRect(origin: .zero, size: RadarViewport.size).insetBy(dx: 40, dy: 40).contains(v.point(p))) }
        let b = v.bbox.split(separator: ",").compactMap { Double($0) }
        XCTAssertEqual((b[2] - b[0]) / (b[3] - b[1]), 740.0 / 400.0, accuracy: 0.01)
        // -97.36° in Web Mercator metres falls where `point` puts it.
        let x = -97.36 / 180 * Double.pi * 6_378_137
        XCTAssertEqual((x - b[0]) / (b[2] - b[0]) * 740, Double(v.point(pts[2]).x), accuracy: 0.5)
        XCTAssertNil(RadarViewport.fitting([], minKilometres: 60))
    }

    func testRadarLayersAndStations() {
        XCTAssertEqual(RadarStations.nearest(to: Coordinate(latitude: 35.22, longitude: -97.44))?.id, "ktlx")
        XCTAssertNil(RadarStations.nearest(to: Coordinate(latitude: 48.85, longitude: 2.35)))
        let xml = "<Name>ktlx_bdhc</Name><Dimension name=\"time\" default=\"x\">1</Dimension><Name>ktlx_sr_bref</Name><Dimension name=\"time\" default=\"x\">2026-12-23T00:32:44.000Z,2026-12-23T00:34:24.000Z</Dimension>"
        let times = RadarLayer.station("ktlx").times(inCapabilities: xml)
        XCTAssertEqual(times.count, 2)
        XCTAssertNotNil(RadarLayer.date(times[1])); XCTAssertNotNil(RadarLayer.date("2026-12-23T00:34:24Z"))
        XCTAssertTrue(RadarLayer.mosaic.times(inCapabilities: xml).isEmpty)
    }

    @MainActor func testRadarFitsThePanelAndResetsWithTheCard() {
        XCTAssertLessThanOrEqual(PageHeight.radar.rawValue + 8 + 38 + 8, NotchWindowController.panelSize.height)
        let m = ExpandedModel()
        m.card = .weather([alert()])
        XCTAssertEqual(m.currentHeight, .tall)
        m.weatherView = .radar
        XCTAssertEqual(m.currentHeight, .radar)
        m.card = .weather([alert("b")])
        XCTAssertEqual(m.weatherView, .radar, "an update doesn't close the radar")
        m.card = nil
        XCTAssertEqual(m.weatherView, .summary)
    }
}
