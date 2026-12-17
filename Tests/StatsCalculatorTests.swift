import XCTest
@testable import SmartNotch

final class CPUCalculatorTests: XCTestCase {
    func testUsageSplitsUserSystemIdle() {
        let a = CoreTicks(user: 100, system: 50, idle: 800, nice: 50)
        let b = CoreTicks(user: 160, system: 80, idle: 860, nice: 50)   // +60 user, +30 sys, +60 idle
        let u = CPUCalculator.usage(prev: a, curr: b)
        XCTAssertEqual(u.user, 60.0 / 150, accuracy: 1e-9)
        XCTAssertEqual(u.system, 30.0 / 150, accuracy: 1e-9)
        XCTAssertEqual(u.total, 90.0 / 150, accuracy: 1e-9)
    }

    func testNiceCountsAsUser() {
        let u = CPUCalculator.usage(prev: CoreTicks(user: 0, system: 0, idle: 0, nice: 0),
                                    curr: CoreTicks(user: 0, system: 0, idle: 50, nice: 50))
        XCTAssertEqual(u.user, 0.5, accuracy: 1e-9)
    }

    func testCounterWrapAround() {
        let a = CoreTicks(user: UInt32.max - 9, system: 0, idle: 0, nice: 0)
        let b = CoreTicks(user: 10, system: 0, idle: 20, nice: 0)       // user advanced by 20 across the wrap
        let u = CPUCalculator.usage(prev: a, curr: b)
        XCTAssertEqual(u.user, 0.5, accuracy: 1e-9)
    }

    func testIdleSystemYieldsZeroNotNaN() {
        let t = CoreTicks(user: 5, system: 5, idle: 5, nice: 5)
        XCTAssertEqual(CPUCalculator.usage(prev: t, curr: t).total, 0)
    }

    func testAggregateMarksEfficiencyCoresFirst() {
        let prev = [CoreTicks](repeating: CoreTicks(user: 0, system: 0, idle: 0, nice: 0), count: 4)
        let curr = [CoreTicks(user: 10, system: 0, idle: 90, nice: 0),
                    CoreTicks(user: 10, system: 0, idle: 90, nice: 0),
                    CoreTicks(user: 90, system: 10, idle: 0, nice: 0),
                    CoreTicks(user: 50, system: 0, idle: 50, nice: 0)]
        let s = CPUCalculator.compute(prev: prev, curr: curr, efficiencyCores: 2)
        XCTAssertEqual(s.cores.map(\.isEfficiency), [true, true, false, false])
        XCTAssertEqual(s.cores[2].usage, 100, accuracy: 1e-9)
        XCTAssertEqual(s.total, (10 + 10 + 100 + 50) / 4.0, accuracy: 1e-9)
        XCTAssertEqual(s.user + s.system, s.total, accuracy: 1e-9)
    }

    func testMismatchedCoreCountsAreIgnored() {
        XCTAssertEqual(CPUCalculator.compute(prev: [], curr: [CoreTicks(user: 1, system: 1, idle: 1, nice: 1)], efficiencyCores: 0), CPUStats())
    }
}

final class MemoryCalculatorTests: XCTestCase {
    // Page counts taken from a real `vm_stat` capture on a 16 GB Apple Silicon Mac (16 KiB pages).
    private let vm = VMCounters(pageSize: 16384, free: 17_212, active: 190_000, inactive: 180_000, wired: 140_900,
                                compressorPages: 416_000, speculative: 5_000, purgeable: 12_000, external: 150_000, internalPages: 288_000)

    func testActivityMonitorAccounting() {
        let m = MemoryCalculator.compute(vm: vm, totalBytes: 16 << 30, swapUsed: 1 << 30, swapTotal: 3 << 30,
                                         availablePercent: 44, pressureLevel: 2)
        XCTAssertEqual(m.app, (288_000 - 12_000) * 16384)
        XCTAssertEqual(m.wired, 140_900 * 16384)
        XCTAssertEqual(m.compressed, 416_000 * 16384)
        XCTAssertEqual(m.cached, (150_000 + 12_000) * 16384)
        XCTAssertEqual(m.used, m.app + m.wired + m.compressed)
        XCTAssertEqual(m.pressurePercent, 56, accuracy: 1e-9)
        XCTAssertEqual(m.pressure, .warning)
    }

