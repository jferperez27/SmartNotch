import Foundation

/// Metrics a consumer can ask to be polled. Nothing is sampled that nobody asked for.
enum MetricKind: String, CaseIterable, Codable, Hashable {
    case cpu, gpu, memory, disk, network, battery, sensors
    /// Per-process tables (top 5 by CPU / memory). Costlier, so only sampled when shown.
    case processes
}

/// Series kept as 60-sample sparkline history.
enum HistoryKey: String, CaseIterable, Hashable {
    case cpu, gpu, memory, diskRead, diskWrite, netDown, netUp, battery, temperature
}

struct ProcessUsage: Equatable, Identifiable {
    var pid: Int32
    var name: String
    var cpu: Double          // percent of one core, like Activity Monitor
    var memory: UInt64       // resident bytes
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

struct GPUStats: Equatable { var utilization: Double }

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
}

struct NetworkStats: Equatable {
    var downBps: Double = 0
    var upBps: Double = 0
    var interface: String?
    var localIP: String?
    /// Only fetched on demand (it's a network request).
    var publicIP: String?
}

struct BatteryStats: Equatable {
    var percent: Double
    var isCharging: Bool
    var isPluggedIn: Bool
    var minutesRemaining: Int?
    var cycleCount: Int?
    var healthPercent: Double?
    var powerWatts: Double?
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
