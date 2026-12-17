import SwiftUI

/// Everything a widget may need to render. Passed by value; each field is a shared service.
struct WidgetEnvironment {
    let media: MediaService
    let stats: StatsService
    let calendar: CalendarService
    let timer: TimerService
    let market: MarketService
    let activity: ActivityCenter
    let camera: CameraService
    let audio: AudioLevelService
    let agents: AgentStore
    /// nil while the shelf is switched off.
    let shelf: ShelfStore?
    /// nil while lyrics are switched off.
    var lyrics: LyricsService? = nil
    var albumArtScale: Double = 1.0
    var rotationItems: [WidgetKind] = [.nowPlayingTitle, .memory, .nextEvent]
    var rotationInterval: Double = 5
    var openTab: (ExpandedTab) -> Void = { _ in }
    /// nil while Messages / Gmail are switched off.
    var messages: MessagesService? = nil
    var mail: MailService? = nil
    /// A text field in the notch gained (true) or lost keyboard focus: holds the notch open.
    var setComposing: (Bool) -> Void = { _ in }
    var openSettingsPage: (SettingsPage) -> Void = { _ in }
}

/// One metric pinned into a wing: value + sparkline, units always shown.
struct StatWing: View {
    let kind: WidgetKind
    @ObservedObject var stats: StatsService

    var body: some View {
        let s = stats.snapshot, h = stats.history
        switch kind {
        case .cpu:
            compact(s.cpu.map { StatFormat.percent($0.total) }, h[.cpu], max: 100, tone: s.cpu.map { StatTone.load($0.total) } ?? .white)
        case .gpu:
            compact(s.gpu.map { StatFormat.percent($0.utilization) }, h[.gpu], max: 100, tone: s.gpu.map { StatTone.load($0.utilization) } ?? .white)
        case .memory:
            compact(s.memory.map { StatFormat.percent($0.usedFraction * 100) }, h[.memory], max: 100, tone: s.memory.map { StatTone.memoryPressure($0.pressure) } ?? .white)
        case .network:
            VStack(alignment: .leading, spacing: 0) {
                Text("↓ " + (s.network.map { Self.short($0.downBps) } ?? "—"))
                Text("↑ " + (s.network.map { Self.short($0.upBps) } ?? "—")).foregroundStyle(.white.opacity(0.6))
            }
            .font(.notchDigits(9.5, .semibold))
        case .battery:
            HStack(spacing: 4) {
                Image(systemName: s.battery.map { $0.isCharging ? "bolt.fill" : "battery.75percent" } ?? "battery.0percent")
                    .font(.system(size: 10)).foregroundStyle(s.battery.map(StatTone.battery) ?? .white)
                Text(s.battery.map { StatFormat.percent($0.percent) } ?? "—").font(.notchDigits(11, .bold))
            }
        case .temps:
            HStack(spacing: 3) {
                Image(systemName: "thermometer.medium").font(.system(size: 10)).foregroundStyle(.white.opacity(0.6))
                Text(s.sensors?.headline.map(StatFormat.temp) ?? "—").font(.notchDigits(11, .bold))
                    .foregroundStyle(s.sensors?.headline.map(StatTone.temperature) ?? .white)
            }
        default:
            EmptyView()
        }
    }

    private func compact(_ value: String?, _ history: SampleHistory?, max: Double, tone: Color) -> some View {
        HStack(spacing: 5) {
            Sparkline(values: history?.values ?? [], color: tone == .white ? .white.opacity(0.8) : tone, maxValue: max, fill: false)
                .frame(width: 24, height: 12)
            VStack(alignment: .leading, spacing: -1) {
                Text(value ?? "—").font(.notchDigits(11, .bold)).foregroundStyle(tone)
                Text(kind.title.uppercased()).font(.notch(6.5, .bold)).tracking(0.5).foregroundStyle(.white.opacity(0.45))
            }
        }
    }

    /// Compact rate that still carries a unit: "1.2M/s".
    static func short(_ bps: Double) -> String {
        switch bps {
        case ..<1000: return String(format: "%.0fB/s", bps)
        case ..<1_000_000: return String(format: "%.0fK/s", bps / 1e3)
        case ..<1_000_000_000: return String(format: bps < 1e7 ? "%.1fM/s" : "%.0fM/s", bps / 1e6)
        default: return String(format: "%.1fG/s", bps / 1e9)
        }
    }
}

struct ClockWing: View {
    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { ctx in
            Text(ctx.date, format: .dateTime.hour().minute())
                .font(.notchDigits(12, .semibold))
        }
    }
}

/// Builds the view for a wing widget, or nothing if it has no content right now.
struct WingWidgetView: View {
    let kind: WidgetKind
    let env: WidgetEnvironment

    var body: some View {
        switch kind {
        case .nowPlayingArt: ArtWing(media: env.media)
        case .visualizer: VisualizerWing(media: env.media, audio: env.audio)
        case .nowPlayingTitle: TitleWing(media: env.media)
        case .cpu, .gpu, .memory, .network, .battery, .temps: StatWing(kind: kind, stats: env.stats)
        case .clock: ClockWing()
        case .nextEvent: EventWing(calendar: env.calendar)
        case .timer: TimerWing(timer: env.timer)
        case .market: MarketWing(market: env.market)
        case .rotating: RotatingWing(env: env)
        case .agents: AgentWing(store: env.agents)
        case .none: EmptyView()
        }
    }
}

struct TitleWing: View {
    @ObservedObject var media: MediaService
    var body: some View {
        if let np = media.nowPlaying {
            MarqueeText(text: np.title, font: .notch(11, .semibold), height: 14).frame(width: 100)
        }
    }
}
