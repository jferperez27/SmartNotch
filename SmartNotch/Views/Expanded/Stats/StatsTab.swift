import SwiftUI

/// Retains a set of metrics for as long as the view is on screen. If the set changes while
/// visible the old set is released and the new one retained, so retain/release always balance.
struct StatsDemandModifier: ViewModifier {
    let stats: StatsService
    let kinds: Set<MetricKind>
    @State private var held: Set<MetricKind> = []

    func body(content: Content) -> some View {
        content
            .onAppear { held = kinds; stats.retain(held) }
            .onChange(of: kinds) { _, new in
                stats.retain(new); stats.release(held); held = new
            }
            .onDisappear { stats.release(held); held = [] }
    }
}

extension View {
    func retainingStats(_ stats: StatsService, _ kinds: Set<MetricKind>) -> some View {
        modifier(StatsDemandModifier(stats: stats, kinds: kinds))
    }
}

/// The Stats page: every metric in a list on the left, and beside it the selected one's detail.
/// It opens on the Overview, which says how the Mac is doing in a sentence.
struct StatsTab: View {
    @ObservedObject var stats: StatsService
    @State private var selected: StatsItem

    init(stats: StatsService, selected: StatsItem = .overview) {
        self.stats = stats
        _selected = State(initialValue: stats.openOn ?? selected)
    }

    /// The list shows every metric and the verdict needs the apps behind them, so all of it is
    /// sampled while the page is open. Wi-Fi is extra, for the network detail only.
    private static let base = Set(MetricKind.allCases).subtracting([.wifi])

