import SwiftUI

/// Which ten-minute series stands for a metric, and how its chart is scaled.
enum StatsTrendSpec {
    static func key(_ item: StatsItem) -> HistoryKey {
        switch item {
        case .overview, .cpu: return .cpu
        case .gpu: return .gpu
        case .memory: return .memory
        case .power: return .power
        case .network: return .netDown
        case .storage: return .diskRead
        case .battery: return .battery
        case .heat: return .temperature
        }
    }

    static func scale(_ item: StatsItem) -> TrendChart.Scale {
        switch item {
        case .overview, .cpu, .gpu, .memory, .battery: return .fixed(100)
        case .heat: return .fixed(110)
        case .power: return .fitting(atLeast: 20)
        // The floor keeps background chatter from filling the chart.
        case .network, .storage: return .fitting(atLeast: 200_000)
        }
    }
}

/// Ten minutes of one metric. Time without samples stays blank, so a page opened a moment ago
/// shows a short line at the right edge.
struct TrendChart: View {
    enum Scale: Equatable {
        case fixed(Double)
        case fitting(atLeast: Double)

        func top(_ peak: Double) -> Double {
            switch self {
            case .fixed(let v): return v
            case .fitting(let least): return max(least, peak * 1.1)
            }
        }
    }

    let trend: TrendHistory?
    let now: Date
    let scale: Scale

    var body: some View {
        GeometryReader { g in
            let runs = Self.lines(trend, now: now, scale: scale, in: g.size)
            ZStack {
                Path { p in
                    p.move(to: CGPoint(x: 0, y: g.size.height - 0.5)); p.addLine(to: CGPoint(x: g.size.width, y: g.size.height - 0.5))
                }
                .stroke(.white.opacity(0.18), lineWidth: 1)
                Path { p in
                    for run in runs where run.count > 1 {
                        p.move(to: CGPoint(x: run[0].x, y: g.size.height))
                        run.forEach { p.addLine(to: $0) }
                        p.addLine(to: CGPoint(x: run[run.count - 1].x, y: g.size.height))
                        p.closeSubpath()
                    }
                }
                .fill(.white.opacity(0.14))
                Path { p in
                    for run in runs where run.count > 1 { p.addLines(run) }
                }
                .stroke(.white, style: StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round))
            }
        }
        .accessibilityHidden(true)
    }

    static func lines(_ trend: TrendHistory?, now: Date, scale: Scale, in size: CGSize) -> [[CGPoint]] {
        guard let trend else { return [] }
        let slots = CGFloat(TrendHistory.window / TrendHistory.slotLength), last = TrendHistory.slot(now)
        let top = max(scale.top(trend.peak ?? 0), 0.000_001)
        return trend.segments(at: now).map { run in
            run.map { p in
                CGPoint(x: size.width * (1 - CGFloat(last - p.slot) / slots),
                        y: 1 + (size.height - 2) * (1 - CGFloat(min(1, max(0, p.value / top)))))
            }
        }
    }
}

// MARK: Detail

/// One metric: its number and chart, how it breaks down, and what's behind it.
struct StatsDetail: View {
    @ObservedObject var stats: StatsService
    let item: StatsItem
    @State private var fetchingIP = false

    private var s: StatsSnapshot { stats.snapshot }
    private var trend: TrendHistory? { stats.trends[StatsTrendSpec.key(item)] }

    var body: some View {
        HStack(alignment: .top, spacing: 18) {
            VStack(alignment: .leading, spacing: 0) {
                Text(headline).font(.notchDigits(28, .bold)).foregroundStyle(.white).lineLimit(1).minimumScaleFactor(0.6)
                Text(note).font(.notchDigits(11, .semibold)).foregroundStyle(.white).lineLimit(1).minimumScaleFactor(0.8)
                Spacer(minLength: 6)
                TrendChart(trend: trend, now: s.timestamp, scale: StatsTrendSpec.scale(item)).frame(maxHeight: 58)
                HStack { Text("10 min ago"); Spacer(); Text("Now") }.padding(.top, 3)
                Text(footer).lineLimit(1).minimumScaleFactor(0.8).padding(.top, 5)
            }
            .font(.notchDigits(9)).foregroundStyle(.white.opacity(0.6))
            .frame(width: 150)
            VStack(alignment: .leading, spacing: 8) { breakdown }.frame(width: 150)
            VStack(alignment: .leading, spacing: 8) { behind }.frame(maxWidth: .infinity)
        }
    }

    // MARK: First column

    private var headline: String {
        item == .memory ? s.memory.map { StatFormat.gigabytes($0.used) } ?? "—" : StatsReadout.value(item, s)
    }

