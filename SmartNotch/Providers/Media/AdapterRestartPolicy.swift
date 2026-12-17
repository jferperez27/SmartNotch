import Foundation

/// Decides what to do when the MediaRemote adapter process exits. Pure value type so the rules
/// are unit-tested: a helper that was working gets restarted (it can die after sleep, a
/// `mediaremoted` restart, or a crash); only one that keeps dying right after launch is given up on.
struct AdapterRestartPolicy: Equatable {
    enum Decision: Equatable {
        case restart(after: TimeInterval)
        case giveUp
    }

    /// A run this long (or one that delivered any event) counts as healthy.
    var stableAfter: TimeInterval = 20
    /// Consecutive quick failures tolerated before giving up.
    var maxQuickFailures = 4
    var maxBackoff: TimeInterval = 30

    private(set) var quickFailures = 0

    mutating func processExited(ranFor duration: TimeInterval, receivedData: Bool) -> Decision {
        if receivedData || duration >= stableAfter {
            quickFailures = 0
            return .restart(after: 1)
        }
        quickFailures += 1
        if quickFailures > maxQuickFailures { return .giveUp }
        return .restart(after: min(maxBackoff, pow(2, Double(quickFailures - 1))))
    }

    /// Called before deliberately probing the adapter again (from fallback, or after wake).
    mutating func reset() { quickFailures = 0 }
}
