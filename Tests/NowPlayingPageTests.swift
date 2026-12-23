import XCTest
@testable import SmartNotch

final class NowPlayingPageTests: XCTestCase {
    private let deck = Tonearm(in: CGSize(width: 680, height: 149), scale: 1)

    private func distance(_ p: CGPoint) -> CGFloat { hypot(p.x - deck.center.x, p.y - deck.center.y) }

    func testNeedleMovesFromOuterGrooveToLabel() {
        XCTAssertEqual(distance(deck.needle(at: deck.angle(at: 0))), deck.outer, accuracy: 0.01)
        XCTAssertEqual(distance(deck.needle(at: deck.angle(at: 1))), deck.inner, accuracy: 0.01)
    }

    func testDraggingToTheNeedleKeepsTheSongWhereItIs() {
        for p in [0, 0.1, 0.37, 0.5, 0.82, 1] {
            XCTAssertEqual(deck.progress(at: deck.needle(at: deck.angle(at: p))), p, accuracy: 1e-6)
        }
    }

    func testDragsOffTheRecordStayInTheSong() {
        XCTAssertEqual(deck.progress(at: CGPoint(x: 600, y: 0)), 0)
        XCTAssertEqual(deck.progress(at: deck.center), 1)
    }

    /// The needle is the seek handle, so it has to stay on the page, at every artwork size.
    func testNeedleStaysOnThePage() {
        let size = CGSize(width: 680, height: 149)
        for scale in [0.6, 1, 1.4] {
            let deck = Tonearm(in: size, scale: scale)
            for p in stride(from: 0.0, through: 1, by: 0.1) {
                let n = deck.needle(at: deck.angle(at: p))
                XCTAssert(n.x.isFinite && n.y.isFinite)
                XCTAssert(CGRect(origin: .zero, size: size).contains(n), "scale \(scale), progress \(p): \(n)")
            }
        }
    }

    func testParkedArmIsClearOfTheRecord() {
        XCTAssertGreaterThan(distance(deck.needle(at: deck.parked)), deck.radius)
    }

    func testFace() {
        let synced = LyricsService.State.loaded(Lyrics(synced: [LyricLine(time: 1, text: "la")]))
        let words = LyricsService.State.loaded(Lyrics(plain: "la la"))
        let instrumental = LyricsService.State.loaded(Lyrics(instrumental: true))
        func face(_ s: LyricsService.State, expanded: Bool = true, open: Bool = true) -> NowPlayingFace {
            .shown(expanded: expanded, panelOpen: open, state: s)
        }
        XCTAssertEqual(face(synced, expanded: false), .turntable, "the turntable is the default")
        XCTAssertEqual(face(synced), .singAlong)
        XCTAssertEqual(face(words), .singAlong)
        XCTAssertEqual(face(.loading), .singAlong, "no flicker between songs")
        XCTAssertEqual(face(instrumental), .turntable)
        XCTAssertEqual(face(.unavailable), .turntable)
        XCTAssertEqual(face(synced, open: false), .turntable)
    }

    /// Core Animation takes the short way between two transforms, so a turn needs steps well under
    /// 180°. (0° straight to 360° is no movement at all: the record stood still.)
    func testTheRecordActuallyTurns() {
        let steps = SleeveAndDisc.turning.steps.map(\.degrees)
        XCTAssertEqual(steps.first, 0)
        XCTAssertEqual(steps.last ?? 0, 360, accuracy: 1e-6)
        for (a, b) in zip(steps, steps.dropFirst()) {
            XCTAssertGreaterThan(b, a)
            XCTAssertLessThan(b - a, 90)
        }
    }

    func testOnlyAFullWidthPlayerMakesThePageTaller() {
        XCTAssertEqual(WidgetCatalog.height(.nowPlaying, size: .full), .tall)
        XCTAssertEqual(WidgetCatalog.height(.nowPlaying, size: .large), .regular)
    }
}
