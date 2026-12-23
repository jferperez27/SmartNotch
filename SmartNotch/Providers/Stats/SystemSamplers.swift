import Foundation
import IOKit
import IOKit.ps
import SystemConfiguration
import CoreWLAN
import Darwin

// Thin wrappers over the system APIs. Each sampler keeps its own previous-sample state and
// is confined to the sampling queue by `SystemStatsProvider`. All math lives in
// StatsCalculators.swift.

private func sysctlInt(_ name: String) -> Int? {
    var v: Int32 = 0
    var size = MemoryLayout<Int32>.size
    if sysctlbyname(name, &v, &size, nil, 0) == 0 { return Int(v) }
    var w: Int64 = 0
    size = MemoryLayout<Int64>.size
    return sysctlbyname(name, &w, &size, nil, 0) == 0 ? Int(w) : nil
}

/// Reads only `keys` from each matching service. Copying the full property dictionary is
/// far more expensive (the battery's alone is several KB of nested data).
private func ioProperties(matching className: String, keys: [String]) -> [[String: Any]] {
    var iter: io_iterator_t = 0
    guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching(className), &iter) == KERN_SUCCESS else { return [] }
    defer { IOObjectRelease(iter) }
    var out: [[String: Any]] = []
    while case let svc = IOIteratorNext(iter), svc != 0 {
        var dict: [String: Any] = [:]
        for key in keys {
            if let v = IORegistryEntryCreateCFProperty(svc, key as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() {
                dict[key] = v
            }
        }
        if !dict.isEmpty { out.append(dict) }
        IOObjectRelease(svc)
    }
    return out
}

private func ioProperties(matching className: String) -> [[String: Any]] {
    var iter: io_iterator_t = 0
    guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching(className), &iter) == KERN_SUCCESS else { return [] }
    defer { IOObjectRelease(iter) }
    var out: [[String: Any]] = []
    while case let svc = IOIteratorNext(iter), svc != 0 {
        var props: Unmanaged<CFMutableDictionary>?
        if IORegistryEntryCreateCFProperties(svc, &props, kCFAllocatorDefault, 0) == KERN_SUCCESS,
           let dict = props?.takeRetainedValue() as? [String: Any] {
            out.append(dict)
        }
        IOObjectRelease(svc)
    }
    return out
}

// MARK: CPU

final class CPUSampler {
    private var prev: [CoreTicks]?
    /// Apple Silicon lists efficiency cores first; Intel reports 0.
    private let efficiencyCores = sysctlInt("hw.perflevel1.logicalcpu") ?? 0

    func sample() -> CPUStats? {
        guard let curr = Self.readTicks() else { return nil }
        defer { prev = curr }
        guard let prev else { return nil }
        var stats = CPUCalculator.compute(prev: prev, curr: curr, efficiencyCores: efficiencyCores)
        var load = [Double](repeating: 0, count: 3)
        getloadavg(&load, 3)
        stats.load1 = load[0]; stats.load5 = load[1]; stats.load15 = load[2]
        return stats
    }

    static func readTicks() -> [CoreTicks]? {
        var count: natural_t = 0
        var info: processor_info_array_t?
        var infoCount: mach_msg_type_number_t = 0
        guard host_processor_info(mach_host_self(), PROCESSOR_CPU_LOAD_INFO, &count, &info, &infoCount) == KERN_SUCCESS,
              let info else { return nil }
        defer {
            vm_deallocate(mach_task_self_, vm_address_t(UInt(bitPattern: info)),
                          vm_size_t(infoCount) * vm_size_t(MemoryLayout<integer_t>.stride))
        }
        let stride = Int(CPU_STATE_MAX)
        return (0..<Int(count)).map { i in
            let b = i * stride
            return CoreTicks(user: UInt32(bitPattern: info[b + Int(CPU_STATE_USER)]),
                             system: UInt32(bitPattern: info[b + Int(CPU_STATE_SYSTEM)]),
                             idle: UInt32(bitPattern: info[b + Int(CPU_STATE_IDLE)]),
                             nice: UInt32(bitPattern: info[b + Int(CPU_STATE_NICE)]))
        }
    }
}

// MARK: Memory

