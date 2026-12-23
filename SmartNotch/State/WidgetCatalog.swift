import Foundation

/// Static facts about one widget: what it's called, which tile sizes it can render at, which
/// feature switch gates it, and what live data it needs. Views live in `WidgetTileView`; this
/// file has no UI so the app's demand logic and the tests can use it directly.
/// How tall the expanded notch opens for a page. The panel is 290 pt, dock included.
enum PageHeight: CGFloat, Comparable {
    case regular = 196
    /// A list plus a reply box; also alert cards.
    case tall = 220
    /// The Stats page's list of metrics; five agents; the calendar's week above its tape.
    case extraTall = 240
    /// The storm radar.
    case radar = 432
    static func < (a: PageHeight, b: PageHeight) -> Bool { a.rawValue < b.rawValue }

    /// Height left for tiles under the camera band.
    var tiles: CGFloat { rawValue - 71 }
}

struct WidgetDescriptor: Identifiable {
    enum Category: String, CaseIterable, Identifiable {
        case media, system, productivity, communication, agents
        var id: String { rawValue }
        var title: String {
            switch self {
            case .media: return "Media"
            case .system: return "System"
            case .productivity: return "Productivity"
            case .communication: return "Communication"
            case .agents: return "AI Agents"
            }
        }
    }

    let id: WidgetID
    let title: String
    let symbol: String
    let category: Category
    let summary: String
    /// Sizes the widget can render at, smallest first.
    let sizes: [TileSize]
    /// The size it's added at when dropped without a choice.
    var defaultSize: TileSize
    /// The feature switch that must be on for the widget to show (nil = always available).
    var feature: WritableKeyPath<DisplayConfig.Extras, Bool>? = nil
    /// Needs the now-playing provider running.
    var usesMedia = false
    /// Needs market quotes polled.
    var usesMarket = false
    /// A page holding it at full width opens at least this tall.
    var height: PageHeight = .regular
    /// Takes the keyboard (a reply field); the panel may become key while its page is shown.
    var takesKeyboard = false

    func nearestSize(to size: TileSize) -> TileSize {
        sizes.min { abs($0.columns - size.columns) < abs($1.columns - size.columns) } ?? defaultSize
    }
}

