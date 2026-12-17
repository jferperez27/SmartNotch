import XCTest
@testable import SmartNotch

final class LRCParserTests: XCTestCase {
    func testParsesTimestampsAndSkipsMetadata() {
        let lrc = """
        [ar:Someone]
        [ti:Song]
        [00:12.50]First line
        [00:15.00][01:02.25]Chorus
        [00:20]Third
        [00:25:30]Colon fraction
        """
        let lines = LRCParser.parse(lrc)
        XCTAssertEqual(lines.map(\.text), ["First line", "Chorus", "Third", "Colon fraction", "Chorus"])
        XCTAssertEqual(lines[0].time, 12.5, accuracy: 0.001)
        XCTAssertEqual(lines[2].time, 20, accuracy: 0.001)
        XCTAssertEqual(lines[3].time, 25.3, accuracy: 0.001)
        XCTAssertEqual(lines[4].time, 62.25, accuracy: 0.001)
    }

    func testOffsetShiftsEarlier() {
        let lines = LRCParser.parse("[offset:+500]\n[00:10.00]Line")
        XCTAssertEqual(lines.first?.time ?? -1, 9.5, accuracy: 0.001)
    }

    func testKeepsEmptyLinesAsBreaks() {
        let lines = LRCParser.parse("[00:01.00]A\n[00:05.00]\n[00:08.00]B")
        XCTAssertEqual(lines.map(\.text), ["A", "", "B"])
    }

    func testGarbageYieldsNothing() {
        XCTAssertTrue(LRCParser.parse("just words\n[xx:yy]nope").isEmpty)
    }
}

final class LyricsModelTests: XCTestCase {
    private let lyrics = Lyrics(synced: [LyricLine(time: 5, text: "a"), LyricLine(time: 10, text: "b"), LyricLine(time: 20, text: "c")])

    func testLineIndex() {
        XCTAssertNil(lyrics.lineIndex(at: 4.9))
        XCTAssertEqual(lyrics.lineIndex(at: 5), 0)
        XCTAssertEqual(lyrics.lineIndex(at: 12), 1)
        XCTAssertEqual(lyrics.lineIndex(at: 20), 2)
        XCTAssertEqual(lyrics.lineIndex(at: 999), 2)
    }

    func testBestPrefersSyncedThenDuration() {
        typealias R = LRCLibLyricsProvider.Record
        let q = LyricsQuery(title: "T", artist: "A", duration: 200)
        let records = [
            R(trackName: "plain", duration: 200, plainLyrics: "x"),
            R(trackName: "far", duration: 260, syncedLyrics: "[00:01.00]x"),
            R(trackName: "close", duration: 203, syncedLyrics: "[00:01.00]x"),
            R(trackName: "closer", duration: 201, syncedLyrics: "[00:01.00]x"),
        ]
        XCTAssertEqual(LRCLibLyricsProvider.best(records, for: q)?.trackName, "closer")
    }

    func testRecordWithNothingIsNil() {
        XCTAssertNil(LRCLibLyricsProvider.lyrics(from: .init(plainLyrics: "  ", syncedLyrics: "")))
        XCTAssertEqual(LRCLibLyricsProvider.lyrics(from: .init(instrumental: true))?.instrumental, true)
    }
}

private final class CountingLyricsProvider: LyricsProvider, @unchecked Sendable {
    var calls = 0
    var result: Lyrics?
    var fail = false
    func lyrics(for query: LyricsQuery) async throws -> Lyrics? {
        calls += 1
        if fail { throw URLError(.notConnectedToInternet) }
        return result
    }
}

@MainActor
final class LyricsServiceTests: XCTestCase {
    private func track(_ title: String) -> NowPlaying {
        NowPlaying(title: title, artist: "A", album: "B", artworkData: nil, duration: 100, elapsedAtReference: 0,
                   referenceDate: Date(), rate: 1, state: .playing, sourceBundleID: nil)
    }

    private func settle(_ service: LyricsService) async {
        for _ in 0..<50 where service.state == .loading { try? await Task.sleep(nanoseconds: 10_000_000) }
    }

    func testCachesPerTrack() async {
        let p = CountingLyricsProvider()
        p.result = Lyrics(plain: "words")
        let s = LyricsService(provider: p)
        s.load(for: track("one")); await settle(s)
        XCTAssertEqual(s.state, .loaded(Lyrics(plain: "words")))
        s.load(for: track("two")); await settle(s)
        s.load(for: track("one")); await settle(s)
        XCTAssertEqual(p.calls, 2)
    }

