import XCTest
@testable import SmartNotch

final class StatsVerdictTests: XCTestCase {
    private let gb = UInt64(1) << 30
    private let t0 = Date(timeIntervalSinceReferenceDate: 800_000_000)
    private var browser: ProcessUsage { ProcessUsage(pid: 9, name: "Atlas Browser", cpu: 90, memory: 7 * gb, bundlePath: "/Applications/Atlas Browser.app") }

    private func snapshot(_ edit: (inout StatsSnapshot) -> Void = { _ in }) -> StatsSnapshot {
        var s = StatsSnapshot()
        s.timestamp = t0
        s.cpu = CPUStats(total: 30, topProcesses: [ProcessUsage(pid: 2, name: "Xcode", cpu: 148, memory: 3 * gb)])
        s.memory = MemoryStats(total: 16 * gb, app: 6 * gb, topProcesses: [browser])
        s.disk = DiskStats(volumes: [DiskVolume(name: "Macintosh HD", path: "/", total: 1000 * gb, free: 400 * gb)])
        s.battery = BatteryStats(percent: 64, isCharging: false, isPluggedIn: false, minutesRemaining: 60)
        edit(&s)
        return s
    }

    func testCalmNamesTheBusyAppAndWhenTheBatteryEnds() {
        let v = StatsVerdictLogic.verdict(snapshot())
        XCTAssertEqual(v.level, .calm)
        XCTAssertEqual(v.title, "Running comfortably")
        let end = t0.addingTimeInterval(3600).formatted(.dateTime.hour().minute())
        XCTAssertEqual(v.detail, "Xcode is doing most of the work. At this rate the battery lasts until \(end).")
    }

    func testCalmWhenPluggedInAndIdleSaysNothingAboutTheBattery() {
        let v = StatsVerdictLogic.verdict(snapshot { $0.cpu?.topProcesses[0].cpu = 3; $0.battery?.isPluggedIn = true })
        XCTAssertEqual(v.detail, "Nothing is working hard.")
    }

    func testNoReadingsYet() {
        XCTAssertEqual(StatsVerdictLogic.verdict(StatsSnapshot()).title, "Checking your Mac")
    }

    func testMemoryNamesTheAppAndOffersToQuitOnlyWhenPossible() {
        let s = snapshot { $0.memory?.pressure = .warning; $0.memory?.swapUsed = 5 * self.gb }
        let v = StatsVerdictLogic.verdict(s, canQuit: { $0.name == "Atlas Browser" })
        XCTAssertEqual(v.title, "Memory is tight")
        XCTAssertEqual(v.item, .memory)
        XCTAssertEqual(v.quit?.name, "Atlas Browser")
        XCTAssertEqual(v.detail, "Atlas Browser is holding 7 GB and your Mac is swapping to disk. Quitting it should help.")
        let fixed = StatsVerdictLogic.verdict(s)
        XCTAssertNil(fixed.quit)
        XCTAssertFalse(fixed.detail.contains("Quitting"))
    }

    func testSwapAloneIsNotAProblem() {
        XCTAssertTrue(StatsVerdictLogic.issues(snapshot { $0.memory?.swapUsed = 5 * self.gb }).isEmpty)
    }

    func testCriticalComesFirstAndOtherIssuesAreKept() {
        let s = snapshot { $0.memory?.pressure = .warning; $0.battery?.percent = 7; $0.disk?.volumes[0].free = 10 * self.gb }
        XCTAssertEqual(StatsVerdictLogic.issues(s).map(\.item), [.battery, .memory, .storage])
    }

    func testLowBatteryOnlyWhileUnplugged() {
        XCTAssertEqual(StatsVerdictLogic.verdict(snapshot { $0.battery?.percent = 18 }).level, .warning)
        XCTAssertEqual(StatsVerdictLogic.verdict(snapshot { $0.battery?.percent = 18; $0.battery?.isPluggedIn = true }).level, .calm)
    }

    func testHeatNeedsRealThrottling() {
        XCTAssertEqual(StatsVerdictLogic.verdict(snapshot { $0.thermal = .fair }).level, .calm)
        XCTAssertEqual(StatsVerdictLogic.verdict(snapshot { $0.thermal = .serious }).item, .heat)
    }

    func testBusyProcessorNeedsAWholeMinute() {
        func trends(_ seconds: Int) -> StatsTrends {
            var t = TrendHistory()
            for i in stride(from: seconds, through: 0, by: -5) { t.append(97, at: t0.addingTimeInterval(-Double(i))) }
            return [.cpu: t]
        }
        XCTAssertEqual(StatsVerdictLogic.verdict(snapshot(), trends: trends(10)).level, .calm)
        let v = StatsVerdictLogic.verdict(snapshot(), trends: trends(60), canQuit: { _ in true })
        XCTAssertEqual(v.item, .cpu)
        XCTAssertNil(v.quit, "a long build is busy on purpose")
    }

