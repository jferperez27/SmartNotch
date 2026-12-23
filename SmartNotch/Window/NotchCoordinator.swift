import AppKit
import SwiftUI

/// Keeps exactly one `NotchWindowController` per eligible display, reacting to displays
/// being connected, disconnected or reconfigured.
@MainActor
final class NotchCoordinator {
    private(set) var controllers: [CGDirectDisplayID: NotchWindowController] = [:]
    private var observer: NSObjectProtocol?
    private var debounce: Task<Void, Never>?

    var syntheticPillEnabled = true { didSet { if oldValue != syntheticPillEnabled { reconcile() } } }
    var isDisplayEnabled: (CGDirectDisplayID) -> Bool = { _ in true }
    var timing = HoverTiming()
    var hapticsEnabled = true { didSet { controllers.values.forEach { $0.hapticsEnabled = hapticsEnabled } } }
    var makeContent: (CGDirectDisplayID) -> NotchContentFactory = { _ in .empty }
    /// Lets the app push current live-activity state into a freshly created controller.
    var onControllerCreated: ((NotchWindowController) -> Void)?
    /// Displays were checked: notches may have come or gone.
    var onReconciled: (() -> Void)?

    func start() {
        observer = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.scheduleReconcile() }
        }
        reconcile()
    }

    func stop() {
        if let observer { NotificationCenter.default.removeObserver(observer) }
        observer = nil
        controllers.values.forEach { $0.close() }
        controllers.removeAll()
    }

    /// Display reconfiguration posts several notifications in a burst; settle first.
    private func scheduleReconcile() {
        debounce?.cancel()
        debounce = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 150_000_000)
            guard !Task.isCancelled else { return }
            self?.reconcile()
        }
    }

    func reconcile() {
        let screens = NSScreen.screens.map(ScreenInfo.init)
        let existing = controllers.mapValues(\.metrics)
        let plan = NotchGeometry.plan(screens: screens, existing: existing,
                                      syntheticEnabled: syntheticPillEnabled, isEnabled: isDisplayEnabled)
        for id in plan.remove {
            controllers.removeValue(forKey: id)?.close()
        }
        for m in plan.update { controllers[m.displayID]?.update(metrics: m) }
        for m in plan.add {
            let c = NotchWindowController(metrics: m, content: makeContent(m.displayID), timing: timing)
            c.hapticsEnabled = hapticsEnabled
            c.setExcludedFromCapture(excludeFromCapture)
            c.setSuppressed(suppressAll || suppressedDisplays.contains(m.displayID))
            c.viewModel.setAmbientMode(ambientMode)
            controllers[m.displayID] = c
            onControllerCreated?(c)
        }
        onReconciled?()
    }

    private(set) var suppressedDisplays = Set<CGDirectDisplayID>()
    private(set) var suppressAll = false
    private(set) var excludeFromCapture = false

    /// Applies fullscreen / screen-sharing rules. Survives display reconnects.
    func setSuppression(displays: Set<CGDirectDisplayID>, all: Bool) {
        suppressedDisplays = displays; suppressAll = all
        controllers.values.forEach { $0.setSuppressed(all || displays.contains($0.displayID)) }
    }

    func setExcludedFromCapture(_ on: Bool) {
        excludeFromCapture = on
        controllers.values.forEach { $0.setExcludedFromCapture(on) }
    }

    func setTiming(_ t: HoverTiming) {
        timing = t
        controllers.values.forEach { $0.viewModel.setTiming(t) }
    }

    var ambientMode = false {
        didSet { controllers.values.forEach { $0.viewModel.setAmbientMode(ambientMode) } }
    }
}
