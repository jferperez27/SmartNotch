import XCTest
import Combine
@testable import SmartNotch

final class StrainLogicTests: XCTestCase {
    func testCooldownPerKey() {
        var c = AlertCooldown(interval: 600)
        let t0 = Date(timeIntervalSince1970: 1_000_000)
        XCTAssertTrue(c.allow("thermal", now: t0))
        XCTAssertFalse(c.allow("thermal", now: t0.addingTimeInterval(599)))
        XCTAssertTrue(c.allow("memory", now: t0.addingTimeInterval(1)), "other kinds have their own clock")
        XCTAssertTrue(c.allow("thermal", now: t0.addingTimeInterval(600)))
    }

    func testThermalAlertsOnlyWhenClimbingIntoThrottling() {
        XCTAssertFalse(ThermalLogic.shouldAlert(from: .nominal, to: .fair))
        XCTAssertTrue(ThermalLogic.shouldAlert(from: .fair, to: .serious))
        XCTAssertTrue(ThermalLogic.shouldAlert(from: .serious, to: .critical))
        XCTAssertFalse(ThermalLogic.shouldAlert(from: .critical, to: .serious), "cooling down is not news")
        XCTAssertFalse(ThermalLogic.shouldAlert(from: .serious, to: .serious))
    }

    func testMemoryHogGroupsHelpersUnderTheirApp() {
        let gb: UInt64 = 1_073_741_824
        let procs: [(path: String, name: String, bytes: UInt64)] = [
            ("/Applications/Atlas Browser.app/Contents/MacOS/Atlas Browser", "Atlas Browser", 2 * gb),
            ("/Applications/Atlas Browser.app/Contents/Frameworks/Atlas Framework.framework/Helpers/Atlas Helper (Renderer).app/Contents/MacOS/Atlas Helper (Renderer)", "Atlas Helper", 3 * gb),
            ("/Applications/Atlas Browser.app/Contents/Frameworks/Atlas Framework.framework/Helpers/Atlas Helper (GPU).app/Contents/MacOS/Atlas Helper (GPU)", "Atlas Helper", 4 * gb),
            ("/Applications/Sketchpad.app/Contents/MacOS/Sketchpad", "Sketchpad", 6 * gb),
            ("/usr/libexec/somedaemon", "somedaemon", 1 * gb),
        ]
        XCTAssertEqual(MemoryHogLogic.top(procs), MemoryHog(name: "Atlas Browser", bytes: 9 * gb))
        XCTAssertEqual(MemoryHogLogic.appName(path: "/usr/bin/perl"), nil)
        XCTAssertEqual(MemoryHogLogic.top([("", "kernel_task", 5 * gb)]), MemoryHog(name: "kernel_task", bytes: 5 * gb))
        XCTAssertNil(MemoryHogLogic.top([]))
    }

    func testMemoryText() {
        XCTAssertEqual(MemoryHogLogic.text(9 * 1_073_741_824 + 100), "9 GB")
        XCTAssertEqual(MemoryHogLogic.text(1_073_741_824 * 14 / 10), "1.4 GB")
        XCTAssertEqual(MemoryHogLogic.text(12 * 1_073_741_824), "12 GB")
        XCTAssertEqual(MemoryHogLogic.text(820 * 1_048_576), "820 MB")
    }

    func testRealScanFindsThisProcess() {
        let all = SystemMemoryPressure.scan()
        XCTAssertTrue(all.contains { $0.bytes > 0 }, "proc_pid_rusage works without extra permissions")
    }
}

@MainActor
final class StrainSourceTests: XCTestCase {
    func testThermalSourceAlertsOncePerTenMinutes() {
        let mock = MockThermalState()
        let source = ThermalActivitySource(provider: mock)
        var clock = Date(timeIntervalSince1970: 1_000_000)
        source.now = { clock }
        var got: [TransientActivity] = []
        let sub = source.events.sink { got.append($0) }
        XCTAssertFalse(mock.isObserving)
        source.start()
        mock.set(.serious)
        XCTAssertEqual(got, [.thermal(critical: false)])
        mock.set(.nominal); mock.set(.critical)
        XCTAssertEqual(got.count, 1, "cooldown")
        clock = clock.addingTimeInterval(601)
        mock.set(.nominal); mock.set(.critical)
        XCTAssertEqual(got.last, .thermal(critical: true))
        source.stop()
        XCTAssertFalse(mock.isObserving)
        sub.cancel()
    }

    func testMemorySourceNamesTheTopAppAndScansOnlyWhenAlerting() async {
        let mock = MockMemoryPressure()
        let source = MemoryPressureActivitySource(provider: mock)
        var got: [TransientActivity] = []
        let sub = source.events.sink { got.append($0) }
        source.start()
        XCTAssertEqual(mock.scans, 0, "no scanning while nothing happens")
        mock.fire(.normal)
        mock.fire(.warning)
        mock.fire(.critical)   // within the cooldown: ignored
        for _ in 0..<20 where got.isEmpty { await Task.yield() }
        XCTAssertEqual(got, [.memoryPressure(critical: false, app: "Atlas Browser", bytes: 9 * 1_073_741_824)])
        XCTAssertEqual(mock.scans, 1)
        source.stop()
        XCTAssertFalse(mock.isObserving)
        sub.cancel()
    }
}