final class MemorySampler {
    func sample() -> MemoryStats? {
        var vm = vm_statistics64_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64_data_t>.size / MemoryLayout<integer_t>.size)
        let r = withUnsafeMutablePointer(to: &vm) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics64(mach_host_self(), HOST_VM_INFO64, $0, &count)
            }
        }
        guard r == KERN_SUCCESS else { return nil }
        var pageSize: vm_size_t = 0
        host_page_size(mach_host_self(), &pageSize)
        let counters = VMCounters(pageSize: UInt64(pageSize),
                                  free: UInt64(vm.free_count), active: UInt64(vm.active_count),
                                  inactive: UInt64(vm.inactive_count), wired: UInt64(vm.wire_count),
                                  compressorPages: UInt64(vm.compressor_page_count),
                                  speculative: UInt64(vm.speculative_count),
                                  purgeable: UInt64(vm.purgeable_count), external: UInt64(vm.external_page_count),
                                  internalPages: UInt64(vm.internal_page_count))
        var swap = xsw_usage()
        var size = MemoryLayout<xsw_usage>.size
        sysctlbyname("vm.swapusage", &swap, &size, nil, 0)
        return MemoryCalculator.compute(vm: counters, totalBytes: ProcessInfo.processInfo.physicalMemory,
                                        swapUsed: swap.xsu_used, swapTotal: swap.xsu_total,
                                        availablePercent: Double(sysctlInt("kern.memorystatus_level") ?? 100),
                                        pressureLevel: sysctlInt("kern.memorystatus_vm_pressure_level") ?? 1)
    }
}

// MARK: Processes (proc_pidinfo)

final class ProcessSampler {
    private var prevCPU: [Int32: UInt64] = [:]
    private var names: [Int32: (name: String, path: String)] = [:]
    private var prevTime: Date?
    private let timebase: mach_timebase_info_data_t = {
        var tb = mach_timebase_info_data_t(); mach_timebase_info(&tb); return tb
    }()

    /// Returns usage for every process the sandbox-free app is allowed to inspect.
    func sample(now: Date = Date()) -> [ProcessUsage] {
        let n = proc_listallpids(nil, 0)
        guard n > 0 else { return [] }
        var pids = [Int32](repeating: 0, count: Int(n) + 16)
        let got = proc_listallpids(&pids, Int32(pids.count * MemoryLayout<Int32>.size))
        guard got > 0 else { return [] }

        var samples: [ProcessSample] = []
        samples.reserveCapacity(Int(got))
        var seenNames: [Int32: (name: String, path: String)] = [:]
        seenNames.reserveCapacity(Int(got))
        var nameBuf = [CChar](repeating: 0, count: 256)
        var pathBuf = [CChar](repeating: 0, count: Int(MAXPATHLEN) * 4)
        for pid in pids.prefix(Int(got)) where pid > 0 {
            var ti = proc_taskinfo()
            let size = Int32(MemoryLayout<proc_taskinfo>.size)
            guard proc_pidinfo(pid, PROC_PIDTASKINFO, 0, &ti, size) == size else { continue }
            let ticks = ti.pti_total_user &+ ti.pti_total_system
            let ns = ticks &* UInt64(timebase.numer) / UInt64(max(1, timebase.denom))
            // A process's name never changes, so look it up once per pid. A pid reused by a new
            // process shows up with less CPU time than we last saw for it: look that one up again.
            let who: (name: String, path: String)
            if let cached = names[pid], ns >= (prevCPU[pid] ?? 0) {
                who = cached
            } else {
                proc_name(pid, &nameBuf, UInt32(nameBuf.count))
                let path = proc_pidpath(pid, &pathBuf, UInt32(pathBuf.count)) > 0 ? String(cString: pathBuf) : ""
                who = (String(cString: nameBuf), path)
            }
            seenNames[pid] = who
            samples.append(ProcessSample(pid: pid, name: who.name, cpuTimeNs: ns,
                                         residentBytes: Self.footprint(pid) ?? ti.pti_resident_size, path: who.path))
        }
        names = seenNames   // only live pids: the cache never grows past the process table
        defer {
            prevCPU = Dictionary(samples.map { ($0.pid, $0.cpuTimeNs) }, uniquingKeysWith: { $1 })
            prevTime = now
        }
        guard let prevTime else { return [] }
        return ProcessCalculator.usage(prev: prevCPU, curr: samples, dt: now.timeIntervalSince(prevTime))
    }

    /// Activity Monitor's "Memory". Resident size counts shared pages once per process, which
    /// overstates apps made of many helpers when they are added up.
    private static func footprint(_ pid: Int32) -> UInt64? {
        var info = rusage_info_v2()
        let ok = withUnsafeMutablePointer(to: &info) { ptr in
            ptr.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(pid, RUSAGE_INFO_V2, $0) }
        }
        return ok == 0 && info.ri_phys_footprint > 0 ? info.ri_phys_footprint : nil
    }
}

// MARK: GPU

