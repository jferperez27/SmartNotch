import XCTest
@testable import SmartNotch

/// The two wings never show the same thing at the same time.
final class RotationDedupTests: XCTestCase {
    private let configured: [WidgetKind] = [.nowPlayingTitle, .memory, .nextEvent]

    func testAgentsJoinTheRotationFirstWhileActive() {
        let plan = WingPlan(left: .rotating, right: .cpu, leftLive: true, rightLive: true)
        XCTAssertEqual(WingPlanner.rotationItems(configured: configured, plan: plan, agentsActive: true, agentsInRotation: true),
                       [.agents, .nowPlayingTitle, .memory, .nextEvent])
        XCTAssertEqual(WingPlanner.rotationItems(configured: configured, plan: plan, agentsActive: false, agentsInRotation: true), configured)
        XCTAssertEqual(WingPlanner.rotationItems(configured: configured, plan: plan, agentsActive: true, agentsInRotation: false), configured)
    }

    func testNothingAFixedWingShowsIsRotated() {
        let agentsWing = WingPlan(left: .rotating, right: .agents, leftLive: true, rightLive: true)
        XCTAssertEqual(WingPlanner.rotationItems(configured: configured, plan: agentsWing, agentsActive: true, agentsInRotation: true),
                       configured, "the agents wing already shows them")
        let memoryWing = WingPlan(left: .memory, right: .rotating, leftLive: true, rightLive: true)
        XCTAssertEqual(WingPlanner.rotationItems(configured: configured, plan: memoryWing, agentsActive: false, agentsInRotation: true),
                       [.nowPlayingTitle, .nextEvent])
        let idleAgentsWing = WingPlan(left: .rotating, right: .agents, leftLive: true, rightLive: false)
        XCTAssertEqual(WingPlanner.rotationItems(configured: [.memory, .agents], plan: idleAgentsWing, agentsActive: false, agentsInRotation: true),
                       [.memory, .agents], "a wing that isn't showing doesn't count")
        let onlyDup = WingPlan(left: .rotating, right: .memory, leftLive: true, rightLive: true)
        XCTAssertEqual(WingPlanner.rotationItems(configured: [.memory], plan: onlyDup, agentsActive: false, agentsInRotation: true),
                       [.clock], "never empty")
    }

    func testTwoRotatingWingsNeverMatch() {
        for count in 2...6 {
            let off = WingPlanner.rotationOffset(rightWing: true, bothRotating: true, count: count)
            for tick in 0..<(count * 3) {
                XCTAssertNotEqual(tick % count, (tick + off) % count, "count \(count), tick \(tick)")
            }
        }
        XCTAssertEqual(WingPlanner.rotationOffset(rightWing: false, bothRotating: true, count: 4), 0)
        XCTAssertEqual(WingPlanner.rotationOffset(rightWing: true, bothRotating: false, count: 4), 0)
        XCTAssertEqual(WingPlanner.rotationOffset(rightWing: true, bothRotating: true, count: 1), 0)
    }
}

/// Agents at work and music playing both get a wing: media left, agents right.
final class AgentMediaPriorityTests: XCTestCase {
    private func config(_ left: WidgetKind, _ right: WidgetKind) -> DisplayConfig {
        var c = DisplayConfig()
        c.extras.agents = true; c.extras.timer = true
        c.slots.leftWing = left; c.slots.rightWing = right
        return c
    }
    private func plan(_ c: DisplayConfig, agents: Bool = true, playing: Bool = true, timer: Bool = false) -> WingPlan {
        WingPlanner.plan(config: c, state: RuntimeState(mediaPlaying: playing, hasTrack: playing, timerRunning: timer, agentsActive: agents))
    }

    func testAgentsTakeTheRotatingWingAndMediaTheLeft() {
        let p = plan(config(.agents, .rotating))
        XCTAssertEqual(p.left, .nowPlayingArt); XCTAssertEqual(p.right, .agents)
        XCTAssertTrue(p.leftLive); XCTAssertTrue(p.rightLive)
    }

    func testOnlyWhileBothAreGoing() {
        XCTAssertEqual(plan(config(.agents, .rotating), playing: false).left, .agents, "no music: the user's wings")
        XCTAssertEqual(plan(config(.agents, .rotating), playing: false).right, .rotating)
        XCTAssertEqual(plan(config(.agents, .rotating), agents: false).right, .rotating, "no agents: the user's wings")
        var off = config(.agents, .rotating); off.extras.agents = false
        XCTAssertEqual(plan(off).right, .rotating, "agents switched off")
    }

    func testKeepsTheUsersOwnMediaWidget() {
        let p = plan(config(.rotating, .visualizer))
        XCTAssertEqual(p.left, .visualizer); XCTAssertEqual(p.right, .agents)
    }

    func testWingsThatAlreadyShowBothAreLeftAlone() {
        let p = plan(config(.agents, .nowPlayingTitle))
        XCTAssertEqual(p.left, .agents); XCTAssertEqual(p.right, .nowPlayingTitle)
        let q = plan(config(.nowPlayingArt, .agents))
        XCTAssertEqual(q.left, .nowPlayingArt); XCTAssertEqual(q.right, .agents)
    }

    func testARunningTimerKeepsItsWing() {
        let p = plan(config(.agents, .rotating), timer: true)
        XCTAssertEqual(p.right, .timer)
        XCTAssertEqual(p.left, .agents)
    }
}
