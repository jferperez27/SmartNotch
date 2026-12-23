import Foundation

// Pure functions: every delta / parse the samplers need, separated from the system calls
// so they can be tested against fixtures.

// MARK: CPU

struct CoreTicks: Equatable {
    var user: UInt32, system: UInt32, idle: UInt32, nice: UInt32
}

enum CPUCalculator {
    /// Fractions 0...1 of one core's time. Tick counters are 32-bit and wrap, so subtract with wrapping.
    static func usage(prev: CoreTicks, curr: CoreTicks) -> (user: Double, system: Double, total: Double) {
        let u = Double(curr.user &- prev.user), n = Double(curr.nice &- prev.nice)
        let s = Double(curr.system &- prev.system), i = Double(curr.idle &- prev.idle)
        let all = u + n + s + i
        guard all > 0 else { return (0, 0, 0) }
        return ((u + n) / all, s / all, (u + n + s) / all)
    }

    /// Cores are ordered E cores first on Apple Silicon (matches `hw.perflevel1` = efficiency).
    static func compute(prev: [CoreTicks], curr: [CoreTicks], efficiencyCores: Int) -> CPUStats {
        guard prev.count == curr.count, !curr.isEmpty else { return CPUStats() }
        var cores: [CoreLoad] = []
        var user = 0.0, system = 0.0, total = 0.0
        for i in curr.indices {
            let u = usage(prev: prev[i], curr: curr[i])
            cores.append(CoreLoad(index: i, usage: u.total * 100, isEfficiency: i < efficiencyCores))
            user += u.user; system += u.system; total += u.total
        }
        let n = Double(curr.count)
        return CPUStats(total: total / n * 100, user: user / n * 100, system: system / n * 100, cores: cores)
    }
}

// MARK: Memory

struct VMCounters: Equatable {
    var pageSize: UInt64
    var free: UInt64, active: UInt64, inactive: UInt64, wired: UInt64
    var compressorPages: UInt64, speculative: UInt64
    var purgeable: UInt64, external: UInt64, internalPages: UInt64
}

enum MemoryCalculator {
    /// Mirrors Activity Monitor: App = internal - purgeable; Cached = external + purgeable;
    /// Used = App + Wired + Compressed.
    static func compute(vm: VMCounters, totalBytes: UInt64, swapUsed: UInt64, swapTotal: UInt64,
                        availablePercent: Double, pressureLevel: Int) -> MemoryStats {
        let p = vm.pageSize
        let appPages = vm.internalPages > vm.purgeable ? vm.internalPages - vm.purgeable : 0
        return MemoryStats(
            total: totalBytes,
            app: appPages * p,
            wired: vm.wired * p,
            compressed: vm.compressorPages * p,
            cached: (vm.external + vm.purgeable) * p,
            free: vm.free * p,
            swapUsed: swapUsed, swapTotal: swapTotal,
            pressurePercent: min(100, max(0, 100 - availablePercent)),
            pressure: MemoryPressure(rawValue: pressureLevel) ?? .normal)
    }
}

// MARK: Network & disk throughput

struct ByteCounters: Equatable {
    var rx: UInt64
    var tx: UInt64
}

enum RateCalculator {
    /// `getifaddrs` exposes 32-bit counters; difference modulo 2^32 survives a wrap.
    static func delta32(prev: UInt64, curr: UInt64) -> UInt64 {
        UInt64(UInt32(truncatingIfNeeded: curr) &- UInt32(truncatingIfNeeded: prev))
    }

    static func networkRates(prev: [String: ByteCounters], curr: [String: ByteCounters], dt: TimeInterval,
                             include: (String) -> Bool = { $0.hasPrefix("en") }) -> (down: Double, up: Double) {
        guard dt > 0 else { return (0, 0) }
        var down = 0.0, up = 0.0
        for (name, c) in curr where include(name) {
            guard let p = prev[name] else { continue }   // new interface: no baseline yet
            down += Double(delta32(prev: p.rx, curr: c.rx))
            up += Double(delta32(prev: p.tx, curr: c.tx))
        }
        return (down / dt, up / dt)
    }

    /// IOKit disk counters are 64-bit and monotonic; a decrease means a driver reset.
    static func diskRates(prev: ByteCounters, curr: ByteCounters, dt: TimeInterval) -> (read: Double, write: Double) {
        guard dt > 0 else { return (0, 0) }
        let r = curr.rx >= prev.rx ? curr.rx - prev.rx : 0
        let w = curr.tx >= prev.tx ? curr.tx - prev.tx : 0
        return (Double(r) / dt, Double(w) / dt)
    }
}

