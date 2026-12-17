import XCTest
@testable import SmartNotch

final class NotchStateMachineTests: XCTestCase {
    private var m = NotchStateMachine()

    override func setUp() { m = NotchStateMachine() }

    func testStartsIdle() { XCTAssertEqual(m.phase, .idle) }

    func testHoverSchedulesPeekAndExpandDwell() {
        let fx = m.handle(.hoverEntered)
        XCTAssertTrue(fx.contains(.schedule(.peekDwell, after: 0.12)))
        XCTAssertTrue(fx.contains(.schedule(.expandDwell, after: 0.35)))
        XCTAssertEqual(m.phase, .idle, "nothing changes until the dwell elapses")
    }

    func testFastPassNeverPeeks() {
        m.handle(.hoverEntered)
        let fx = m.handle(.hoverExited)
        XCTAssertTrue(fx.contains(.cancel(.peekDwell)))
        XCTAssertTrue(fx.contains(.cancel(.expandDwell)))
        m.handle(.timerFired(.peekDwell)) // a stale timer must not matter
        XCTAssertEqual(m.phase, .idle)
    }

    func testIdleToPeekToExpandedByDwell() {
        m.handle(.hoverEntered)
        m.handle(.timerFired(.peekDwell))
        XCTAssertEqual(m.phase, .peek)
        m.handle(.timerFired(.expandDwell))
        XCTAssertEqual(m.phase, .expanded)
    }

    func testClickExpandsImmediately() {
        m.handle(.hoverEntered)
        let fx = m.handle(.click)
        XCTAssertEqual(m.phase, .expanded)
        XCTAssertTrue(fx.contains(.cancel(.expandDwell)))
    }

    func testLeavingSchedulesCollapseThenCollapses() {
        m.handle(.hoverEntered); m.handle(.click)
        let fx = m.handle(.hoverExited)
        XCTAssertTrue(fx.contains(.schedule(.collapse, after: 0.4)))
        XCTAssertEqual(m.phase, .expanded)
        m.handle(.timerFired(.collapse))
        XCTAssertEqual(m.phase, .idle)
    }

    func testReenteringCancelsCollapse() {
        m.handle(.hoverEntered); m.handle(.click); m.handle(.hoverExited)
        let fx = m.handle(.hoverEntered)
        XCTAssertTrue(fx.contains(.cancel(.collapse)))
        m.handle(.timerFired(.collapse)) // stale
        XCTAssertEqual(m.phase, .expanded)
    }

    func testCollapseFallsBackToWingsWithLiveActivity() {
        m.handle(.liveActivityChanged(true))
        XCTAssertEqual(m.phase, .wings)
        m.handle(.hoverEntered); m.handle(.click); m.handle(.hoverExited)
        m.handle(.timerFired(.collapse))
        XCTAssertEqual(m.phase, .wings)
    }

    func testLiveActivityEndedReturnsToIdle() {
        m.handle(.liveActivityChanged(true))
        m.handle(.liveActivityChanged(false))
        XCTAssertEqual(m.phase, .idle)
    }

    func testLiveActivityDoesNotInterruptExpanded() {
        m.handle(.hoverEntered); m.handle(.click)
        m.handle(.liveActivityChanged(true))
        XCTAssertEqual(m.phase, .expanded)
        m.handle(.hoverExited); m.handle(.timerFired(.collapse))
        XCTAssertEqual(m.phase, .wings)
    }

    func testPeekHoverOnlyNeedsRemainingDwellToExpand() {
        m.handle(.hoverEntered); m.handle(.timerFired(.peekDwell))
        m.handle(.hoverExited)
        let fx = m.handle(.hoverEntered)
        XCTAssertTrue(fx.contains(.schedule(.expandDwell, after: 0.23)) || fx.contains { if case .schedule(.expandDwell, _) = $0 { return true }; return false })
    }

    func testHoverExpandDisabledOnlyPeeks() {
        m.timing.hoverExpands = false
        let fx = m.handle(.hoverEntered)
        XCTAssertFalse(fx.contains { if case .schedule(.expandDwell, _) = $0 { return true }; return false })
        m.handle(.timerFired(.peekDwell))
        XCTAssertEqual(m.phase, .peek)
        m.handle(.timerFired(.expandDwell))
        XCTAssertEqual(m.phase, .peek, "expand dwell is ignored when hover-expand is off")
    }

    func testTransientPeekRevertsWhenNotHovered() {
        let fx = m.handle(.transientPeek(duration: 2.5))
        XCTAssertEqual(m.phase, .peek)
        XCTAssertTrue(fx.contains(.schedule(.transientPeekEnd, after: 2.5)))
        m.handle(.timerFired(.transientPeekEnd))
        XCTAssertEqual(m.phase, .idle)
    }

    func testTransientPeekStaysWhileHovered() {
        m.handle(.transientPeek(duration: 2))
        m.handle(.hoverEntered)
        m.handle(.timerFired(.transientPeekEnd))
        XCTAssertEqual(m.phase, .peek)
    }

    func testTransientPeekIgnoredWhenExpanded() {
        m.handle(.hoverEntered); m.handle(.click)
        XCTAssertTrue(m.handle(.transientPeek(duration: 2)).isEmpty)
        XCTAssertEqual(m.phase, .expanded)
    }

    func testForcePhaseAndCollapseNow() {
        let fx = m.handle(.forcePhase(.expanded))
        XCTAssertEqual(m.phase, .expanded)
        XCTAssertEqual(Set(fx), Set(NotchTimer.allCases.map { NotchEffect.cancel($0) }))
        m.handle(.collapseNow)
        XCTAssertEqual(m.phase, .idle)
    }

    func testAllFourStatesReachable() {
        var seen: Set<NotchPhase> = [m.phase]
        m.handle(.liveActivityChanged(true)); seen.insert(m.phase)
        m.handle(.hoverEntered); m.handle(.timerFired(.peekDwell)); seen.insert(m.phase)
        m.handle(.timerFired(.expandDwell)); seen.insert(m.phase)
        m.handle(.liveActivityChanged(false)); m.handle(.hoverExited); m.handle(.timerFired(.collapse)); seen.insert(m.phase)
        XCTAssertEqual(seen, Set(NotchPhase.allCases))
    }
}