    func testRowsForAMacWithoutABattery() {
        XCTAssertEqual(StatsReadout.items(StatsSnapshot()), StatsItem.allCases, "nothing disappears before the first sample")
        let items = StatsReadout.items(snapshot { $0.battery = nil })
        XCTAssertFalse(items.contains(.battery)); XCTAssertFalse(items.contains(.power))
    }
}

final class TrendHistoryTests: XCTestCase {
    private let t0 = Date(timeIntervalSinceReferenceDate: 800_000_000)   // on a slot boundary

    func testAveragesWithinASlotAndDropsOldPoints() {
        var t = TrendHistory()
        t.append(10, at: t0); t.append(20, at: t0.addingTimeInterval(2)); t.append(60, at: t0.addingTimeInterval(4))
        XCTAssertEqual(t.points.map(\.value), [30])
        t.append(5, at: t0.addingTimeInterval(601 + 5))
        XCTAssertEqual(t.points.map(\.value), [5])
    }

    func testGapsBreakTheLine() {
        var t = TrendHistory()
        for s in [0.0, 5, 10, 120, 125] { t.append(1, at: t0.addingTimeInterval(s)) }
        XCTAssertEqual(t.segments(at: t0.addingTimeInterval(125)).map(\.count), [3, 2])
        let lines = TrendChart.lines(t, now: t0.addingTimeInterval(125), scale: .fixed(1), in: CGSize(width: 120, height: 10))
        XCTAssertEqual(lines.last?.last?.x ?? 0, 120, accuracy: 1e-9)
    }

    func testClockSetBackStartsOver() {
        var t = TrendHistory()
        t.append(1, at: t0); t.append(2, at: t0.addingTimeInterval(-3600))
        XCTAssertEqual(t.points.map(\.value), [2])
    }
}

final class StatsReadingTests: XCTestCase {
    func testHelpersCountAsTheirApp() {
        let app = "/Applications/Atlas Browser.app"
        let list = [ProcessUsage(pid: 40, name: "Atlas Helper", cpu: 10, memory: 5, bundlePath: ProcessCalculator.bundlePath(app + "/Contents/Helpers/Atlas Helper.app/Contents/MacOS/Atlas Helper")),
                    ProcessUsage(pid: 12, name: "Atlas Browser", cpu: 5, memory: 7, bundlePath: ProcessCalculator.bundlePath(app + "/Contents/MacOS/Atlas Browser")),
                    ProcessUsage(pid: 3, name: "com.apple.WebKit.WebContent", cpu: 1, memory: 1),
                    ProcessUsage(pid: 4, name: "com.apple.WebKit.WebContent", cpu: 1, memory: 1)]
        let out = ProcessCalculator.byApp(list).sorted { $0.cpu > $1.cpu }
        XCTAssertEqual(out.map(\.name), ["Atlas Browser", "Web content"])
        XCTAssertEqual(out[0].cpu, 15); XCTAssertEqual(out[0].memory, 12); XCTAssertEqual(out[0].pid, 12)
        XCTAssertEqual(out[0].bundlePath, app)
        XCTAssertNil(ProcessCalculator.bundlePath("/usr/libexec/thing"))
    }

    func testBatteryTelemetry() throws {
        let ps: [String: Any] = ["Current Capacity": 64, "Max Capacity": 100, "Power Source State": "Battery Power"]
        let smart: [String: Any] = ["DesignCapacity": 5760, "AppleRawMaxCapacity": 5007, "Temperature": 3094,
                                    "PowerTelemetryData": ["SystemLoad": 11341]]
        let b = try XCTUnwrap(BatteryParser.parse(ps: ps, smart: smart))
        XCTAssertEqual(try XCTUnwrap(b.systemWatts), 11.341, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(b.celsius), 30.94, accuracy: 1e-9)
        XCTAssertEqual(b.maxCapacity, 5007)
        XCTAssertNil(try XCTUnwrap(BatteryParser.parse(ps: ps, smart: ["PowerTelemetryData": ["SystemLoad": 0]])).systemWatts)
    }

    func testGPUMemory() throws {
        let g = try XCTUnwrap(GPUParser.stats(from: [["Device Utilization %": 31, "Tiler Utilization %": 30, "In use system memory": 806_518_784]]))
        XCTAssertEqual(g.memoryInUse, 806_518_784)
        XCTAssertEqual(g.tiler, 30)
        XCTAssertNil(g.renderer)
        XCTAssertNil(GPUParser.stats(from: []))
    }

    func testGigabytesKeepADecimal() {
        XCTAssertEqual(StatFormat.gigabytes(12_025_908_429), "11.2 GB")
        XCTAssertEqual(StatFormat.gigabytes(300 << 20), "300 MB")
    }
}
