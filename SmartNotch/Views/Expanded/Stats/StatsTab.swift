import SwiftUI

/// Retains a set of metrics for as long as the view is on screen. If the set changes while
/// visible (e.g. drilling into a detail view) the old set is released and the new one retained,
/// so retain/release always balance.
struct StatsDemandModifier: ViewModifier {
    let stats: StatsService
    let kinds: Set<MetricKind>
    @State private var held: Set<MetricKind> = []

    func body(content: Content) -> some View {
        content
            .onAppear { held = kinds; stats.retain(held) }
            .onChange(of: kinds) { _, new in
                stats.release(held); held = new; stats.retain(held)
            }
            .onDisappear { stats.release(held); held = [] }
    }
}

extension View {
    func retainingStats(_ stats: StatsService, _ kinds: Set<MetricKind>) -> some View {
        modifier(StatsDemandModifier(stats: stats, kinds: kinds))
    }
}

/// Expanded "Stats" tab: a dense tile grid; tapping a tile drills into a detail view.
struct StatsTab: View {
    @ObservedObject var stats: StatsService
    @State private var selected: MetricKind?

    var body: some View {
        ZStack {
            if let kind = selected {
                StatsDetailContainer(stats: stats, kind: kind) {
                    withAnimation(.easeOut(duration: 0.2)) { selected = nil }
                }
                .transition(.opacity.combined(with: .scale(scale: 0.98)))
            } else {
                grid.transition(.opacity)
            }
        }
        .retainingStats(stats, selected.map { Set([$0, .processes]) } ?? Set(MetricKind.allCases.filter { $0 != .processes }))
    }

    private var grid: some View {
        let s = stats.snapshot, h = stats.history
        let columns = Array(repeating: GridItem(.flexible(), spacing: 8), count: 4)
        return LazyVGrid(columns: columns, spacing: 8) {
            tile(.cpu, "CPU", s.cpu.map { StatFormat.percent($0.total) } ?? "—",
                 s.cpu.map { "User \(Int($0.user))% · Sys \(Int($0.system))%" } ?? "",
                 h[.cpu], max: 100, tone: s.cpu.map { StatTone.load($0.total) } ?? .white)
            tile(.gpu, "GPU", s.gpu.map { StatFormat.percent($0.utilization) } ?? "—",
                 s.gpu == nil ? "Unavailable" : "Utilization", h[.gpu], max: 100,
                 tone: s.gpu.map { StatTone.load($0.utilization) } ?? .white)
            tile(.memory, "MEMORY", s.memory.map { StatFormat.bytes($0.used) } ?? "—",
                 s.memory.map { "Pressure \(Int($0.pressurePercent))%" } ?? "", h[.memory], max: 100,
                 tone: s.memory.map { StatTone.memoryPressure($0.pressure) } ?? .white)
            tile(.disk, "DISK", s.disk?.volumes.first.map { StatFormat.percent($0.usedFraction * 100) } ?? "—",
                 s.disk.map { "R \(StatFormat.rate($0.readBps)) · W \(StatFormat.rate($0.writeBps))" } ?? "",
                 combined(h[.diskRead], h[.diskWrite]), max: nil,
                 tone: s.disk?.volumes.first.map { StatTone.diskUsed($0.usedFraction) } ?? .white)
            tile(.network, "NETWORK", s.network.map { "↓ " + StatFormat.rate($0.downBps) } ?? "—",
                 s.network.map { "↑ " + StatFormat.rate($0.upBps) } ?? "", h[.netDown], max: nil, tone: .white)
            tile(.battery, "BATTERY", s.battery.map { StatFormat.percent($0.percent) } ?? "—",
                 s.battery.map(Self.batterySubtitle) ?? "No battery", h[.battery], max: 100,
                 tone: s.battery.map(StatTone.battery) ?? .white)
            tile(.sensors, "TEMP", s.sensors?.headline.map(StatFormat.temp) ?? "—",
                 s.sensors.map { $0.fans.first.map { "Fan \(Int($0.rpm)) RPM" } ?? ($0.isEmpty ? "No sensors" : "No fan") } ?? "",
                 h[.temperature], max: 110, tone: s.sensors?.headline.map(StatTone.temperature) ?? .white)
            tile(.cpu, "LOAD", s.cpu.map { String(format: "%.2f", $0.load1) } ?? "—",
                 "Up \(StatFormat.uptime(s.uptime))", nil, max: nil, tone: .white)
        }
    }

    private func tile(_ kind: MetricKind, _ title: String, _ value: String, _ sub: String,
                      _ history: SampleHistory?, max: Double?, tone: Color) -> some View {
        StatTile(title: title, value: value, subtitle: sub, values: history?.values ?? [], maxValue: max, tone: tone)
            .onTapGesture { withAnimation(.easeOut(duration: 0.2)) { selected = kind } }
    }

    private func combined(_ a: SampleHistory?, _ b: SampleHistory?) -> SampleHistory? {
        guard let a, let b else { return a ?? b }
        var out = SampleHistory()
        zip(a.values, b.values).forEach { out.append($0 + $1) }
        return out
    }

    static func batterySubtitle(_ b: BatteryStats) -> String {
        if b.isCharging { return b.minutesRemaining.map { "Charging · \(StatFormat.duration(minutes: $0))" } ?? "Charging" }
        if b.isPluggedIn { return b.percent >= 99 ? "Charged" : "Plugged in" }
        return b.minutesRemaining.map { "\(StatFormat.duration(minutes: $0)) left" } ?? "On battery"
    }
}

struct StatTile: View {
    let title: String
    let value: String
    let subtitle: String
    let values: [Double]
    var maxValue: Double?
    var tone: Color = .white

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(alignment: .firstTextBaseline) {
                Text(title).font(.notch(8, .bold)).tracking(0.6).foregroundStyle(.white.opacity(0.45))
                Spacer(minLength: 4)
                Text(value).font(.notchDigits(13, .bold)).foregroundStyle(tone)
                    .lineLimit(1).minimumScaleFactor(0.7)
            }
            Sparkline(values: values, color: tone == .white ? .white : tone, maxValue: maxValue)
                .frame(height: 15)
            Text(subtitle).font(.notchDigits(8.5)).foregroundStyle(.white.opacity(0.5))
                .lineLimit(1).minimumScaleFactor(0.8)
        }
        .padding(.horizontal, 8).padding(.vertical, 5)
        .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(.white.opacity(0.06)))
        .contentShape(Rectangle())
    }
}
