import SwiftUI

struct StatsDetailContainer: View {
    @ObservedObject var stats: StatsService
    let kind: MetricKind
    let back: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Button(action: back) {
                Image(systemName: "chevron.left").font(.system(size: 11, weight: .bold))
                    .foregroundStyle(.white.opacity(0.7))
                    .frame(width: 22, height: 22)
                    .background(Circle().fill(.white.opacity(0.08)))
            }
            .buttonStyle(PressScaleStyle())
            detail.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
    }

    @ViewBuilder private var detail: some View {
        let s = stats.snapshot, h = stats.history
        switch kind {
        case .cpu, .processes: CPUDetail(cpu: s.cpu, history: h[.cpu])
        case .gpu: GPUDetail(gpu: s.gpu, history: h[.gpu])
        case .memory: MemoryDetail(mem: s.memory, history: h[.memory])
        case .disk: DiskDetail(disk: s.disk, read: h[.diskRead], write: h[.diskWrite])
        case .network: NetworkDetail(net: s.network, down: h[.netDown], up: h[.netUp], stats: stats)
        case .battery: BatteryDetail(battery: s.battery, history: h[.battery])
        case .sensors: SensorsDetail(sensors: s.sensors, history: h[.temperature])
        }
    }
}

private struct Label2: View {
    let key: String, value: String
    var tone: Color = .white
    var body: some View {
        HStack {
            Text(key).foregroundStyle(.white.opacity(0.5))
            Spacer(minLength: 6)
            Text(value).foregroundStyle(tone)
        }
        .font(.notchDigits(10))
    }
}

private struct ProcessList: View {
    let title: String
    let rows: [(String, String)]
    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title).font(.notch(8, .bold)).tracking(0.6).foregroundStyle(.white.opacity(0.45))
            ForEach(Array(rows.enumerated()), id: \.offset) { _, r in
                HStack {
                    Text(r.0).lineLimit(1).truncationMode(.tail)
                    Spacer(minLength: 4)
                    Text(r.1).foregroundStyle(.white.opacity(0.6))
                }
                .font(.notchDigits(10))
            }
            if rows.isEmpty { Text("No data").font(.notch(10)).foregroundStyle(.white.opacity(0.35)) }
        }
    }
}

struct CPUDetail: View {
    let cpu: CPUStats?
    let history: SampleHistory?

    var body: some View {
        if let cpu {
            HStack(alignment: .top, spacing: 14) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(StatFormat.percent(cpu.total)).font(.notchDigits(24, .bold)).foregroundStyle(StatTone.load(cpu.total))
                    Sparkline(values: history?.values ?? [], maxValue: 100).frame(width: 96, height: 24)
                    Label2(key: "User", value: StatFormat.percent(cpu.user))
                    Label2(key: "System", value: StatFormat.percent(cpu.system))
                    Label2(key: "Load", value: String(format: "%.2f %.2f %.2f", cpu.load1, cpu.load5, cpu.load15))
                }.frame(width: 118)
                coreBars(cpu.cores)
                ProcessList(title: "TOP PROCESSES", rows: cpu.topProcesses.map { ($0.name, String(format: "%.0f%%", $0.cpu)) })
                    .frame(width: 150)
            }
        } else { Text("Sampling…").font(.notch(11)).foregroundStyle(.white.opacity(0.4)) }
    }

    /// E cores are dimmer than P cores so the split is readable at a glance.
    private func coreBars(_ cores: [CoreLoad]) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text("CORES").font(.notch(8, .bold)).tracking(0.6).foregroundStyle(.white.opacity(0.45))
            HStack(alignment: .bottom, spacing: 3) {
                ForEach(cores) { c in
                    VStack(spacing: 2) {
                        ZStack(alignment: .bottom) {
                            Capsule().fill(.white.opacity(0.1))
                            Capsule().fill(StatTone.load(c.usage) == .white ? .white.opacity(c.isEfficiency ? 0.45 : 0.95) : StatTone.load(c.usage))
                                .frame(height: max(3, 56 * c.usage / 100))
                        }
                        .frame(width: 8, height: 56)
                        Text(c.isEfficiency ? "E" : "P").font(.notch(7, .bold)).foregroundStyle(.white.opacity(0.4))
                    }
                }
            }
            .animation(.easeOut(duration: 0.3), value: cores.map(\.usage))
        }
    }
}

