import XCTest
@testable import SmartNotch

/// Ids of the pages the notch shows for a config (pages migrated from tabs keep the tab's name).
func visiblePageIDs(_ c: DisplayConfig) -> [String] { WidgetCatalog.visiblePages(c).map(\.id) }

final class WorkspaceEditingTests: XCTestCase {
    private func empty() -> (Workspace, String) {
        var w = Workspace(pages: [WorkspacePage(id: "p", title: "P", symbol: "star", items: [])])
        let q = w.addPage(title: "Q")
        return (w, q)
    }

    func testAddRespectsTheColumnBudget() {
        var (w, _) = empty()
        XCTAssertNotNil(w.add(.nowPlaying, size: .large, to: "p"))
        XCTAssertNotNil(w.add(.cpu, size: .small, to: "p"))
        XCTAssertNotNil(w.add(.memory, size: .medium, to: "p"))
        XCTAssertNotNil(w.add(.gpu, size: .small, to: "p"))
        XCTAssertNotNil(w.add(.network, size: .small, to: "p"))
        XCTAssertEqual(w.page("p")?.usedColumns, 8)
        XCTAssertNil(w.add(.clock, size: .small, to: "p"), "a full row takes nothing more")
        XCTAssertEqual(w.page("p")?.items.count, 5, "a refused edit changes nothing")
    }

    func testAWidgetAppearsOncePerPage() {
        var (w, q) = empty()
        XCTAssertNotNil(w.add(.cpu, size: .small, to: "p"))
        XCTAssertNil(w.add(.cpu, size: .small, to: "p"))
        XCTAssertNotNil(w.add(.cpu, size: .small, to: q), "but may sit on another page")
    }

    func testInsertAtIndexAndReorder() {
        var (w, _) = empty()
        let a = w.add(.cpu, size: .small, to: "p")!
        let b = w.add(.memory, size: .small, to: "p")!
        let c = w.add(.clock, size: .small, to: "p", at: 0)!
        XCTAssertEqual(w.page("p")?.items.map(\.id), [c, a, b])
        XCTAssertTrue(w.move(item: c, to: "p", at: 3))
        XCTAssertEqual(w.page("p")?.items.map(\.id), [a, b, c], "moving right accounts for the removed slot")
        XCTAssertTrue(w.move(item: b, to: "p", at: 0))
        XCTAssertEqual(w.page("p")?.items.map(\.id), [b, a, c])
    }

    func testMoveAcrossPagesOnlyWhenItFits() {
        var (w, q) = empty()
        let player = w.add(.nowPlaying, size: .large, to: "p")!
        w.add(.stats, size: .full, to: q)
        XCTAssertFalse(w.move(item: player, to: q, at: 0), "the other page is full")
        XCTAssertEqual(w.location(of: player)?.page, 0)
        w.remove(item: w.page(q)!.items[0].id)
        XCTAssertTrue(w.move(item: player, to: q, at: 0))
        XCTAssertEqual(w.page(q)?.items.map(\.id), [player])
        XCTAssertEqual(w.page("p")?.items.count, 0)
    }

    func testResizeChecksSupportedSizesAndRoom() {
        var (w, _) = empty()
        let cpu = w.add(.cpu, size: .small, to: "p")!
        XCTAssertFalse(w.resize(item: cpu, to: .full), "CPU has no full-width form")
        XCTAssertTrue(w.resize(item: cpu, to: .medium))
        w.add(.nowPlaying, size: .large, to: "p")
        XCTAssertEqual(w.page("p")?.usedColumns, 5)
        let clock = w.add(.clock, size: .small, to: "p")!
        w.add(.gpu, size: .small, to: "p")
        w.add(.network, size: .small, to: "p")
        XCTAssertFalse(w.resize(item: clock, to: .medium), "no room left")
        XCTAssertEqual(w.page("p")?.usedColumns, 8)
    }

    func testPagesCanBeAddedMovedAndRemovedButNeverAllOfThem() {
        var (w, q) = empty()
        let r = w.addPage(title: "R", at: 0)
        XCTAssertEqual(w.pages.map(\.id), [r, "p", q])
        w.movePage(r, to: 3)
        XCTAssertEqual(w.pages.map(\.id), ["p", q, r])
        w.removePage("p"); w.removePage(q); w.removePage(r)
        XCTAssertEqual(w.pages.count, 1, "the last page stays")
        w.updatePage(w.pages[0].id, title: String(repeating: "x", count: 100))
        XCTAssertEqual(w.pages[0].title.count, 24)
    }

    func testIDsStayUnique() {
        var (w, q) = empty()
        let ids = [w.add(.cpu, size: .small, to: "p"), w.add(.cpu, size: .small, to: q), w.add(.gpu, size: .small, to: "p")].compactMap { $0 }
        XCTAssertEqual(Set(ids).count, 3)
        XCTAssertEqual(Set(w.pages.map(\.id)).count, w.pages.count)
    }

