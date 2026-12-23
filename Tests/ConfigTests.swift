import XCTest
@testable import SmartNotch

final class DisplayConfigTests: XCTestCase {
    private func roundTrip(_ c: DisplayConfig) throws -> DisplayConfig {
        try ConfigMigrator.decode(try ConfigMigrator.encode(c))
    }

    func testEveryPresetRoundTripsThroughJSON() throws {
        for preset in DisplayConfig.Preset.allCases {
            let c = DisplayConfig().applying(preset: preset)
            XCTAssertEqual(try roundTrip(c), c, "\(preset) did not survive JSON")
        }
    }

    func testFullyCustomisedConfigRoundTrips() throws {
        var c = DisplayConfig()
        c.preset = .custom
        c.slots = .init(left: .temps, right: .clock, peek: .memory)
        c.workspace = Workspace(pages: Workspace.legacyPages(["stats", "shelf", "nowPlaying"]))
        c.workspace.add(.cpu, size: .small, to: c.workspace.addPage(title: "Mine", symbol: "star.fill"))
        c.rules = .init(wingsOnlyWhilePlaying: false, hideInFullscreen: true, hideDuringScreenSharing: true)
        c.behavior.hover = HoverTiming(peekDwell: 0.2, expandDwell: 0.6, collapseDelay: 1, hoverExpands: false, peekEnabled: true)
        c.behavior.statsInterval = 5; c.behavior.accent = .white; c.behavior.haptics = false
        c.displays = ["ABC-123": false]
        c.extras.market = true
        XCTAssertEqual(try roundTrip(c), c)
    }

    func testPresetContents() {
        let amb = DisplayConfig().applying(preset: .ambient)
        XCTAssertEqual(amb.slots.leftWing, .nowPlayingArt)
        XCTAssertEqual(amb.slots.rightWing, .visualizer)
        XCTAssertTrue(amb.rules.wingsOnlyWhilePlaying)
        let mon = DisplayConfig().applying(preset: .monitor)
        XCTAssertEqual(mon.slots.leftWing, .cpu)
        XCTAssertEqual(mon.slots.rightWing, .network)
        XCTAssertFalse(mon.rules.wingsOnlyWhilePlaying)
        let min = DisplayConfig().applying(preset: .minimal)
        XCTAssertEqual([min.slots.leftWing, min.slots.rightWing], [.none, .none])
    }

    func testApplyingPresetKeepsUnrelatedSettings() {
        var c = DisplayConfig()
        c.behavior.haptics = false
        c.rules.hideInFullscreen = true
        c.displays = ["X": false]
        let out = c.applying(preset: .monitor)
        XCTAssertFalse(out.behavior.haptics)
        XCTAssertTrue(out.rules.hideInFullscreen)
        XCTAssertEqual(out.displays, ["X": false])
    }

    func testCustomPresetLeavesSlotsAlone() {
        var c = DisplayConfig().applying(preset: .monitor)
        c.slots.leftWing = .gpu
        XCTAssertEqual(c.applying(preset: .custom).slots.leftWing, .gpu)
    }

    func testHandEditingTurnsPresetIntoCustom() {
        var c = DisplayConfig().applying(preset: .monitor)
        c.markCustomIfDiverged()
        XCTAssertEqual(c.preset, .monitor, "untouched preset stays")
        c.slots.rightWing = .battery
        c.markCustomIfDiverged()
        XCTAssertEqual(c.preset, .custom)
    }