struct GPUDetail: View {
    let gpu: GPUStats?
    let history: SampleHistory?
    var body: some View {
        if let gpu {
            HStack(spacing: 16) {
                ZStack {
                    RingGauge(fraction: gpu.utilization / 100, color: StatTone.load(gpu.utilization), lineWidth: 7)
                    Text(StatFormat.percent(gpu.utilization)).font(.notchDigits(16, .bold))
                }.frame(width: 80, height: 80)
                VStack(alignment: .leading, spacing: 4) {
                    Text("GPU UTILIZATION").font(.notch(8, .bold)).tracking(0.6).foregroundStyle(.white.opacity(0.45))
                    Sparkline(values: history?.values ?? [], maxValue: 100).frame(height: 56)
                }
            }
        } else { Text("GPU statistics unavailable").font(.notch(11)).foregroundStyle(.white.opacity(0.4)) }
    }
}

struct MemoryDetail: View {
    let mem: MemoryStats?
    let history: SampleHistory?

    var body: some View {
        if let m = mem {
            HStack(alignment: .top, spacing: 14) {
                VStack(spacing: 4) {
                    ZStack {
                        RingGauge(fraction: m.pressurePercent / 100, color: StatTone.memoryPressure(m.pressure), lineWidth: 6)
                        VStack(spacing: 0) {
                            Text(StatFormat.percent(m.pressurePercent)).font(.notchDigits(14, .bold))
                            Text("PRESSURE").font(.notch(6.5, .bold)).foregroundStyle(.white.opacity(0.45))
                        }
                    }.frame(width: 66, height: 66)
                    Text("\(StatFormat.bytes(m.used)) / \(StatFormat.bytes(m.total))").font(.notchDigits(9)).foregroundStyle(.white.opacity(0.6))
                }.frame(width: 100)
                VStack(alignment: .leading, spacing: 3) {
                    stacked(m)
                    Label2(key: "App", value: StatFormat.bytes(m.app))
                    Label2(key: "Wired", value: StatFormat.bytes(m.wired))
                    Label2(key: "Compressed", value: StatFormat.bytes(m.compressed))
                    Label2(key: "Cached", value: StatFormat.bytes(m.cached))
                    Label2(key: "Swap", value: m.swapTotal == 0 ? "None" : "\(StatFormat.bytes(m.swapUsed)) / \(StatFormat.bytes(m.swapTotal))")
                }.frame(width: 150)
                ProcessList(title: "TOP BY MEMORY", rows: m.topProcesses.map { ($0.name, StatFormat.bytes($0.memory)) })
                    .frame(width: 140)
            }
        } else { Text("Sampling…").font(.notch(11)).foregroundStyle(.white.opacity(0.4)) }
    }

    private func stacked(_ m: MemoryStats) -> some View {
        GeometryReader { g in
            let total = max(1, Double(m.total))
            HStack(spacing: 1) {
                seg(Double(m.app) / total, .white.opacity(0.95), g.size.width)
                seg(Double(m.wired) / total, .white.opacity(0.6), g.size.width)
                seg(Double(m.compressed) / total, .white.opacity(0.32), g.size.width)
                Spacer(minLength: 0)
            }
        }
        .frame(height: 5).background(Capsule().fill(.white.opacity(0.1))).clipShape(Capsule())
    }
    private func seg(_ f: Double, _ c: Color, _ w: CGFloat) -> some View { Rectangle().fill(c).frame(width: max(0, w * f)) }
}

struct DiskDetail: View {
    let disk: DiskStats?
    let read: SampleHistory?
    let write: SampleHistory?

    var body: some View {
        if let d = disk {
            HStack(alignment: .top, spacing: 16) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("VOLUMES").font(.notch(8, .bold)).tracking(0.6).foregroundStyle(.white.opacity(0.45))
                    ForEach(d.volumes.prefix(3)) { v in
                        VStack(alignment: .leading, spacing: 2) {
                            HStack {
                                Text(v.name).lineLimit(1)
                                Spacer()
                                Text("\(StatFormat.bytes(v.free)) free of \(StatFormat.bytes(v.total))").foregroundStyle(.white.opacity(0.55))
                            }.font(.notchDigits(10))
                            UsageBar(fraction: v.usedFraction, color: StatTone.diskUsed(v.usedFraction))
                        }
                    }
                }.frame(width: 230)
                VStack(alignment: .leading, spacing: 4) {
                    Text("THROUGHPUT").font(.notch(8, .bold)).tracking(0.6).foregroundStyle(.white.opacity(0.45))
                    Label2(key: "Read", value: StatFormat.rate(d.readBps))
                    Sparkline(values: read?.values ?? [], color: .white).frame(height: 20)
                    Label2(key: "Write", value: StatFormat.rate(d.writeBps))
                    Sparkline(values: write?.values ?? [], color: .white.opacity(0.6)).frame(height: 20)
                }.frame(width: 160)
            }
        } else { Text("Sampling…").font(.notch(11)).foregroundStyle(.white.opacity(0.4)) }
    }
}

