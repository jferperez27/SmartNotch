import XCTest
@testable import SmartNotch

final class NotchGeometryTests: XCTestCase {
    // 14" MacBook Pro-like: 1512x982 points, 32pt safe area, 185pt wide notch.
    private func notchedScreen(id: CGDirectDisplayID = 1, origin: CGPoint = .zero) -> ScreenInfo {
        let frame = CGRect(origin: origin, size: CGSize(width: 1512, height: 982))
        let side = (1512 - 185) / 2.0
        return ScreenInfo(displayID: id, frame: frame,
                          visibleFrame: CGRect(x: frame.minX, y: frame.minY, width: 1512, height: 950),
                          safeAreaTop: 32,
                          auxiliaryTopLeft: CGRect(x: 0, y: 950, width: side, height: 32),
                          auxiliaryTopRight: CGRect(x: side + 185, y: 950, width: side, height: 32),
                          isBuiltIn: true)
    }

    private func plainScreen(id: CGDirectDisplayID = 2, origin: CGPoint = CGPoint(x: 1512, y: 0)) -> ScreenInfo {
        let frame = CGRect(origin: origin, size: CGSize(width: 1920, height: 1080))
        return ScreenInfo(displayID: id, frame: frame,
                          visibleFrame: CGRect(x: frame.minX, y: frame.minY, width: 1920, height: 1056))
    }

    func testHardwareNotchRect() throws {
        let m = try XCTUnwrap(NotchGeometry.metrics(for: notchedScreen(), syntheticEnabled: false))
        XCTAssertFalse(m.isSynthetic)
        XCTAssertEqual(m.notchRect.width, 185, accuracy: 0.001)
        XCTAssertEqual(m.notchRect.height, 32, accuracy: 0.001)
        XCTAssertEqual(m.notchRect.midX, 756, accuracy: 0.001)
        XCTAssertEqual(m.notchRect.maxY, 982, accuracy: 0.001, "notch must be flush with the top edge")
    }

    func testNotchOnSecondaryDisplayOffsetOrigin() throws {
        let m = try XCTUnwrap(NotchGeometry.metrics(for: notchedScreen(origin: CGPoint(x: -1512, y: 200)), syntheticEnabled: false))
        XCTAssertEqual(m.notchRect.midX, -1512 + 756, accuracy: 0.001)
        XCTAssertEqual(m.notchRect.maxY, 200 + 982, accuracy: 0.001)
    }

    func testNoNotchWithoutSyntheticReturnsNil() {
        XCTAssertNil(NotchGeometry.metrics(for: plainScreen(), syntheticEnabled: false))
    }

    func testSyntheticPillCenteredAtTopOfPlainDisplay() throws {
        let screen = plainScreen()
        let m = try XCTUnwrap(NotchGeometry.metrics(for: screen, syntheticEnabled: true))
        XCTAssertTrue(m.isSynthetic)
        XCTAssertEqual(m.notchRect.midX, screen.frame.midX, accuracy: 0.001)
        XCTAssertEqual(m.notchRect.maxY, screen.frame.maxY, accuracy: 0.001)
        XCTAssertEqual(m.notchRect.height, 24, accuracy: 0.001, "uses the menu bar height")
    }

    func testSafeAreaWithoutAuxAreasIsNotANotch() {
        var s = plainScreen()
        s.safeAreaTop = 30
        XCTAssertNil(NotchGeometry.hardwareNotch(for: s))
    }

    func testPanelFrameCenteredOnNotchAndPinnedToTop() throws {
        let m = try XCTUnwrap(NotchGeometry.metrics(for: notchedScreen(), syntheticEnabled: false))
        let f = NotchGeometry.panelFrame(for: m, panelSize: CGSize(width: 680, height: 232))
        XCTAssertEqual(f.midX, m.notchRect.midX, accuracy: 0.001)
        XCTAssertEqual(f.maxY, 982, accuracy: 0.001)
    }

    func testPanelFrameClampedToScreen() throws {
        var s = plainScreen()
        s.frame = CGRect(x: 0, y: 0, width: 500, height: 800)
        let m = try XCTUnwrap(NotchGeometry.metrics(for: s, syntheticEnabled: true))
        let f = NotchGeometry.panelFrame(for: m, panelSize: CGSize(width: 680, height: 232))
        XCTAssertGreaterThanOrEqual(f.minX, 0)
    }

    // MARK: Display connect / disconnect planning

    func testPlanAddsNewDisplays() {
        let plan = NotchGeometry.plan(screens: [notchedScreen(), plainScreen()], existing: [:], syntheticEnabled: true)
        XCTAssertEqual(Set(plan.add.map(\.displayID)), [1, 2])
        XCTAssertTrue(plan.remove.isEmpty)
    }

