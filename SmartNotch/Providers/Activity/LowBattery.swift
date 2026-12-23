import Foundation
import Combine

/// Decides when a low-battery alert is due. Pure, so every rule is unit-tested:
/// - each level fires at most once while unplugged (at or below the level),
/// - jumping over several levels at once (e.g. after sleep) shows only the lowest,
/// - plugging in resets all levels,
/// - the first reading after starting only arms the levels already passed, except the most urgent
///   one, so turning the feature on (or launching) at 15% doesn't announce "20%" after the fact.
struct LowBatteryTracker: Equatable {
    /// Distinct levels, highest first, each within 1…99.
    private(set) var levels: [Int]
    private(set) var fired: Set<Int> = []
    private var primed = false

    static let defaultLevels = [20, 10, 5]

    init(levels: [Int] = LowBatteryTracker.defaultLevels) {
        self.levels = Self.normalize(levels)
    }

    static func normalize(_ levels: [Int]) -> [Int] {
        Array(Set(levels.map { min(99, max(1, $0)) })).sorted(by: >)
    }

    /// Changes the levels, keeping what was already announced for levels that remain.
    mutating func setLevels(_ new: [Int]) {
        levels = Self.normalize(new)
        fired.formIntersection(levels)
    }

    /// Feed every reading; returns the level to announce, if any.
    mutating func update(percent: Int, pluggedIn: Bool) -> Int? {
        defer { primed = true }
        if pluggedIn { fired = []; return nil }
        let crossed = levels.filter { percent <= $0 && !fired.contains($0) }
        guard let lowest = crossed.min() else { return nil }
        fired.formUnion(crossed)
        if !primed && lowest != levels.last { return nil }
        return lowest
    }

    /// How loud the alert for `level` is: the lowest level is critical, the highest (when there
    /// are at least two) a gentle notice, anything between elevated.
    func urgency(for level: Int) -> AlertUrgency {
        guard let i = levels.firstIndex(of: level) else { return .notice }
        if i == levels.count - 1 { return .critical }
        if i == 0 { return .notice }
        return .elevated
    }
}

/// Low-battery alerts. Shares the power-source notification with the charger alert (no polling):
/// macOS posts it on every percent change and when the adapter is (un)plugged.
@MainActor
final class LowBatteryActivitySource: ActivityEventSource {
    private let subject = PassthroughSubject<TransientActivity, Never>()
    private let power: PowerSourceProviding
    private var token: Int?
    private(set) var tracker: LowBatteryTracker
    var events: AnyPublisher<TransientActivity, Never> { subject.eraseToAnyPublisher() }

    init(power: PowerSourceProviding? = nil, levels: [Int] = LowBatteryTracker.defaultLevels) {
        self.power = power ?? SystemPowerSource.shared
        tracker = LowBatteryTracker(levels: levels)
    }

    /// New levels from Settings. Levels already announced stay announced until the next plug-in.
    func setLevels(_ levels: [Int]) {
        tracker.setLevels(levels)
    }

    func start() {
        guard token == nil else { return }
        token = power.addObserver { [weak self] in self?.check() }
        check()
    }

    func stop() {
        if let token { power.removeObserver(token) }
        token = nil
        tracker = LowBatteryTracker(levels: tracker.levels)
    }

    private func check() {
        guard let b = power.current() else { return }
        let percent = Int(b.percent.rounded())
        guard let level = tracker.update(percent: percent, pluggedIn: b.isPluggedIn) else { return }
        let urgency = tracker.urgency(for: level)
        subject.send(.lowBattery(percent: percent, urgency: urgency,
                                 minutesRemaining: urgency == .critical ? b.minutesRemaining : nil))
    }
}
