import AppKit
import SwiftUI

/// Owns the panel, hover tracking and view model for a single display.
@MainActor
final class NotchWindowController {
    /// Fixed canvas; the SwiftUI shape animates inside it so the window never resizes.
    static let panelSize = CGSize(width: 880, height: 500)
    /// The part Settings' preview shows (it never opens the radar).
    static let previewHeight: CGFloat = 290
    /// Extra reach around the shape that still counts as "on the notch".
    static let hotSlack: CGFloat = 4

    let displayID: CGDirectDisplayID
    let panel: NotchPanel
    let viewModel: NotchViewModel
    private let tracker = HoverTracker()
    /// The pointer entered (true) or left (false) the notch.
    var onHoverChanged: ((Bool) -> Void)?
    /// The pointer moved onto or off the lyrics strip under the notch.
    var onStripHoverChanged: ((Bool) -> Void)?
    var onPhaseChanged: ((_ old: NotchPhase, _ new: NotchPhase) -> Void)?
    private(set) var metrics: NotchMetrics
    var hapticsEnabled = true
    /// When true, dragging files over the notch expands it so they can be dropped on the shelf.
    var fileDragEnabled = false
    private var keyObserver: NSObjectProtocol?
    /// Builds the right-click menu; nil = no menu.
    var contextMenu: (() -> NSMenu)?

    init(metrics: NotchMetrics, content: NotchContentFactory, timing: HoverTiming) {
        self.metrics = metrics
        displayID = metrics.displayID
        viewModel = NotchViewModel(notch: metrics.notchSize, timing: timing)
        viewModel.content = content
        panel = NotchPanel(frame: NotchGeometry.panelFrame(for: metrics, panelSize: Self.panelSize))

        let host = NotchHostingView(rootView: NotchRootView(model: viewModel))
        host.sizingOptions = []
        host.frame = CGRect(origin: .zero, size: Self.panelSize)
        host.autoresizingMask = [.width, .height]
        panel.contentView = host
        host.onRightClick = { [weak self] event, view in self?.showContextMenu(event, in: view) }

        viewModel.onPhaseChange = { [weak self] old, new in
            guard let self else { return }
            if new == .expanded, old != .expanded, hapticsEnabled {
                NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
            }
            if old == .expanded, new != .expanded { releaseKeyboardAfterCollapse() }
            tracker.evaluate()
            onPhaseChanged?(old, new)
        }
        keyObserver = NotificationCenter.default.addObserver(forName: NSWindow.didResignKeyNotification, object: panel, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.viewModel.send(.setHeld(false)) }
        }
        tracker.hotRect = { [weak self] in self?.currentHotRect() ?? .zero }
        tracker.onInsideChanged = { [weak self] inside in
            guard let self else { return }
            // Only capture clicks while the cursor is on the shape. The strip under it never does.
            panel.ignoresMouseEvents = !inside
            viewModel.send(inside ? .hoverEntered : .hoverExited)
            onHoverChanged?(inside)
            if inside, fileDragEnabled, Self.isDraggingFiles() {
                viewModel.fileDrop?.targeted(true)
                viewModel.send(.click)
            }
        }
        tracker.onClick = { [weak self] in self?.viewModel.send(.click) }
        tracker.secondaryRect = { [weak self] in self?.lyricsStripRect() ?? .null }
        tracker.onSecondaryChanged = { [weak self] inside in self?.onStripHoverChanged?(inside) }

