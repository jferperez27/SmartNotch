import AppKit
import SwiftUI

// Edit mode: long-press a widget in the notch (or Customize… in the menus) and the screen dims,
// the notch's pages spread out full size, and the tiles jiggle. Drag to rearrange, − to remove,
// + for the widget gallery, Done (or Esc, or a click on the backdrop) to finish. It replaces the
// old Edit Workspace window. Every change goes through `Workspace`'s editing operations.

/// A full-screen, borderless window that may take the keyboard (page names, search, Esc).
final class EditModePanel: NSPanel {
    init(screen: NSScreen) {
        super.init(contentRect: screen.frame, styleMask: [.borderless, .fullSizeContentView], backing: .buffered, defer: false)
        level = NSWindow.Level(rawValue: NotchPanel.levelAboveMenuBar.rawValue + 1)
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        isMovable = false
        isReleasedWhenClosed = false
        hidesOnDeactivate = false
        animationBehavior = .none
        appearance = NSAppearance(named: .darkAqua)
        setFrame(screen.frame, display: false)
    }
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
}

@MainActor
final class EditModeController: ObservableObject {
    /// Edit mode is on screen (or animating out).
    @Published private(set) var isActive = false
    /// Drives the entrance and exit animation.
    @Published var shown = false
    /// The workspace being edited. Drags rearrange this live; it is saved when a drag ends and
    /// after every other change.
    @Published var draft: Workspace = .default
    @Published var drag: EditDrag?
    @Published var galleryPage: String?
    @Published var galleryOpen = false
    @Published var notice: String?
    /// The item just added, for its pop-in and to scroll to it.
    @Published var justAdded: String?
    /// Where each page row and tile is on screen (in the "edit" coordinate space), for dragging.
    var rowFrames: [String: CGRect] = [:]
    var tileFrames: [String: CGRect] = [:]

    private unowned let context: AppContext
    private var window: EditModePanel?
    private var keyMonitor: Any?
    private var noticeTask: Task<Void, Never>?
    private var previousApp: NSRunningApplication?

    /// Called when edit mode starts and ends (AppContext hides the notch meanwhile).
    var onActiveChanged: ((Bool) -> Void)?

    init(context: AppContext) { self.context = context }

    var store: ConfigStore { context.configStore }

    // MARK: Enter / exit

