import Foundation
import Combine
import Darwin

// MARK: Shared rules

/// "At least N minutes before the same kind of alert again." Pure; keyed by any string.
struct AlertCooldown: Equatable {
    var interval: TimeInterval
    private(set) var lastShown: [String: Date] = [:]

    init(interval: TimeInterval) { self.interval = interval }

    /// True (and records `now`) when `key` hasn't been shown within the interval.
    mutating func allow(_ key: String, now: Date) -> Bool {
        if let last = lastShown[key], now.timeIntervalSince(last) < interval { return false }
        lastShown[key] = now
        return true
    }
}

// MARK: Thermal

enum ThermalLevel: Int, Comparable, Equatable {
    case nominal, fair, serious, critical
    static func < (a: ThermalLevel, b: ThermalLevel) -> Bool { a.rawValue < b.rawValue }

    init(_ s: ProcessInfo.ThermalState) {
        switch s {
        case .nominal: self = .nominal
        case .fair: self = .fair
        case .serious: self = .serious
        case .critical: self = .critical
        @unknown default: self = .nominal
        }
    }
}

enum ThermalLogic {
    /// Alert when the Mac climbs into serious or critical (the levels where macOS throttles),
    /// not while it stays there or cools down.
    static func shouldAlert(from old: ThermalLevel, to new: ThermalLevel) -> Bool {
        new >= .serious && new > old
    }
}

@MainActor
protocol ThermalStateProviding: AnyObject {
    var level: ThermalLevel { get }
    func observe(_ onChange: @escaping () -> Void)
    func stopObserving()
}

/// `ProcessInfo.thermalState` and its change notification: no polling.
@MainActor
final class SystemThermalState: ThermalStateProviding {
    private var observer: NSObjectProtocol?
    var level: ThermalLevel { ThermalLevel(ProcessInfo.processInfo.thermalState) }

    func observe(_ onChange: @escaping () -> Void) {
        guard observer == nil else { return }
        observer = NotificationCenter.default.addObserver(forName: ProcessInfo.thermalStateDidChangeNotification,
                                                          object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { onChange() }
        }
    }

    func stopObserving() {
        if let observer { NotificationCenter.default.removeObserver(observer) }
        observer = nil
    }
}

#if DEBUG
@MainActor
final class MockThermalState: ThermalStateProviding {
    var level: ThermalLevel = .nominal
    private var onChange: (() -> Void)?
    var isObserving: Bool { onChange != nil }
    func observe(_ onChange: @escaping () -> Void) { self.onChange = onChange }
    func stopObserving() { onChange = nil }
    func set(_ l: ThermalLevel) { level = l; onChange?() }
}
#endif

/// "Mac is throttling" when the thermal state reaches serious or critical.
@MainActor
final class ThermalActivitySource: ActivityEventSource {
    private let subject = PassthroughSubject<TransientActivity, Never>()
    private let provider: ThermalStateProviding
    private var last: ThermalLevel = .nominal
    private var running = false
    var cooldown = AlertCooldown(interval: 10 * 60)
    var now: () -> Date = Date.init
    var events: AnyPublisher<TransientActivity, Never> { subject.eraseToAnyPublisher() }

    init(provider: ThermalStateProviding? = nil) { self.provider = provider ?? SystemThermalState() }

    func start() {
        guard !running else { return }
        running = true
        last = provider.level
        provider.observe { [weak self] in self?.changed() }
    }

    func stop() {
        running = false
        provider.stopObserving()
    }

    private func changed() {
        let level = provider.level
        defer { last = level }
        guard ThermalLogic.shouldAlert(from: last, to: level), cooldown.allow("thermal", now: now()) else { return }
        subject.send(.thermal(critical: level == .critical))
    }
}

// MARK: Memory pressure

enum MemoryPressureLevel: Equatable { case normal, warning, critical }

/// The app using the most memory, for the alert text.
struct MemoryHog: Equatable {
    var name: String
    var bytes: UInt64
}

enum MemoryHogLogic {
    /// Groups processes by the app they belong to (the outermost `.app` in their path, so Chrome's
    /// many helpers count as Chrome) and returns the biggest. Processes outside an app bundle count
    /// under their own name.
    static func top(_ processes: [(path: String, name: String, bytes: UInt64)]) -> MemoryHog? {
        var totals: [String: UInt64] = [:]
        for p in processes { totals[appName(path: p.path) ?? p.name, default: 0] += p.bytes }
        return totals.filter { !$0.key.isEmpty }.max { $0.value < $1.value }.map { MemoryHog(name: $0.key, bytes: $0.value) }
    }

    static func appName(path: String) -> String? {
        guard let r = path.range(of: ".app/") ?? (path.hasSuffix(".app") ? path.range(of: ".app", options: .backwards) : nil) else { return nil }
        let bundlePath = path[..<r.lowerBound]
        return bundlePath.split(separator: "/").last.map(String.init)
    }

