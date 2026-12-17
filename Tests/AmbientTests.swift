import XCTest
@testable import SmartNotch

final class AmbientStateMachineTests: XCTestCase {
    func testAmbientModeRestsAtWingsNotIdle() {
        var m = NotchStateMachine()
        XCTAssertEqual(m.restPhase, .idle)
        m.ambientMode = true
        XCTAssertEqual(m.restPhase, .wings, "ambient never fully collapses")
    }

    func testAmbientCollapseGoesToWings() {
        var m = NotchStateMachine()
        m.ambientMode = true
        m.handle(.hoverEntered); m.handle(.click)              // expanded
        XCTAssertEqual(m.phase, .expanded)
        m.handle(.hoverExited); m.handle(.timerFired(.collapse))
        XCTAssertEqual(m.phase, .wings, "rests at the ambient strip, not idle")
    }

    func testAmbientWithLiveActivityStillWings() {
        var m = NotchStateMachine()
        m.ambientMode = true
        m.handle(.liveActivityChanged(true))
        XCTAssertEqual(m.phase, .wings)
        m.handle(.liveActivityChanged(false))
        XCTAssertEqual(m.phase, .wings, "ambient keeps the strip even when media stops")
    }
}

@MainActor
final class RotatingAndAmbientPlannerTests: XCTestCase {
    func testAmbientKeepsWingsLiveWithoutPlayback() {
        var c = DisplayConfig()
        c.behavior.ambientMode = true
        c.rules.wingsOnlyWhilePlaying = true
        c.slots.leftWing = .nowPlayingArt
        c.slots.rightWing = .rotating
        let p = WingPlanner.plan(config: c, state: RuntimeState(mediaPlaying: false, hasTrack: false))
        XCTAssertTrue(p.rightLive, "rotating always feeds info")
        XCTAssertTrue(p.isLive)
    }

    func testAmbientShowsNowPlayingEvenWhenPaused() {
        var c = DisplayConfig()
        c.behavior.ambientMode = true
        c.slots.leftWing = .nowPlayingArt
        XCTAssertFalse(WingPlanner.plan(config: c, state: RuntimeState(mediaPlaying: false, hasTrack: false)).leftLive)
        XCTAssertTrue(WingPlanner.plan(config: c, state: RuntimeState(mediaPlaying: false, hasTrack: true)).leftLive,
                      "a paused track still shows in ambient mode")
    }

    func testNonAmbientUnchanged() {
        var c = DisplayConfig()
        c.slots.leftWing = .nowPlayingArt
        c.rules.wingsOnlyWhilePlaying = true
        XCTAssertFalse(WingPlanner.plan(config: c, state: RuntimeState(mediaPlaying: false, hasTrack: true)).leftLive,
                       "without ambient, a paused track does not force the wing on")
    }

    func testRotatingWidgetPinsItsStatItems() {
        var c = DisplayConfig()
        c.rules.wingsOnlyWhilePlaying = false
        c.slots.rightWing = .rotating
        c.behavior.rotationItems = [.nowPlayingTitle, .memory, .network, .nextEvent]
        let p = WingPlanner.plan(config: c, state: RuntimeState())
        XCTAssertEqual(WingPlanner.pinnedMetrics(p, rotationItems: c.behavior.rotationItems), [.memory, .network],
                       "stat items in the rotation get polled; non-stat items don't")
    }

    func testRotatingWithoutRotationContextPinsNothingExtra() {
        var c = DisplayConfig()
        c.rules.wingsOnlyWhilePlaying = false
        c.slots.leftWing = .cpu
        c.slots.rightWing = .rotating
        let p = WingPlanner.plan(config: c, state: RuntimeState())
        XCTAssertEqual(WingPlanner.pinnedMetrics(p), [.cpu], "no rotationItems passed ⇒ only the explicit widget's metric")
    }
}

final class CustomizationConfigTests: XCTestCase {
    func testNewBehaviorFieldsRoundTrip() throws {
        var c = DisplayConfig()
        c.behavior.albumArtScale = 1.25
        c.behavior.ambientMode = true
        c.behavior.rotationInterval = 8
        c.behavior.rotationItems = [.memory, .nextEvent, .clock]
        let back = try ConfigMigrator.decode(try ConfigMigrator.encode(c))
        XCTAssertEqual(back.behavior.albumArtScale, 1.25, accuracy: 1e-9)
        XCTAssertTrue(back.behavior.ambientMode)
        XCTAssertEqual(back.behavior.rotationInterval, 8, accuracy: 1e-9)
        XCTAssertEqual(back.behavior.rotationItems, [.memory, .nextEvent, .clock])
    }

    func testDefaultsAreBackwardCompatible() throws {
        // A v1 file written before these fields existed still loads.
        let c = try ConfigMigrator.decode(Data(#"{"version":1,"behavior":{"haptics":false}}"#.utf8))
        XCTAssertEqual(c.behavior.albumArtScale, 1.0, accuracy: 1e-9)
        XCTAssertFalse(c.behavior.ambientMode)
        XCTAssertEqual(c.behavior.rotationItems, [.nowPlayingTitle, .memory, .nextEvent])
        XCTAssertFalse(c.behavior.haptics)
    }

    func testUptimeFormat() {
        XCTAssertEqual(StatFormat.uptime(45 * 60), "45m")
        XCTAssertEqual(StatFormat.uptime(5 * 3600 + 20 * 60), "5h 20m")
        XCTAssertEqual(StatFormat.uptime(3 * 86400 + 4 * 3600), "3d 4h")
    }
}

@MainActor
final class VolumeActivityTests: XCTestCase {
    func testVolumeIsAlwaysAllowedThroughLikeTimer() {
        let center = ActivityCenter()
        // No source registered, nothing enabled — volume still shows (it's a user action).
        center.present(.volume(percent: 40))
        XCTAssertEqual(center.current, .volume(percent: 40))
    }

    func testVolumeSurvivesDisablingOtherKinds() {
        let center = ActivityCenter()
        center.present(.volume(percent: 70))
        center.setEnabled([])
        XCTAssertEqual(center.current, .volume(percent: 70), "volume isn't dismissed when unrelated kinds switch off")
    }

    func testVolumeKindAndDuration() {
        XCTAssertEqual(TransientActivity.volume(percent: 50).kind, .volume)
        XCTAssertEqual(TransientActivity.volume(percent: 50).duration, 1.4, accuracy: 0.01)
    }

    func testVolumeSymbolTiers() {
        XCTAssertEqual(ActivityWings.volumeSymbol(0), "speaker.slash.fill")
        XCTAssertEqual(ActivityWings.volumeSymbol(20), "speaker.wave.1.fill")
        XCTAssertEqual(ActivityWings.volumeSymbol(50), "speaker.wave.2.fill")
        XCTAssertEqual(ActivityWings.volumeSymbol(90), "speaker.wave.3.fill")
    }

    func testVolumeActivityOptInDefault() {
        XCTAssertTrue(DisplayConfig().extras.volumeActivity, "volume HUD needs no permission, so it's on by default")
    }
}
