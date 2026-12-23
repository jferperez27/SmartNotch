import XCTest
@testable import SmartNotch

@MainActor
final class SymmetricWingsTests: XCTestCase {
    private func config(left: WidgetKind, right: WidgetKind, symmetric: Bool = true) -> DisplayConfig {
        var c = DisplayConfig()
        c.rules.wingsOnlyWhilePlaying = false
        c.behavior.symmetricWings = symmetric
        c.slots.leftWing = left; c.slots.rightWing = right
        return c
    }

    func testBothLiveWingsShareTheWiderWidth() {
        let p = WingPlanner.plan(config: config(left: .nowPlayingArt, right: .rotating), state: RuntimeState(mediaPlaying: true, hasTrack: true))
        XCTAssertEqual(p.leftWidth, WidgetKind.rotating.wingWidth)
        XCTAssertEqual(p.rightWidth, WidgetKind.rotating.wingWidth)
    }

    func testBalancedLayoutHasNoHorizontalOffset() {
        let p = WingPlanner.plan(config: config(left: .nowPlayingArt, right: .rotating), state: RuntimeState(mediaPlaying: true, hasTrack: true))
        var layout = NotchLayout(notch: CGSize(width: 208, height: 37))
        layout.leftWing = p.leftWidth; layout.rightWing = p.rightWidth
        XCTAssertEqual(layout.xOffset(for: .wings), 0, "shape stays centered under the notch")
    }

    func testTurningSymmetryOffRestoresOwnWidths() {
        let p = WingPlanner.plan(config: config(left: .nowPlayingArt, right: .rotating, symmetric: false),
                                 state: RuntimeState(mediaPlaying: true, hasTrack: true))
        XCTAssertEqual(p.leftWidth, WidgetKind.nowPlayingArt.wingWidth)
        XCTAssertEqual(p.rightWidth, WidgetKind.rotating.wingWidth)
    }

    func testSingleLiveWingIsNotPadded() {
        // Left not live (nothing playing): don't reserve dead space on that side.
        let p = WingPlanner.plan(config: config(left: .nowPlayingArt, right: .cpu), state: RuntimeState())
        XCTAssertEqual(p.leftWidth, 0)
        XCTAssertEqual(p.rightWidth, WidgetKind.cpu.wingWidth)
    }

    func testActivitiesKeepTheirOwnWidths() {
        let a = TransientActivity.charging(percent: 50)
        let p = WingPlanner.plan(config: config(left: .nowPlayingArt, right: .rotating),
                                 state: RuntimeState(mediaPlaying: true, hasTrack: true, activity: a))
        XCTAssertEqual(p.leftWidth, a.wingWidths.left)
        XCTAssertEqual(p.rightWidth, a.wingWidths.right)
    }

    func testRotationDropsTitleWhenOtherWingShowsIt() {
        let items: [WidgetKind] = [.nowPlayingTitle, .memory, .nextEvent]
        let p = WingPlanner.plan(config: config(left: .nowPlayingArt, right: .rotating), state: RuntimeState(mediaPlaying: true, hasTrack: true))
        XCTAssertEqual(WingPlanner.effectiveRotationItems(items, plan: p), [.memory, .nextEvent])
    }

    func testRotationKeepsTitleWhenNothingElseShowsIt() {
        let items: [WidgetKind] = [.nowPlayingTitle, .memory]
        let cpuLeft = WingPlanner.plan(config: config(left: .cpu, right: .rotating), state: RuntimeState(mediaPlaying: true, hasTrack: true))
        XCTAssertEqual(WingPlanner.effectiveRotationItems(items, plan: cpuLeft), items)
        let asym = WingPlanner.plan(config: config(left: .nowPlayingArt, right: .rotating, symmetric: false),
                                    state: RuntimeState(mediaPlaying: true, hasTrack: true))
        XCTAssertEqual(WingPlanner.effectiveRotationItems(items, plan: asym), items, "narrow art-only wing: title stays in rotation")
    }

    func testRotationNeverEmptiedByFiltering() {
        let p = WingPlanner.plan(config: config(left: .nowPlayingArt, right: .rotating), state: RuntimeState(mediaPlaying: true, hasTrack: true))
        XCTAssertEqual(WingPlanner.effectiveRotationItems([.nowPlayingTitle], plan: p), [.nowPlayingTitle])
    }

    func testSymmetricDefaultsOnAndRoundTrips() throws {
        var c = DisplayConfig()
        XCTAssertTrue(c.behavior.symmetricWings)
        c.behavior.symmetricWings = false
        XCTAssertFalse(try ConfigMigrator.decode(try ConfigMigrator.encode(c)).behavior.symmetricWings)
    }
}

@MainActor
final class TitleRoomTests: XCTestCase {
    private func plan(_ left: WidgetKind, _ right: WidgetKind, title: String, symmetric: Bool = true,
                      activity: TransientActivity? = nil) -> WingPlan {
        var c = DisplayConfig()
        c.rules.wingsOnlyWhilePlaying = false
        c.behavior.symmetricWings = symmetric
        c.slots.leftWing = left; c.slots.rightWing = right
        return WingPlanner.plan(config: c, state: RuntimeState(mediaPlaying: true, hasTrack: true, activity: activity,
                                                              titleWidth: TitleRoom.measure(title)))
    }
    private let long = "The Long Way Home (Live)"

    func testShortTitleKeepsTheUsualWidth() {
        XCTAssertEqual(plan(.nowPlayingArt, .rotating, title: "Hey").leftWidth, WidgetKind.rotating.wingWidth)
    }

    func testLongTitleFitsAndBothSidesMatch() {
        let p = plan(.nowPlayingArt, .rotating, title: long)
        XCTAssertGreaterThan(p.leftWidth, WidgetKind.rotating.wingWidth)
        XCTAssertLessThan(p.leftWidth, TitleRoom.maxWing)
        XCTAssertGreaterThanOrEqual(p.leftWidth - WingsContainer.edgeInset - ArtWing.titleInset, TitleRoom.measure(long), "no scrolling")
        XCTAssertEqual(p.leftWidth, p.rightWidth)
    }

    func testVeryLongTitleStopsAtTheLimit() {
        let p = plan(.nowPlayingArt, .rotating, title: String(repeating: "Extended remix ", count: 20))
        XCTAssertEqual(p.leftWidth, TitleRoom.maxWing)
        var l = NotchLayout(notch: CGSize(width: 220, height: 37)); l.leftWing = p.leftWidth; l.rightWing = p.rightWidth
        for phase in [NotchPhase.wings, .peek] {
            XCTAssertLessThanOrEqual(l.frameSize(for: phase).width, NotchWindowController.panelSize.width)
        }
    }

    func testOnlyWingsShowingTheTitleGrow() {
        XCTAssertEqual(plan(.nowPlayingArt, .visualizer, title: long).leftWidth, WidgetKind.nowPlayingArt.wingWidth, "art alone shows no title")
        XCTAssertEqual(plan(.cpu, .clock, title: long).leftWidth, WidgetKind.cpu.wingWidth)
        let p = plan(.nowPlayingTitle, .clock, title: long, symmetric: false)
        XCTAssertGreaterThan(p.leftWidth, WidgetKind.nowPlayingTitle.wingWidth)
        XCTAssertEqual(p.rightWidth, WidgetKind.clock.wingWidth, "sides not matched: only the title's side grows")
    }

    func testAlertsKeepTheirOwnWidths() {
        let a = TransientActivity.charging(percent: 50)
        XCTAssertEqual(plan(.nowPlayingArt, .rotating, title: long, activity: a).leftWidth, a.wingWidths.left)
    }
}
