import Foundation
import Combine

/// UI-facing wrapper over a swappable `StatsProvider`. Demand is the union of what is pinned
/// to a wing and what visible views have retained; when it's empty the provider stops polling.
@MainActor
final class StatsService: ObservableObject {
    // Plain stored properties + one manual `objectWillChange` per sample: two @Published
    // properties would invalidate every observing view twice per update.
    private(set) var snapshot = StatsSnapshot()
    private(set) var history: StatsHistory = [:]
    private(set) var trends: StatsTrends = [:]
    /// Quits apps for the Stats page's verdict. Mock providers name made-up apps, so theirs does nothing.
    private(set) var quitter: AppQuitter

    /// The metric the Stats page opens on next, set by clicking its tile.
    var openOn: StatsItem?

    private(set) var provider: StatsProvider
    private var cancellable: AnyCancellable?
    private var pinned: Set<MetricKind> = []
    private var retained: [MetricKind: Int] = [:]

    init(provider: StatsProvider) {
        self.provider = provider
        quitter = provider is MockStatsProvider ? .mock : .system
        subscribe()
    }

    var demand: Set<MetricKind> {
        var d = pinned
        for (k, n) in retained where n > 0 { d.insert(k) }
        // Process tables are derived from the same sweep as cpu / memory detail.
        return d
    }

    var interval: TimeInterval {
        get { provider.interval }
        set { provider.interval = max(0.5, newValue) }
    }

    /// Metrics needed by always-on wing widgets.
    func setPinned(_ kinds: Set<MetricKind>) {
        pinned = kinds
        pushDemand()
    }

    func retain(_ kinds: Set<MetricKind>) {
        kinds.forEach { retained[$0, default: 0] += 1 }
        pushDemand()
    }

    func release(_ kinds: Set<MetricKind>) {
        for k in kinds { retained[k] = max(0, (retained[k] ?? 0) - 1) }
        pushDemand()
    }

    func use(_ newProvider: StatsProvider) {
        let interval = provider.interval
        provider.setDemand([])
        provider = newProvider
        provider.interval = interval
        objectWillChange.send()
        quitter = newProvider is MockStatsProvider ? .mock : .system
        snapshot = provider.snapshot; history = provider.history; trends = provider.trends
        subscribe()
        pushDemand()
    }

    func fetchPublicIP() async { _ = await provider.fetchPublicIP() }

    private func pushDemand() { provider.setDemand(demand) }

    private func subscribe() {
        cancellable = provider.updates.sink { [weak self] in
            guard let self else { return }
            objectWillChange.send()
            snapshot = provider.snapshot
            history = provider.history
            trends = provider.trends
        }
    }
}
