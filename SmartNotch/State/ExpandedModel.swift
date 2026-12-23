import SwiftUI

/// The workspace pages the expanded notch can show right now (unavailable widgets already
/// filtered out) and which one is selected. Shared by every display.
@MainActor
final class ExpandedModel: ObservableObject {
    @Published private(set) var pages: [WorkspacePage] = WidgetCatalog.visiblePages(DisplayConfig())
    @Published var selectedPageID: String = ""
    /// An alert's own card, shown instead of the selected page while set.
    @Published var card: NotchCard? {
        didSet { if case .weather = card {} else if weatherView != .summary { weatherView = .summary } }
    }
    /// What the weather card shows: what to do, the large radar, or the official text.
    /// What the introduction is pointing at, if it's running.
    @Published var introAim: IntroAim?
    enum WeatherView { case summary, radar, text }
    @Published var weatherView: WeatherView = .summary

    var currentPage: WorkspacePage? { pages.first { $0.id == selectedPageID } ?? pages.first }

    func setPages(_ new: [WorkspacePage]) {
        if new != pages { pages = new }
        if !pages.contains(where: { $0.id == selectedPageID }), let first = pages.first { selectedPageID = first.id }
    }

    func select(_ pageID: String) {
        if card != nil, pages.contains(where: { $0.id == pageID }) { card = nil }
        guard pageID != selectedPageID, pages.contains(where: { $0.id == pageID }) else { return }
        selectedPageID = pageID
    }

    /// Whether the introduction wants this page's button clicked.
    func aims(at page: WorkspacePage) -> Bool {
        introAim == .page(page.id) || introAim == .otherPages && page.id != currentPage?.id
    }

    /// Whether any visible page shows `widget`.
    func contains(_ widget: WidgetID) -> Bool { pages.contains { $0.contains(widget) } }

    /// Selects the first page showing `widget`; false if none does.
    @discardableResult
    func show(_ widget: WidgetID) -> Bool {
        if currentPage?.contains(widget) == true { return true }
        guard let page = pages.first(where: { $0.contains(widget) }) else { return false }
        selectedPageID = page.id
        return true
    }

    /// Selects the page showing `widget` at full width (a tile's own page); false if there is none.
    @discardableResult
    func openFull(_ widget: WidgetID) -> Bool {
        guard let page = pages.first(where: { $0.items.contains { $0.widget == widget && $0.size == .full } }) else { return false }
        select(page.id)
        return true
    }

    var currentHeight: PageHeight { card == .introAdd ? .regular : card != nil ? (weatherView == .radar ? .radar : .tall) : WidgetCatalog.height(currentPage) }
    var currentTakesKeyboard: Bool { card == nil && WidgetCatalog.takesKeyboard(currentPage) }
}