    func testPurgeableLargerThanInternalDoesNotUnderflow() {
        var v = vm; v.purgeable = 999_999
        XCTAssertEqual(MemoryCalculator.compute(vm: v, totalBytes: 1, swapUsed: 0, swapTotal: 0, availablePercent: 100, pressureLevel: 1).app, 0)
    }

    func testPressureClampedAndUnknownLevelIsNormal() {
        let m = MemoryCalculator.compute(vm: vm, totalBytes: 1 << 30, swapUsed: 0, swapTotal: 0, availablePercent: 140, pressureLevel: 9)
        XCTAssertEqual(m.pressurePercent, 0)
        XCTAssertEqual(m.pressure, .normal)
    }
}

final class RateCalculatorTests: XCTestCase {
    func testNetworkRatesSumEthernetOnly() {
        let prev = ["en0": ByteCounters(rx: 1_000, tx: 500), "lo0": ByteCounters(rx: 0, tx: 0), "utun3": ByteCounters(rx: 0, tx: 0)]
        let curr = ["en0": ByteCounters(rx: 3_000, tx: 1_500), "lo0": ByteCounters(rx: 9_999_999, tx: 9_999_999), "utun3": ByteCounters(rx: 5_000, tx: 5_000)]
        let r = RateCalculator.networkRates(prev: prev, curr: curr, dt: 2)
        XCTAssertEqual(r.down, 1_000, accuracy: 1e-9)
        XCTAssertEqual(r.up, 500, accuracy: 1e-9)
    }

    func testThirtyTwoBitWrap() {
        let prev = ["en0": ByteCounters(rx: UInt64(UInt32.max) - 99, tx: 0)]
        let curr = ["en0": ByteCounters(rx: 100, tx: 0)]       // wrapped: 200 bytes
        XCTAssertEqual(RateCalculator.networkRates(prev: prev, curr: curr, dt: 1).down, 200, accuracy: 1e-9)
    }

    func testNewInterfaceHasNoBaseline() {
        let r = RateCalculator.networkRates(prev: [:], curr: ["en0": ByteCounters(rx: 1 << 30, tx: 1 << 30)], dt: 1)
        XCTAssertEqual(r.down, 0)
    }

    func testZeroIntervalIsSafe() {
        XCTAssertEqual(RateCalculator.networkRates(prev: [:], curr: [:], dt: 0).down, 0)
        XCTAssertEqual(RateCalculator.diskRates(prev: ByteCounters(rx: 0, tx: 0), curr: ByteCounters(rx: 5, tx: 5), dt: 0).read, 0)
    }

    func testDiskRatesAndCounterReset() {
        let r = RateCalculator.diskRates(prev: ByteCounters(rx: 1_000, tx: 4_000), curr: ByteCounters(rx: 5_000, tx: 6_000), dt: 2)
        XCTAssertEqual(r.read, 2_000, accuracy: 1e-9)
        XCTAssertEqual(r.write, 1_000, accuracy: 1e-9)
        XCTAssertEqual(RateCalculator.diskRates(prev: ByteCounters(rx: 9_000, tx: 9_000), curr: ByteCounters(rx: 10, tx: 10), dt: 1).read, 0)
    }
}