enum WidgetCatalog {
    static let all: [WidgetDescriptor] = [
        // Media
        WidgetDescriptor(id: .nowPlaying, title: "Now Playing", symbol: "music.note", category: .media,
                         summary: "What's playing, on a record; lyrics at full width",
                         sizes: [.medium, .large, .full], defaultSize: .large, usesMedia: true, height: .tall),
        // System
        WidgetDescriptor(id: .stats, title: "Stats", symbol: "chart.xyaxis.line", category: .system,
                         summary: "How your Mac is doing, and every metric in detail", sizes: [.full], defaultSize: .full,
                         height: .extraTall),
        WidgetDescriptor(id: .cpu, title: "CPU", symbol: "cpu", category: .system,
                         summary: "Processor load with a live graph", sizes: [.small, .medium], defaultSize: .small),
        WidgetDescriptor(id: .gpu, title: "GPU", symbol: "display", category: .system,
                         summary: "Graphics load with a live graph", sizes: [.small, .medium], defaultSize: .small),
        WidgetDescriptor(id: .memory, title: "Memory", symbol: "memorychip", category: .system,
                         summary: "Memory in use and pressure", sizes: [.small, .medium], defaultSize: .small),
        WidgetDescriptor(id: .network, title: "Network", symbol: "arrow.up.arrow.down", category: .system,
                         summary: "Download and upload speed", sizes: [.small, .medium], defaultSize: .medium),
        WidgetDescriptor(id: .battery, title: "Battery", symbol: "battery.75percent", category: .system,
                         summary: "Charge and power state", sizes: [.small, .medium], defaultSize: .small),
        WidgetDescriptor(id: .temps, title: "Temperature", symbol: "thermometer.medium", category: .system,
                         summary: "The hottest sensor right now", sizes: [.small, .medium], defaultSize: .small),
        // Productivity
        WidgetDescriptor(id: .clock, title: "Clock", symbol: "clock", category: .productivity,
                         summary: "Time and date", sizes: [.small, .medium], defaultSize: .small),
        WidgetDescriptor(id: .calendar, title: "Calendar", symbol: "calendar", category: .productivity,
                         summary: "Your week, and what's next", sizes: [.medium, .large, .full], defaultSize: .medium,
                         feature: \.calendar, height: .extraTall),
        WidgetDescriptor(id: .timer, title: "Timer", symbol: "timer", category: .productivity,
                         summary: "Countdowns and Pomodoro", sizes: [.medium, .full], defaultSize: .medium,
                         feature: \.timer),
        WidgetDescriptor(id: .shelf, title: "Shelf", symbol: "tray.full", category: .productivity,
                         summary: "Files dropped on the notch", sizes: [.full], defaultSize: .full, feature: \.shelf),
        WidgetDescriptor(id: .market, title: "Market", symbol: "chart.line.uptrend.xyaxis", category: .productivity,
                         summary: "One ticker, price and change", sizes: [.medium], defaultSize: .medium,
                         feature: \.market, usesMarket: true),
        WidgetDescriptor(id: .mirror, title: "Mirror", symbol: "camera", category: .productivity,
                         summary: "A quick look through the camera", sizes: [.full], defaultSize: .full, feature: \.mirror),
        // Communication
        WidgetDescriptor(id: .messages, title: "Messages", symbol: "message.fill", category: .communication,
                         summary: "iMessage conversations and replies", sizes: [.full], defaultSize: .full,
                         feature: \.messages, height: .tall, takesKeyboard: true),
        WidgetDescriptor(id: .mail, title: "Gmail", symbol: "envelope.fill", category: .communication,
                         summary: "Unread inbox with archive, star and reply", sizes: [.full], defaultSize: .full,
                         feature: \.mail, height: .tall, takesKeyboard: true),
        // Agents
        WidgetDescriptor(id: .agents, title: "Agents", symbol: "sparkles", category: .agents,
                         summary: "AI coding agents' progress", sizes: [.medium, .large, .full], defaultSize: .large,
                         feature: \.agents, height: .extraTall),
    ]

    private static let index: [WidgetID: WidgetDescriptor] = Dictionary(uniqueKeysWithValues: all.map { ($0.id, $0) })

    static func descriptor(_ id: WidgetID) -> WidgetDescriptor? { index[id] }

    /// Known, and its feature (if any) is switched on.
    static func isAvailable(_ id: WidgetID, in extras: DisplayConfig.Extras) -> Bool {
        guard let d = index[id] else { return false }
        return d.feature.map { extras[keyPath: $0] } ?? true
    }

    /// The pages the notch shows: unavailable widgets removed, then empty pages dropped. Never empty.
    static func visiblePages(_ c: DisplayConfig) -> [WorkspacePage] {
        let pages = c.workspace.pages.compactMap { page -> WorkspacePage? in
            var p = page
            p.items = page.items.filter { isAvailable($0.widget, in: c.extras) }
            return p.items.isEmpty ? nil : p
        }
        if !pages.isEmpty { return pages }
        return [WorkspacePage(id: "fallback", title: "Now Playing", symbol: "music.note",
                              items: [WorkspaceItem(id: "fallback", widget: .nowPlaying, size: .full)])]
    }

    /// Union of a requirement over every widget the notch can show.
    static func anyVisible(_ c: DisplayConfig, _ need: (WidgetDescriptor) -> Bool) -> Bool {
        visiblePages(c).contains { $0.items.contains { descriptor($0.widget).map(need) ?? false } }
    }

    /// Compact tiles always fit a regular page; only a full-width one asks for more.
    static func height(_ widget: WidgetID, size: TileSize) -> PageHeight {
        size == .full ? descriptor(widget)?.height ?? .regular : .regular
    }

    static func height(_ page: WorkspacePage?) -> PageHeight {
        page?.items.map { height($0.widget, size: $0.size) }.max() ?? .regular
    }

    static func takesKeyboard(_ page: WorkspacePage?) -> Bool {
        page?.items.contains { descriptor($0.widget)?.takesKeyboard == true } ?? false
    }
}