    /// "9 GB", "1.4 GB", "820 MB".
    static func text(_ bytes: UInt64) -> String {
        let gb = Double(bytes) / 1_073_741_824
        if gb >= 10 { return String(format: "%.0f GB", gb) }
        if gb >= 1 {
            let t = String(format: "%.1f", gb)
            return (t.hasSuffix(".0") ? String(t.dropLast(2)) : t) + " GB"
        }
        return String(format: "%.0f MB", Double(bytes) / 1_048_576)
    }
}

@MainActor
protocol MemoryPressureProviding: AnyObject {
    /// Calls `onPressure` when the system reports warning or critical memory pressure.
    func observe(_ onPressure: @escaping (MemoryPressureLevel) -> Void)
    func stopObserving()
    /// One-off scan for the biggest app. Runs off the main thread; only called when an alert fires.
    func topApp() async -> MemoryHog?
}

/// A `DispatchSource` memory-pressure source (no polling), plus a one-shot process scan
/// (`proc_listallpids` + `proc_pid_rusage`) that runs only when an alert is about to show.
/// `ProcessSampler` already reads resident size, but only while the Stats page is open and as a
/// CPU-delta sampler; the footprint here is what Activity Monitor calls "Memory".
@MainActor
final class SystemMemoryPressure: MemoryPressureProviding {
    private var source: DispatchSourceMemoryPressure?

    func observe(_ onPressure: @escaping (MemoryPressureLevel) -> Void) {
        guard source == nil else { return }
        let src = DispatchSource.makeMemoryPressureSource(eventMask: [.warning, .critical], queue: .main)
        src.setEventHandler { [weak src] in
            guard let event = src?.data else { return }
            let level: MemoryPressureLevel = event.contains(.critical) ? .critical : event.contains(.warning) ? .warning : .normal
            MainActor.assumeIsolated { onPressure(level) }
        }
        src.resume()
        source = src
    }

    func stopObserving() {
        source?.cancel()
        source = nil
    }

    func topApp() async -> MemoryHog? {
        await Task.detached(priority: .utility) { MemoryHogLogic.top(Self.scan()) }.value
    }

    nonisolated static func scan() -> [(path: String, name: String, bytes: UInt64)] {
        let n = proc_listallpids(nil, 0)
        guard n > 0 else { return [] }
        var pids = [Int32](repeating: 0, count: Int(n) + 16)
        let got = proc_listallpids(&pids, Int32(pids.count * MemoryLayout<Int32>.size))
        guard got > 0 else { return [] }
        var out: [(path: String, name: String, bytes: UInt64)] = []
        var pathBuf = [CChar](repeating: 0, count: Int(MAXPATHLEN) * 4)
        var nameBuf = [CChar](repeating: 0, count: 256)
        for pid in pids.prefix(Int(got)) where pid > 0 {
            var info = rusage_info_v2()
            let ok = withUnsafeMutablePointer(to: &info) { ptr in
                ptr.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(pid, RUSAGE_INFO_V2, $0) }
            }
            guard ok == 0, info.ri_phys_footprint > 0 else { continue }
            let path = proc_pidpath(pid, &pathBuf, UInt32(pathBuf.count)) > 0 ? String(cString: pathBuf) : ""
            proc_name(pid, &nameBuf, UInt32(nameBuf.count))
            out.append((path, String(cString: nameBuf), info.ri_phys_footprint))
        }
        return out
    }
}

#if DEBUG
@MainActor
final class MockMemoryPressure: MemoryPressureProviding {
    private var onPressure: ((MemoryPressureLevel) -> Void)?
    var hog: MemoryHog? = MemoryHog(name: "Atlas Browser", bytes: 9 * 1_073_741_824)
    private(set) var scans = 0
    var isObserving: Bool { onPressure != nil }
    func observe(_ onPressure: @escaping (MemoryPressureLevel) -> Void) { self.onPressure = onPressure }
    func stopObserving() { onPressure = nil }
    func topApp() async -> MemoryHog? { scans += 1; return hog }
    func fire(_ level: MemoryPressureLevel) { onPressure?(level) }
}
#endif

/// "Memory pressure high: Chrome is using 9 GB".
@MainActor
final class MemoryPressureActivitySource: ActivityEventSource {
    private let subject = PassthroughSubject<TransientActivity, Never>()
    private let provider: MemoryPressureProviding
    private var running = false
    var cooldown = AlertCooldown(interval: 10 * 60)
    var now: () -> Date = Date.init
    var events: AnyPublisher<TransientActivity, Never> { subject.eraseToAnyPublisher() }

    init(provider: MemoryPressureProviding? = nil) { self.provider = provider ?? SystemMemoryPressure() }

    func start() {
        guard !running else { return }
        running = true
        provider.observe { [weak self] level in self?.pressure(level) }
    }

    func stop() {
        running = false
        provider.stopObserving()
    }

    private func pressure(_ level: MemoryPressureLevel) {
        guard level != .normal, cooldown.allow("memory", now: now()) else { return }
        Task { [weak self] in
            guard let self else { return }
            let hog = await provider.topApp()
            guard running else { return }
            subject.send(.memoryPressure(critical: level == .critical, app: hog?.name, bytes: hog?.bytes))
        }
    }
}