    func testMissingKeysFallBackToDefaults() throws {
        let c = try ConfigMigrator.decode(Data(#"{"version":1,"slots":{"leftWing":"cpu"}}"#.utf8))
        XCTAssertEqual(c.slots.leftWing, .cpu)
        XCTAssertEqual(c.slots.rightWing, .visualizer)
        XCTAssertEqual(c.behavior, DisplayConfig.Behavior())
    }

    func testPerDisplayEnable() {
        var c = DisplayConfig()
        XCTAssertTrue(c.isEnabled(displayUUID: "A"))
        c.displays["A"] = false
        XCTAssertFalse(c.isEnabled(displayUUID: "A"))
        XCTAssertTrue(c.isEnabled(displayUUID: "B"))
    }
}

final class ConfigMigrationTests: XCTestCase {
    func testVersionZeroFlatFileIsMigrated() throws {
        let v0 = #"{"leftWidget":"cpu","rightWidget":"network","tabs":["stats","nowPlaying"],"showWingsOnlyWhilePlaying":false}"#
        let c = try ConfigMigrator.decode(Data(v0.utf8))
        XCTAssertEqual(c.version, DisplayConfig.currentVersion)
        XCTAssertEqual(c.slots.leftWing, .cpu)
        XCTAssertEqual(c.slots.rightWing, .network)
        XCTAssertEqual(c.workspace.pages.map(\.id), ["stats", "agents", "messages", "mail", "nowPlaying"],
                       "v0 → v2 adds Agents after Stats; v3 adds Messages and Gmail; v4 turns each tab into a page")
        XCTAssertFalse(c.rules.wingsOnlyWhilePlaying)
        XCTAssertEqual(c.preset, .custom)
    }

    func testNewerVersionIsRejected() {
        XCTAssertThrowsError(try ConfigMigrator.decode(Data(#"{"version":99}"#.utf8))) {
            XCTAssertEqual($0 as? ConfigError, .newerThanSupported(99))
        }
    }

    func testGarbageIsRejected() {
        XCTAssertThrowsError(try ConfigMigrator.decode(Data("nope".utf8)))
        XCTAssertThrowsError(try ConfigMigrator.decode(Data("[1,2]".utf8)))
    }

    func testWrongTypeIsRejected() {
        XCTAssertThrowsError(try ConfigMigrator.decode(Data(#"{"version":1,"behavior":{"haptics":"yes"}}"#.utf8)))
        XCTAssertThrowsError(try ConfigMigrator.decode(Data(#"{"version":1,"slots":{"leftWing":"banana"}}"#.utf8)))
    }
}

@MainActor
final class ConfigStoreTests: XCTestCase {
    private var dir: URL!

    override func setUpWithError() throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("sn-config-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }
    override func tearDown() { try? FileManager.default.removeItem(at: dir) }

    func testMissingFileMeansDefaultsWithoutWarning() {
        let s = ConfigStore(url: dir.appendingPathComponent("config.json"))
        XCTAssertEqual(s.config, DisplayConfig())
        XCTAssertNil(s.loadWarning)
    }

    func testSaveThenReload() {
        let url = dir.appendingPathComponent("config.json")
        let s = ConfigStore(url: url)
        s.apply(preset: .monitor)
        s.edit { $0.behavior.haptics = false }
        s.save()
        let reloaded = ConfigStore(url: url)
        XCTAssertEqual(reloaded.config, s.config)
        XCTAssertEqual(reloaded.config.slots.leftWing, .cpu)
    }

    func testInvalidFileFallsBackToDefaultsWithWarningAndBackup() throws {
        let url = dir.appendingPathComponent("config.json")
        try Data("{ this is not json".utf8).write(to: url)
        let s = ConfigStore(url: url)
        XCTAssertEqual(s.config, DisplayConfig())
        let warning = try XCTUnwrap(s.loadWarning)
        XCTAssertTrue(warning.contains("Using defaults"), warning)
        let backups = try FileManager.default.contentsOfDirectory(atPath: dir.path).filter { $0.hasPrefix("config.invalid-") }
        XCTAssertEqual(backups.count, 1, "the unreadable original is preserved")
    }

    func testEditKeepsPresetInSync() {
        let s = ConfigStore(url: dir.appendingPathComponent("c.json"))
        s.apply(preset: .ambient)
        s.edit { $0.slots.leftWing = .cpu }
        XCTAssertEqual(s.config.preset, .custom)
    }

    func testResetToDefaults() {
        let s = ConfigStore(url: dir.appendingPathComponent("c.json"))
        s.apply(preset: .minimal)
        s.resetToDefaults()
        XCTAssertEqual(s.config, DisplayConfig())
    }
}

final class WingPlannerTests: XCTestCase {
    func testAmbientShowsWingsOnlyWhilePlaying() {
        let c = DisplayConfig().applying(preset: .ambient)
        XCTAssertFalse(WingPlanner.plan(config: c, state: RuntimeState(mediaPlaying: false)).isLive)
        let playing = WingPlanner.plan(config: c, state: RuntimeState(mediaPlaying: true))
        XCTAssertTrue(playing.isLive)
        XCTAssertEqual(playing.leftWidth, WidgetKind.nowPlayingArt.wingWidth)
        XCTAssertEqual(playing.rightWidth, WidgetKind.visualizer.wingWidth)
    }

    func testMonitorAlwaysVisibleAndPinsMetrics() {
        let c = DisplayConfig().applying(preset: .monitor)
        let p = WingPlanner.plan(config: c, state: RuntimeState())
        XCTAssertTrue(p.isLive)
        XCTAssertEqual(WingPlanner.pinnedMetrics(p), [.cpu, .network])
    }

    func testWingsOnlyWhilePlayingAlsoHidesStatWings() {
        var c = DisplayConfig().applying(preset: .monitor)
        c.rules.wingsOnlyWhilePlaying = true
        XCTAssertFalse(WingPlanner.plan(config: c, state: RuntimeState(mediaPlaying: false)).isLive)
        XCTAssertTrue(WingPlanner.pinnedMetrics(WingPlanner.plan(config: c, state: RuntimeState())).isEmpty,
                      "hidden wings must not keep stats polling")
        XCTAssertTrue(WingPlanner.plan(config: c, state: RuntimeState(mediaPlaying: true)).isLive)
    }

    func testMinimalShowsNothing() {
        let p = WingPlanner.plan(config: DisplayConfig().applying(preset: .minimal), state: RuntimeState(mediaPlaying: true))
        XCTAssertFalse(p.isLive)
        XCTAssertEqual(p.leftWidth + p.rightWidth, 0)
    }

    func testMixedWingsAreIndependent() {
        var c = DisplayConfig()
        c.rules.wingsOnlyWhilePlaying = false
        c.slots.leftWing = .nowPlayingArt; c.slots.rightWing = .clock
        let p = WingPlanner.plan(config: c, state: RuntimeState(mediaPlaying: false))
        XCTAssertFalse(p.leftLive)
        XCTAssertTrue(p.rightLive)
        XCTAssertEqual(p.leftWidth, 0)
    }

    func testTimerAndEventWingsFollowRuntimeState() {
        var c = DisplayConfig()
        c.rules.wingsOnlyWhilePlaying = false
        c.slots.leftWing = .timer; c.slots.rightWing = .nextEvent
        XCTAssertFalse(WingPlanner.plan(config: c, state: RuntimeState()).isLive)
        let p = WingPlanner.plan(config: c, state: RuntimeState(timerRunning: true, eventImminent: false))
        XCTAssertTrue(p.leftLive); XCTAssertFalse(p.rightLive)
    }
}

final class RuleDetectorTests: XCTestCase {
    private let notched = ScreenInfo(displayID: 1, frame: CGRect(x: 0, y: 0, width: 1512, height: 982), safeAreaTop: 32)
    private let external = ScreenInfo(displayID: 2, frame: CGRect(x: 1512, y: 0, width: 1920, height: 1080))

    func testWindowCoveringDisplayIsFullscreen() {
        let w = WindowInfo(ownerPID: 50, ownerName: "Safari", layer: 0, bounds: CGRect(x: 1512, y: -98, width: 1920, height: 1080))
        // primary height 982; external frame maxY = 1080 → Quartz top = 982 - 1080 = -98
        XCTAssertEqual(FullscreenDetector.fullscreenDisplays(windows: [w], screens: [notched, external], primaryHeight: 982, ignoringPID: 1), [2])
    }

    func testNotchedDisplayFullscreenSitsBelowTheCameraHousing() {
        let w = WindowInfo(ownerPID: 50, ownerName: "Keynote", layer: 0, bounds: CGRect(x: 0, y: 32, width: 1512, height: 950))
        XCTAssertEqual(FullscreenDetector.fullscreenDisplays(windows: [w], screens: [notched], primaryHeight: 982, ignoringPID: 1), [1])
    }

    func testMaximisedWindowBelowMenuBarIsNotFullscreen() {
        let w = WindowInfo(ownerPID: 50, ownerName: "Xcode", layer: 0, bounds: CGRect(x: 0, y: 38, width: 1512, height: 900))
        XCTAssertTrue(FullscreenDetector.fullscreenDisplays(windows: [w], screens: [notched], primaryHeight: 982, ignoringPID: 1).isEmpty)
    }

    func testOtherLayersAndOwnWindowsAreIgnored() {
        let overlay = WindowInfo(ownerPID: 50, ownerName: "Overlay", layer: 25, bounds: CGRect(x: 0, y: 0, width: 1512, height: 982))
        let own = WindowInfo(ownerPID: 1, ownerName: "SmartNotch", layer: 0, bounds: CGRect(x: 0, y: 0, width: 1512, height: 982))
        XCTAssertTrue(FullscreenDetector.fullscreenDisplays(windows: [overlay, own], screens: [notched], primaryHeight: 982, ignoringPID: 1).isEmpty)
    }

    func testSharingHeuristics() {
        XCTAssertTrue(SharingHeuristics.looksLikeSharing([SharingWindow(owner: "zoom.us", title: "zoom share toolbar window")]))
        XCTAssertTrue(SharingHeuristics.looksLikeSharing([SharingWindow(owner: "Google Chrome", title: "meet.google.com is sharing your screen.")]))
        XCTAssertTrue(SharingHeuristics.looksLikeSharing([SharingWindow(owner: "screencaptureui", title: "")]))
        XCTAssertFalse(SharingHeuristics.looksLikeSharing([SharingWindow(owner: "Safari", title: "Apple"), SharingWindow(owner: "zoom.us", title: "Zoom Workplace")]))
        XCTAssertFalse(SharingHeuristics.looksLikeSharing([]))
    }
}

@MainActor
final class LiveConfigTests: XCTestCase {
    private var dir: URL!
    override func setUpWithError() throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("sn-live-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }
    override func tearDown() { try? FileManager.default.removeItem(at: dir) }

    private func makeContext() -> (AppContext, MockMediaProvider, MockStatsProvider) {
        let media = MockMediaProvider(), stats = MockStatsProvider()
        stats.autoRun = false
        let ctx = AppContext(configURL: dir.appendingPathComponent("c.json"), mediaProvider: media,
                             statsProvider: stats, sharingDetector: MockSharingDetector())
        return (ctx, media, stats)
    }

    func testConfigChangeRepointsWingsAndPollingWithoutRelaunch() {
        let (ctx, _, stats) = makeContext()
        ctx.applyConfig(DisplayConfig().applying(preset: .ambient))
        XCTAssertTrue(stats.demand.isEmpty, "ambient + nothing playing: no stats are polled")
        XCTAssertFalse(ctx.plan.isLive)

        ctx.applyConfig(DisplayConfig().applying(preset: .monitor))
        XCTAssertEqual(ctx.plan.left, .cpu)
        XCTAssertEqual(stats.demand, [.cpu, .network])

        var custom = DisplayConfig().applying(preset: .monitor)
        custom.slots.leftWing = .none
        ctx.applyConfig(custom)
        XCTAssertEqual(stats.demand, [.network], "removing the CPU widget stops CPU polling")
    }

    func testMediaProviderOnlyRunsWhenSomethingCanShowIt() {
        let (ctx, media, _) = makeContext()
        var c = DisplayConfig().applying(preset: .monitor)
        c.slots.peek = .clock
        c.workspace = Workspace(pages: Workspace.legacyPages(["stats"]))
        ctx.applyConfig(c)
        XCTAssertFalse(media.isStarted, "no widget or page uses media")
        c.workspace.add(.nowPlaying, size: .medium, to: c.workspace.addPage())
        ctx.applyConfig(c)
        XCTAssertTrue(media.isStarted, "a Now Playing tile on any page needs media")
    }

    func testStatsIntervalAndTabsFollowConfig() {
        let (ctx, _, stats) = makeContext()
        var c = DisplayConfig()
        c.behavior.statsInterval = 5
        c.workspace = Workspace(pages: Workspace.legacyPages(["stats", "shelf", "nowPlaying"]))
        c.extras.shelf = false
        ctx.applyConfig(c)
        XCTAssertEqual(stats.interval, 5)
        XCTAssertEqual(ctx.expanded.pages.map(\.id), ["stats", "nowPlaying"], "pages of disabled features are hidden")
    }

    func testVisibleTabsNeverEmpty() {
        var c = DisplayConfig()
        c.workspace = Workspace(pages: Workspace.legacyPages(["shelf"]))
        c.extras.shelf = false
        XCTAssertEqual(WidgetCatalog.visiblePages(c).flatMap(\.items).map(\.widget), [.nowPlaying])
    }

    func testPeekNoneSkipsPeekState() {
        var t = HoverTiming(); t.peekEnabled = false
        var m = NotchStateMachine(timing: t)
        let fx = m.handle(.hoverEntered)
        XCTAssertFalse(fx.contains(.schedule(.peekDwell, after: 0.12)))
        XCTAssertTrue(fx.contains(.schedule(.expandDwell, after: 0.35)))
    }
}