enum GPUSampler {
    static func sample() -> GPUStats? {
        let stats = ioProperties(matching: "IOAccelerator", keys: ["PerformanceStatistics"]).compactMap { $0["PerformanceStatistics"] as? [String: Any] }
        return GPUParser.stats(from: stats)
    }
}

// MARK: Disk

final class DiskSampler {
    private var prev: ByteCounters?
    private var prevTime: Date?
    private var cachedVolumes: [DiskVolume] = []
    private var volumesFetchedAt = Date.distantPast

    func sample(now: Date = Date()) -> DiskStats {
        // Capacity changes slowly and the lookup is comparatively costly: refresh every 15s.
        if now.timeIntervalSince(volumesFetchedAt) > 15 {
            cachedVolumes = Self.volumes()
            volumesFetchedAt = now
        }
        var stats = DiskStats(volumes: cachedVolumes)
        let curr = Self.ioCounters()
        if let prev, let prevTime, let curr {
            let r = RateCalculator.diskRates(prev: prev, curr: curr, dt: now.timeIntervalSince(prevTime))
            stats.readBps = r.read; stats.writeBps = r.write
        }
        prev = curr; prevTime = now
        stats.readTotal = curr?.rx; stats.writtenTotal = curr?.tx
        return stats
    }

    static func ioCounters() -> ByteCounters? {
        let drivers = ioProperties(matching: "IOBlockStorageDriver", keys: ["Statistics"]).compactMap { $0["Statistics"] as? [String: Any] }
        guard !drivers.isEmpty else { return nil }
        var r: UInt64 = 0, w: UInt64 = 0
        for d in drivers {
            r &+= (d["Bytes (Read)"] as? NSNumber)?.uint64Value ?? 0
            w &+= (d["Bytes (Write)"] as? NSNumber)?.uint64Value ?? 0
        }
        return ByteCounters(rx: r, tx: w)
    }

    static func volumes() -> [DiskVolume] {
        let keys: [URLResourceKey] = [.volumeNameKey, .volumeTotalCapacityKey,
                                      .volumeAvailableCapacityForImportantUsageKey, .volumeIsLocalKey]
        let urls = FileManager.default.mountedVolumeURLs(includingResourceValuesForKeys: keys, options: [.skipHiddenVolumes]) ?? []
        return urls.compactMap { url in
            guard let v = try? url.resourceValues(forKeys: Set(keys)),
                  let total = v.volumeTotalCapacity, total >= 1 << 30 else { return nil }  // skips tiny read-only images
            let free = v.volumeAvailableCapacityForImportantUsage ?? 0
            return DiskVolume(name: v.volumeName ?? url.lastPathComponent, path: url.path,
                              total: UInt64(total), free: UInt64(max(0, free)))
        }
    }
}

// MARK: Network

final class NetworkSampler {
    private var prev: [String: ByteCounters]?
    private var prevTime: Date?
    /// One dynamic-store session for the sampler's lifetime (creating one is an IPC round trip).
    private lazy var store = SCDynamicStoreCreate(nil, "SmartNotch" as CFString, nil, nil)

    func sample(now: Date = Date()) -> NetworkStats {
        var stats = NetworkStats()
        let primary = primaryInterface()
        let (curr, ip) = Self.read(ipv4Of: primary)
        if let prev, let prevTime {
            let r = RateCalculator.networkRates(prev: prev, curr: curr, dt: now.timeIntervalSince(prevTime))
            stats.downBps = r.down; stats.upBps = r.up
        }
        prev = curr; prevTime = now
        stats.interface = primary
        stats.localIP = ip
        return stats
    }

    private var wifi: (link: WiFiLink?, at: Date) = (nil, .distantPast)

    /// Signal and link rate, at most every 5 s (each read is an XPC round trip to the Wi-Fi daemon).
    /// Neither needs Location access; the network's name would.
    func wifiLink(primary: String?, now: Date = Date()) -> WiFiLink? {
        guard now.timeIntervalSince(wifi.at) >= 5 else { return wifi.link }
        var link: WiFiLink?
        if let i = CWWiFiClient.shared().interface(), i.interfaceName == primary, i.rssiValue() < 0 {
            link = WiFiLink(rssi: i.rssiValue(), linkMbps: i.transmitRate())
        }
        wifi = (link, now)
        return link
    }

    private func primaryInterface() -> String? {
        guard let store,
              let dict = SCDynamicStoreCopyValue(store, "State:/Network/Global/IPv4" as CFString) as? [String: Any]
        else { return nil }
        return dict["PrimaryInterface"] as? String
    }

