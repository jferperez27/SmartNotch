import XCTest
import Combine
@testable import SmartNotch

final class NowPlayingTests: XCTestCase {
    private func make(state: PlaybackState, elapsed: TimeInterval = 10, rate: Double = 1, duration: TimeInterval = 200) -> NowPlaying {
        NowPlaying(title: "T", artist: "A", album: "B", artworkData: nil, duration: duration,
                   elapsedAtReference: elapsed, referenceDate: Date(timeIntervalSince1970: 1000),
                   rate: rate, state: state, sourceBundleID: nil)
    }

    func testPlayingExtrapolates() {
        let np = make(state: .playing)
        XCTAssertEqual(np.elapsed(at: Date(timeIntervalSince1970: 1005)), 15, accuracy: 0.001)
    }

    func testPausedDoesNotAdvance() {
        let np = make(state: .paused, rate: 0)
        XCTAssertEqual(np.elapsed(at: Date(timeIntervalSince1970: 1500)), 10, accuracy: 0.001)
    }

    func testClampedToDuration() {
        let np = make(state: .playing, elapsed: 195)
        XCTAssertEqual(np.elapsed(at: Date(timeIntervalSince1970: 1100)), 200, accuracy: 0.001)
        XCTAssertEqual(np.progress(at: Date(timeIntervalSince1970: 1100)), 1, accuracy: 0.001)
    }

    func testTimeFormat() {
        XCTAssertEqual(TimeFormat.clock(65), "1:05")
        XCTAssertEqual(TimeFormat.clock(3725), "1:02:05")
        XCTAssertEqual(TimeFormat.clock(-3), "0:00")
    }
}

final class AdapterParserTests: XCTestCase {
    func testParsesFullPayload() throws {
        let art = Data([1, 2, 3]).base64EncodedString()
        let json = #"{"title":"Paper Lanterns","artist":"The Quiet Hours","album":"Night Train","duration":238.6,"elapsed":2.5,"rate":1,"playing":1,"timestamp":1790862767.3,"pid":123,"artwork":"\#(art)"}"#
        guard case .nowPlaying(let np, let pid, _)? = AdapterParser.parse(line: Data(json.utf8)) else { return XCTFail("not parsed") }
        XCTAssertEqual(np.title, "Paper Lanterns")
        XCTAssertEqual(np.artist, "The Quiet Hours")
        XCTAssertEqual(np.duration, 238.6, accuracy: 0.001)
        XCTAssertTrue(np.isPlaying)
        XCTAssertEqual(np.artworkData, Data([1, 2, 3]))
        XCTAssertEqual(np.referenceDate.timeIntervalSince1970, 1790862767.3, accuracy: 0.001)
        XCTAssertEqual(pid, 123)
    }

    func testNullFieldsAreTolerated() {
        let json = #"{"title":"X","artist":null,"album":null,"duration":null,"elapsed":null,"rate":0,"playing":0,"timestamp":null,"artwork":null}"#
        guard case .nowPlaying(let np, _, _)? = AdapterParser.parse(line: Data(json.utf8)) else { return XCTFail() }
        XCTAssertEqual(np.state, .paused)
        XCTAssertEqual(np.artist, "")
        XCTAssertNil(np.artworkData)
    }

