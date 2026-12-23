import Foundation

// The expanded notch is a *workspace*: an ordered list of pages, each a single row of widget
// tiles on a fixed column grid. Wings and the hover peek are separate slots (see `Slots`).
//
// Everything here is plain data with pure editing operations, so the editor, the notch and the
// tests all go through the same rules. See docs/internal/WIDGETS.md.

/// Identity of a widget in the catalog. An open set of strings rather than an enum, so a config
/// written by a newer build (with widgets this build doesn't know) still loads: unknown widgets
/// are kept in the file and simply not shown.
struct WidgetID: RawRepresentable, Codable, Hashable, Identifiable, ExpressibleByStringLiteral, CustomStringConvertible {
    let rawValue: String
    init(rawValue: String) { self.rawValue = rawValue }
    init(_ raw: String) { rawValue = raw }
    init(stringLiteral value: String) { rawValue = value }
    init(from decoder: Decoder) throws { rawValue = try decoder.singleValueContainer().decode(String.self) }
    func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        try c.encode(rawValue)
    }
    var id: String { rawValue }
    var description: String { rawValue }
}

extension WidgetID {
    // Panels: the former expanded tabs. Raw values match the old tab names (config migration).
    static let nowPlaying: WidgetID = "nowPlaying"
    static let stats: WidgetID = "stats"
    static let agents: WidgetID = "agents"
    static let messages: WidgetID = "messages"
    static let mail: WidgetID = "mail"
    static let shelf: WidgetID = "shelf"
    static let calendar: WidgetID = "calendar"
    static let timer: WidgetID = "timer"
    static let mirror: WidgetID = "mirror"
    // Compact system and info tiles.
    static let cpu: WidgetID = "cpu"
    static let gpu: WidgetID = "gpu"
    static let memory: WidgetID = "memory"
    static let network: WidgetID = "network"
    static let battery: WidgetID = "battery"
    static let temps: WidgetID = "temps"
    static let clock: WidgetID = "clock"
    static let market: WidgetID = "market"
}

/// How many grid columns a tile spans. A page is one row of `Workspace.columns` columns.
enum TileSize: String, Codable, CaseIterable, Identifiable, Comparable {
    case small, medium, large, full

    var id: String { rawValue }
    var columns: Int {
        switch self {
        case .small: return 1
        case .medium: return 2
        case .large: return 3
        case .full: return Workspace.columns
        }
    }
    var title: String {
        switch self {
        case .small: return "Small"
        case .medium: return "Medium"
        case .large: return "Large"
        case .full: return "Full width"
        }
    }
    static func < (a: TileSize, b: TileSize) -> Bool { a.columns < b.columns }
}

struct WorkspaceItem: Codable, Equatable, Hashable, Identifiable {
    var id: String
    var widget: WidgetID
    var size: TileSize
}

struct WorkspacePage: Codable, Equatable, Identifiable {
    var id: String
    var title: String
    var symbol: String
    var items: [WorkspaceItem]

    var usedColumns: Int { items.reduce(0) { $0 + $1.size.columns } }
    var freeColumns: Int { Workspace.columns - usedColumns }
    func contains(_ widget: WidgetID) -> Bool { items.contains { $0.widget == widget } }
}

struct Workspace: Codable, Equatable {
    /// Grid columns per page. Tile sizes are 1, 2, 3 or all 8 columns. (It was 6 before the
    /// notch got wider; pages saved then still fit, with two columns to spare.)
    static let columns = 8

    var pages: [WorkspacePage]

