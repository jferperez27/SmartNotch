import AppKit

/// Watches the cursor with global + local monitors (mouse events need no special
/// permission), so hover works while the panel is ignoring mouse events.
@MainActor
final class HoverTracker {
    var hotRect: () -> CGRect = { .zero }
    var onInsideChanged: ((Bool) -> Void)?
    var onClick: (() -> Void)?

    private(set) var isInside = false
    private var monitors: [Any] = []
    /// While the cursor is believed to be on the notch, re-check its position periodically: if a
    /// mouse-moved event is ever dropped, the notch still notices you left. Idle otherwise.
    private var insideCheck: Timer?
    static let insideCheckInterval: TimeInterval = 0.5

    private var cursorLocation: CGPoint { NSEvent.mouseLocation }

    private static let moveMask: NSEvent.EventTypeMask = [.mouseMoved, .leftMouseDragged, .rightMouseDragged]

    func start() {
        guard monitors.isEmpty else { return }
        if let g = NSEvent.addGlobalMonitorForEvents(matching: Self.moveMask, handler: { [weak self] _ in
            MainActor.assumeIsolated { self?.evaluate() }
        }) { monitors.append(g) }
        if let l = NSEvent.addLocalMonitorForEvents(matching: Self.moveMask, handler: { [weak self] e in
            MainActor.assumeIsolated { self?.evaluate() }
            return e
        }) { monitors.append(l) }
        if let g = NSEvent.addGlobalMonitorForEvents(matching: .leftMouseDown, handler: { [weak self] _ in
            MainActor.assumeIsolated { self?.clicked() }
        }) { monitors.append(g) }
        if let l = NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown, handler: { [weak self] e in
            MainActor.assumeIsolated { self?.clicked() }
            return e
        }) { monitors.append(l) }
        evaluate()
    }

    func stop() {
        insideCheck?.invalidate(); insideCheck = nil
        monitors.forEach(NSEvent.removeMonitor)
        monitors.removeAll()
        if isInside { isInside = false; onInsideChanged?(false) }
    }

    /// Re-check after the hot rect changes (phase change, screen change).
    func evaluate() {
        let inside = Self.contains(hotRect(), cursorLocation)
        guard inside != isInside else { return }
        isInside = inside
        if inside {
            insideCheck = Timer.scheduledTimer(withTimeInterval: Self.insideCheckInterval, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.evaluate() }
            }
        } else {
            insideCheck?.invalidate(); insideCheck = nil
        }
        onInsideChanged?(inside)
    }

    private func clicked() {
        evaluate()
        if isInside { onClick?() }
    }

    /// Inclusive of the max edges: the cursor can sit exactly on the screen's top row.
    static func contains(_ rect: CGRect, _ p: CGPoint) -> Bool {
        p.x >= rect.minX && p.x <= rect.maxX && p.y >= rect.minY && p.y <= rect.maxY
    }

    deinit {
        insideCheck?.invalidate()
        monitors.forEach(NSEvent.removeMonitor)
    }
}