    func testPlanRemovesDisconnectedDisplay() throws {
        let m1 = try XCTUnwrap(NotchGeometry.metrics(for: notchedScreen(), syntheticEnabled: true))
        let m2 = try XCTUnwrap(NotchGeometry.metrics(for: plainScreen(), syntheticEnabled: true))
        let plan = NotchGeometry.plan(screens: [notchedScreen()], existing: [1: m1, 2: m2], syntheticEnabled: true)
        XCTAssertEqual(plan.remove, [2])
        XCTAssertTrue(plan.add.isEmpty)
        XCTAssertTrue(plan.update.isEmpty)
    }

    func testPlanUpdatesWhenGeometryChanges() throws {
        let m1 = try XCTUnwrap(NotchGeometry.metrics(for: plainScreen(), syntheticEnabled: true))
        var moved = plainScreen()
        moved.frame.origin.x = 2000
        let plan = NotchGeometry.plan(screens: [moved], existing: [2: m1], syntheticEnabled: true)
        XCTAssertEqual(plan.update.map(\.displayID), [2])
    }

    func testPlanDropsSyntheticWhenDisabled() throws {
        let m2 = try XCTUnwrap(NotchGeometry.metrics(for: plainScreen(), syntheticEnabled: true))
        let plan = NotchGeometry.plan(screens: [plainScreen()], existing: [2: m2], syntheticEnabled: false)
        XCTAssertEqual(plan.remove, [2])
    }

    func testPlanRespectsPerDisplayDisable() {
        let plan = NotchGeometry.plan(screens: [notchedScreen(), plainScreen()], existing: [:],
                                      syntheticEnabled: true, isEnabled: { $0 != 2 })
        XCTAssertEqual(plan.add.map(\.displayID), [1])
    }

    func testPlanWithNoScreensRemovesEverything() throws {
        let m1 = try XCTUnwrap(NotchGeometry.metrics(for: notchedScreen(), syntheticEnabled: true))
        let plan = NotchGeometry.plan(screens: [], existing: [1: m1], syntheticEnabled: true)
        XCTAssertEqual(plan.remove, [1])
    }
}

final class NotchLayoutTests: XCTestCase {
    func testIdleBodyMatchesNotchExactly() {
        let l = NotchLayout(notch: CGSize(width: 185, height: 32))
        XCTAssertEqual(l.bodySize(for: .idle), CGSize(width: 185, height: 32))
        XCTAssertEqual(l.topRadius(for: .idle), 0)
        XCTAssertEqual(l.frameSize(for: .idle), CGSize(width: 185, height: 32))
    }

    func testPhasesGrowMonotonically() {
        var l = NotchLayout(notch: CGSize(width: 185, height: 32))
        l.leftWing = 50; l.rightWing = 50
        let sizes = NotchPhase.allCases.map { l.bodySize(for: $0) }
        for (a, b) in zip(sizes, sizes.dropFirst()) {
            XCTAssertGreaterThanOrEqual(b.width, a.width)
            XCTAssertGreaterThanOrEqual(b.height, a.height)
        }
    }

    func testExpandedHeightWithinBudget() {
        let l = NotchLayout(notch: CGSize(width: 185, height: 32))
        XCTAssertLessThanOrEqual(l.bodySize(for: .expanded).height, 200)
        // The tallest expanded body plus the dock still fits the fixed panel.
        var tall = l
        tall.expandedSize.height = PageHeight.extraTall.rawValue
        tall.dockHeight = 34
        let needed = tall.frameSize(for: .expanded).height + tall.accessoryHeight(for: .expanded)
        XCTAssertLessThanOrEqual(needed, NotchWindowController.panelSize.height)
        XCTAssertLessThanOrEqual(tall.frameSize(for: .expanded).width, NotchWindowController.panelSize.width)
    }

    func testAsymmetricWingsShiftBody() {
        var l = NotchLayout(notch: CGSize(width: 185, height: 32))
        l.leftWing = 60; l.rightWing = 0
        XCTAssertEqual(l.xOffset(for: .wings), -30)
        let m = NotchMetrics(displayID: 1, screenFrame: CGRect(x: 0, y: 0, width: 1000, height: 800),
                             notchRect: CGRect(x: 407.5, y: 768, width: 185, height: 32), isSynthetic: false)
        let r = l.bodyRect(for: .wings, metrics: m)
        XCTAssertEqual(r.minX, 500 - 92.5 - 60, accuracy: 0.001)
        XCTAssertEqual(r.maxX, 500 + 92.5, accuracy: 0.001)
        XCTAssertEqual(r.maxY, 800, accuracy: 0.001)
    }
}