    func testMissIsCachedButFailureRetries() async {
        let p = CountingLyricsProvider()
        let s = LyricsService(provider: p)
        s.load(for: track("none")); await settle(s)
        XCTAssertEqual(s.state, .unavailable)
        s.load(for: track("other")); await settle(s)
        s.load(for: track("none")); await settle(s)
        XCTAssertEqual(p.calls, 2)

        p.fail = true
        s.load(for: track("flaky")); await settle(s)
        XCTAssertEqual(s.state, .failed)
        p.fail = false; p.result = Lyrics(plain: "ok")
        s.load(for: track("flaky")); await settle(s)
        XCTAssertEqual(s.state, .loaded(Lyrics(plain: "ok")))
    }
}

final class LyricsStripLayoutTests: XCTestCase {
    func testStripNeverChangesTheBody() {
        var l = NotchLayout(notch: CGSize(width: 185, height: 32))
        l.leftWing = 80; l.rightWing = 80
        let before = NotchPhase.allCases.map { l.bodySize(for: $0) }
        l.lyricsStrip = 22
        XCTAssertEqual(NotchPhase.allCases.map { l.bodySize(for: $0) }, before, "the lyric hangs outside the body")
        let body = l.bodySize(for: .wings).width
        l.lyricsStyle = .tab
        XCTAssertLessThanOrEqual(l.lyricsMaxWidth + 2 * NotchLayout.lyricsTabFlare,
                                 body - 2 * NotchMotion.hardwareBottomRadius, "the tab stays on the flat bottom edge")
        l.lyricsStyle = .pill
        XCTAssertEqual(l.lyricsMaxWidth, body - 16)
    }

    func testStyleDecodesWithDefault() throws {
        let c = try JSONDecoder().decode(DisplayConfig.self, from: Data("{}".utf8))
        XCTAssertTrue(c.extras.lyrics, "lyrics are on out of the box")
        XCTAssertEqual(c.extras.lyricsStripStyle, .tab)
        let pill = try JSONDecoder().decode(DisplayConfig.self, from: Data(#"{"extras":{"lyricsStripStyle":"pill"}}"#.utf8))
        XCTAssertEqual(pill.extras.lyricsStripStyle, .pill)
    }
}

@MainActor
final class LyricsStripContextTests: XCTestCase {
    private var dir: URL!
    override func setUp() {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }
    override func tearDown() { try? FileManager.default.removeItem(at: dir) }

    private func make(_ lyrics: Lyrics?) -> (AppContext, MockMediaProvider, CountingLyricsProvider) {
        let media = MockMediaProvider(), stats = MockStatsProvider(), lp = CountingLyricsProvider()
        stats.autoRun = false
        lp.result = lyrics
        let ctx = AppContext(configURL: dir.appendingPathComponent("c.json"), mediaProvider: media,
                             statsProvider: stats, sharingDetector: MockSharingDetector(), lyricsProvider: lp)
        return (ctx, media, lp)
    }

    private func settle() async { for _ in 0..<20 { try? await Task.sleep(nanoseconds: 10_000_000) } }

    private func config(lyrics: Bool, strip: Bool = true) -> DisplayConfig {
        var c = DisplayConfig().applying(preset: .ambient)
        c.extras.lyrics = lyrics; c.extras.lyricsStrip = strip
        return c
    }

    func testStripShowsForSyncedLyricsWhilePlaying() async {
        let (ctx, media, lp) = make(Lyrics(synced: [LyricLine(time: 1, text: "la")]))
        ctx.applyConfig(config(lyrics: true))
        media.start()
        await settle()
        XCTAssertEqual(lp.calls, 1)
        XCTAssertEqual(ctx.lyricsStripHeight, AppContext.lyricsStripHeight)

        media.send(.pause); await settle()
        XCTAssertEqual(ctx.lyricsStripHeight, 0, "hidden while paused")
    }

    func testNoFetchOrStripWhenOff() async {
        let (ctx, media, lp) = make(Lyrics(synced: [LyricLine(time: 1, text: "la")]))
        ctx.applyConfig(config(lyrics: true, strip: false))
        media.start(); await settle()
        XCTAssertEqual(lp.calls, 0, "panel closed and strip off: nothing goes over the network")
        XCTAssertEqual(ctx.lyricsStripHeight, 0)
    }

    func testPlainLyricsDontShowStrip() async {
        let (ctx, media, _) = make(Lyrics(plain: "words"))
        ctx.applyConfig(config(lyrics: true))
        media.start(); await settle()
        XCTAssertEqual(ctx.lyricsStripHeight, 0)
    }
}
