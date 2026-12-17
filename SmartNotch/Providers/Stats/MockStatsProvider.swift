import Foundation
import Combine

/// Deterministic stand-in: values follow smooth functions of an internal tick so charts look
/// alive in the DEBUG build, and tests can step it by hand with `tick()`.
@MainActor
final class MockStatsProvider: StatsProvider {
    private(set) var snapshot = StatsSnapshot()
    private(set) var history: StatsHistory = [:]
    private let subject = PassthroughSubject<Void, Never>()
    var updates: AnyPublisher<Void, Never> { subject.eraseToAnyPublisher() }
    var interval: TimeInterval = 2 { didSet { if interval != oldValue { reschedule() } } }

    private(set) var demand: Set<MetricKind> = []
    private(set) var demandLog: [Set<MetricKind>] = []
    private var step = 0
    private var timer: Timer?
    /// When false the mock only advances on `tick()` (used by tests).
    var autoRun = true

    var isPolling: Bool { timer != nil }

    func setDemand(_ kinds: Set<MetricKind>) {
        guard kinds != demand else { return }
        demand = kinds
        demandLog.append(kinds)
        reschedule()
    }

    private func reschedule() {
        timer?.invalidate(); timer = nil
        guard !demand.isEmpty, autoRun else { return }
        tick()
        timer = Timer.scheduledTimer(withTimeInterval: interval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
    }

    func tick() {
        step += 1
        let t = Double(step)
        func wave(_ base: Double, _ amp: Double, _ speed: Double) -> Double { base + amp * sin(t * speed) }
        func push(_ k: HistoryKey, _ v: Double) { var h = history[k] ?? SampleHistory(); h.append(v); history[k] = h }
        snapshot.timestamp = Date()
        snapshot.uptime = 3 * 3600 + Double(step) * 2

        if demand.contains(.cpu) {
            let total = max(2, min(99, wave(38, 30, 0.5)))
            let cores = (0..<10).map { i in CoreLoad(index: i, usage: max(0, min(100, total + 25 * sin(t * 0.7 + Double(i)))), isEfficiency: i < 4) }
            snapshot.cpu = CPUStats(total: total, user: total * 0.7, system: total * 0.3, cores: cores,
                                    load1: 2.4, load5: 2.1, load15: 1.8,
                                    topProcesses: [ProcessUsage(pid: 1, name: "WindowServer", cpu: 24, memory: 600 << 20),
                                                   ProcessUsage(pid: 2, name: "Xcode", cpu: 18, memory: 3 << 30),
                                                   ProcessUsage(pid: 3, name: "Safari", cpu: 11, memory: 1 << 30),
                                                   ProcessUsage(pid: 4, name: "Spotify", cpu: 6, memory: 400 << 20),
                                                   ProcessUsage(pid: 5, name: "SmartNotch", cpu: 0.4, memory: 90 << 20)])
            push(.cpu, total)
        }
        if demand.contains(.gpu) { let g = max(1, wave(30, 25, 0.35)); snapshot.gpu = GPUStats(utilization: g); push(.gpu, g) }
        if demand.contains(.memory) {
            let gb = UInt64(1) << 30
            let m = MemoryStats(total: 16 * gb, app: 6 * gb, wired: 2 * gb, compressed: 1 * gb, cached: 4 * gb, free: 3 * gb,
                                swapUsed: gb / 2, swapTotal: 2 * gb, pressurePercent: max(5, wave(35, 20, 0.2)), pressure: .normal,
                                topProcesses: [ProcessUsage(pid: 2, name: "Xcode", cpu: 0, memory: 3 * gb),
                                               ProcessUsage(pid: 3, name: "Safari", cpu: 0, memory: gb),
                                               ProcessUsage(pid: 4, name: "Spotify", cpu: 0, memory: 400 << 20)])
            snapshot.memory = m; push(.memory, m.usedFraction * 100)
        }
        if demand.contains(.disk) {
            let r = max(0, wave(40e6, 40e6, 0.6)), w = max(0, wave(15e6, 15e6, 0.9))
            snapshot.disk = DiskStats(volumes: [DiskVolume(name: "Macintosh HD", path: "/", total: 500_000_000_000, free: 180_000_000_000),
                                                DiskVolume(name: "Backup", path: "/Volumes/Backup", total: 2_000_000_000_000, free: 120_000_000_000)],
                                      readBps: r, writeBps: w)
            push(.diskRead, r); push(.diskWrite, w)
        }
        if demand.contains(.network) {
            let d = max(0, wave(2.5e6, 2.4e6, 0.8)), u = max(0, wave(4e5, 3.5e5, 1.1))
            snapshot.network = NetworkStats(downBps: d, upBps: u, interface: "en0", localIP: "192.168.1.42", publicIP: snapshot.network?.publicIP)
            push(.netDown, d); push(.netUp, u)
        }
        if demand.contains(.battery) {
            let pct = 64 + 0.0 * t
            snapshot.battery = BatteryStats(percent: pct, isCharging: false, isPluggedIn: false, minutesRemaining: 312,
                                            cycleCount: 187, healthPercent: 91, powerWatts: 6.8)
            push(.battery, pct)
        }
        if demand.contains(.sensors) {
            let cpu = wave(52, 8, 0.4)
            snapshot.sensors = SensorStats(temps: [SensorReading(name: "CPU Die", celsius: cpu, kind: .cpu),
                                                   SensorReading(name: "GPU", celsius: cpu - 6, kind: .gpu),
                                                   SensorReading(name: "SoC", celsius: cpu - 3, kind: .soc)],
                                           fans: [FanReading(index: 0, rpm: 1800 + 200 * sin(t), maxRPM: 6200)])
            push(.temperature, cpu)
        }
        subject.send()
    }

    func fetchPublicIP() async -> String? {
        snapshot.network?.publicIP = "203.0.113.7"
        subject.send()
        return "203.0.113.7"
    }
}