    func testUnchangedArtworkIsFlaggedNotResent() {
        let json = #"{"title":"X","playing":1,"artwork":null,"artworkSame":true}"#
        guard case .nowPlaying(let np, _, let same)? = AdapterParser.parse(line: Data(json.utf8)) else { return XCTFail() }
        XCTAssertTrue(same)
        XCTAssertNil(np.artworkData, "the provider fills in the artwork it already has")
        guard case .nowPlaying(_, _, let old)? = AdapterParser.parse(line: Data(#"{"title":"X"}"#.utf8)) else { return XCTFail() }
        XCTAssertFalse(old, "older helpers don't send the flag")
    }

    func testEmptyErrorAndGarbage() {
        XCTAssertEqual(AdapterParser.parse(line: Data(#"{"empty":true}"#.utf8)), .empty)
        XCTAssertEqual(AdapterParser.parse(line: Data(#"{"error":"nope"}"#.utf8)), .error("nope"))
        XCTAssertNil(AdapterParser.parse(line: Data("not json".utf8)))
        XCTAssertEqual(AdapterParser.parse(line: Data(#"{"title":""}"#.utf8)), .empty)
    }

    func testLineBufferSplitsAcrossChunks() {
        let b = LineBuffer()
        XCTAssertEqual(b.append(Data("{\"a\":1}\n{\"b\"".utf8)).count, 1)
        let rest = b.append(Data(":2}\n".utf8))
        XCTAssertEqual(rest.map { String(decoding: $0, as: UTF8.self) }, ["{\"b\":2}"])
    }
}

final class ScriptingParserTests: XCTestCase {
    func testSpotifyDurationIsMilliseconds() throws {
        let out = "playing\nLate Bloomer\nJune Avenue\nPostcards\n243000\n12.5\nhttps://i.scdn.co/x"
        let np = try XCTUnwrap(ScriptingParser.parse(output: out, app: .spotify))
        XCTAssertEqual(np.duration, 243, accuracy: 0.001)
        XCTAssertEqual(np.elapsedAtReference, 12.5, accuracy: 0.001)
        XCTAssertEqual(np.sourceBundleID, "com.spotify.client")
        XCTAssertEqual(ScriptingParser.artworkURL(from: out)?.absoluteString, "https://i.scdn.co/x")
    }

    func testMusicDurationIsSecondsAndCommaDecimals() throws {
        let np = try XCTUnwrap(ScriptingParser.parse(output: "paused\nT\nA\nB\n187,5\n3,25\n", app: .music))
        XCTAssertEqual(np.duration, 187.5, accuracy: 0.001)
        XCTAssertEqual(np.elapsedAtReference, 3.25, accuracy: 0.001)
        XCTAssertEqual(np.state, .paused)
        XCTAssertNil(ScriptingParser.artworkURL(from: "paused\nT\nA\nB\n1\n1\n"))
    }

    func testStoppedYieldsNil() {
        XCTAssertNil(ScriptingParser.parse(output: "stopped", app: .music))
    }
}

final class AccentExtractorTests: XCTestCase {
    func testPicksTheVibrantMajority() {
        var px = [AccentExtractor.RGB](repeating: .init(r: 0.9, g: 0.1, b: 0.1), count: 60)
        px += [AccentExtractor.RGB](repeating: .init(r: 0.05, g: 0.05, b: 0.05), count: 30)
        px += [AccentExtractor.RGB](repeating: .init(r: 0.5, g: 0.5, b: 0.5), count: 10)
        let c = AccentExtractor.dominant(pixels: px)
        XCTAssertGreaterThan(c.r, c.g * 2)
        XCTAssertGreaterThan(c.r, c.b * 2)
    }

    func testDarkArtIsLiftedToBeVisible() {
        let px = [AccentExtractor.RGB](repeating: .init(r: 0.05, g: 0.02, b: 0.2), count: 50)
        let c = AccentExtractor.dominant(pixels: px)
        XCTAssertGreaterThanOrEqual(max(c.r, c.g, c.b), 0.6)
        XCTAssertGreaterThan(c.b, c.r)
    }

    func testVividBeatsLargerGrayRegion() {
        var px = [AccentExtractor.RGB](repeating: .init(r: 0.5, g: 0.5, b: 0.5), count: 55)
        px += [AccentExtractor.RGB](repeating: .init(r: 0.1, g: 0.8, b: 0.3), count: 45)
        let c = AccentExtractor.dominant(pixels: px)
        XCTAssertGreaterThan(c.g, c.r + 0.2)
    }

    func testExtractsFromImage() throws {
        let data = try XCTUnwrap(MockMediaProvider.artwork(colors: [.systemBlue, .systemBlue]))
        let image = try XCTUnwrap(NSImage(data: data))
        let c = try XCTUnwrap(AccentExtractor.dominantColor(of: image))
        XCTAssertGreaterThan(c.blueComponent, c.redComponent)
    }

    func testEmptyInputDoesNotCrash() {
        XCTAssertEqual(AccentExtractor.dominant(pixels: []), .init(r: 1, g: 1, b: 1))
    }
}

final class MarqueeMathTests: XCTestCase {
    func testNoScrollWhenFits() { XCTAssertEqual(MarqueeMath.offset(at: 5, overflow: 0), 0) }

    func testHoldsThenScrollsThenReturns() {
        let o: CGFloat = 56 // 2 seconds of travel
        XCTAssertEqual(MarqueeMath.offset(at: 0.5, overflow: o), 0)
        XCTAssertEqual(MarqueeMath.offset(at: MarqueeMath.hold + 1, overflow: o), 28, accuracy: 0.01)
        XCTAssertEqual(MarqueeMath.offset(at: MarqueeMath.hold + 2 + 0.5, overflow: o), o)
        XCTAssertEqual(MarqueeMath.offset(at: 2 * MarqueeMath.hold + 3, overflow: o), 28, accuracy: 0.01)
    }
}

@MainActor
final class MediaServiceTests: XCTestCase {
    func testControlsRouteToProvider() {
        let mock = MockMediaProvider()
        let svc = MediaService(provider: mock)
        svc.setDemanded(true)
        svc.send(.togglePlayPause)
        svc.send(.next)
        svc.send(.previous)
        svc.send(.seek(42))
        XCTAssertEqual(mock.commands, [.togglePlayPause, .next, .previous, .seek(42)])
    }

    func testProviderOnlyRunsWhileDemanded() {
        let mock = MockMediaProvider()
        let svc = MediaService(provider: mock)
        XCTAssertFalse(mock.isStarted)
        svc.setDemanded(true)
        XCTAssertTrue(mock.isStarted)
        svc.setDemanded(false)
        XCTAssertFalse(mock.isStarted)
    }

    func testTogglePausesAndFreezesPlayhead() {
        let mock = MockMediaProvider()
        mock.start()
        mock.send(.pause)
        let np = try! XCTUnwrap(mock.nowPlaying)
        XCTAssertEqual(np.state, .paused)
        XCTAssertEqual(np.elapsed(at: Date().addingTimeInterval(100)), np.elapsed(at: Date()), accuracy: 0.5)
    }

    func testTrackChangePublishesOncePerTrackNotOnPause() async {
        let mock = MockMediaProvider()
        let svc = MediaService(provider: mock)
        var changes: [String] = []
        let c = svc.trackChanged.sink { changes.append($0.title) }
        svc.setDemanded(true)
        await settle()
        mock.send(.pause); mock.send(.play)
        await settle()
        XCTAssertEqual(changes.count, 1)
        mock.simulateTrackChange()
        await settle()
        XCTAssertEqual(changes.count, 2)
        withExtendedLifetime(c) {}
    }

    func testArtworkAndAccentUpdateOnTrackChange() async {
        let mock = MockMediaProvider()
        let svc = MediaService(provider: mock)
        svc.setDemanded(true)
        await settle()
        XCTAssertNotNil(svc.artwork)
        let first = svc.accent
        mock.simulateTrackChange()
        await settle()
        XCTAssertNotEqual(svc.accent, first, "accent must follow the new artwork")
    }

    func testNothingPlayingClearsState() async {
        let mock = MockMediaProvider()
        let svc = MediaService(provider: mock)
        svc.setDemanded(true)
        await settle()
        mock.simulateStop()
        await settle()
        XCTAssertNil(svc.nowPlaying)
        XCTAssertNil(svc.artwork)
        XCTAssertFalse(svc.isPlaying)
    }

    func testSwappingProvidersStopsTheOldOne() {
        let a = MockMediaProvider(), b = MockMediaProvider()
        let svc = MediaService(provider: a)
        svc.setDemanded(true)
        svc.use(b)
        XCTAssertFalse(a.isStarted)
        XCTAssertTrue(b.isStarted)
    }

    private func settle() async { try? await Task.sleep(nanoseconds: 60_000_000) }
}

final class ScriptingScriptCompileTests: XCTestCase {
    /// Guards against AppleScript reserved-word mistakes (e.g. a variable named `st`), which
    /// would silently break the fallback. Compiles without running, so nothing is launched.
    func testScriptsCompile() async throws {
        for app in ScriptingMediaProvider.App.allCases {
            guard NSWorkspace.shared.urlForApplication(withBundleIdentifier: app.rawValue) != nil else { continue }
            let out = NSTemporaryDirectory() + "sn-\(app.appName).scpt"
            let r = await Shell.run("/usr/bin/osacompile", ["-o", out, "-e", ScriptingParser.script(for: app)])
            XCTAssertEqual(r.status, 0, "\(app.appName) script failed to compile: \(r.stdout)")
        }
    }
}