    init(pages: [WorkspacePage]) { self.pages = pages }

    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        pages = try c.value(.pages, Workspace.default.pages)
        self = normalized()
    }

    // MARK: Defaults

    /// A Home page of compact tiles, then one page per panel (the old tab order). Pages whose
    /// widgets belong to switched-off features are hidden in the notch, so listing them is safe.
    static let `default` = Workspace(pages: [
        WorkspacePage(id: "home", title: "Home", symbol: "square.grid.2x2.fill", items: [
            WorkspaceItem(id: "home-media", widget: .nowPlaying, size: .large),
            WorkspaceItem(id: "home-cpu", widget: .cpu, size: .small),
            WorkspaceItem(id: "home-memory", widget: .memory, size: .small),
            WorkspaceItem(id: "home-network", widget: .network, size: .small),
            WorkspaceItem(id: "home-gpu", widget: .gpu, size: .small),
            WorkspaceItem(id: "home-clock", widget: .clock, size: .small),
        ]),
    ] + legacyPages(["nowPlaying", "stats", "agents", "messages", "mail", "shelf", "calendar", "timer", "mirror"]))

    /// One full-width page per former tab, keeping its order. Used by config migration (v3 → v4).
    static func legacyPages(_ tabs: [String]) -> [WorkspacePage] {
        var seen = Set<String>()
        return tabs.compactMap { raw in
            guard seen.insert(raw).inserted else { return nil }
            let id = WidgetID(raw)
            let d = WidgetCatalog.descriptor(id)
            return WorkspacePage(id: raw, title: d?.title ?? raw, symbol: d?.symbol ?? "square",
                                 items: [WorkspaceItem(id: raw, widget: id, size: .full)])
        }
    }

    // MARK: Queries

    func page(_ id: String) -> WorkspacePage? { pages.first { $0.id == id } }
    func contains(_ widget: WidgetID) -> Bool { pages.contains { $0.contains(widget) } }
    var allItems: [WorkspaceItem] { pages.flatMap(\.items) }

    func location(of itemID: String) -> (page: Int, item: Int)? {
        for (p, page) in pages.enumerated() {
            if let i = page.items.firstIndex(where: { $0.id == itemID }) { return (p, i) }
        }
        return nil
    }

    /// Whether `widget` at `size` fits on the page. `replacing` is an item already on the page whose
    /// space may be reused (a move within the page, or a resize).
    func canPlace(_ widget: WidgetID, size: TileSize, on pageID: String, replacing itemID: String? = nil) -> Bool {
        guard let page = page(pageID) else { return false }
        let others = page.items.filter { $0.id != itemID }
        if others.contains(where: { $0.widget == widget }) { return false }   // once per page
        return others.reduce(0) { $0 + $1.size.columns } + size.columns <= Self.columns
    }

    // MARK: Editing (every operation leaves the workspace valid; a refused edit changes nothing)

    /// Adds a widget to a page; returns the new item's id, or nil if it doesn't fit.
    @discardableResult
    mutating func add(_ widget: WidgetID, size: TileSize, to pageID: String, at index: Int? = nil) -> String? {
        guard canPlace(widget, size: size, on: pageID), let p = pages.firstIndex(where: { $0.id == pageID }) else { return nil }
        let item = WorkspaceItem(id: Self.freshID(widget.rawValue, taken: Set(allItems.map(\.id))), widget: widget, size: size)
        let i = min(max(0, index ?? pages[p].items.count), pages[p].items.count)
        pages[p].items.insert(item, at: i)
        return item.id
    }

    mutating func remove(item itemID: String) {
        guard let (p, i) = location(of: itemID) else { return }
        pages[p].items.remove(at: i)
    }

    /// Moves an item within its page or to another page (if it fits there).
    @discardableResult
    mutating func move(item itemID: String, to pageID: String, at index: Int) -> Bool {
        guard let (p, i) = location(of: itemID), let dest = pages.firstIndex(where: { $0.id == pageID }) else { return false }
        let item = pages[p].items[i]
        let samePage = p == dest
        guard canPlace(item.widget, size: item.size, on: pageID, replacing: samePage ? itemID : nil) else { return false }
        pages[p].items.remove(at: i)
        var to = index
        if samePage, i < index { to -= 1 }
        pages[dest].items.insert(item, at: min(max(0, to), pages[dest].items.count))
        return true
    }

    @discardableResult
    mutating func resize(item itemID: String, to size: TileSize) -> Bool {
        guard let (p, i) = location(of: itemID) else { return false }
        let item = pages[p].items[i]
        guard WidgetCatalog.descriptor(item.widget)?.sizes.contains(size) ?? true,
              canPlace(item.widget, size: size, on: pages[p].id, replacing: itemID) else { return false }
        pages[p].items[i].size = size
        return true
    }

    @discardableResult
    mutating func addPage(title: String = "New Page", symbol: String = "square.grid.2x2", at index: Int? = nil) -> String {
        let page = WorkspacePage(id: Self.freshID("page", taken: Set(pages.map(\.id))), title: title, symbol: symbol, items: [])
        pages.insert(page, at: min(max(0, index ?? pages.count), pages.count))
        return page.id
    }

    /// Removes a page. The last page can't be removed (the workspace always has one).
    mutating func removePage(_ pageID: String) {
        guard pages.count > 1 else { return }
        pages.removeAll { $0.id == pageID }
    }

    mutating func movePage(_ pageID: String, to index: Int) {
        guard let from = pages.firstIndex(where: { $0.id == pageID }) else { return }
        let page = pages.remove(at: from)
        let to = from < index ? index - 1 : index
        pages.insert(page, at: min(max(0, to), pages.count))
    }

    mutating func updatePage(_ pageID: String, title: String? = nil, symbol: String? = nil) {
        guard let p = pages.firstIndex(where: { $0.id == pageID }) else { return }
        if let title { pages[p].title = String(title.prefix(24)) }
        if let symbol { pages[p].symbol = symbol }
    }

    // MARK: Validity

    /// Repairs anything a hand-edited file could get wrong: duplicate ids, duplicate widgets on a
    /// page, unsupported sizes, rows wider than the grid (the overflow moves to a new page after it).
    func normalized() -> Workspace {
        // Page ids and item ids are separate namespaces (a migrated page and its panel share a name).
        var ids = Set<String>(), itemIDs = Set<String>()
        var out: [WorkspacePage] = []
        for var page in pages {
            if page.id.isEmpty || !ids.insert(page.id).inserted { page.id = Self.freshID("page", taken: ids); ids.insert(page.id) }
            var row: [WorkspaceItem] = [], overflow: [WorkspaceItem] = []
            var used = 0
            var widgets = Set<WidgetID>()
            for var item in page.items {
                if item.id.isEmpty || !itemIDs.insert(item.id).inserted {
                    item.id = Self.freshID(item.widget.rawValue, taken: itemIDs); itemIDs.insert(item.id)
                }
                if let d = WidgetCatalog.descriptor(item.widget), !d.sizes.contains(item.size) { item.size = d.nearestSize(to: item.size) }
                guard widgets.insert(item.widget).inserted else { continue }
                if used + item.size.columns <= Self.columns { row.append(item); used += item.size.columns } else { overflow.append(item) }
            }
            page.items = row
            out.append(page)
            // Every tile is at most one row wide, so each pass places at least one item.
            var spill = overflow
            while !spill.isEmpty {
                var extra = WorkspacePage(id: Self.freshID("page", taken: ids), title: page.title, symbol: page.symbol, items: [])
                ids.insert(extra.id)
                var rest: [WorkspaceItem] = []
                for item in spill {
                    if extra.freeColumns >= item.size.columns { extra.items.append(item) } else { rest.append(item) }
                }
                out.append(extra)
                spill = rest
            }
        }
        if out.isEmpty { return Workspace.default }
        return Workspace(pages: out)
    }

    private static func freshID(_ prefix: String, taken: Set<String>) -> String {
        var n = 1
        while taken.contains("\(prefix)-\(n)") { n += 1 }
        return "\(prefix)-\(n)"
    }
}