final class ProcessCalculatorTests: XCTestCase {
    func testCPUPercentFromDeltaAndTopN() {
        let prev: [Int32: UInt64] = [1: 0, 2: 1_000_000_000, 3: 0]
        let curr = [ProcessSample(pid: 1, name: "busy", cpuTimeNs: 3_000_000_000, residentBytes: 100),
                    ProcessSample(pid: 2, name: "calm", cpuTimeNs: 1_200_000_000, residentBytes: 900),
                    ProcessSample(pid: 3, name: "idle", cpuTimeNs: 0, residentBytes: 500),
                    ProcessSample(pid: 4, name: "new", cpuTimeNs: 9_000_000_000, residentBytes: 1)]  // no baseline → 0
        let u = ProcessCalculator.usage(prev: prev, curr: curr, dt: 2)
        XCTAssertEqual(u.first { $0.pid == 1 }?.cpu ?? 0, 150, accuracy: 1e-9)   // 3s of CPU in 2s = 150% of one core
        XCTAssertEqual(u.first { $0.pid == 4 }?.cpu ?? -1, 0)
        XCTAssertEqual(ProcessCalculator.topByCPU(u, count: 5).map(\.name), ["busy", "calm"])
        XCTAssertEqual(ProcessCalculator.topByMemory(u, count: 2).map(\.name), ["calm", "idle"])
    }

    func testTopLimitsToFive() {
        let list = (1...9).map { ProcessUsage(pid: Int32($0), name: "p\($0)", cpu: Double($0), memory: UInt64($0)) }
        XCTAssertEqual(ProcessCalculator.topByCPU(list).map(\.pid), [9, 8, 7, 6, 5])
    }
}

final class ParserTests: XCTestCase {
    func testGPUPicksBusiestAcceleratorAndSupportsIntelKey() {
        XCTAssertEqual(GPUParser.utilization(from: [["Device Utilization %": 12], ["Device Utilization %": 37]]), 37)
        XCTAssertEqual(GPUParser.utilization(from: [["GPU Activity(%)": 8]]), 8)
        XCTAssertNil(GPUParser.utilization(from: [["Unrelated": 1]]))
        XCTAssertEqual(GPUParser.utilization(from: [["Device Utilization %": 400]]), 100)
    }

    // Values from the AppleSmartBattery capture on a 2023 MacBook Air (see ioreg).
    func testBatteryFixtureOnAC() throws {
        let ps: [String: Any] = ["Current Capacity": 100, "Max Capacity": 100, "Is Charging": false,
                                 "Power Source State": "AC Power", "Time to Empty": 0, "Time to Full Charge": 0]
        let smart: [String: Any] = ["CycleCount": 433, "DesignCapacity": 5760, "AppleRawMaxCapacity": 4865,
                                    "Voltage": 13044, "InstantAmperage": 0]
        let b = try XCTUnwrap(BatteryParser.parse(ps: ps, smart: smart))
        XCTAssertEqual(b.percent, 100)
        XCTAssertTrue(b.isPluggedIn)
        XCTAssertEqual(b.cycleCount, 433)
        XCTAssertEqual(try XCTUnwrap(b.healthPercent), 84.46, accuracy: 0.01)
        XCTAssertEqual(b.powerWatts, 0)
    }

    func testBatteryDischargeWattsFromUnsignedAmperage() throws {
        let negative = NSNumber(value: UInt64(bitPattern: Int64(-1200)))      // IOKit returns signed values as unsigned
        let ps: [String: Any] = ["Current Capacity": 64, "Max Capacity": 100, "Is Charging": false,
                                 "Power Source State": "Battery Power", "Time to Empty": 312]
        let b = try XCTUnwrap(BatteryParser.parse(ps: ps, smart: ["Voltage": 12000, "InstantAmperage": negative, "CycleCount": 10]))
        XCTAssertEqual(try XCTUnwrap(b.powerWatts), 14.4, accuracy: 0.001)
        XCTAssertEqual(b.minutesRemaining, 312)
        XCTAssertFalse(b.isPluggedIn)
    }

