import XCTest
@testable import SmartNotch

@MainActor
final class WingInstrumentsTests: XCTestCase {
    private func config(_ left: WidgetKind, _ right: WidgetKind) -> DisplayConfig {
        var c = DisplayConfig()
        c.rules.wingsOnlyWhilePlaying = false
        c.slots.leftWing = left; c.slots.rightWing = right
        c.extras.agents = true; c.extras.timer = true
        return c
    }

    func testSameWidgetOnBothSidesIsDrawnOnce() {
        let p = WingPlanner.plan(config: config(.cpu, .cpu), state: RuntimeState())
        XCTAssertTrue(p.leftLive)
        XCTAssertEqual(p.rightWidth, 0)
        let both = WingPlanner.plan(config: config(.rotating, .rotating), state: RuntimeState())
        XCTAssertTrue(both.leftLive && both.rightLive, "two rotations show different items")
    }

    func testRunningTimerStillClaimsTheRightWingOfADuplicate() {
        let p = WingPlanner.plan(config: config(.clock, .clock), state: RuntimeState(timerRunning: true))
        XCTAssertEqual(p.right, .timer)
        XCTAssertTrue(p.rightLive)
    }

    func testAgentsWingWidensOnlyWhileOneWaits() {
        let c = config(.none, .agents)
        XCTAssertEqual(WingPlanner.plan(config: c, state: RuntimeState(agentsActive: true)).rightWidth, WidgetKind.agents.wingWidth)
        XCTAssertEqual(WingPlanner.plan(config: c, state: RuntimeState(agentsActive: true, agentWaiting: true)).rightWidth, WingPlan.agentWaitingWidth)
        XCTAssertEqual(WingPlanner.plan(config: config(.none, .clock), state: RuntimeState(agentWaiting: true)).rightWidth, WidgetKind.clock.wingWidth)
    }

    func testArtKeepsTitleAndArtistBesideEveryOtherWidget() {
        for other in WidgetKind.allCases where other != .none && !other.usesMedia {
            XCTAssertGreaterThanOrEqual(other.wingWidth - WingsContainer.edgeInset, ArtWing.titleThreshold, "\(other)")
        }
    }

    func testPillarsAreGroupedToFitAWing() {
        let few = (0..<8).map { CoreLoad(index: $0, usage: 10, isEfficiency: $0 < 4) }
        XCTAssertEqual(WingLogic.pillars(few), few)
        let many = (0..<14).map { CoreLoad(index: $0, usage: $0 < 4 ? 20 : 80, isEfficiency: $0 < 4) }
        let shown = WingLogic.pillars(many)
        XCTAssertEqual(shown.count, 8)
        XCTAssertEqual(Set(shown.map(\.id)).count, 8, "ids stay unique")
        XCTAssertTrue(shown.allSatisfy { abs($0.usage - ($0.isEfficiency ? 20 : 80)) < 0.001 }, "kinds are never averaged together")
        XCTAssertTrue(shown.contains(where: \.isEfficiency))
        XCTAssertEqual(WingLogic.pillars((0..<12).map { CoreLoad(index: $0, usage: 50, isEfficiency: false) }).count, 8)
    }

    func testEventCountdown() {
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        XCTAssertEqual(WingLogic.until(now, now: now), "Now")
        XCTAssertEqual(WingLogic.until(now.addingTimeInterval(7.2 * 60), now: now), "8m")
        XCTAssertEqual(WingLogic.until(now.addingTimeInterval(3600), now: now), "60m")
        XCTAssertFalse(WingLogic.until(now.addingTimeInterval(7200), now: now).hasSuffix("m"))
        XCTAssertEqual(WingLogic.approach(minutes: -1), 0)
        XCTAssertEqual(WingLogic.approach(minutes: 40), 1)
    }
}