    var body: some View {
        let issues = StatsVerdictLogic.issues(stats.snapshot, trends: stats.trends, canQuit: stats.quitter.canQuit)
        HStack(alignment: .top, spacing: 18) {
            rail(issues).frame(width: 152)
            Group {
                if selected == .overview {
                    StatsOverview(stats: stats, verdict: issues.first ?? StatsVerdictLogic.verdict(stats.snapshot))
                } else {
                    StatsDetail(stats: stats, item: selected)
                }
            }
            .id(selected)
            .transition(.opacity)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .retainingStats(stats, selected == .network ? Self.base.union([.wifi]) : Self.base)
        .onAppear { stats.openOn = nil }
    }

    private func rail(_ issues: [StatsVerdict]) -> some View {
        VStack(spacing: 1) {
            ForEach(StatsReadout.items(stats.snapshot)) { item in
                let on = item == selected
                let tint = issues.first { $0.item == item }?.level.tint
                Button { withAnimation(.easeOut(duration: 0.15)) { selected = item } } label: {
                    HStack(spacing: 6) {
                        Text(item.title)
                        Spacer(minLength: 4)
                        Text(StatsReadout.value(item, stats.snapshot))
                            .foregroundStyle(on ? .black : tint ?? .white.opacity(0.78))
                    }
                    .font(.notchDigits(11, .semibold)).lineLimit(1)
                    .foregroundStyle(on ? .black : .white.opacity(0.78))
                    .padding(.horizontal, 8)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(.white.opacity(on ? 1 : 0)))
                    .contentShape(Rectangle())
                }
                .buttonStyle(PressScaleStyle())
                .frame(maxHeight: 21)
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
    }
}

extension StatsVerdict.Level {
    /// Color for text on black; nil when nothing is wrong.
    var tint: Color? {
        switch self {
        case .calm: return nil
        case .warning: return StatTone.orange
        case .critical: return StatTone.bad
        }
    }
}

/// What the list shows for each metric.
enum StatsReadout {
    /// Macs without a battery have no battery row, and only portables report whole-Mac power.
    /// Rows wait for the first full sample before disappearing, so the list doesn't jump.
    static func items(_ s: StatsSnapshot) -> [StatsItem] {
        guard s.cpu != nil else { return StatsItem.allCases }
        return StatsItem.allCases.filter {
            switch $0 {
            case .battery: return s.battery != nil
            case .power: return s.battery?.systemWatts != nil
            default: return true
            }
        }
    }

    static func value(_ item: StatsItem, _ s: StatsSnapshot) -> String {
        let text: String?
        switch item {
        case .overview: text = ""
        case .cpu: text = s.cpu.map { StatFormat.percent($0.total) }
        case .gpu: text = s.gpu.map { StatFormat.percent($0.utilization) }
        case .memory: text = s.memory.map { StatFormat.gigabytes($0.used) }
        case .power: text = s.battery?.systemWatts.map(StatFormat.watts)
        case .network: text = s.network.map { StatFormat.rate($0.downBps) }
        case .storage: text = s.disk?.volumes.first.map { StatFormat.bytes($0.free) }
        case .battery: text = s.battery.map { StatFormat.percent($0.percent) }
        case .heat: text = s.sensors?.headline.map(StatFormat.temp)
        }
        return text ?? "—"
    }
}

// MARK: Overview

struct StatsOverview: View {
    @ObservedObject var stats: StatsService
    let verdict: StatsVerdict
    /// The app the button was pressed for, until it's gone.
    @State private var quitting: String?

    var body: some View {
        let s = stats.snapshot
        HStack(alignment: .top, spacing: 18) {
            VStack(alignment: .leading, spacing: 0) {
                Text(verdict.title).font(.notch(21, .bold)).foregroundStyle(verdict.level.tint ?? .white)
                    .lineLimit(1).minimumScaleFactor(0.8)
                Text(verdict.detail).font(.notch(12)).foregroundStyle(.white.opacity(0.8))
                    .lineLimit(3).fixedSize(horizontal: false, vertical: true).padding(.top, 4)
                if let app = verdict.quit {
                    Button {
                        quitting = app.name
                        stats.quitter.quit(app)
                    } label: {
                        Text(quitting == app.name ? "Asked \(app.name) to quit" : "Quit \(app.name)")
                            .font(.notch(11, .bold)).foregroundStyle(.black).lineLimit(1)
                            .padding(.horizontal, 14).frame(height: 26)
                            .background(Capsule().fill(.white.opacity(quitting == app.name ? 0.6 : 1)))
                    }
                    .buttonStyle(PressScaleStyle())
                    .disabled(quitting == app.name)
                    .padding(.top, 8)
                }
                Spacer(minLength: 6)
                TrendChart(trend: stats.trends[StatsTrendSpec.key(verdict.item)], now: s.timestamp,
                           scale: StatsTrendSpec.scale(verdict.item))
                    .frame(maxHeight: verdict.quit == nil ? 54 : 34)
                HStack {
                    Text("\(verdict.item.title), last 10 minutes")
                    Spacer(minLength: 4)
                    Text("Up \(StatFormat.uptime(s.uptime))")
                }
                .font(.notchDigits(9)).foregroundStyle(.white.opacity(0.6)).padding(.top, 3)
            }
            .frame(width: 246)
            appTable(verdict.item == .memory ? s.memory?.topProcesses : s.cpu?.topProcesses)
        }
        .onChange(of: verdict.quit?.name) { _, name in if name != quitting { quitting = nil } }
    }

    private func appTable(_ apps: [ProcessUsage]?) -> some View {
        VStack(spacing: 0) {
            row("App", "CPU", "Memory").font(.notch(10, .bold)).foregroundStyle(.white.opacity(0.6)).frame(height: 18)
            ForEach((apps ?? []).prefix(5)) { p in
                Rectangle().fill(.white.opacity(0.12)).frame(height: 1)
                row(p.name, StatFormat.percent(p.cpu), StatFormat.gigabytes(p.memory))
                    .font(.notchDigits(11)).frame(maxHeight: 27)
            }
        }
        .frame(maxWidth: .infinity, alignment: .top)
    }

    private func row(_ name: String, _ cpu: String, _ memory: String) -> some View {
        HStack(spacing: 6) {
            Text(name).truncationMode(.tail).frame(maxWidth: .infinity, alignment: .leading)
            Text(cpu).frame(width: 46, alignment: .trailing)
            Text(memory).frame(width: 60, alignment: .trailing)
        }
        .lineLimit(1)
    }
}
