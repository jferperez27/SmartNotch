import XCTest
import Combine
@testable import SmartNotch

final class NetworkSettlerTests: XCTestCase {
    let t0 = Date(timeIntervalSince1970: 2_000_000)
    let on = NetworkSnapshot(wifi: true, vpn: false)
    let off = NetworkSnapshot(wifi: false, vpn: false)
    let vpn = NetworkSnapshot(wifi: true, vpn: true)

    func testFirstUpdateIsTheBaseline() {
        var s = NetworkSettler()
        XCTAssertNil(s.observe(on, now: t0))
        XCTAssertNil(s.settle(now: t0.addingTimeInterval(10)))
    }

    func testChangeIsReportedOnceItHolds() {
        var s = NetworkSettler()
        _ = s.observe(on, now: t0)
        XCTAssertEqual(s.observe(off, now: t0.addingTimeInterval(1)), t0.addingTimeInterval(6))
        XCTAssertNil(s.settle(now: t0.addingTimeInterval(3)), "too early")
        XCTAssertEqual(s.settle(now: t0.addingTimeInterval(6)), .wifiDisconnected)
        XCTAssertNil(s.settle(now: t0.addingTimeInterval(7)), "reported once")
        _ = s.observe(on, now: t0.addingTimeInterval(20))
        XCTAssertEqual(s.settle(now: t0.addingTimeInterval(25)), .wifiConnected(name: nil))
    }

    func testFlapWithinFiveSecondsIsIgnored() {
        var s = NetworkSettler()
        _ = s.observe(on, now: t0)
        _ = s.observe(off, now: t0.addingTimeInterval(1))
        XCTAssertNil(s.observe(on, now: t0.addingTimeInterval(3)))
        XCTAssertNil(s.settle(now: t0.addingTimeInterval(6)))
        // A second flap that changes twice and ends somewhere new is judged from its last change.
        _ = s.observe(off, now: t0.addingTimeInterval(10))
        _ = s.observe(vpn, now: t0.addingTimeInterval(12))
        XCTAssertNil(s.settle(now: t0.addingTimeInterval(15)))
        XCTAssertEqual(s.settle(now: t0.addingTimeInterval(17)), .vpnConnected)
    }

    func testVPNAndPreferences() {
        var s = NetworkSettler()
        _ = s.observe(on, now: t0)
        _ = s.observe(vpn, now: t0)
        XCTAssertNil(s.settle(now: t0.addingTimeInterval(5), wifi: true, vpn: false), "VPN alerts off")
        _ = s.observe(on, now: t0.addingTimeInterval(10))
        XCTAssertEqual(s.settle(now: t0.addingTimeInterval(15)), .vpnDisconnected)
        // Wi-Fi and VPN dropping together: one alert, about Wi-Fi.
        _ = s.observe(vpn, now: t0.addingTimeInterval(20)); _ = s.settle(now: t0.addingTimeInterval(25))
        _ = s.observe(off, now: t0.addingTimeInterval(30))
        XCTAssertEqual(s.settle(now: t0.addingTimeInterval(35)), .wifiDisconnected)
    }

    func testReconnectingAfterWakeIsSilent() {
        var s = NetworkSettler()
        _ = s.observe(off, now: t0)
        s.quiet(until: t0.addingTimeInterval(30))
        _ = s.observe(on, now: t0.addingTimeInterval(4))
        XCTAssertNil(s.settle(now: t0.addingTimeInterval(9)))
        XCTAssertEqual(s.committed, on, "absorbed, not left pending")
        _ = s.observe(off, now: t0.addingTimeInterval(60))
        XCTAssertEqual(s.settle(now: t0.addingTimeInterval(65)), .wifiDisconnected)
    }

    func testSnapshotFromInterfaces() {
        XCTAssertEqual(NetworkSnapshot(satisfied: true, interfaces: [("en0", true), ("utun4", false)]), vpn)
        XCTAssertEqual(NetworkSnapshot(satisfied: true, interfaces: [("en5", false)]), NetworkSnapshot(wifi: false, vpn: false))
        XCTAssertEqual(NetworkSnapshot(satisfied: false, interfaces: [("en0", true)]), off)
        XCTAssertTrue(NetworkSnapshot.isTunnel("ipsec0")); XCTAssertTrue(NetworkSnapshot.isTunnel("ppp0"))
        XCTAssertFalse(NetworkSnapshot.isTunnel("en0"))
    }
}

@MainActor
final class NetworkSourceTests: XCTestCase {
    func testSourceNamesTheNetworkWhenAvailable() {
        let mock = MockNetworkPath()
        let source = NetworkActivitySource(provider: mock)
        var clock = Date(timeIntervalSince1970: 3_000_000)
        source.now = { clock }
        var got: [TransientActivity] = []
        let sub = source.events.sink { got.append($0) }
        source.start()
        XCTAssertTrue(mock.isRunning)
        mock.send(NetworkSnapshot(wifi: false, vpn: false))
        mock.send(NetworkSnapshot(wifi: true, vpn: false))
        clock = clock.addingTimeInterval(5)
        source.settleNow()
        XCTAssertEqual(got, [.network(.wifiConnected(name: "Harbor Guest"))])
        mock.name = nil
        mock.send(NetworkSnapshot(wifi: false, vpn: false)); clock = clock.addingTimeInterval(5); source.settleNow()
        mock.send(NetworkSnapshot(wifi: true, vpn: false)); clock = clock.addingTimeInterval(5); source.settleNow()
        XCTAssertEqual(got.last, .network(.wifiConnected(name: nil)), "no name without permission: plain \"Wi-Fi connected\"")
        source.stop()
        XCTAssertFalse(mock.isRunning)
        sub.cancel()
    }
}
