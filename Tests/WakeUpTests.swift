import XCTest
@testable import SmartNotch

/// The first launch's wake-up animation, checked frame by frame.
final class WakeUpTests: XCTestCase {
    private let notches = [CGSize(width: 208, height: 37), CGSize(width: 185, height: 32), CGSize(width: 170, height: 24)]
    private func times(_ from: Double = 0, _ to: Double = WakeUpTimeline.duration) -> [Double] { Array(stride(from: from, through: to, by: 1 / 60)) }

    func testNothingGivesItAwayBeforeTheFirstKnock() {
        for notch in notches {
            let line = WakeUpTimeline(notch: notch)
            for t in times(0, 0.44) {
                XCTAssertEqual(line.body(t), .init(half: notch.width / 2, height: notch.height))
            }
            for t in times(0, WakeUpTimeline.burstAt - 0.01) {
                XCTAssertEqual(line.face(t).opacity, 0)
                XCTAssertTrue(line.burstDust(t).isEmpty && line.clingingDust(t).isEmpty, "no dust before it bursts out")
                XCTAssertNil(line.rays(t))
                XCTAssertEqual(line.flash(t) + line.warmth(t), 0)
            }
        }
    }

    /// A MacBook has no screen where the camera is.
    func testTheFaceNeverCrossesTheCamera() {
        for notch in notches {
            let line = WakeUpTimeline(notch: notch)
            for t in times() {
                let f = line.face(t)
                guard f.opacity > 0.05 else { continue }
                let top = f.at.y - 11 * f.scale + f.gaze.dy * f.scale, right = f.at.x + 26 * f.scale
                XCTAssertTrue(top > notch.height - 3 || right < -notch.width / 2 + 2 || t > WakeUpTimeline.settleAt,
                              "\(notch) at \(t): top \(top), right \(right)")
            }
        }
    }

    func testTheFaceStaysInsideTheNotch() {
        for notch in notches {
            let line = WakeUpTimeline(notch: notch)
            for t in times(WakeUpTimeline.burstAt) where line.face(t).opacity > 0.05 {
                let f = line.face(t), b = line.body(t)
                let chin = f.mouth > 0.02 ? 15 + 17 * f.mouth * 0.95 : 11
                XCTAssertLessThan(f.at.y + chin * f.scale, b.height, "at \(t)")
                XCTAssertGreaterThan(f.at.x - 26 * f.scale, b.x - b.half, "at \(t)")
            }
        }
    }

    /// Never smaller than the camera housing, which would show through on a Mac with a real one.
    func testNeverShrinksIntoTheHardware() {
        for notch in notches {
            let line = WakeUpTimeline(notch: notch)
            for t in times() { XCTAssertGreaterThanOrEqual(line.body(t).height, notch.height, "at \(t)") }
        }
    }

    func testEndsExactlyWhereTheHelloWingsAre() {
        let line = WakeUpTimeline(notch: notches[0], wing: 118, eyesInset: 26)
        let b = line.body(WakeUpTimeline.duration), f = line.face(WakeUpTimeline.duration)
        XCTAssertEqual(b.half, 104 + 118, accuracy: 0.5)
        XCTAssertEqual(b.height, 37, accuracy: 0.5)
        XCTAssertEqual(b.topRadius, 0, accuracy: 0.1); XCTAssertEqual(b.bottomRadius, 9, accuracy: 0.1)
        XCTAssertEqual(f.at.x, -104 - 118 + 26, accuracy: 0.5); XCTAssertEqual(f.at.y, 18.5, accuracy: 0.5)
        XCTAssertEqual(f.scale, WakeUpTimeline.Face.beside.scale, accuracy: 0.01)
        XCTAssertTrue(f.happy); XCTAssertEqual(f.mouth, 0)
        XCTAssertEqual(line.smallHello(WakeUpTimeline.duration), 1)
    }

