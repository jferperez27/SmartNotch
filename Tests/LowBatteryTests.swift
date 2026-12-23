import XCTest
import Combine
@testable import SmartNotch

final class LowBatteryTrackerTests: XCTestCase {
    /// A tracker that has already seen one healthy reading, as it would while running.
    private func running(_ levels: [Int] = [20, 10, 5]) -> LowBatteryTracker {
        var t = LowBatteryTracker(levels: levels)
        XCTAssertNil(t.update(percent: 80, pluggedIn: false))
        return t
    }

    func testEachLevelFiresOnceAsTheBatteryDrains() {
        var t = running()
        var fired: [Int] = []
        for pct in stride(from: 79, through: 1, by: -1) {
            if let l = t.update(percent: pct, pluggedIn: false) { fired.append(l) }
        }
        XCTAssertEqual(fired, [20, 10, 5])
        // Hovering around a level (19, 20, 19…) doesn't repeat it.
        var u = running()
        XCTAssertEqual(u.update(percent: 20, pluggedIn: false), 20)
        XCTAssertNil(u.update(percent: 21, pluggedIn: false))
        XCTAssertNil(u.update(percent: 20, pluggedIn: false))
        XCTAssertNil(u.update(percent: 19, pluggedIn: false))
    }

    func testPluggingInResetsAllLevels() {
        var t = running()
        XCTAssertEqual(t.update(percent: 9, pluggedIn: false), 10)
        XCTAssertNil(t.update(percent: 9, pluggedIn: true))
        XCTAssertTrue(t.fired.isEmpty)
        // Unplugged again at 9%: 20 and 10 are both passed; only the lowest is announced.
        XCTAssertEqual(t.update(percent: 9, pluggedIn: false), 10)
        XCTAssertEqual(t.update(percent: 5, pluggedIn: false), 5)
    }

    func testJumpOverSeveralLevelsShowsOnlyTheLowest() {
        var t = running()
        XCTAssertEqual(t.update(percent: 4, pluggedIn: false), 5, "woke from sleep at 4%: only the 5% alert")
        XCTAssertNil(t.update(percent: 3, pluggedIn: false), "20 and 10 were consumed by the jump")
        var u = running()
        XCTAssertEqual(u.update(percent: 12, pluggedIn: false), 20)
        XCTAssertEqual(u.update(percent: 8, pluggedIn: false), 10)
    }

    func testFirstReadingOnlyAnnouncesTheCriticalLevel() {
        var t = LowBatteryTracker()
        XCTAssertNil(t.update(percent: 15, pluggedIn: false), "launching at 15% doesn't announce 20% late")
        XCTAssertEqual(t.update(percent: 10, pluggedIn: false), 10)
        var u = LowBatteryTracker()
        XCTAssertEqual(u.update(percent: 4, pluggedIn: false), 5, "launching at 4% still warns")
    }

    func testLevelsAreNormalisedAndUrgencyFollowsRank() {
        let t = LowBatteryTracker(levels: [5, 20, 10, 10, 0])
        XCTAssertEqual(t.levels, [20, 10, 5, 1])
        XCTAssertEqual(t.urgency(for: 20), .notice)
        XCTAssertEqual(t.urgency(for: 10), .elevated)
        XCTAssertEqual(t.urgency(for: 1), .critical)
        XCTAssertEqual(LowBatteryTracker(levels: [15]).urgency(for: 15), .critical)
    }

    func testChangingLevelsKeepsWhatWasAnnounced() {
        var t = running()
        XCTAssertEqual(t.update(percent: 18, pluggedIn: false), 20)
        t.setLevels([20, 15, 5])
        XCTAssertEqual(t.update(percent: 15, pluggedIn: false), 15)
        XCTAssertNil(t.update(percent: 14, pluggedIn: false))
    }
}