// MARK: Processes

struct ProcessSample: Equatable {
    var pid: Int32
    var name: String
    /// Cumulative CPU time in nanoseconds.
    var cpuTimeNs: UInt64
    var residentBytes: UInt64
    var path: String = ""
}

enum ProcessCalculator {
    static func usage(prev: [Int32: UInt64], curr: [ProcessSample], dt: TimeInterval) -> [ProcessUsage] {
        guard dt > 0 else { return [] }
        return curr.map { s in
            var cpu = 0.0
            if let before = prev[s.pid], s.cpuTimeNs >= before {
                cpu = Double(s.cpuTimeNs - before) / (dt * 1e9) * 100
            }
            return ProcessUsage(pid: s.pid, name: s.name, cpu: cpu, memory: s.residentBytes, bundlePath: bundlePath(s.path))
        }
    }

    /// The outermost `.app` in a path ("/Applications/Foo.app/Contents/…/Helper.app/…" → "/Applications/Foo.app").
    static func bundlePath(_ path: String) -> String? {
        path.range(of: ".app/").map { String(path[..<$0.lowerBound]) + ".app" }
    }

    /// Adds up each app's processes, so a browser's many helpers count as the browser. Processes
    /// outside an app are grouped by name.
    static func byApp(_ list: [ProcessUsage]) -> [ProcessUsage] {
        var out: [String: ProcessUsage] = [:]
        for p in list {
            let key = p.bundlePath ?? p.name
            if var g = out[key] {
                g.cpu += p.cpu; g.memory += p.memory; g.pid = min(g.pid, p.pid)
                out[key] = g
            } else {
                var g = p
                g.name = p.bundlePath.flatMap { MemoryHogLogic.appName(path: $0) } ?? displayName(p.name)
                out[key] = g
            }
        }
        return Array(out.values)
    }

    static func displayName(_ name: String) -> String {
        if name.hasPrefix("com.apple.WebKit") { return "Web content" }
        return name.hasPrefix("com.apple.") ? String(name.dropFirst(10)) : name
    }

    static func topByCPU(_ list: [ProcessUsage], count: Int = 5) -> [ProcessUsage] {
        Array(list.filter { $0.cpu > 0 }.sorted { $0.cpu > $1.cpu }.prefix(count))
    }

    static func topByMemory(_ list: [ProcessUsage], count: Int = 5) -> [ProcessUsage] {
        Array(list.sorted { $0.memory > $1.memory }.prefix(count))
    }
}

// MARK: GPU

enum GPUParser {
    static let utilizationKeys = ["Device Utilization %", "GPU Activity(%)", "Renderer Utilization %"]

    /// `PerformanceStatistics` of an `IOAccelerator` service. Takes the busiest device.
    static func utilization(from statistics: [[String: Any]]) -> Double? {
        let values = statistics.compactMap { dict -> Double? in
            for key in utilizationKeys { if let n = dict[key] as? NSNumber { return n.doubleValue } }
            return nil
        }
        return values.max().map { min(100, max(0, $0)) }
    }

    /// Everything the Stats page shows, from the busiest device.
    static func stats(from statistics: [[String: Any]]) -> GPUStats? {
        guard let best = statistics.max(by: { (utilization(from: [$0]) ?? -1) < (utilization(from: [$1]) ?? -1) }),
              let use = utilization(from: [best]) else { return nil }
        func number(_ key: String) -> NSNumber? { best[key] as? NSNumber }
        return GPUStats(utilization: use, renderer: number("Renderer Utilization %")?.doubleValue,
                        tiler: number("Tiler Utilization %")?.doubleValue,
                        memoryInUse: number("In use system memory")?.uint64Value,
                        memoryAllocated: number("Alloc system memory")?.uint64Value)
    }
}

// MARK: Battery