struct NetworkDetail: View {
    let net: NetworkStats?
    let down: SampleHistory?
    let up: SampleHistory?
    let stats: StatsService
    @State private var fetching = false

    var body: some View {
        if let n = net {
            HStack(alignment: .top, spacing: 16) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("↓ " + StatFormat.rate(n.downBps)).font(.notchDigits(16, .bold))
                    Sparkline(values: down?.values ?? []).frame(width: 150, height: 26)
                    Text("↑ " + StatFormat.rate(n.upBps)).font(.notchDigits(16, .bold)).foregroundStyle(.white.opacity(0.7))
                    Sparkline(values: up?.values ?? [], color: .white.opacity(0.6)).frame(width: 150, height: 26)
                }
                VStack(alignment: .leading, spacing: 4) {
                    Label2(key: "Interface", value: n.interface ?? "—")
                    Label2(key: "Local IP", value: n.localIP ?? "—")
                    HStack {
                        Text("Public IP").foregroundStyle(.white.opacity(0.5))
                        Spacer(minLength: 6)
                        if let ip = n.publicIP { Text(ip) } else {
                            Button(fetching ? "Fetching…" : "Show") {
                                fetching = true
                                Task { await stats.fetchPublicIP(); fetching = false }
                            }
                            .buttonStyle(PressScaleStyle()).foregroundStyle(.white.opacity(0.9))
                        }
                    }.font(.notchDigits(10))
                }.frame(width: 190)
            }
        } else { Text("Sampling…").font(.notch(11)).foregroundStyle(.white.opacity(0.4)) }
    }
}

struct BatteryDetail: View {
    let battery: BatteryStats?
    let history: SampleHistory?
    var body: some View {
        if let b = battery {
            HStack(alignment: .top, spacing: 16) {
                ZStack {
                    RingGauge(fraction: b.percent / 100, color: StatTone.battery(b), lineWidth: 7)
                    VStack(spacing: 0) {
                        Text(StatFormat.percent(b.percent)).font(.notchDigits(16, .bold))
                        if b.isCharging { Image(systemName: "bolt.fill").font(.system(size: 9)).foregroundStyle(StatTone.good) }
                    }
                }.frame(width: 80, height: 80)
                VStack(alignment: .leading, spacing: 4) {
                    Label2(key: "State", value: StatsTab.batterySubtitle(b))
                    Label2(key: "Cycles", value: b.cycleCount.map(String.init) ?? "—")
                    Label2(key: "Health", value: b.healthPercent.map(StatFormat.percent) ?? "—",
                           tone: (b.healthPercent ?? 100) < 80 ? StatTone.warn : .white)
                    Label2(key: "Power", value: b.powerWatts.map { String(format: "%.1f W", $0) } ?? "—")
                    Sparkline(values: history?.values ?? [], maxValue: 100).frame(height: 18)
                }.frame(width: 190)
            }
        } else { Text("No battery").font(.notch(11)).foregroundStyle(.white.opacity(0.4)) }
    }
}

struct SensorsDetail: View {
    let sensors: SensorStats?
    let history: SampleHistory?
    var body: some View {
        if let s = sensors, !s.isEmpty {
            HStack(alignment: .top, spacing: 16) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("TEMPERATURES").font(.notch(8, .bold)).tracking(0.6).foregroundStyle(.white.opacity(0.45))
                    row("CPU", s.cpuTemp); row("SoC", s.socTemp); row("GPU", s.gpuTemp)
                    if let h = s.temps.filter({ $0.kind == .battery }).first { row("Battery", h.celsius) }
                    if let h = s.temps.filter({ $0.kind == .storage }).first { row("Storage", h.celsius) }
                    Sparkline(values: history?.values ?? [], maxValue: 110).frame(width: 160, height: 22)
                }.frame(width: 170)
                VStack(alignment: .leading, spacing: 3) {
                    Text("FANS").font(.notch(8, .bold)).tracking(0.6).foregroundStyle(.white.opacity(0.45))
                    if s.fans.isEmpty { Text("No fans on this Mac").font(.notch(10)).foregroundStyle(.white.opacity(0.4)) }
                    ForEach(s.fans) { f in
                        Label2(key: "Fan \(f.index + 1)", value: "\(Int(f.rpm)) RPM")
                        if let mx = f.maxRPM, mx > 0 { UsageBar(fraction: f.rpm / mx) }
                    }
                }.frame(width: 150)
            }
        } else { Text("Sensors unavailable on this Mac").font(.notch(11)).foregroundStyle(.white.opacity(0.4)) }
    }
    @ViewBuilder private func row(_ name: String, _ v: Double?) -> some View {
        if let v { Label2(key: name, value: StatFormat.temp(v), tone: StatTone.temperature(v)) }
    }
}