    /// One pass over the interface list: byte counters per link, plus the IPv4 address of `interface`.
    static func read(ipv4Of interface: String?) -> (counters: [String: ByteCounters], ipv4: String?) {
        var head: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&head) == 0, let first = head else { return ([:], nil) }
        defer { freeifaddrs(head) }
        var out: [String: ByteCounters] = [:]
        var ip: String?
        for ptr in sequence(first: first, next: { $0.pointee.ifa_next }) {
            let ifa = ptr.pointee
            guard let addr = ifa.ifa_addr else { continue }
            let family = addr.pointee.sa_family
            if family == UInt8(AF_LINK), let data = ifa.ifa_data {
                let d = data.assumingMemoryBound(to: if_data.self).pointee
                out[String(cString: ifa.ifa_name)] = ByteCounters(rx: UInt64(d.ifi_ibytes), tx: UInt64(d.ifi_obytes))
            } else if family == UInt8(AF_INET), ip == nil, let interface, strcmp(ifa.ifa_name, interface) == 0 {
                var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
                if getnameinfo(addr, socklen_t(addr.pointee.sa_len), &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST) == 0 {
                    ip = String(cString: host)
                }
            }
        }
        return (out, ip)
    }

    /// Only called on explicit user request.
    static func fetchPublicIP() async -> String? {
        guard let url = URL(string: "https://api.ipify.org") else { return nil }
        var req = URLRequest(url: url)
        req.timeoutInterval = 6
        guard let (data, _) = try? await URLSession.shared.data(for: req),
              let s = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines),
              !s.isEmpty, s.count < 64 else { return nil }
        return s
    }
}

// MARK: Battery

enum BatterySampler {
    /// `includeHealth: false` skips the AppleSmartBattery registry read (cycles, health, watts),
    /// which the alerts don't need.
    static func sample(includeHealth: Bool = true) -> BatteryStats? {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let list = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef] else { return nil }
        for src in list {
            guard let desc = IOPSGetPowerSourceDescription(info, src)?.takeUnretainedValue() as? [String: Any],
                  desc["Type"] as? String == "InternalBattery" else { continue }
            let smart = includeHealth ? ioProperties(matching: "AppleSmartBattery",
                                     keys: ["CycleCount", "DesignCapacity", "AppleRawMaxCapacity", "MaxCapacity",
                                            "Voltage", "InstantAmperage", "Amperage", "Temperature", "PowerTelemetryData"]).first : nil
            return BatteryParser.parse(ps: desc, smart: smart)
        }
        return nil
    }
}

// MARK: Sensors (IOHID on Apple Silicon, SMC for fans / Intel temps)

final class SensorSampler {
    private let hid = HIDTemperatureReader()
    private let smc = SMCReader()

    func sample() -> SensorStats {
        var stats = SensorStats()
        var raw = hid?.read() ?? []
        if raw.isEmpty, let smc { raw = smc.intelTemperatures() }
        stats.temps = SensorClassifier.clean(raw)
        stats.fans = smc?.fans() ?? []
        return stats
    }
}

/// Apple Silicon exposes temperatures as HID "temperature" events on private IOHIDEventSystem
/// services. The symbols are not in public headers, so they are resolved with dlsym; if any
/// is missing the reader is simply unavailable and the UI degrades.
final class HIDTemperatureReader {
    private typealias CreateFn = @convention(c) (CFAllocator?) -> Unmanaged<AnyObject>?
    private typealias SetMatchingFn = @convention(c) (AnyObject, CFDictionary) -> Void
    private typealias CopyServicesFn = @convention(c) (AnyObject) -> Unmanaged<CFArray>?
    private typealias CopyPropertyFn = @convention(c) (AnyObject, CFString) -> Unmanaged<CFTypeRef>?
    private typealias CopyEventFn = @convention(c) (AnyObject, Int64, Int32, Int64) -> Unmanaged<AnyObject>?
    private typealias FloatValueFn = @convention(c) (AnyObject, Int32) -> Double

    private let client: AnyObject
    private let copyServices: CopyServicesFn
    private let copyProperty: CopyPropertyFn
    private let copyEvent: CopyEventFn
    private let floatValue: FloatValueFn

    private static let temperatureEventType: Int64 = 15
    private static let temperatureField: Int32 = 15 << 16