    func testBatteryChargingUsesTimeToFullAndIgnoresUnknown() throws {
        let ps: [String: Any] = ["Current Capacity": 40, "Max Capacity": 100, "Is Charging": true,
                                 "Power Source State": "AC Power", "Time to Empty": -1, "Time to Full Charge": 75]
        XCTAssertEqual(try XCTUnwrap(BatteryParser.parse(ps: ps, smart: nil)).minutesRemaining, 75)
        let calc: [String: Any] = ["Current Capacity": 40, "Max Capacity": 100, "Time to Empty": -1, "Power Source State": "Battery Power"]
        XCTAssertNil(try XCTUnwrap(BatteryParser.parse(ps: calc, smart: nil)).minutesRemaining)
    }

    func testBatteryMissingCapacityIsNil() {
        XCTAssertNil(BatteryParser.parse(ps: [:], smart: nil))
    }

    func testSensorClassificationAndCleaning() {
        XCTAssertEqual(SensorClassifier.kind(forName: "PMU tdie5"), .cpu)
        XCTAssertEqual(SensorClassifier.kind(forName: "GPU MTR Temp Sensor1"), .gpu)
        XCTAssertEqual(SensorClassifier.kind(forName: "gas gauge battery"), .battery)
        XCTAssertEqual(SensorClassifier.kind(forName: "NAND CH0 temp"), .storage)
        XCTAssertEqual(SensorClassifier.kind(forName: "SOC MTR Temp"), .soc)
        let cleaned = SensorClassifier.clean([("PMU tdie1", 62), ("PMU tdie1", 63), ("bad", 0), ("hot", 400), ("GPU 1", 55)])
        XCTAssertEqual(cleaned.map(\.name), ["PMU tdie1", "GPU 1"])
    }

    func testSensorStatsHeadlinePrefersCPU() {
        let s = SensorStats(temps: [SensorReading(name: "a", celsius: 60, kind: .cpu), SensorReading(name: "b", celsius: 70, kind: .cpu),
                                    SensorReading(name: "g", celsius: 40, kind: .gpu)], fans: [])
        XCTAssertEqual(s.headline, 65)
        XCTAssertNil(SensorStats().headline)
        XCTAssertTrue(SensorStats().isEmpty)
    }

    func testSMCDecoding() {
        XCTAssertEqual(SMCDecoder.decode(type: "flt ", bytes: [0x00, 0x00, 0xC8, 0x44]) ?? 0, 1600, accuracy: 0.001)   // 1600.0f little-endian
        XCTAssertEqual(SMCDecoder.decode(type: "fpe2", bytes: [0x1C, 0x20]) ?? 0, 1800, accuracy: 0.001)               // 14.2 fixed point
        XCTAssertEqual(SMCDecoder.decode(type: "sp78", bytes: [0x2D, 0x80]) ?? 0, 45.5, accuracy: 0.001)
        XCTAssertEqual(SMCDecoder.decode(type: "ui8 ", bytes: [2]), 2)
        XCTAssertNil(SMCDecoder.decode(type: "zzzz", bytes: [1, 2, 3, 4]))
        XCTAssertNil(SMCDecoder.decode(type: "flt ", bytes: [1]))
    }
}

final class FormatAndHistoryTests: XCTestCase {
    func testUnitsAreAlwaysShown() {
        XCTAssertEqual(StatFormat.rate(0), "0 B/s")
        XCTAssertEqual(StatFormat.rate(1_500), "1.5 KB/s")
        XCTAssertEqual(StatFormat.rate(25_000_000), "25 MB/s")
        XCTAssertEqual(StatFormat.bytes(13 << 30), "13 GB")
        XCTAssertEqual(StatFormat.percent(33.6), "34%")
        XCTAssertEqual(StatFormat.duration(minutes: 312), "5h 12m")
        XCTAssertEqual(StatWing.short(1_200_000), "1.2M/s")
    }

    func testHistoryKeepsLast60() {
        var h = SampleHistory()
        (0..<75).forEach { h.append(Double($0)) }
        XCTAssertEqual(h.values.count, 60)
        XCTAssertEqual(h.values.first, 15)
        XCTAssertEqual(h.values.last, 74)
    }

