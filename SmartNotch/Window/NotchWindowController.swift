import AppKit
import SwiftUI

/// Owns the panel, hover tracking and view model for a single display.
@MainActor
final class NotchWindowController {
    /// Fixed canvas; the SwiftUI shape animates inside it so the window never resizes.
    static let panelSize = CGSize(width: 680, height: 256)
    /// Extra reach around the shape that still counts as "on the notch".
    static let hotSlack: CGFloat = 4

    let displayID: CGDirectDisplayID
    let panel: NotchPanel
    let viewModel: NotchViewModel
    private let tracker = HoverTracker()
    private(set) var metrics: NotchMetrics
    var hapticsEnabled = true
    /// When true, dragging files over the notch expands it so they can be dropped on the shelf.
    var fileDragEnabled = false
    private var keyObserver: NSObjectProtocol?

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

        viewModel.onPhaseChange = { [weak self] old, new in
            guard let self else { return }
            if new == .expanded, old != .expanded, hapticsEnabled {
                NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
            }
            if old == .expanded, new != .expanded { releaseKeyboardAfterCollapse() }
            tracker.evaluate()
        }
        keyObserver = NotificationCenter.default.addObserver(forName: NSWindow.didResignKeyNotification, object: panel, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.viewModel.send(.setHeld(false)) }
        }
        tracker.hotRect = { [weak self] in self?.currentHotRect() ?? .zero }
        tracker.onInsideChanged = { [weak self] inside in
            guard let self else { return }
            // Only capture clicks while the cursor is on the shape.
            panel.ignoresMouseEvents = !inside
            viewModel.send(inside ? .hoverEntered : .hoverExited)
            if inside, fileDragEnabled, Self.isDraggingFiles() {
                viewModel.fileDrop?.targeted(true)
                viewModel.send(.click)
            }
        }
        tracker.onClick = { [weak self] in self?.viewModel.send(.click) }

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
            tracker.start()
        }
    }

    /// While the screen-sharing rule is on, the panel is excluded from captures and recordings.
    func setExcludedFromCapture(_ on: Bool) {
        panel.sharingType = on ? .none : .readOnly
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

    private func currentHotRect() -> CGRect {
        let phase = viewModel.phase
        let body = viewModel.layout.bodyRect(for: phase, metrics: metrics)
        let dock = viewModel.layout.accessoryHeight(for: phase)
        let slack = Self.hotSlack
        return CGRect(x: body.minX - slack, y: body.minY - dock - slack,
                      width: body.width + 2 * slack, height: body.height + dock + slack + 40)
    }
}