@MainActor
final class LowBatterySourceTests: XCTestCase {
    func testSourceAnnouncesThroughTheSharedListenerAndStopsListening() {
        let power = MockPowerSource(percent: 50)
        let source = LowBatteryActivitySource(power: power)
        var got: [TransientActivity] = []
        let sub = source.events.sink { got.append($0) }
        XCTAssertEqual(power.observerCount, 0, "nothing listens before start")
        source.start()
        XCTAssertEqual(power.observerCount, 1)
        power.set(percent: 19.6, pluggedIn: false)   // rounds to 20
        power.set(percent: 9, pluggedIn: false)
        power.set(percent: 5, pluggedIn: false, minutesRemaining: 24)
        XCTAssertEqual(got, [.lowBattery(percent: 20, urgency: .notice, minutesRemaining: nil),
                             .lowBattery(percent: 9, urgency: .elevated, minutesRemaining: nil),
                             .lowBattery(percent: 5, urgency: .critical, minutesRemaining: 24)])
        source.stop()
        XCTAssertEqual(power.observerCount, 0)
        sub.cancel()
    }

    func testChargerSourceSharesTheSamePowerSource() {
        let power = MockPowerSource(percent: 30)
        let charging = ChargingActivitySource(power: power), low = LowBatteryActivitySource(power: power)
        var got: [TransientActivity] = []
        let subs = [charging.events.sink { got.append($0) }, low.events.sink { got.append($0) }]
        charging.start(); low.start()
        XCTAssertEqual(power.observerCount, 2)
        power.set(percent: 30, pluggedIn: true)
        XCTAssertEqual(got, [.charging(percent: 30)])
        charging.stop(); low.stop()
        XCTAssertEqual(power.observerCount, 0)
        _ = subs
    }

    func testDurationsGrowWithUrgency() {
        let a = TransientActivity.lowBattery(percent: 20, urgency: .notice, minutesRemaining: nil)
        let b = TransientActivity.lowBattery(percent: 10, urgency: .elevated, minutesRemaining: nil)
        let c = TransientActivity.lowBattery(percent: 5, urgency: .critical, minutesRemaining: 30)
        XCTAssertLessThan(a.duration, b.duration)
        XCTAssertEqual(c.duration, 15, accuracy: 0.1)
        XCTAssertTrue(c.dismissesOnHover)
        XCTAssertFalse(a.dismissesOnHover)
    }
}

@MainActor
final class CriticalAlertPresentationTests: XCTestCase {
    func testHoverDismissesOnlyAlertsThatWaitToBeSeen() {
        let center = ActivityCenter()
        center.register(.lowBattery, source: MockActivitySource())
        center.setEnabled([.lowBattery])
        center.present(.lowBattery(percent: 20, urgency: .notice, minutesRemaining: nil))
        center.pointerArrived()
        XCTAssertNotNil(center.current, "a short notice just runs its course")
        center.present(.lowBattery(percent: 5, urgency: .critical, minutesRemaining: nil))
        center.pointerArrived()
        XCTAssertNil(center.current)
    }

    func testCriticalAlertComesBackAfterAVolumeChange() async throws {
        let center = ActivityCenter()
        center.register(.lowBattery, source: MockActivitySource())
        center.setEnabled([.lowBattery])
        let critical = TransientActivity.lowBattery(percent: 5, urgency: .critical, minutesRemaining: nil)
        center.present(critical)
        center.present(.volume(percent: 40))
        XCTAssertEqual(center.current, .volume(percent: 40))
        try await Task.sleep(nanoseconds: UInt64((TransientActivity.volume(percent: 40).duration + 0.3) * 1e9))
        XCTAssertEqual(center.current, critical)
        center.dismiss()
        XCTAssertNil(center.current)
    }
}

final class LowBatteryConfigTests: XCTestCase {
    func testOlderFilesGetLowBatteryDefaults() throws {
        let json = #"{"version":4,"extras":{"chargingActivity":false}}"#
        let c = try ConfigMigrator.decode(Data(json.utf8))
        XCTAssertTrue(c.extras.lowBatteryActivity)
        XCTAssertEqual(c.extras.lowBatteryLevels, [20, 10, 5])
        XCTAssertFalse(c.extras.chargingActivity)
    }
}
