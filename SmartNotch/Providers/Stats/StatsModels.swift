import Foundation

/// Metrics a consumer can ask to be polled. Nothing is sampled that nobody asked for.
enum MetricKind: String, CaseIterable, Codable, Hashable {
    case cpu, gpu, memory, disk, network, battery, sensors
    /// Per-process tables (top 5 by CPU / memory). Costlier, so only sampled when shown.
    case processes
    /// Wi-Fi signal and link rate. An XPC round trip, so only sampled while the network detail shows it.
    case wifi
}

/// Series kept as 60-sample sparkline history.
enum HistoryKey: String, CaseIterable, Hashable {
    case cpu, gpu, memory, diskRead, diskWrite, netDown, netUp, battery, temperature, power
}

struct ProcessUsage: Equatable, Identifiable {
    var pid: Int32
    var name: String
    var cpu: Double          // percent of one core, like Activity Monitor
    var memory: UInt64       // bytes; what Activity Monitor calls "Memory"
    /// The app bundle the processes were grouped under; nil for daemons and command-line tools.
    var bundlePath: String? = nil
    var id: Int32 { pid }
}

struct CoreLoad: Equatable, Identifiable {
    var index: Int
    var usage: Double        // 0...100
    var isEfficiency: Bool
    var id: Int { index }
}

struct CPUStats: Equatable {
    var total: Double = 0
    var user: Double = 0
    var system: Double = 0
    var cores: [CoreLoad] = []
    var load1: Double = 0, load5: Double = 0, load15: Double = 0
    var topProcesses: [ProcessUsage] = []
}

struct GPUStats: Equatable {
    var utilization: Double
    var renderer: Double? = nil
    var tiler: Double? = nil
    /// Unified memory the GPU is using / has allocated.
    var memoryInUse: UInt64? = nil
    var memoryAllocated: UInt64? = nil
}

enum MemoryPressure: Int, Equatable { case normal = 1, warning = 2, critical = 4 }

struct MemoryStats: Equatable {
    var total: UInt64 = 0
    var app: UInt64 = 0
    var wired: UInt64 = 0
    var compressed: UInt64 = 0
    var cached: UInt64 = 0
    var free: UInt64 = 0
    var swapUsed: UInt64 = 0
    var swapTotal: UInt64 = 0
    /// 0...100, higher = more pressure (100 - system "available" percentage).
    var pressurePercent: Double = 0
    var pressure: MemoryPressure = .normal
    var topProcesses: [ProcessUsage] = []

    /// Activity Monitor's "Memory Used".
    var used: UInt64 { app + wired + compressed }
    var usedFraction: Double { total == 0 ? 0 : Double(used) / Double(total) }
}

struct DiskVolume: Equatable, Identifiable {
    var name: String
    var path: String
    var total: UInt64
    var free: UInt64
    var id: String { path }
    var used: UInt64 { total > free ? total - free : 0 }
    var usedFraction: Double { total == 0 ? 0 : Double(used) / Double(total) }
}

struct DiskStats: Equatable {
    var volumes: [DiskVolume] = []
    var readBps: Double = 0
    var writeBps: Double = 0
    /// Totals since the Mac started (nil when the counters are unavailable).
    var readTotal: UInt64? = nil
    var writtenTotal: UInt64? = nil
}

struct NetworkStats: Equatable {
    var downBps: Double = 0
    var upBps: Double = 0
    var interface: String?
    var localIP: String?
    /// Only fetched on demand (it's a network request).
    var publicIP: String?
    /// Set only while the primary interface is Wi-Fi and someone asked for `.wifi`.
    var wifi: WiFiLink? = nil
}

struct WiFiLink: Equatable {
    var rssi: Int            // dBm, negative
    var linkMbps: Double
    /// 0...1 for a meter: -90 dBm is barely usable, -40 dBm is next to the router.
    var quality: Double { min(1, max(0, Double(rssi + 90) / 50)) }
}

struct BatteryStats: Equatable {
    var percent: Double
    var isCharging: Bool
    var isPluggedIn: Bool
    var minutesRemaining: Int?
    var cycleCount: Int?
    var healthPercent: Double?
    /// Power flowing in or out of the battery.
    var powerWatts: Double?
    /// What the whole Mac is drawing, plugged in or not.
    var systemWatts: Double? = nil
    var celsius: Double? = nil
    var maxCapacity: Int? = nil      // mAh
    var designCapacity: Int? = nil   // mAh
}