    func testSparklinePointsRightAlignedAndScaled() {
        let pts = Sparkline.points([0, 50, 100], in: CGSize(width: 59, height: 20), maxValue: 100)
        XCTAssertEqual(pts.last?.x ?? 0, 59, accuracy: 1e-9)
        XCTAssertEqual(pts.first?.x ?? 0, 57, accuracy: 1e-9)
        XCTAssertLessThan(pts[2].y, pts[0].y, "higher value sits higher")
        XCTAssertTrue(Sparkline.points([1], in: CGSize(width: 10, height: 10), maxValue: nil).isEmpty)
    }

    func testSemanticColorsOnlyWhereActionable() {
        XCTAssertEqual(StatTone.load(10), .white)
        XCTAssertEqual(StatTone.load(75), StatTone.warn)
        XCTAssertEqual(StatTone.load(95), StatTone.bad)
        XCTAssertEqual(StatTone.memoryPressure(.critical), StatTone.bad)
        XCTAssertEqual(StatTone.diskUsed(0.5), .white)
    }
}

@MainActor
final class StatsServiceTests: XCTestCase {
    func testNoDemandMeansNoPolling() {
        let mock = MockStatsProvider(); mock.autoRun = false
        let svc = StatsService(provider: mock)
        XCTAssertTrue(mock.demand.isEmpty)
        svc.retain([.cpu]); XCTAssertEqual(mock.demand, [.cpu])
        svc.release([.cpu]); XCTAssertTrue(mock.demand.isEmpty, "polling stops when the last view goes away")
    }

    func testDemandIsUnionOfPinnedAndRetainedWithRefCounts() {
        let mock = MockStatsProvider(); mock.autoRun = false
        let svc = StatsService(provider: mock)
        svc.setPinned([.cpu, .network])
        svc.retain([.cpu, .gpu]); svc.retain([.gpu])
        XCTAssertEqual(mock.demand, [.cpu, .network, .gpu])
        svc.release([.cpu, .gpu])
        XCTAssertEqual(mock.demand, [.cpu, .network, .gpu], "gpu still retained once; cpu pinned")
        svc.release([.gpu])
        XCTAssertEqual(mock.demand, [.cpu, .network])
        svc.setPinned([])
        XCTAssertTrue(mock.demand.isEmpty)
    }

    func testOnlyDemandedMetricsAreProduced() {
        let mock = MockStatsProvider(); mock.autoRun = false
        let svc = StatsService(provider: mock)
        svc.retain([.cpu])
        mock.tick()
        XCTAssertNotNil(svc.snapshot.cpu)
        XCTAssertNil(svc.snapshot.gpu)
        XCTAssertNil(svc.snapshot.network)
        XCTAssertEqual(svc.history[.cpu]?.values.count, 1)
    }

    func testHistoryCapsAtSixtyViaService() {
        let mock = MockStatsProvider(); mock.autoRun = false
        let svc = StatsService(provider: mock)
        svc.retain([.network])
        (0..<80).forEach { _ in mock.tick() }
        XCTAssertEqual(svc.history[.netDown]?.values.count, 60)
    }

    func testPublicIPOnDemandOnly() async {
        let mock = MockStatsProvider(); mock.autoRun = false
        let svc = StatsService(provider: mock)
        svc.retain([.network]); mock.tick()
        XCTAssertNil(svc.snapshot.network?.publicIP)
        await svc.fetchPublicIP()
        XCTAssertEqual(svc.snapshot.network?.publicIP, "203.0.113.7")
    }

    func testWidgetsMapToMetrics() {
        XCTAssertEqual(WidgetKind.cpu.metric, .cpu)
        XCTAssertEqual(WidgetKind.temps.metric, .sensors)
        XCTAssertNil(WidgetKind.clock.metric)
        XCTAssertNil(WidgetKind.nowPlayingArt.metric)
    }
}