    func testNormalizationRepairsHandEditedFiles() throws {
        // Duplicate ids, a duplicate widget, an unsupported size and an overfull row.
        let json = #"""
        {"pages":[{"id":"a","title":"A","symbol":"star","items":[
          {"id":"x","widget":"nowPlaying","size":"large"},
          {"id":"x","widget":"cpu","size":"full"},
          {"id":"y","widget":"cpu","size":"small"},
          {"id":"z","widget":"stats","size":"full"},
          {"id":"u","widget":"fromTheFuture","size":"small"}]},
          {"id":"a","title":"Dup","symbol":"star","items":[]}]}
        """#
        let w = try JSONDecoder().decode(Workspace.self, from: Data(json.utf8))
        XCTAssertEqual(Set(w.pages.map(\.id)).count, w.pages.count, "page ids are unique")
        XCTAssertEqual(Set(w.allItems.map(\.id)).count, w.allItems.count, "item ids are unique")
        for page in w.pages { XCTAssertLessThanOrEqual(page.usedColumns, Workspace.columns) }
        XCTAssertEqual(w.pages[0].items.filter { $0.widget == .cpu }.count, 1, "one CPU per page")
        XCTAssertEqual(w.allItems.first { $0.widget == .cpu }?.size, .medium, "full isn't a CPU size: nearest supported")
        XCTAssertTrue(w.contains(.stats), "the overflowing panel moved to a page of its own, not dropped")
        XCTAssertTrue(w.contains("fromTheFuture"), "unknown widgets are kept for newer builds")
    }
}

final class WidgetCatalogTests: XCTestCase {
    func testEveryDescriptorIsConsistent() {
        XCTAssertEqual(Set(WidgetCatalog.all.map(\.id)).count, WidgetCatalog.all.count, "ids are unique")
        for d in WidgetCatalog.all {
            XCTAssertFalse(d.sizes.isEmpty, "\(d.id) has a size")
            XCTAssertTrue(d.sizes.contains(d.defaultSize), "\(d.id) default size is supported")
            XCTAssertEqual(d.sizes, d.sizes.sorted(), "\(d.id) sizes are listed smallest first")
        }
    }

    func testDefaultWorkspaceIsValid() {
        let w = Workspace.default
        XCTAssertEqual(w, w.normalized())
        for item in w.allItems { XCTAssertNotNil(WidgetCatalog.descriptor(item.widget), "\(item.widget) is in the catalog") }
    }

    func testUnavailableWidgetsAndEmptyPagesAreHidden() {
        var c = DisplayConfig()
        c.workspace = Workspace(pages: [
            WorkspacePage(id: "mix", title: "Mix", symbol: "star", items: [
                WorkspaceItem(id: "1", widget: .market, size: .medium), WorkspaceItem(id: "2", widget: .cpu, size: .small)]),
            WorkspacePage(id: "msg", title: "Messages", symbol: "message", items: [WorkspaceItem(id: "3", widget: .messages, size: .full)]),
            WorkspacePage(id: "empty", title: "Empty", symbol: "star", items: []),
        ])
        c.extras.market = false; c.extras.messages = false
        let pages = WidgetCatalog.visiblePages(c)
        XCTAssertEqual(pages.map(\.id), ["mix"])
        XCTAssertEqual(pages[0].items.map(\.widget), [.cpu])
        c.extras.messages = true
        XCTAssertEqual(WidgetCatalog.height(WidgetCatalog.visiblePages(c).last), .tall)
    }

    @MainActor func testDemandFollowsTheWorkspace() {
        var c = DisplayConfig()
        c.extras.market = true
        c.workspace = Workspace(pages: Workspace.legacyPages(["stats"]))
        XCTAssertFalse(WidgetCatalog.anyVisible(c, \.usesMarket))
        c.workspace.add(.market, size: .medium, to: c.workspace.addPage())
        XCTAssertTrue(WidgetCatalog.anyVisible(c, \.usesMarket))
        XCTAssertTrue(AppContext.marketNeeded(c, WingPlanner.plan(config: c, state: RuntimeState())))
        c.extras.market = false
        XCTAssertFalse(WidgetCatalog.anyVisible(c, \.usesMarket), "off features demand nothing")
    }

    func testVersionThreeTabsBecomePagesInOrder() throws {
        let v3 = #"{"version":3,"slots":{"leftWing":"cpu","expandedTabs":["stats","nowPlaying","shelf"]}}"#
        let c = try ConfigMigrator.decode(Data(v3.utf8))
        XCTAssertEqual(c.slots.leftWing, .cpu)
        XCTAssertEqual(c.workspace.pages.map(\.id), ["stats", "nowPlaying", "shelf"])
        XCTAssertEqual(c.workspace.pages.map(\.title), ["Stats", "Now Playing", "Shelf"])
        XCTAssertTrue(c.workspace.allItems.allSatisfy { $0.size == .full })
        let reencoded = String(data: try ConfigMigrator.encode(c), encoding: .utf8)!
        XCTAssertFalse(reencoded.contains("expandedTabs"), "the old key is gone after migration")
    }

    func testFreshConfigGetsAHomePage() {
        XCTAssertEqual(DisplayConfig().workspace.pages.first?.id, "home")
    }
}

@MainActor
final class ExpandedModelTests: XCTestCase {
    func testShowSelectsThePageWithTheWidget() {
        let m = ExpandedModel()
        m.setPages(Workspace.legacyPages(["nowPlaying", "shelf", "mail"]))
        XCTAssertEqual(m.currentPage?.id, "nowPlaying")
        XCTAssertTrue(m.show(.mail))
        XCTAssertEqual(m.selectedPageID, "mail")
        XCTAssertEqual(m.currentHeight, .tall)
        XCTAssertTrue(m.currentTakesKeyboard)
        XCTAssertFalse(m.show(.stats), "no page shows Stats")
        XCTAssertEqual(m.selectedPageID, "mail")
        m.setPages(Workspace.legacyPages(["nowPlaying"]))
        XCTAssertEqual(m.selectedPageID, "nowPlaying", "a vanished selection falls back to the first page")
    }
}

final class EditModeLogicTests: XCTestCase {
    func testSlotCountsCentresLeftOfThePointer() {
        XCTAssertEqual(Workspace.slot(forX: 10, otherMidXs: [50, 150, 250]), 0)
        XCTAssertEqual(Workspace.slot(forX: 200, otherMidXs: [50, 150, 250]), 2)
        XCTAssertEqual(Workspace.slot(forX: 900, otherMidXs: [50, 150, 250]), 3)
    }

    func testMoveIndexLandsTheTileInTheSlot() {
        var w = Workspace.default
        let ids = w.page("home")!.items.map(\.id)   // media, cpu, memory, network, gpu, clock
        // Clock (last) to the front, then media to the end: the same path a drag takes.
        XCTAssertTrue(w.move(item: "home-clock", to: "home", at: w.moveIndex(for: "home-clock", toSlot: 0, on: "home")))
        XCTAssertEqual(w.page("home")!.items.first?.id, "home-clock")
        XCTAssertTrue(w.move(item: "home-media", to: "home", at: w.moveIndex(for: "home-media", toSlot: 5, on: "home")))
        XCTAssertEqual(w.page("home")!.items.last?.id, "home-media")
        XCTAssertEqual(Set(w.page("home")!.items.map(\.id)), Set(ids))
        // To another page, the slot is used as is.
        XCTAssertEqual(w.moveIndex(for: "home-cpu", toSlot: 0, on: "stats"), 0)
    }

    func testAddAnywherePrefersThePageThenShrinksThenMakesAPage() {
        var w = Workspace(pages: [WorkspacePage(id: "a", title: "A", symbol: "star", items: [
            WorkspaceItem(id: "m", widget: .nowPlaying, size: .large), WorkspaceItem(id: "c", widget: .cpu, size: .small),
            WorkspaceItem(id: "g", widget: .gpu, size: .small), WorkspaceItem(id: "n", widget: .network, size: .small),
            WorkspaceItem(id: "k", widget: .clock, size: .small)])])   // 7 of 8 used
        let mem = w.addAnywhere(.memory, preferring: "a")
        XCTAssertEqual(mem?.page, "a", "one column left: a small memory tile fits")
        XCTAssertEqual(w.page("a")?.usedColumns, 8)
        let stats = w.addAnywhere(.stats, preferring: "a")
        XCTAssertNotNil(stats)
        XCTAssertNotEqual(stats?.page, "a", "full page: a new page is made")
        XCTAssertEqual(w.pages.count, 2)
        XCTAssertEqual(w.pages[1].title, WidgetCatalog.descriptor(.stats)?.title)
        XCTAssertNil(w.addAnywhere("not-a-widget", preferring: "a"))
    }

    func testPlacementSkipsPagesThatAlreadyHaveTheWidget() {
        var w = Workspace.default
        // Home has CPU already and every other default page is a full panel: no spot…
        XCTAssertNil(w.placement(for: .cpu, preferring: "home"))
        // …until a page has room.
        let q = w.addPage(title: "Q")
        XCTAssertEqual(w.placement(for: .cpu, preferring: "home")?.page, q)
    }
}