struct SensorReading: Equatable, Identifiable {
    enum Kind: String { case cpu, gpu, soc, storage, battery, other }
    var name: String
    var celsius: Double
    var kind: Kind
    var id: String { name }
}

struct FanReading: Equatable, Identifiable {
    var index: Int
    var rpm: Double
    var maxRPM: Double?
    var id: Int { index }
}

struct SensorStats: Equatable {
    var temps: [SensorReading] = []
    var fans: [FanReading] = []

    func average(_ kind: SensorReading.Kind) -> Double? {
        let v = temps.filter { $0.kind == kind }.map(\.celsius)
        return v.isEmpty ? nil : v.reduce(0, +) / Double(v.count)
    }
    var cpuTemp: Double? { average(.cpu) }
    var gpuTemp: Double? { average(.gpu) }
    var socTemp: Double? { average(.soc) }
    /// Best single number for "the" temperature.
    var headline: Double? { cpuTemp ?? socTemp ?? gpuTemp ?? temps.map(\.celsius).max() }
    var isEmpty: Bool { temps.isEmpty && fans.isEmpty }
}

struct StatsSnapshot: Equatable {
    var timestamp = Date()
    /// System uptime in seconds (cheap; always sampled).
    var uptime: TimeInterval = 0
    var cpu: CPUStats?
    var gpu: GPUStats?
    var memory: MemoryStats?
    var disk: DiskStats?
    var network: NetworkStats?
    var battery: BatteryStats?
    var sensors: SensorStats?
    var thermal: ThermalLevel = .nominal
}

/// Fixed-capacity series for sparklines.
struct SampleHistory: Equatable {
    static let capacity = 60
    private(set) var values: [Double] = []
    mutating func append(_ v: Double) {
        values.append(v)
        if values.count > Self.capacity { values.removeFirst(values.count - Self.capacity) }
    }
}

typealias StatsHistory = [HistoryKey: SampleHistory]

/// The last ten minutes of a metric for the Stats page, averaged into 5-second slots so its size
/// doesn't depend on the polling interval. Points carry their time: nothing is sampled while
/// nobody asks, and the chart has to show that as a gap instead of joining across it.
struct TrendHistory: Equatable {
    static let window: TimeInterval = 600
    static let slotLength: TimeInterval = 5
    /// Slots that may be missing before the line breaks (slow polling skips a few).
    static let maxGap = 4

    struct Point: Equatable {
        var slot: Int
        var value: Double
        fileprivate var count = 1
    }
    private(set) var points: [Point] = []

    static func slot(_ t: Date) -> Int { Int((t.timeIntervalSinceReferenceDate / slotLength).rounded(.down)) }

    mutating func append(_ v: Double, at t: Date) {
        let s = Self.slot(t)
        if let last = points.last, s < last.slot { points = [] }   // the clock was set back
        if let last = points.last, last.slot == s {
            points[points.count - 1].value = (last.value * Double(last.count) + v) / Double(last.count + 1)
            points[points.count - 1].count += 1
        } else {
            points.append(Point(slot: s, value: v))
        }
        points = visible(at: t)
    }

    func visible(at now: Date) -> [Point] {
        let oldest = Self.slot(now) - Int(Self.window / Self.slotLength)
        return points.first.map { $0.slot >= oldest } ?? true ? points : points.filter { $0.slot >= oldest }
    }

    /// Runs of points with no long gap between neighbours.
    func segments(at now: Date) -> [[Point]] {
        var out: [[Point]] = []
        for p in visible(at: now) {
            if let last = out.last?.last, p.slot - last.slot <= Self.maxGap { out[out.count - 1].append(p) } else { out.append([p]) }
        }
        return out
    }

    /// Mean over the last `seconds`; nil until that span is mostly covered, so one spike doesn't count.
    func sustained(_ seconds: TimeInterval, at now: Date) -> Double? {
        let slots = Int(seconds / Self.slotLength), from = Self.slot(now) - slots
        let v = points.filter { $0.slot > from }.map(\.value)
        guard v.count >= max(1, slots * 3 / 4) else { return nil }
        return v.reduce(0, +) / Double(v.count)
    }

    var peak: Double? { points.map(\.value).max() }
    var average: Double? { points.isEmpty ? nil : points.map(\.value).reduce(0, +) / Double(points.count) }
}

typealias StatsTrends = [HistoryKey: TrendHistory]
