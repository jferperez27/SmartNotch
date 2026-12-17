import XCTest
@testable import SmartNotch

final class AudioAnalyzerTests: XCTestCase {
    func testRMS() {
        XCTAssertEqual(AudioAnalyzer.rms([]), 0)
        XCTAssertEqual(AudioAnalyzer.rms([1, -1, 1, -1]), 1, accuracy: 1e-6)
        XCTAssertEqual(AudioAnalyzer.rms([3, 4]), (12.5 as Float).squareRoot(), accuracy: 1e-5)
    }

    func testGroupBandsNormalizesAndCounts() {
        let spectrum: [Float] = (0..<64).map { Float($0) }   // ramp
        let bands = AudioAnalyzer.groupBands(spectrum: spectrum, bandCount: 4)
        XCTAssertEqual(bands.count, 4)
        XCTAssertEqual(bands.max() ?? 0, 1, accuracy: 1e-6, "loudest band normalizes to 1")
        XCTAssertTrue(bands.allSatisfy { $0 >= 0 && $0 <= 1 })
        // A rising ramp ⇒ higher log-bands carry more energy than the first.
        XCTAssertGreaterThan(bands[3], bands[0])
    }

    func testGroupBandsSilenceAndDegenerateInputs() {
        XCTAssertEqual(AudioAnalyzer.groupBands(spectrum: [Float](repeating: 0, count: 32), bandCount: 4), [0, 0, 0, 0])
        XCTAssertEqual(AudioAnalyzer.groupBands(spectrum: [1, 2], bandCount: 4), [0, 0, 0, 0], "too few bins ⇒ zeros")
        XCTAssertTrue(AudioAnalyzer.groupBands(spectrum: [1, 2, 3], bandCount: 0).isEmpty)
    }

    func testSmoothRisesFastFallsSlow() {
        let prev: [Float] = [0.2, 0.8]
        let next = AudioAnalyzer.smooth(previous: prev, target: [1.0, 0.0], rise: 0.5, fall: 0.25)
        XCTAssertEqual(next[0], 0.2 + 0.8 * 0.5, accuracy: 1e-6, "rise toward a louder target")
        XCTAssertEqual(next[1], 0.8 - 0.8 * 0.25, accuracy: 1e-6, "fall is gentler")
    }

    func testSmoothMismatchReturnsTarget() {
        XCTAssertEqual(AudioAnalyzer.smooth(previous: [0.5], target: [0.1, 0.2]), [0.1, 0.2])
    }

    func testFFTProcessorRejectsNonPowerOfTwo() {
        XCTAssertNil(FFTProcessor(size: 1000))
        XCTAssertNotNil(FFTProcessor(size: 1024))
    }

    func testFFTFindsADominantTone() throws {
        let fft = try XCTUnwrap(FFTProcessor(size: 1024))
        // A pure sine at bin 64 should peak near bin 64 in the magnitude spectrum.
        let samples = (0..<1024).map { sinf(2 * .pi * 64 * Float($0) / 1024) }
        let mags = fft.magnitudes(samples)
        let peak = mags.enumerated().max { $0.element < $1.element }!.offset
        XCTAssertEqual(peak, 64, accuracy: 2)
    }
}

@MainActor
final class AudioLevelServiceTests: XCTestCase {
    func testCaptureRunsOnlyWhileActive() {
        let mock = MockAudioLevelProvider(); mock.autoRun = false
        let svc = AudioLevelService(provider: mock)
        XCTAssertFalse(mock.isRunning)
        svc.setActive(true)
        XCTAssertTrue(mock.isRunning)
        XCTAssertTrue(svc.isActive)
        svc.setActive(false)
        XCTAssertFalse(mock.isRunning)
        XCTAssertTrue(svc.levels.isEmpty)
    }

    func testLevelsFlowThrough() {
        let mock = MockAudioLevelProvider(); mock.autoRun = false
        let svc = AudioLevelService(provider: mock, bandCount: 4)
        svc.setActive(true)
        mock.tick()
        XCTAssertEqual(svc.levels.count, 4)
        XCTAssertTrue(svc.levels.allSatisfy { $0 >= 0 && $0 <= 1 })
    }

    func testSwappingProviderStopsOld() {
        let a = MockAudioLevelProvider(), b = MockAudioLevelProvider()
        a.autoRun = false; b.autoRun = false
        let svc = AudioLevelService(provider: a)
        svc.setActive(true)
        svc.use(b)
        XCTAssertFalse(a.isRunning)
        XCTAssertTrue(b.isRunning)
    }
}

final class AudioConfigTests: XCTestCase {
    func testAudioReactiveOptInAndRoundTrips() throws {
        var c = DisplayConfig()
        XCTAssertFalse(c.behavior.audioReactiveVisualizer, "needs Screen Recording, so off by default")
        c.behavior.audioReactiveVisualizer = true
        let back = try ConfigMigrator.decode(try ConfigMigrator.encode(c))
        XCTAssertTrue(back.behavior.audioReactiveVisualizer)
    }
}

@MainActor
final class AudioActivationTests: XCTestCase {
    func testCaptureGatedOnSettingAndLiveVisualizer() {
        var c = DisplayConfig()
        c.rules.wingsOnlyWhilePlaying = false
        c.slots.rightWing = .visualizer

        // Visualizer is a media widget: live only while a track plays.
        let playing = WingPlanner.plan(config: c, state: RuntimeState(mediaPlaying: true))
        let paused  = WingPlanner.plan(config: c, state: RuntimeState(mediaPlaying: false))

        c.behavior.audioReactiveVisualizer = false
        XCTAssertFalse(AppContext.shouldCaptureAudio(c, playing), "setting off ⇒ never capture")

        c.behavior.audioReactiveVisualizer = true
        XCTAssertTrue(AppContext.shouldCaptureAudio(c, playing), "playing + setting on ⇒ capture")
        XCTAssertFalse(AppContext.shouldCaptureAudio(c, paused), "no live visualizer ⇒ no capture")

        var noVis = c; noVis.slots.rightWing = .clock
        let clockPlan = WingPlanner.plan(config: noVis, state: RuntimeState(mediaPlaying: true))
        XCTAssertFalse(AppContext.shouldCaptureAudio(noVis, clockPlan), "no visualizer widget ⇒ no capture")
    }
}