        panel.orderFrontRegardless()
        tracker.start()
    }

    /// Swap the per-phase content (e.g. when wing widgets change) without recreating the panel.
    func updateContent(_ content: NotchContentFactory) {
        viewModel.content = content
    }

    func update(metrics new: NotchMetrics) {
        metrics = new
        panel.setFrame(NotchGeometry.panelFrame(for: new, panelSize: Self.panelSize), display: true)
        viewModel.setLayout { $0.notch = new.notchSize }
        tracker.evaluate()
    }

    private(set) var isSuppressed = false

    /// Fully hides the notch (fullscreen / screen-sharing rules): no panel, no hover tracking.
    func setSuppressed(_ on: Bool) {
        guard on != isSuppressed else { return }
        isSuppressed = on
        if on {
            viewModel.send(.collapseNow)
            tracker.stop()
            panel.orderOut(nil)
        } else {
            panel.orderFrontRegardless()
            if !isAsleep { tracker.start() }
        }
    }

    /// The wake-up animation is standing in for this notch: it closes, disappears and ignores the pointer.
    private(set) var isAsleep = false

    func setAsleep(_ on: Bool) {
        guard on != isAsleep else { return }
        isAsleep = on
        if on {
            viewModel.send(.setPinned(false))
            viewModel.send(.setHeld(false))
            viewModel.send(.collapseNow)
            tracker.stop()
            NSAnimationContext.runAnimationGroup { $0.duration = 0.25; panel.animator().alphaValue = 0 }
        } else {
            NSAnimationContext.runAnimationGroup { $0.duration = 0; panel.animator().alphaValue = 1 }   // stops a fade in progress
            panel.alphaValue = 1
            if !isSuppressed { tracker.start() }
        }
    }

    /// While the screen-sharing rule is on, the panel is excluded from captures and recordings.
    func setExcludedFromCapture(_ on: Bool) {
        panel.sharingType = on ? .none : .readOnly
    }

    /// Holds the notch open while its menu is up (menu tracking is modal, so this returns after it closes).
    private func showContextMenu(_ event: NSEvent, in view: NSView) {
        guard let menu = contextMenu?() else { return }
        viewModel.send(.setHeld(true))
        NSMenu.popUpContextMenu(menu, with: event, for: view)
        viewModel.send(.setHeld(false))
        tracker.evaluate()
    }

    /// Typing in the notch makes the panel key; once it has closed, the keyboard goes back.
    private func releaseKeyboardAfterCollapse() {
        guard panel.isKeyWindow else { return }
        Task { [weak self] in
            try? await Task.sleep(nanoseconds: 450_000_000)   // after the shape has closed: no visible flicker
            guard let self, viewModel.phase != .expanded else { return }
            panel.giveUpKeyboard()
        }
    }

    func close() {
        if let keyObserver { NotificationCenter.default.removeObserver(keyObserver) }
        tracker.stop()
        panel.orderOut(nil)
        panel.contentView = nil
        panel.close()
    }

    /// Hot area = the shape the model is heading to, in global coordinates, with slack and
    /// extended upward past the screen edge so the cursor on the top row still counts.

    /// A left-button drag is in progress and the drag pasteboard carries file URLs.
    static func isDraggingFiles() -> Bool {
        NSEvent.pressedMouseButtons & 1 != 0
            && NSPasteboard(name: .drag).canReadObject(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true])
    }

    /// The strip under the collapsed notch (lyrics), in screen coordinates; null when
    /// there's none.
    private func lyricsStripRect() -> CGRect {
        let layout = viewModel.layout
        guard viewModel.phase == .wings, layout.lyricsStrip > 0 else { return .null }
        let body = layout.bodyRect(for: .wings, metrics: metrics)
        let gap = layout.lyricsStyle == .pill ? NotchLayout.lyricsPillGap : 0
        let width = layout.lyricsMaxWidth + 2 * NotchLayout.lyricsTabFlare
        return CGRect(x: body.midX - width / 2, y: body.minY - gap - layout.lyricsStrip, width: width, height: layout.lyricsStrip)
    }

    private func currentHotRect() -> CGRect {
        let phase = viewModel.phase
        let body = viewModel.layout.bodyRect(for: phase, metrics: metrics)
        let dock = viewModel.layout.accessoryHeight(for: phase)
        let slack = Self.hotSlack
        return CGRect(x: body.minX - slack, y: body.minY - dock - slack,
                      width: body.width + 2 * slack, height: body.height + dock + slack + 40)
    }
}
