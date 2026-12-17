import XCTest
import AVFoundation
@testable import SmartNotch

final class CameraLogicTests: XCTestCase {
    func testAuthStateMapping() {
        XCTAssertEqual(CameraLogic.state(from: .notDetermined), .notDetermined)
        XCTAssertEqual(CameraLogic.state(from: .authorized), .authorized)
        XCTAssertEqual(CameraLogic.state(from: .denied), .denied)
        XCTAssertEqual(CameraLogic.state(from: .restricted), .restricted)
    }

    func testSessionRunsOnlyWhenEnabledVisibleAndAuthorized() {
        XCTAssertTrue(CameraLogic.shouldRun(enabled: true, visible: true, auth: .authorized))
        XCTAssertFalse(CameraLogic.shouldRun(enabled: false, visible: true, auth: .authorized), "off ⇒ camera never powers")
        XCTAssertFalse(CameraLogic.shouldRun(enabled: true, visible: false, auth: .authorized), "not on screen ⇒ no feed")
        XCTAssertFalse(CameraLogic.shouldRun(enabled: true, visible: true, auth: .denied))
        XCTAssertFalse(CameraLogic.shouldRun(enabled: true, visible: true, auth: .notDetermined))
        XCTAssertFalse(CameraLogic.shouldRun(enabled: true, visible: true, auth: .noDevice))
    }
}

@MainActor
final class MirrorConfigTests: XCTestCase {
    func testMirrorIsOptInAndRoundTrips() throws {
        var c = DisplayConfig()
        XCTAssertFalse(c.extras.mirror, "camera feature is opt-in so a first launch prompts for nothing")
        c.extras.mirror = true
        let back = try ConfigMigrator.decode(try ConfigMigrator.encode(c))
        XCTAssertTrue(back.extras.mirror)
    }

    func testMirrorTabHiddenUntilEnabled() {
        var c = DisplayConfig()
        XCTAssertFalse(AppContext.visibleTabs(c).contains(.mirror))
        c.extras.mirror = true
        XCTAssertTrue(AppContext.visibleTabs(c).contains(.mirror))
    }

    func testOlderConfigWithoutMirrorKeyStillLoads() throws {
        let c = try ConfigMigrator.decode(Data(#"{"version":1,"extras":{"shelf":true}}"#.utf8))
        XCTAssertFalse(c.extras.mirror)
    }
}
