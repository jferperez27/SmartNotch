import XCTest
@testable import SmartNotch

final class PinStateMachineTests: XCTestCase {
    private var m = NotchStateMachine()
    override func setUp() { m = NotchStateMachine() }

    func testPinExpandsAndSurvivesLeaving() {
        let fx = m.handle(.setPinned(true))
        XCTAssertEqual(m.phase, .expanded)
        XCTAssertTrue(fx.contains(.cancel(.collapse)))
        m.handle(.hoverEntered)
        XCTAssertFalse(m.handle(.hoverExited).contains(.schedule(.collapse, after: 0.4)), "locked: leaving doesn't close")
        m.handle(.timerFired(.collapse))
        XCTAssertEqual(m.phase, .expanded, "a stale collapse timer can't close it either")
    }

    func testPinnedIgnoresCollapseNowAndToastEnd() {
        m.handle(.setPinned(true))
        m.handle(.collapseNow)
        XCTAssertEqual(m.phase, .expanded)
        m.handle(.timerFired(.transientPeekEnd))
        XCTAssertEqual(m.phase, .expanded)
    }

    func testUnpinWhileAwayCloses() {
        m.handle(.setPinned(true))
        let fx = m.handle(.setPinned(false))
        XCTAssertTrue(fx.contains(.schedule(.collapse, after: 0.4)))
        m.handle(.timerFired(.collapse))
        XCTAssertEqual(m.phase, .idle)
    }

    /// The real-world sequence: lock, leave, come back, click the lock again, leave.
    func testUnlockByClickThenLeaveCloses() {
        m.handle(.hoverEntered); m.handle(.click)
        m.handle(.setPinned(true))
        m.handle(.hoverExited)
        m.handle(.hoverEntered)
        m.handle(.click)                         // the click on the lock button
        XCTAssertTrue(m.handle(.setPinned(false)).isEmpty, "still hovering: nothing scheduled yet")
        XCTAssertTrue(m.handle(.hoverExited).contains(.schedule(.collapse, after: 0.4)))
        m.handle(.timerFired(.collapse))
        XCTAssertEqual(m.phase, .idle)
    }

    func testPinWithAmbientRestsAtWingsAfterUnpin() {
        m.ambientMode = true
        m.handle(.setPinned(true))
        m.handle(.setPinned(false))
        m.handle(.timerFired(.collapse))
        XCTAssertEqual(m.phase, .wings)
    }

    func testRepeatedPinIsNoOp() {
        m.handle(.setPinned(true))
        XCTAssertTrue(m.handle(.setPinned(true)).isEmpty)
    }
}

final class DockLayoutTests: XCTestCase {
    func testDockOnlyAddsHeightWhenExpanded() {
        var l = NotchLayout(notch: CGSize(width: 200, height: 37))
        l.dockHeight = 38
        XCTAssertEqual(l.accessoryHeight(for: .expanded), 46)
        XCTAssertEqual(l.accessoryHeight(for: .peek), 0)
        l.dockHeight = 0
        XCTAssertEqual(l.accessoryHeight(for: .expanded), 0, "inline tabs: no dock")
    }

    @MainActor func testExpandedPlusDockFitsThePanel() {
        var l = NotchLayout(notch: CGSize(width: 200, height: 37))
        l.dockHeight = 38
        let panelHeight = NotchWindowController.panelSize.height
        XCTAssertLessThanOrEqual(l.bodySize(for: .expanded).height + l.accessoryHeight(for: .expanded),
                                 panelHeight - 8, "room left for the dock's shadow")
    }

    func testTabPlacementDefaultsToDockAndRoundTrips() throws {
        var c = DisplayConfig()
        XCTAssertEqual(c.behavior.tabPlacement, .dock)
        c.behavior.tabPlacement = .inline
        XCTAssertEqual(try ConfigMigrator.decode(try ConfigMigrator.encode(c)).behavior.tabPlacement, .inline)
    }
}

@MainActor
final class NotchLockStateTests: XCTestCase {
    func testPerDisplayByDefault() {
        let lock = NotchLockState()
        XCTAssertEqual(lock.scope, .thisDisplay)
        lock.toggle(1)
        XCTAssertTrue(lock.isLocked(1))
        XCTAssertFalse(lock.isLocked(2), "the other display is untouched")
        lock.toggle(2)
        lock.toggle(1)
        XCTAssertFalse(lock.isLocked(1))
        XCTAssertTrue(lock.isLocked(2), "unlocking one doesn't unlock the other")
    }

    func testAllDisplaysScopeLocksEverything() {
        let lock = NotchLockState()
        lock.scope = .allDisplays
        lock.toggle(1)
        XCTAssertTrue(lock.isLocked(1)); XCTAssertTrue(lock.isLocked(2)); XCTAssertTrue(lock.isLocked(99))
        lock.toggle(2)   // unlocking from any display unlocks all
        XCTAssertFalse(lock.isLocked(1)); XCTAssertFalse(lock.isAnyLocked)
    }

    func testChangingScopeStartsClean() {
        let lock = NotchLockState()
        lock.toggle(1)
        lock.scope = .allDisplays
        XCTAssertFalse(lock.isAnyLocked)
        lock.toggle(1)
        lock.scope = .thisDisplay
        XCTAssertFalse(lock.isAnyLocked)
    }

    func testDisconnectedDisplaysAreForgotten() {
        let lock = NotchLockState()
        lock.toggle(1); lock.toggle(2)
        lock.retain(only: [1])
        XCTAssertEqual(lock.lockedDisplays, [1])
    }

    func testScopeDefaultsAndRoundTrips() throws {
        var c = DisplayConfig()
        XCTAssertEqual(c.behavior.lockScope, .thisDisplay)
        c.behavior.lockScope = .allDisplays
        XCTAssertEqual(try ConfigMigrator.decode(try ConfigMigrator.encode(c)).behavior.lockScope, .allDisplays)
    }
}