    private var note: String {
        switch item {
        case .overview: return ""
        case .cpu: return s.cpu.map { $0.total >= 90 ? "Flat out" : $0.total >= 60 ? "Busy" : "Room to spare" } ?? "Sampling"
        case .gpu: return s.gpu.map { $0.utilization >= 80 ? "Busy" : $0.utilization >= 40 ? "Moderate work" : "Light work" } ?? "Not available on this Mac"
        case .memory:
            switch s.memory?.pressure {
            case .critical: return "Pressure is critical"
            case .warning: return "Pressure is high"
            case .normal: return "Pressure is normal"
            case nil: return "Sampling"
            }
        case .power: return s.battery.map { $0.isPluggedIn ? "On the power adapter" : "On battery" } ?? ""
        case .network: return s.network.map { "Up \(StatFormat.rate($0.upBps))" } ?? "Sampling"
        case .storage: return s.disk?.volumes.first.map { "Free of \(StatFormat.bytes($0.total))" } ?? "Sampling"
        case .battery: return s.battery.map(Self.batteryState) ?? ""
        case .heat:
            if s.sensors?.isEmpty != false { return "No sensors available" }
            return s.thermal >= .serious ? "Slowed down to cool off" : "Not throttling"
        }
    }

    private var footer: String {
        switch item {
        case .overview: return ""
        case .cpu: return s.cpu.map { String(format: "User %.0f%%, system %.0f%%, load %.2f", $0.user, $0.system, $0.load1) } ?? ""
        case .gpu: return "Shares the Mac's memory"
        case .memory: return s.memory.map { $0.swapUsed == 0 ? "No swap in use" : "Swap \(StatFormat.gigabytes($0.swapUsed)) of \(StatFormat.gigabytes($0.swapTotal))" } ?? ""
        case .power: return "Whole Mac, display included"
        case .network: return "Chart shows downloads"
        case .storage: return "Chart shows read speed"
        case .battery: return s.battery?.powerWatts.map { ($0 < 0.05 ? "Idle" : s.battery?.isCharging == true ? "Charging at " + StatFormat.watts($0) : "Drawing " + StatFormat.watts($0)) } ?? ""
        case .heat: return s.sensors.map { $0.fans.isEmpty ? "No fan in this Mac" : "" } ?? ""
        }
    }

    static func batteryState(_ b: BatteryStats) -> String {
        let time = b.minutesRemaining.flatMap { $0 > 0 ? StatFormat.duration(minutes: $0) : nil }
        if b.isCharging { return time.map { "Full in \($0)" } ?? "Charging" }
        if b.isPluggedIn { return b.percent >= 99 ? "Charged" : "Plugged in" }
        return time.map { "\($0) left" } ?? "On battery"
    }

    // MARK: Second column

    @ViewBuilder private var breakdown: some View {
        switch item {
        case .overview: EmptyView()
        case .cpu:
            heading("Cores")
            CoreBars(cores: s.cpu?.cores ?? [])
        case .gpu:
            heading("Engines")
            if let r = s.gpu?.renderer { meter("Renderer", StatFormat.percent(r), r / 100) }
            if let t = s.gpu?.tiler { meter("Tiler", StatFormat.percent(t), t / 100) }
        case .memory:
            if let m = s.memory {
                let total = max(1, Double(m.total))
                heading("Of \(StatFormat.bytes(m.total))")
                meter("Apps", StatFormat.gigabytes(m.app), Double(m.app) / total)
                meter("Wired", StatFormat.gigabytes(m.wired), Double(m.wired) / total)
                meter("Compressed", StatFormat.gigabytes(m.compressed), Double(m.compressed) / total)
                meter("Cached", StatFormat.gigabytes(m.cached), Double(m.cached) / total)
            }
        case .power:
            heading("Draw")
            let now = s.battery?.systemWatts, top = max(20, trend?.peak ?? 0)
            if let now { meter("Now", StatFormat.watts(now), now / top) }
            if let a = trend?.average { meter("Average", StatFormat.watts(a), a / top) }
            if let p = trend?.peak { meter("Peak", StatFormat.watts(p), p / top) }
        case .network:
            heading("Wi-Fi")
            if let w = s.network?.wifi {
                meter("Signal", "\(w.rssi) dBm", w.quality)
                line("Link speed", String(format: "%.0f Mbps", w.linkMbps))
            } else {
                empty("Not connected over Wi-Fi")
            }
        case .storage:
            heading("Volumes")
            ForEach((s.disk?.volumes ?? []).prefix(4)) { v in
                meter(v.name, "\(StatFormat.percent(v.usedFraction * 100)) full", v.usedFraction)
            }
        case .battery:
            heading("Condition")
            if let b = s.battery {
                if let h = b.healthPercent { meter("Health", StatFormat.percent(h), h / 100) }
                if let c = b.cycleCount { line("Cycles", "\(c)") }
                if let m = b.maxCapacity { line("Holds", "\(m) mAh") }
                if let d = b.designCapacity { line("When new", "\(d) mAh") }
            }
        case .heat:
            heading("Sensors")
            ForEach(heatRows, id: \.0) { name, c in meter(name, StatFormat.temp(c), c / 110) }
        }
    }

    private var heatRows: [(String, Double)] {
        guard let t = s.sensors else { return [] }
        return [("CPU", t.cpuTemp ?? t.socTemp), ("GPU", t.gpuTemp), ("Storage", t.average(.storage)),
                ("Battery", s.battery?.celsius ?? t.average(.battery))].compactMap { n, c in c.map { (n, $0) } }
    }

    // MARK: Third column

