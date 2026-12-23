import Foundation
import Combine

/// Source of system metrics. Polling must run only for the metrics in the demanded set and
/// stop entirely when that set is empty.
@MainActor
protocol StatsProvider: AnyObject {
    var snapshot: StatsSnapshot { get }
    var history: StatsHistory { get }
    /// The last ten minutes, for the Stats page.
    var trends: StatsTrends { get }
    var updates: AnyPublisher<Void, Never> { get }
    var interval: TimeInterval { get set }
    /// Replaces the set of metrics currently shown somewhere. Empty = stop polling.
    func setDemand(_ kinds: Set<MetricKind>)
    func fetchPublicIP() async -> String?
}

/// Real provider. Sampling happens on a private serial queue; results hop to the main actor.
@MainActor
final class SystemStatsProvider: StatsProvider {
    private(set) var snapshot = StatsSnapshot()
    private(set) var history: StatsHistory = [:]
    private(set) var trends: StatsTrends = [:]
    private let subject = PassthroughSubject<Void, Never>()
    var updates: AnyPublisher<Void, Never> { subject.eraseToAnyPublisher() }

    var interval: TimeInterval = 2 {
        didSet { if interval != oldValue { reschedule() } }
    }

    private let worker = StatsWorker()
    private var demand: Set<MetricKind> = []
    private var timer: DispatchSourceTimer?

    var isPolling: Bool { timer != nil }

    func setDemand(_ kinds: Set<MetricKind>) {
        guard kinds != demand else { return }
        demand = kinds
        reschedule()
    }

    private func reschedule() {
        timer?.cancel()
        timer = nil
        guard !demand.isEmpty else { return }
        let kinds = demand
        let t = DispatchSource.makeTimerSource(queue: worker.queue)
        // A short lead-in so first deltas arrive fast; then steady cadence.
        t.schedule(deadline: .now() + 0.05, repeating: interval, leeway: .milliseconds(100))
        t.setEventHandler { [weak self, worker] in
            let result = worker.sample(kinds: kinds)
            DispatchQueue.main.async {
                MainActor.assumeIsolated { self?.apply(result) }
            }
        }
        t.resume()
        timer = t
    }

    private func apply(_ result: StatsWorker.Result) {
        guard isPolling else { return }
        snapshot = result.snapshot
        history = result.history
        trends = result.trends
        subject.send()
    }

    func fetchPublicIP() async -> String? {
        let ip = await NetworkSampler.fetchPublicIP()
        if var net = snapshot.network { net.publicIP = ip; snapshot.network = net; subject.send() }
        return ip
    }
}

/// Owns all sampler state; touched only from `queue`.
final class StatsWorker: @unchecked Sendable {
    struct Result { var snapshot: StatsSnapshot; var history: StatsHistory; var trends: StatsTrends }

    let queue = DispatchQueue(label: "smartnotch.stats", qos: .utility)
    private let cpu = CPUSampler(), memory = MemorySampler(), processes = ProcessSampler()
    private let disk = DiskSampler(), network = NetworkSampler(), sensors = SensorSampler()
    private var snapshot = StatsSnapshot()
    private var history: StatsHistory = [:]
    private var trends: StatsTrends = [:]
    private var publicIP: String?
    private var sensorsSampledAt = Date.distantPast
    /// Reading every temperature sensor costs ~40 ms of IPC on Apple Silicon (it dominated idle CPU
    /// when a wing showed temperature), and temperatures drift slowly: sample them at most this often.
    static let sensorInterval: TimeInterval = 5
    /// While only a wing shows temperature (the Stats page, which also wants processes, is closed).
    static let wingSensorInterval: TimeInterval = 15

    static func sensorInterval(for kinds: Set<MetricKind>) -> TimeInterval {
        kinds.contains(.processes) ? sensorInterval : wingSensorInterval
    }

    private func push(_ key: HistoryKey, _ v: Double) {
        var h = history[key] ?? SampleHistory()
        h.append(v)
        history[key] = h
        trends[key, default: TrendHistory()].append(v, at: snapshot.timestamp)
    }

    func sample(kinds: Set<MetricKind>) -> Result {
        let now = Date()
        snapshot.timestamp = now
        snapshot.uptime = ProcessInfo.processInfo.systemUptime
        snapshot.thermal = ThermalLevel(ProcessInfo.processInfo.thermalState)
        var procs: [ProcessUsage] = []
        if kinds.contains(.processes) { procs = ProcessCalculator.byApp(processes.sample(now: now)) }

        if kinds.contains(.cpu) {
            if var c = cpu.sample() {
                c.topProcesses = ProcessCalculator.topByCPU(procs)
                snapshot.cpu = c
                push(.cpu, c.total)
            }
        }
        if kinds.contains(.gpu), let g = GPUSampler.sample() {
            snapshot.gpu = g
            push(.gpu, g.utilization)
        }
        if kinds.contains(.memory), var m = memory.sample() {
            m.topProcesses = ProcessCalculator.topByMemory(procs)
            snapshot.memory = m
            push(.memory, m.usedFraction * 100)
        }
        if kinds.contains(.disk) {
            let d = disk.sample(now: now)
            snapshot.disk = d
            push(.diskRead, d.readBps); push(.diskWrite, d.writeBps)
        }
        if kinds.contains(.network) {
            var n = network.sample(now: now)
            n.publicIP = publicIP
            if kinds.contains(.wifi) { n.wifi = network.wifiLink(primary: n.interface, now: now) }
            snapshot.network = n
            push(.netDown, n.downBps); push(.netUp, n.upBps)
        }
        if kinds.contains(.battery), let b = BatterySampler.sample() {
            snapshot.battery = b
            push(.battery, b.percent)
            if let w = b.systemWatts { push(.power, w) }
        }
        if kinds.contains(.sensors), now.timeIntervalSince(sensorsSampledAt) >= Self.sensorInterval(for: kinds) - 0.1 {
            sensorsSampledAt = now
            let s = sensors.sample()
            snapshot.sensors = s
            if let t = s.headline { push(.temperature, t) }
        }
        return Result(snapshot: snapshot, history: history, trends: trends)
    }
}
