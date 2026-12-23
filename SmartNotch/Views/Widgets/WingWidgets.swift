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
    /// Brings the first workspace page showing this widget forward.
    var showWidget: (WidgetID) -> Void = { _ in }
    /// Opens a tile's full-width page, if there is one (Stats on the given metric).
    var openFull: (WidgetID, StatsItem?) -> Void = { _, _ in }
    /// nil while Messages / Gmail are switched off.
    var messages: MessagesService? = nil
    var mail: MailService? = nil
    /// A text field in the notch gained (true) or lost keyboard focus: holds the notch open.
    var setComposing: (Bool) -> Void = { _ in }
    var openSettingsPage: (SettingsPage) -> Void = { _ in }
    /// nil while weather is switched off.
    var weather: WeatherService? = nil
    /// Battery next to the clock in the expanded header.
    var headerBattery = false
    /// Long-press on a tile: open edit mode.
    var enterEditMode: () -> Void = {}
    /// The introduction, for its card. nil in previews.
    var intro: IntroController? = nil
}

/// One metric pinned into a wing: its picture and its value. CPU, GPU and memory say their name, as
/// their pictures alone are easy to mix up.
struct StatWing: View {
    let kind: WidgetKind
    @ObservedObject var stats: StatsService
    var side: WingSide = .left

    var body: some View {
        let s = stats.snapshot
        switch kind {
        case .cpu:
            let tone = s.cpu.map { StatTone.load($0.total) } ?? .white
            InstrumentRow(side: side, value: s.cpu.map { StatFormat.percent($0.total) } ?? "—", tone: tone, label: "CPU") {
                CorePillars(cores: WingLogic.pillars(s.cpu?.cores ?? []), tint: tone == .white ? TileInk.cpu : tone).frame(width: 26, height: 19)
            }
        case .gpu:
            let tone = s.gpu.map { StatTone.load($0.utilization) } ?? .white
            InstrumentRow(side: side, value: s.gpu.map { StatFormat.percent($0.utilization) } ?? "—", tone: tone, label: "GPU") {
                Gem(fraction: (s.gpu?.utilization ?? 0) / 100, tint: tone == .white ? nil : tone, triangles: Gem.coarse).frame(width: 21, height: 20)
            }
        case .memory:
            let tone = s.memory.flatMap { $0.pressure == .normal ? nil : StatTone.memoryPressure($0.pressure) }
            InstrumentRow(side: side, value: s.memory.map { StatFormat.percent($0.usedFraction * 100) } ?? "—", tone: tone ?? .white, label: "Mem") {
                MemoryBlocks(blocks: s.memory.map { TileLogic.memoryBlocks($0) } ?? Array(repeating: .free, count: 16), tint: tone, gap: 1.2)
                    .frame(width: 20, height: 20)
            }
        case .network:
            InstrumentRow(side: side, value: s.network.map { Self.short($0.downBps) } ?? "—") {
                TrafficRain(down: TileLogic.trafficLevel(s.network?.downBps ?? 0), up: TileLogic.trafficLevel(s.network?.upBps ?? 0)).frame(width: 24, height: 20)
            }
        case .battery:
            let tone = s.battery.map(StatTone.battery) ?? .white
            InstrumentRow(side: side, value: s.battery.map { StatFormat.percent($0.percent) } ?? "—", tone: tone == StatTone.good ? .white : tone) {
                ChargeGlyph(level: (s.battery?.percent ?? 0) / 100, tint: tone, charging: s.battery?.isCharging == true)
            }
        case .temps:
            let t = s.sensors?.headline, tone = t.map(StatTone.temperature) ?? .white
            InstrumentRow(side: side, value: t.map { "\(Int($0.rounded()))°" } ?? "—", tone: tone) {
                HeatWaves(level: t.map { Ease.ramp($0, 30, 80) } ?? 0, tint: tone == .white ? nil : tone).frame(width: 21, height: 20)
            }
        default:
            EmptyView()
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
    var side: WingSide = .left
    var body: some View {
        TimelineView(.everyMinute) { ctx in
            // The sky says whether it's AM or PM.
            InstrumentRow(side: side, value: TileLogic.withoutPeriod(ctx.date.formatted(.dateTime.hour().minute()))) {
                SkyPorthole(date: ctx.date).frame(width: 21, height: 21)
            }
        }
    }
}

/// Builds the view for a wing widget, or nothing if it has no content right now.
struct WingWidgetView: View {
    let kind: WidgetKind
    let env: WidgetEnvironment
    var side: WingSide = .left
    /// Only for `.rotating`: where its cycle starts.
    var rotationOffset = 0

    var body: some View {
        switch kind {
        case .nowPlayingArt: ArtWing(media: env.media, side: side)
        case .visualizer: VisualizerWing(media: env.media, audio: env.audio)
        case .nowPlayingTitle: TitleWing(media: env.media, side: side)
        case .cpu, .gpu, .memory, .network, .battery, .temps: StatWing(kind: kind, stats: env.stats, side: side)
        case .clock: ClockWing(side: side)
        case .nextEvent: EventWing(calendar: env.calendar, side: side)
        case .timer: TimerWing(timer: env.timer, side: side)
        case .market: MarketWing(market: env.market, side: side)
        case .rotating: RotatingWing(env: env, side: side, offset: rotationOffset, showsPips: true)
        case .agents: AgentWing(store: env.agents, side: side)
        case .none: EmptyView()
        }
    }
}

struct TitleWing: View {
    @ObservedObject var media: MediaService
    var side: WingSide = .left
    var body: some View {
        if let np = media.nowPlaying {
            TrackLines(track: np, side: side, dimmed: !np.isPlaying).padding(side == .left ? .trailing : .leading, TitleRoom.gap / 2)
        }
    }
}