    func testTheStory() {
        let line = WakeUpTimeline()
        XCTAssertTrue(line.face(3).squeezed, "bursts out with its eyes screwed shut")
        XCTAssertEqual(line.face(3.6).cross, 1, "then glares")
        XCTAssertLessThan(line.face(3.8).gaze.dy, -5, "up at the camera")
        XCTAssertTrue(line.face(WakeUpTimeline.sneezeAt).squeezed)
        XCTAssertLessThan(line.body(5.05).height, line.body(4.9).height, "the sneeze throws it back")
        XCTAssertFalse(line.clingingDust(4.5).isEmpty)
        XCTAssertTrue(line.clingingDust(6.1).isEmpty, "clean by the time it says hello")
        XCTAssertGreaterThan(line.face(5.9).left, 1, "wide-eyed")
        XCTAssertNil(line.letter(0, of: 6, x: 0, WakeUpTimeline.helloAt))
        XCTAssertGreaterThan(line.face(6.7).mouth, 0.9)
        XCTAssertNotNil(line.letter(5, of: 6, x: 0, 7))
        XCTAssertEqual(WakeUpView.word.count, 6)
    }

    func testReduceMotionOnlyFadesBlinksAndSmiles() {
        XCTAssertEqual(WakeUpTimeline.quietFace(0).opacity, 0)
        XCTAssertFalse(WakeUpTimeline.quietFace(1).happy)
        XCTAssertEqual(WakeUpTimeline.quietFace(1.3).left, 0, accuracy: 0.01)
        XCTAssertEqual(WakeUpTimeline.quietFace(HelloTimeline.settled), .beside)
    }
}

/// The stand-in and the notch it covers, on a pretend display far off screen.
@MainActor
final class WakeUpControllerTests: XCTestCase {
    private var notch: NotchWindowController!
    private var handovers = 0
    private let screen = CGRect(x: -20_000, y: -20_000, width: 1512, height: 982)
    private lazy var middle = CGPoint(x: screen.midX, y: screen.maxY - 10)

    override func setUp() async throws {
        handovers = 0
        let metrics = NotchMetrics(displayID: 987_654, screenFrame: screen,
                                   notchRect: CGRect(x: screen.midX - 104, y: screen.maxY - 37, width: 208, height: 37), isSynthetic: true)
        notch = NotchWindowController(metrics: metrics, content: .empty, timing: HoverTiming())
    }
    override func tearDown() async throws { notch.close() }

    private func playing() -> WakeUpController {
        let w = WakeUpController()
        w.tracker.simulatedCursor = .zero   // never the real pointer
        w.play(on: notch, wing: 100) { self.handovers += 1 }
        return w
    }

    func testTheRealNotchSleepsUntilItIsOver() {
        let w = playing()
        XCTAssertTrue(w.isPlaying && notch.isAsleep)
        XCTAssertEqual(handovers, 0)
        w.finish(fading: false)
        XCTAssertFalse(w.isPlaying || notch.isAsleep)
        XCTAssertEqual(notch.panel.alphaValue, 1)
        XCTAssertEqual(handovers, 1, "the introduction still starts")
        w.finish(fading: false)
        XCTAssertEqual(handovers, 1)
    }

    func testOnlyAClickOnTheNotchSkipsIt() {
        let w = playing()
        w.tracker.simulatedCursor = CGPoint(x: screen.midX, y: screen.maxY - 300)
        w.tracker.simulateClick()
        XCTAssertTrue(w.isPlaying)
        w.tracker.simulatedCursor = middle
        w.tracker.simulateClick()
        XCTAssertFalse(w.isPlaying)
        XCTAssertEqual(handovers, 1)
    }

    func testStopsWhenItsNotchIsHiddenOrGone() {
        var w = playing()
        w.checkNotch(in: [987_654: notch])
        XCTAssertTrue(w.isPlaying)
        w.checkNotch(in: [:])
        XCTAssertFalse(w.isPlaying)
        w = playing()
        notch.setSuppressed(true)
        w.checkNotch(in: [987_654: notch])
        XCTAssertFalse(w.isPlaying || notch.isAsleep)
        XCTAssertEqual(handovers, 2)
    }

    func testPlaysToTheEndAndHandsOverOnce() async throws {
        let w = playing()
        try await Task.sleep(nanoseconds: UInt64((WakeUpController.lead + WakeUpTimeline.settleAt + 0.3) * 1e9))
        XCTAssertEqual(handovers, 1)
        XCTAssertTrue(w.isPlaying, "still moving into place")
        try await Task.sleep(nanoseconds: 1_200_000_000)
        XCTAssertFalse(w.isPlaying || notch.isAsleep)
        XCTAssertEqual(handovers, 1)
    }
}