    /// Opens edit mode on the screen under the pointer (or the given display).
    func enter(display: CGDirectDisplayID? = nil, page: String? = nil) {
        guard !isActive else { window?.makeKeyAndOrderFront(nil); return }
        let screen = display.flatMap(Self.screen(for:)) ?? Self.screenUnderPointer() ?? NSScreen.main
        guard let screen else { return }
        draft = store.config.workspace
        drag = nil
        galleryOpen = false
        galleryPage = page ?? context.expanded.currentPage?.id
        justAdded = nil
        isActive = true
        onActiveChanged?(true)

        let w = EditModePanel(screen: screen)
        w.contentView = NSHostingView(rootView: EditModeView(model: self, context: context, screenSize: screen.frame.size,
                                                             scrollTo: galleryPage))
        window = w
        previousApp = NSWorkspace.shared.frontmostApplication.flatMap { $0 == .current ? nil : $0 }
        NSApp.activate(ignoringOtherApps: true)
        w.makeKeyAndOrderFront(nil)
        NSHapticFeedbackManager.defaultPerformer.perform(.levelChange, performanceTime: .now)
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] e in
            guard let self, e.window === self.window else { return e }
            if e.keyCode == 53 {   // Esc: close the gallery, or finish
                if self.galleryOpen { self.closeGallery() } else { self.exit() }
                return nil
            }
            return e
        }
        // Next runloop pass, so the entrance animates from the initial state.
        DispatchQueue.main.async { withAnimation(.spring(response: 0.45, dampingFraction: 0.82)) { self.shown = true } }
    }

    func exit() {
        guard isActive, shown else { return }
        commit()
        withAnimation(.easeIn(duration: 0.22)) { shown = false; galleryOpen = false }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.26) { [weak self] in
            guard let self else { return }
            if let m = self.keyMonitor { NSEvent.removeMonitor(m); self.keyMonitor = nil }
            self.window?.orderOut(nil)
            self.window?.contentView = nil
            self.window = nil
            self.isActive = false
            self.drag = nil
            self.onActiveChanged?(false)
            // Give the keyboard back to whatever you were using.
            self.previousApp?.activate()
            self.previousApp = nil
        }
    }

    // MARK: Editing

    /// Saves the draft if it differs from what's stored.
    func commit() {
        guard draft != store.config.workspace else { return }
        let w = draft
        store.edit { $0.workspace = w }
    }

    /// Applies a change to the draft and saves it. Returns false if it changed nothing.
    @discardableResult
    func edit(_ change: (inout Workspace) -> Void) -> Bool {
        var w = draft
        change(&w)
        guard w != draft else { return false }
        withAnimation(.spring(response: 0.38, dampingFraction: 0.78)) { draft = w }
        commit()
        return true
    }

    func remove(_ itemID: String) {
        edit { $0.remove(item: itemID) }
    }

    func resize(_ itemID: String, to size: TileSize) {
        if !edit({ $0.resize(item: itemID, to: size) }) { say("There isn't room on this page for a bigger tile.") }
    }

    func add(_ widget: WidgetID, size: TileSize?) {
        guard let d = WidgetCatalog.descriptor(widget) else { return }
        if let f = d.feature, !store.config.extras[keyPath: f] { store.edit { $0.extras[keyPath: f] = true } }
        var w = draft
        let preferred = galleryPage
        guard let added = w.addAnywhere(widget, preferring: preferred, size: size) else {
            say("\(d.title) is already on every page with room.")
            return
        }
        withAnimation(.spring(response: 0.45, dampingFraction: 0.7)) {
            draft = w
            justAdded = added.item
            galleryPage = added.page
        }
        commit()
        closeGallery()
        if added.page != preferred { say("Added to “\(w.page(added.page)?.title ?? "a new page")”.") }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { [weak self] in
            if self?.justAdded == added.item { self?.justAdded = nil }
        }
    }

    func addPage(after pageID: String?) {
        var w = draft
        let at = pageID.flatMap { id in w.pages.firstIndex { $0.id == id } }.map { $0 + 1 }
        let id = w.addPage(at: at)
        withAnimation(.spring(response: 0.4, dampingFraction: 0.8)) { draft = w; galleryPage = id }
        commit()
    }

    func openGallery(for pageID: String?) {
        galleryPage = pageID ?? galleryPage ?? draft.pages.first?.id
        withAnimation(.spring(response: 0.42, dampingFraction: 0.86)) { galleryOpen = true }
    }

    func closeGallery() {
        withAnimation(.spring(response: 0.36, dampingFraction: 0.9)) { galleryOpen = false }
    }

    func say(_ text: String) {
        withAnimation(.snappy) { notice = text }
        noticeTask?.cancel()
        noticeTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 2_800_000_000)
            guard !Task.isCancelled else { return }
            withAnimation(.snappy) { self?.notice = nil }
        }
    }

    // MARK: Dragging

    /// Moves the dragged tile to where the pointer is, live (the other tiles make room).
    func dragMoved(to point: CGPoint) {
        let rows = rowFrames, tiles = tileFrames
        guard var d = drag else { return }
        d.location = point
        drag = d
        guard let (pageID, _) = rows.first(where: { $0.value.insetBy(dx: -24, dy: -18).contains(point) }),
              let page = draft.page(pageID) else { return }
        let others = page.items.filter { $0.id != d.itemID }.compactMap { tiles[$0.id]?.midX }
        let slot = Workspace.slot(forX: point.x, otherMidXs: others)
        let index = draft.moveIndex(for: d.itemID, toSlot: slot, on: pageID)
        var w = draft
        guard w.move(item: d.itemID, to: pageID, at: index), w != draft else {
            if let loc = draft.location(of: d.itemID), draft.pages[loc.page].id != pageID, !d.warned {
                drag?.warned = true
                say("That tile doesn't fit on this page.")
            }
            return
        }
        drag?.warned = false
        withAnimation(.spring(response: 0.32, dampingFraction: 0.8)) { draft = w }
    }

    func dragEnded() {
        withAnimation(.spring(response: 0.35, dampingFraction: 0.8)) { drag = nil }
        commit()
    }

    // MARK: Screens

    static func screen(for display: CGDirectDisplayID) -> NSScreen? {
        NSScreen.screens.first { ($0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value == display }
    }

    static func screenUnderPointer() -> NSScreen? {
        let p = NSEvent.mouseLocation
        return NSScreen.screens.first { NSMouseInRect(p, $0.frame, false) }
    }
}

/// A tile being dragged: which one, where the pointer is, and where on the tile it was grabbed.
struct EditDrag: Equatable {
    var itemID: String
    var location: CGPoint
    var grab: CGSize
    var size: CGSize
    var warned = false
}
