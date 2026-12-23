import XCTest
@testable import SmartNotch

final class AdapterRestartPolicyTests: XCTestCase {
    func testWorkingAdapterThatDiesIsRestartedQuickly() {
        var p = AdapterRestartPolicy()
        XCTAssertEqual(p.processExited(ranFor: 3600, receivedData: true), .restart(after: 1),
                       "e.g. killed after sleep: restart, don't fall back")
        XCTAssertEqual(p.quickFailures, 0)
    }

    func testDataAloneCountsAsHealthyEvenIfShortLived() {
        var p = AdapterRestartPolicy()
        XCTAssertEqual(p.processExited(ranFor: 2, receivedData: true), .restart(after: 1))
    }

    func testLongRunWithoutDataCountsAsHealthy() {
        var p = AdapterRestartPolicy()
        XCTAssertEqual(p.processExited(ranFor: 120, receivedData: false), .restart(after: 1))
    }

    func testQuickFailuresBackOffThenGiveUp() {
        var p = AdapterRestartPolicy()
        XCTAssertEqual(p.processExited(ranFor: 0.1, receivedData: false), .restart(after: 1))
        XCTAssertEqual(p.processExited(ranFor: 0.1, receivedData: false), .restart(after: 2))
        XCTAssertEqual(p.processExited(ranFor: 0.1, receivedData: false), .restart(after: 4))
        XCTAssertEqual(p.processExited(ranFor: 0.1, receivedData: false), .restart(after: 8))
        XCTAssertEqual(p.processExited(ranFor: 0.1, receivedData: false), .giveUp)
    }

    func testHealthyRunResetsTheFailureCount() {
        var p = AdapterRestartPolicy()
        _ = p.processExited(ranFor: 0.1, receivedData: false)
        _ = p.processExited(ranFor: 0.1, receivedData: false)
        _ = p.processExited(ranFor: 300, receivedData: true)
        XCTAssertEqual(p.quickFailures, 0)
        XCTAssertEqual(p.processExited(ranFor: 0.1, receivedData: false), .restart(after: 1))
    }

    func testResetAllowsAFreshProbeAfterGivingUp() {
        var p = AdapterRestartPolicy()
        for _ in 0..<5 { _ = p.processExited(ranFor: 0.1, receivedData: false) }
        p.reset()
        XCTAssertEqual(p.processExited(ranFor: 0.1, receivedData: false), .restart(after: 1))
    }

    func testBackoffIsCapped() {
        var p = AdapterRestartPolicy(maxQuickFailures: 20, maxBackoff: 30)
        var last: AdapterRestartPolicy.Decision = .giveUp
        for _ in 0..<10 { last = p.processExited(ranFor: 0.1, receivedData: false) }
        XCTAssertEqual(last, .restart(after: 30))
    }
}

final class AdapterParserThirdPartyTests: XCTestCase {
    /// The shape a third-party player's event arrives in through the adapter (fictional track).
    func testThirdPartyClientEventParses() {
        let json = #"{"artist":"Harbor Lights","elapsed":0.339,"rate":1,"title":"Slow Tide","duration":199.946,"album":"Coastlines","playing":1,"timestamp":1796922811.144082,"pid":92446}"#
        guard case .nowPlaying(let np, let pid, _)? = AdapterParser.parse(line: Data(json.utf8)) else { return XCTFail() }
        XCTAssertEqual(np.title, "Slow Tide")
        XCTAssertTrue(np.isPlaying)
        XCTAssertEqual(pid, 92446)
    }
}