enum BatteryParser {
    /// `ps` is the IOPS description dictionary; `smart` is the `AppleSmartBattery` registry entry.
    static func parse(ps: [String: Any], smart: [String: Any]?) -> BatteryStats? {
        guard let capacity = (ps["Current Capacity"] as? NSNumber)?.doubleValue else { return nil }
        let max = (ps["Max Capacity"] as? NSNumber)?.doubleValue ?? 100
        let percent = max > 0 ? capacity / max * 100 : capacity
        let source = ps["Power Source State"] as? String
        let plugged = source == "AC Power"
        let charging = (ps["Is Charging"] as? Bool) ?? false

        func minutes(_ key: String) -> Int? {
            guard let m = (ps[key] as? NSNumber)?.intValue, m >= 0 else { return nil }
            return m
        }
        let remaining = charging ? minutes("Time to Full Charge") : minutes("Time to Empty")

        var cycles: Int?, health: Double?, watts: Double?
        var system: Double?, celsius: Double?, maxMAh: Int?, designMAh: Int?
        if let smart {
            cycles = (smart["CycleCount"] as? NSNumber)?.intValue
            let design = (smart["DesignCapacity"] as? NSNumber)?.doubleValue ?? 0
            // Apple Silicon reports the real mAh in AppleRawMaxCapacity; Intel in MaxCapacity.
            let rawMax = (smart["AppleRawMaxCapacity"] as? NSNumber)?.doubleValue
                ?? (smart["MaxCapacity"] as? NSNumber)?.doubleValue ?? 0
            if design > 0, rawMax > 0, rawMax > 100 {
                health = min(100, rawMax / design * 100)
                maxMAh = Int(rawMax); designMAh = Int(design)
            }
            // Milliwatts; 0 or absurd while the gauge has no reading.
            if let mw = ((smart["PowerTelemetryData"] as? [String: Any])?["SystemLoad"] as? NSNumber)?.doubleValue,
               mw > 0, mw < 1_000_000 { system = mw / 1000 }
            // Hundredths of a degree.
            if let t = (smart["Temperature"] as? NSNumber)?.doubleValue, t > 0, t < 10_000 { celsius = t / 100 }
            if let amps = signed(smart["InstantAmperage"] ?? smart["Amperage"]),
               let mv = (smart["Voltage"] as? NSNumber)?.doubleValue {
                watts = abs(Double(amps)) * mv / 1_000_000
            }
        }
        return BatteryStats(percent: percent, isCharging: charging, isPluggedIn: plugged,
                            minutesRemaining: remaining, cycleCount: cycles, healthPercent: health, powerWatts: watts,
                            systemWatts: system, celsius: celsius, maxCapacity: maxMAh, designCapacity: designMAh)
    }

    /// Amperage is a signed 64-bit value that IOKit hands back as an unsigned NSNumber.
    static func signed(_ value: Any?) -> Int64? {
        guard let n = value as? NSNumber else { return nil }
        return Int64(bitPattern: n.uint64Value)
    }
}

// MARK: Sensors

enum SensorClassifier {
    static func kind(forName name: String) -> SensorReading.Kind {
        let n = name.lowercased()
        if n.contains("gpu") { return .gpu }
        if n.contains("nand") || n.contains("ssd") || n.contains("ans") { return .storage }
        if n.contains("gas gauge") || n.contains("battery") { return .battery }
        if n.contains("soc") { return .soc }
        if n.contains("tdie") || n.contains("pacc") || n.contains("eacc") || n.contains("cpu") || n.contains("core") { return .cpu }
        return .other
    }

    /// Drops invalid readings (sensors report 0 or absurd values while asleep).
    static func clean(_ raw: [(String, Double)]) -> [SensorReading] {
        var seen = Set<String>()
        return raw.compactMap { name, c in
            guard c > 5, c < 130, seen.insert(name).inserted else { return nil }
            return SensorReading(name: name, celsius: c, kind: kind(forName: name))
        }
    }
}

enum SMCDecoder {
    /// Decodes the SMC value types seen for fans and temperatures.
    static func decode(type: String, bytes: [UInt8]) -> Double? {
        switch type {
        case "flt ":
            guard bytes.count >= 4 else { return nil }
            let bits = UInt32(bytes[0]) | UInt32(bytes[1]) << 8 | UInt32(bytes[2]) << 16 | UInt32(bytes[3]) << 24
            return Double(Float(bitPattern: bits))
        case "fpe2":
            guard bytes.count >= 2 else { return nil }
            return Double((Int(bytes[0]) << 8) | Int(bytes[1])) / 4
        case "sp78":
            guard bytes.count >= 2 else { return nil }
            return Double(Int16(bitPattern: UInt16(bytes[0]) << 8 | UInt16(bytes[1]))) / 256
        case "ui8 ":
            return bytes.first.map(Double.init)
        case "ui16":
            guard bytes.count >= 2 else { return nil }
            return Double((Int(bytes[0]) << 8) | Int(bytes[1]))
        default:
            return nil
        }
    }
}
