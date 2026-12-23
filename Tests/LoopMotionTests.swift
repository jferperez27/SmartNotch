import XCTest
@testable import SmartNotch

/// The loops Core Animation plays must match the motion they replaced, and repeat without a jump.
final class LoopMotionTests: XCTestCase {
    func testMarqueeLoopFollowsTheSamePathAsTheMath() {
        let overflow: CGFloat = 56
        let m = MarqueeMath.motion(overflow: overflow, start: 0)
        let times = m.keyTimes ?? []
        XCTAssertEqual(times.count, m.steps.count)
        XCTAssertEqual(times.first, 0)
        XCTAssertEqual(times.last ?? 0, 1, accuracy: 1e-9)
        XCTAssertEqual(times, times.sorted())
        for (t, s) in zip(times.dropLast(), m.steps) {
            XCTAssertEqual(-s.x, MarqueeMath.offset(at: t * m.duration, overflow: overflow), accuracy: 0.01)
        }
    }

    func testVisualizerLoopHasNoSeam() {
        for bar in 0..<4 {
            XCTAssertEqual(VisualizerBars.level(bar: bar, t: 0, playing: true),
                           VisualizerBars.level(bar: bar, t: VisualizerBars.loop, playing: true), accuracy: 1e-6)
        }
        XCTAssertEqual(VisualizerBars.level(bar: 1, t: 3, playing: false), VisualizerBars.resting)
    }

    /// AppKit anchors a view's layer at its corner; spinning must still be about the middle.
    func testTransformKeepsTheCenterWhateverTheAnchor() {
        let size = CGSize(width: 20, height: 10)
        for anchor in [CGPoint.zero, CGPoint(x: 0.5, y: 0.5), CGPoint(x: 0, y: 1)] {
            let t = LoopMotion.transform(.init(x: 3, scale: 1.2, degrees: 90), size: size, anchor: anchor)
            let center = CGPoint(x: (0.5 - anchor.x) * size.width, y: (0.5 - anchor.y) * size.height)
            let moved = center.applying(CATransform3DGetAffineTransform(t))
            XCTAssertEqual(moved.x, center.x + 3, accuracy: 1e-6)
            XCTAssertEqual(moved.y, center.y, accuracy: 1e-6)
        }
    }

    @MainActor func testTemperatureIsReadLessOftenForAWing() {
        XCTAssertEqual(StatsWorker.sensorInterval(for: [.sensors, .cpu]), StatsWorker.wingSensorInterval)
        XCTAssertEqual(StatsWorker.sensorInterval(for: [.sensors, .processes]), StatsWorker.sensorInterval)
    }
}