    @ViewBuilder private var behind: some View {
        switch item {
        case .overview: EmptyView()
        case .cpu:
            heading("Busiest apps")
            apps(s.cpu?.topProcesses) { StatFormat.percent($0.cpu) }
        case .gpu:
            heading("GPU memory")
            if let b = s.gpu?.memoryInUse { line("In use", StatFormat.gigabytes(b)) }
            if let b = s.gpu?.memoryAllocated { line("Allocated", StatFormat.gigabytes(b)) }
        case .memory:
            heading("Largest apps")
            apps(s.memory?.topProcesses) { StatFormat.gigabytes($0.memory) }
        case .power:
            if let b = s.battery, let m = b.minutesRemaining, m > 0, b.isCharging || !b.isPluggedIn {
                heading(b.isCharging ? "Charging" : "At this rate")
                line(b.isCharging ? "Full in" : "Lasts", StatFormat.duration(minutes: m))
                line(b.isCharging ? "Full around" : "Empty around",
                     s.timestamp.addingTimeInterval(Double(m) * 60).formatted(.dateTime.hour().minute()))
            }
        case .network:
            heading("Connection")
            line("Interface", s.network?.interface ?? "None")
            line("Local IP", s.network?.localIP ?? "None")
            if let ip = s.network?.publicIP { line("Public IP", ip) } else {
                HStack {
                    Text("Public IP")
                    Spacer(minLength: 6)
                    Button(fetchingIP ? "Fetching…" : "Show") {
                        fetchingIP = true
                        Task { await stats.fetchPublicIP(); fetchingIP = false }
                    }
                    .buttonStyle(PressScaleStyle()).fontWeight(.bold).disabled(fetchingIP)
                }
                .font(.notchDigits(11))
            }
        case .storage:
            heading("Activity")
            if let d = s.disk {
                line("Reading", StatFormat.rate(d.readBps))
                line("Writing", StatFormat.rate(d.writeBps))
                if let r = d.readTotal { line("Read since restart", StatFormat.bytes(r)) }
                if let w = d.writtenTotal { line("Written since restart", StatFormat.bytes(w)) }
            }
        case .battery:
            heading("Right now")
            if let b = s.battery {
                if let w = b.systemWatts { line("Mac is using", StatFormat.watts(w)) }
                if let c = b.celsius { line("Temperature", StatFormat.temp(c)) }
                line("Source", b.isPluggedIn ? "Adapter" : "Battery")
            }
        case .heat:
            heading("Last 10 minutes")
            if let p = trend?.peak { line("Peak", StatFormat.temp(p)) }
            if let a = trend?.average { line("Average", StatFormat.temp(a)) }
            ForEach(s.sensors?.fans ?? []) { f in line("Fan \(f.index + 1)", "\(Int(f.rpm)) RPM") }
        }
    }

    // MARK: Pieces

    private func heading(_ text: String) -> some View {
        Text(text).font(.notch(10, .bold)).foregroundStyle(.white.opacity(0.6)).lineLimit(1)
    }

    private func empty(_ text: String) -> some View {
        Text(text).font(.notch(11)).foregroundStyle(.white.opacity(0.6))
    }

    private func line(_ key: String, _ value: String) -> some View {
        HStack(spacing: 6) {
            Text(key).lineLimit(1).truncationMode(.tail)
            Spacer(minLength: 4)
            Text(value).foregroundStyle(.white.opacity(0.7)).lineLimit(1).layoutPriority(1)
        }
        .font(.notchDigits(11))
    }

    private func meter(_ key: String, _ value: String, _ fraction: Double) -> some View {
        VStack(spacing: 4) {
            line(key, value)
            UsageBar(fraction: fraction)
        }
    }

    @ViewBuilder private func apps(_ list: [ProcessUsage]?, _ value: @escaping (ProcessUsage) -> String) -> some View {
        if let list, !list.isEmpty {
            ForEach(list.prefix(5)) { p in line(p.name, value(p)) }
        } else {
            empty("Sampling…")
        }
    }
}

/// One bar per core; efficiency cores are dimmer so the split is readable at a glance.
struct CoreBars: View {
    let cores: [CoreLoad]

    var body: some View {
        // Up to 32 cores on an Ultra: bars narrow, and past 12 the letters no longer fit.
        let width = min(10, max(2.5, 150 / CGFloat(max(1, cores.count)) - 2))
        HStack(alignment: .bottom, spacing: 0) {
            ForEach(cores) { c in
                VStack(spacing: 3) {
                    GeometryReader { g in
                        ZStack(alignment: .bottom) {
                            Capsule().fill(.white.opacity(0.13))
                            Capsule().fill(.white.opacity(c.isEfficiency ? 0.55 : 1))
                                .frame(height: max(width, g.size.height * min(1, c.usage / 100)))
                        }
                    }
                    .frame(width: width)
                    if cores.count <= 12 {
                        Text(c.isEfficiency ? "E" : "P").font(.notch(9)).foregroundStyle(.white.opacity(0.6))
                    }
                }
                .frame(maxWidth: .infinity)
            }
        }
        .frame(maxHeight: 108)
        .animation(.easeOut(duration: 0.3), value: cores.map(\.usage))
    }
}
