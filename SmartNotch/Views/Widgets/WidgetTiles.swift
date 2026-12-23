import SwiftUI

// Rendering for workspace tiles. `PageGrid` lays a page out on the column grid; `WidgetTileView`
// picks the view for one widget at one size. The tiles themselves are in `Tiles/`. Adding a widget = a descriptor in `WidgetCatalog`
// plus a case here (docs/internal/WIDGETS.md).

/// Column geometry shared by the notch and the editor, so a tile is the same size in both.
struct TileGrid {
    static let gap: CGFloat = 8
    let width: CGFloat
    var columnWidth: CGFloat { (width - CGFloat(Workspace.columns - 1) * Self.gap) / CGFloat(Workspace.columns) }
    func width(of size: TileSize) -> CGFloat {
        CGFloat(size.columns) * columnWidth + CGFloat(size.columns - 1) * Self.gap
    }
}

/// One page: its tiles side by side, left to right, on the column grid.
struct PageGrid: View {
    let page: WorkspacePage
    let env: WidgetEnvironment
    let width: CGFloat
    /// The introduction is pointing at the first tile.
    var aimed = false

    var body: some View {
        let grid = TileGrid(width: width)
        HStack(spacing: TileGrid.gap) {
            ForEach(page.items) { item in
                WidgetTileView(item: item, env: env)
                    .frame(width: grid.width(of: item.size))
                    .frame(maxHeight: .infinity)
                    .aimed(aimed && item.id == page.items.first?.id, RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .modifier(HoldToEdit(action: env.enterEditMode))
            }
            if page.freeColumns > 0 { Spacer(minLength: 0) }
        }
        .frame(width: width, alignment: .leading)
    }
}

struct WidgetTileView: View {
    let item: WorkspaceItem
    let env: WidgetEnvironment

    var body: some View {
        if item.size == .full {
            panel
        } else {
            tile.background(TileBackground())
        }
    }

    /// Full-width panels: the former tabs, unchanged.
    @ViewBuilder private var panel: some View {
        switch item.widget {
        case .nowPlaying: NowPlayingExpandedView(media: env.media, lyrics: env.lyrics, artScale: env.albumArtScale)
        case .stats: StatsTab(stats: env.stats)
        case .agents: AgentsTabView(store: env.agents)
        case .shelf: if let shelf = env.shelf { ShelfTabView(shelf: shelf) }
        case .calendar: CalendarTabView(calendar: env.calendar)
        case .timer: TimerTabView(timer: env.timer, calendar: env.calendar)
        case .mirror: MirrorTabView(camera: env.camera)
        case .messages: if let m = env.messages { MessagesTabView(messages: m, setComposing: env.setComposing) }
        case .mail:
            if let m = env.mail { MailTabView(mail: m, setComposing: env.setComposing, openSettings: { env.openSettingsPage(.communication) }) }
        default: tile.background(TileBackground())
        }
    }

    @ViewBuilder private var tile: some View {
        switch item.widget {
        case .nowPlaying: RecordTile(media: env.media, wide: item.size >= .large) { env.openFull(.nowPlaying, nil) }
        case .cpu: stat(.cpu) { CPUTile(stats: env.stats, wide: wide) }
        case .gpu: stat(.gpu) { GPUTile(stats: env.stats, wide: wide) }
        case .memory: stat(.memory) { MemoryTile(stats: env.stats, wide: wide) }
        case .network: stat(.network) { NetworkTile(stats: env.stats, wide: wide) }
        case .battery: stat(.battery) { BatteryTile(stats: env.stats, wide: wide) }
        case .temps: stat(.heat) { HeatTile(stats: env.stats, wide: wide) }
        case .clock: SkyClockTile(wide: wide)
        case .calendar: AgendaTile(calendar: env.calendar, wide: item.size >= .large).modifier(OpensPage(title: "Calendar") { env.openFull(.calendar, nil) })
        case .timer: TapeTimerTile(timer: env.timer)
        case .market: PriceTile(market: env.market)
        case .agents: AgentLanesTile(store: env.agents).modifier(OpensPage(title: "Agents") { env.openFull(.agents, nil) })
        default: UnknownTile(widget: item.widget)
        }
    }

    private var wide: Bool { item.size >= .medium }

    /// A metric's tile: clicking it opens Stats on that metric.
    private func stat<V: View>(_ metric: StatsItem, @ViewBuilder _ content: () -> V) -> some View {
        content().modifier(OpensPage(title: metric.title) { env.openFull(.stats, metric) })
    }
}

/// Click a tile to open its page. The tile brightens under the pointer to say so.
struct OpensPage: ViewModifier {
    let title: String
    let action: () -> Void
    @State private var hovering = false

    func body(content: Content) -> some View {
        content
            .background(RoundedRectangle(cornerRadius: TileBackground.radius, style: .continuous).fill(.white.opacity(hovering ? 0.05 : 0)))
            .contentShape(RoundedRectangle(cornerRadius: TileBackground.radius, style: .continuous))
            .onTapGesture(perform: action)
            .onHover { hovering = $0 }
            .animation(.easeOut(duration: 0.15), value: hovering)
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isButton)
            .accessibilityAction(named: "Open \(title)", action)
    }
}

struct TileBackground: View {
    static let radius: CGFloat = 16
    var body: some View {
        RoundedRectangle(cornerRadius: Self.radius, style: .continuous).fill(.white.opacity(0.07))
            .overlay(RoundedRectangle(cornerRadius: Self.radius, style: .continuous).strokeBorder(.white.opacity(0.05), lineWidth: 1))
    }
}

/// A widget this build doesn't know (written by a newer version): kept in the file, shown as a stub.
struct UnknownTile: View {
    let widget: WidgetID
    var body: some View {
        VStack(spacing: 4) {
            Image(systemName: "questionmark.square.dashed").font(.system(size: 16))
            Text(widget.rawValue).font(.notch(9, .semibold)).lineLimit(1)
        }
        .foregroundStyle(.white.opacity(0.4))
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// Press and hold a tile (like a Home Screen app) to open edit mode. The tile sinks a little while
/// held; quick clicks still reach the buttons inside it.
struct HoldToEdit: ViewModifier {
    let action: () -> Void
    @GestureState private var pressing = false

    func body(content: Content) -> some View {
        content
            .scaleEffect(pressing ? 0.96 : 1)
            .animation(.easeOut(duration: 0.4), value: pressing)
            .simultaneousGesture(
                LongPressGesture(minimumDuration: 0.55, maximumDistance: 8)
                    .updating($pressing) { v, state, _ in state = v }
                    .onEnded { _ in action() }
            )
    }
}