    init?() {
        guard let h = dlopen("/System/Library/Frameworks/IOKit.framework/IOKit", RTLD_NOW),
              let c = dlsym(h, "IOHIDEventSystemClientCreate"),
              let m = dlsym(h, "IOHIDEventSystemClientSetMatching"),
              let s = dlsym(h, "IOHIDEventSystemClientCopyServices"),
              let p = dlsym(h, "IOHIDServiceClientCopyProperty"),
              let e = dlsym(h, "IOHIDServiceClientCopyEvent"),
              let f = dlsym(h, "IOHIDEventGetFloatValue") else { return nil }
        guard let client = unsafeBitCast(c, to: CreateFn.self)(kCFAllocatorDefault)?.takeRetainedValue() else { return nil }
        // Usage page 0xff00 / usage 5 = Apple vendor temperature sensors.
        let matching: [String: Any] = ["PrimaryUsagePage": 0xff00, "PrimaryUsage": 5]
        unsafeBitCast(m, to: SetMatchingFn.self)(client, matching as CFDictionary)
        self.client = client
        copyServices = unsafeBitCast(s, to: CopyServicesFn.self)
        copyProperty = unsafeBitCast(p, to: CopyPropertyFn.self)
        copyEvent = unsafeBitCast(e, to: CopyEventFn.self)
        floatValue = unsafeBitCast(f, to: FloatValueFn.self)
    }

    /// Services and their names don't change between reads, so resolve them once.
    private lazy var services: [(name: String, service: AnyObject)] = {
        guard let list = copyServices(client)?.takeRetainedValue() as? [AnyObject] else { return [] }
        return list.compactMap { svc in
            (copyProperty(svc, "Product" as CFString)?.takeRetainedValue() as? String).map { ($0, svc) }
        }
    }()

    func read() -> [(String, Double)] {
        services.compactMap { name, svc in
            guard let event = copyEvent(svc, Self.temperatureEventType, 0, 0)?.takeRetainedValue() else { return nil }
            return (name, floatValue(event, Self.temperatureField))
        }
    }
}

/// Minimal AppleSMC client: enough to read fan speeds (all Macs with fans) and a few Intel
/// CPU temperature keys. The kernel interface is an 80-byte struct, addressed by offset here.
final class SMCReader {
    private var conn: io_connect_t = 0

    private enum Offset { static let key = 0, dataSize = 28, dataType = 32, result = 40, command = 42, bytes = 48, total = 80 }

    init?() {
        let svc = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSMC"))
        guard svc != 0 else { return nil }
        defer { IOObjectRelease(svc) }
        guard IOServiceOpen(svc, mach_task_self_, 0, &conn) == KERN_SUCCESS else { return nil }
    }

    deinit { if conn != 0 { IOServiceClose(conn) } }

    private func fourCC(_ s: String) -> UInt32 { s.utf8.prefix(4).reduce(0) { $0 << 8 | UInt32($1) } }

    private func call(_ input: [UInt8]) -> [UInt8]? {
        var output = [UInt8](repeating: 0, count: Offset.total)
        var outSize = Offset.total
        let r = input.withUnsafeBytes { i in
            output.withUnsafeMutableBytes { o in
                IOConnectCallStructMethod(conn, 2, i.baseAddress, Offset.total, o.baseAddress, &outSize)
            }
        }
        return r == KERN_SUCCESS && output[Offset.result] == 0 ? output : nil
    }

    private func put32(_ v: UInt32, at o: Int, in buf: inout [UInt8]) {
        for i in 0..<4 { buf[o + i] = UInt8((v >> UInt32(8 * (3 - i))) & 0xff) }
    }

    func readValue(_ key: String) -> Double? {
        var req = [UInt8](repeating: 0, count: Offset.total)
        put32(fourCC(key), at: Offset.key, in: &req)
        req[Offset.command] = 9 // read key info
        guard let info = call(req) else { return nil }
        let size = Int(info[Offset.dataSize + 3]) | Int(info[Offset.dataSize + 2]) << 8
        let typeBytes = Array(info[Offset.dataType..<Offset.dataType + 4])
        let type = String(decoding: typeBytes, as: UTF8.self)
        put32(UInt32(size), at: Offset.dataSize, in: &req)
        req[Offset.command] = 5 // read bytes
        guard size > 0, let out = call(req) else { return nil }
        return SMCDecoder.decode(type: type, bytes: Array(out[Offset.bytes..<Offset.bytes + min(size, 32)]))
    }

    func fans() -> [FanReading] {
        guard let count = readValue("FNum").map(Int.init), count > 0, count < 8 else { return [] }
        return (0..<count).compactMap { i in
            guard let rpm = readValue("F\(i)Ac") else { return nil }
            return FanReading(index: i, rpm: rpm, maxRPM: readValue("F\(i)Mx"))
        }
    }

    func intelTemperatures() -> [(String, Double)] {
        [("TC0P", "CPU Proximity"), ("TC0D", "CPU Die"), ("TG0P", "GPU Proximity"), ("Tm0P", "Memory")]
            .compactMap { key, name in readValue(key).map { (name, $0) } }
    }
}