// MARK: - Edit mode helpers (pure; used by the full-screen editor and tested)

extension Workspace {
    /// Where a tile dragged to `x` lands among the *other* tiles of a row: how many of their centres
    /// are left of it.
    static func slot(forX x: CGFloat, otherMidXs: [CGFloat]) -> Int {
        otherMidXs.filter { $0 < x }.count
    }

    /// The `move(item:to:at:)` index that puts `itemID` at `slot` among the other tiles of `pageID`.
    func moveIndex(for itemID: String, toSlot slot: Int, on pageID: String) -> Int {
        guard let (p, i) = location(of: itemID), pages[p].id == pageID else { return slot }
        return slot >= i ? slot + 1 : slot   // `move` subtracts one when moving right within a page
    }

    /// Where a widget would be added: the preferred page first, then the others in order, at its
    /// default size or the largest smaller size that fits. Nil when no page has room.
    func placement(for widget: WidgetID, preferring pageID: String?, size: TileSize? = nil) -> (page: String, size: TileSize)? {
        guard let d = WidgetCatalog.descriptor(widget) else { return nil }
        let wanted = size ?? d.defaultSize
        let sizes = [wanted] + d.sizes.filter { $0 < wanted }.reversed()
        let order = (pageID.flatMap { page($0) }.map { [$0] } ?? []) + pages.filter { $0.id != pageID }
        for p in order {
            for s in sizes where canPlace(widget, size: s, on: p.id) { return (p.id, s) }
        }
        return nil
    }

    /// Adds a widget wherever it fits (see `placement`), or on a new page after the preferred one
    /// when nothing has room. Returns the new item and the page it went to.
    @discardableResult
    mutating func addAnywhere(_ widget: WidgetID, preferring pageID: String?, size: TileSize? = nil) -> (item: String, page: String)? {
        guard let d = WidgetCatalog.descriptor(widget) else { return nil }
        if let spot = placement(for: widget, preferring: pageID, size: size),
           let id = add(widget, size: spot.size, to: spot.page) {
            return (id, spot.page)
        }
        let after = pageID.flatMap { id in pages.firstIndex { $0.id == id } }.map { $0 + 1 }
        let page = addPage(title: d.title, symbol: d.symbol, at: after)
        guard let id = add(widget, size: size ?? d.defaultSize, to: page) else { removePage(page); return nil }
        return (id, page)
    }
}
