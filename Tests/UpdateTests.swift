import XCTest
@testable import SmartNotch

final class AppVersionTests: XCTestCase {
    func testOrdering() {
        XCTAssertTrue(AppVersion("1.2.0") > AppVersion("1.1.9"))
        XCTAssertTrue(AppVersion("2.0.0") > AppVersion("1.9.9"))
        XCTAssertTrue(AppVersion("1.0.1") > AppVersion("1.0.0"))
        XCTAssertEqual(AppVersion("1.2"), AppVersion("1.2.0"))
        XCTAssertFalse(AppVersion("1.0.0") > AppVersion("1.0.0"))
    }

    func testToleratesPrereleaseAndJunk() {
        XCTAssertEqual(AppVersion("1.2.3-beta.1").description, "1.2.3")
        XCTAssertEqual(AppVersion("v0.1.0").parts, [0, 1, 0])
    }
}

final class UpdateLogicTests: XCTestCase {
    func testParsesValidFeed() {
        let json = #"{"version":"1.3.0","url":"https://example.com/SmartNotch.dmg","notes":"Fixes"}"#
        let item = UpdateLogic.parse(Data(json.utf8))
        XCTAssertEqual(item?.version, "1.3.0")
        XCTAssertEqual(item?.url.absoluteString, "https://example.com/SmartNotch.dmg")
        XCTAssertEqual(item?.notes, "Fixes")
    }

    func testRejectsBadFeeds() {
        XCTAssertNil(UpdateLogic.parse(Data("not json".utf8)))
        XCTAssertNil(UpdateLogic.parse(Data(#"{"version":"1.0.0"}"#.utf8)), "missing url")
        XCTAssertNil(UpdateLogic.parse(Data(#"{"version":"1.0.0","url":"ftp://x/y"}"#.utf8)), "non-http url")
    }

    func testIsUpdateOnlyWhenNewer() {
        let item = AppcastItem(version: "1.2.0", url: URL(string: "https://x/y")!, notes: nil)
        XCTAssertTrue(UpdateLogic.isUpdate(item, current: "1.1.0"))
        XCTAssertFalse(UpdateLogic.isUpdate(item, current: "1.2.0"))
        XCTAssertFalse(UpdateLogic.isUpdate(item, current: "1.3.0"))
    }
}

@MainActor
final class UpdateCheckerTests: XCTestCase {
    private func checker(current: String, feed: String?) -> UpdateChecker {
        let data = feed.map { Data($0.utf8) }
        let c = UpdateChecker(currentVersion: current, fetch: { _ in data })
        c.feedURL = URL(string: "https://example.com/appcast.json")
        return c
    }

    func testFindsNewerRelease() async {
        let c = checker(current: "0.1.0", feed: #"{"version":"0.2.0","url":"https://x/y.dmg"}"#)
        let item = await c.check()
        XCTAssertEqual(item?.version, "0.2.0")
        XCTAssertTrue(c.hasUpdate)
        XCTAssertNotNil(c.lastChecked)
    }

    func testIgnoresSameOrOlder() async {
        let c = checker(current: "1.0.0", feed: #"{"version":"1.0.0","url":"https://x/y.dmg"}"#)
        await c.check()
        XCTAssertFalse(c.hasUpdate)
    }

    func testNoFeedURLDoesNothing() async {
        let c = UpdateChecker(currentVersion: "1.0.0", fetch: { _ in Data(#"{"version":"9.9.9","url":"https://x/y"}"#.utf8) })
        let item = await c.check()
        XCTAssertNil(item)
        XCTAssertFalse(c.hasUpdate)
    }

    func testConfigRoundTrip() throws {
        var cfg = DisplayConfig()
        XCTAssertEqual(cfg.behavior.updateFeedURL, "")
        XCTAssertTrue(cfg.behavior.autoCheckUpdates)
        cfg.behavior.updateFeedURL = "https://example.com/a.json"
        cfg.behavior.autoCheckUpdates = false
        let back = try ConfigMigrator.decode(try ConfigMigrator.encode(cfg))
        XCTAssertEqual(back.behavior.updateFeedURL, "https://example.com/a.json")
        XCTAssertFalse(back.behavior.autoCheckUpdates)
    }
}

@MainActor
final class BrightnessActivityTests: XCTestCase {
    func testKindDurationAndAlwaysAllowed() {
        XCTAssertEqual(TransientActivity.brightness(percent: 50).kind, .brightness)
        XCTAssertEqual(TransientActivity.brightness(percent: 50).duration, 1.4, accuracy: 0.01)
        let center = ActivityCenter()
        center.present(.brightness(percent: 30))
        XCTAssertEqual(center.current, .brightness(percent: 30), "brightness shows without being enabled, like volume")
    }

    func testOptInDefaults() {
        let e = DisplayConfig().extras
        XCTAssertTrue(e.brightnessActivity)
        XCTAssertTrue(e.volumeActivity)
    }
}
