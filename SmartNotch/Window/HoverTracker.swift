import AppKit

/// Watches the cursor with global + local monitors (mouse events need no special
/// permission), so hover works while the panel is ignoring mouse events.
@MainActor
final class HoverTracker {
    var hotRect: () -> CGRect = { .zero }
    var onInsideChanged: ((Bool) -> Void)?
    var onClick: (() -> Void)?
    /// A second area watched without counting as hovering the notch: the lyrics strip
    /// under it, which fades while the pointer is there.
    var secondaryRect: () -> CGRect = { .null }
    var onSecondaryChanged: ((Bool) -> Void)?

    private(set) var isInside = false
    private(set) var isInSecondary = false
    private var monitors: [Any] = []
    /// While the cursor is believed to be on the notch, re-check its position periodically: if a
    /// mouse-moved event is ever dropped, the notch still notices you left. Idle otherwise.
    private var insideCheck: Timer?
    static let insideCheckInterval: TimeInterval = 0.5

    #if DEBUG
    /// Testing without the real mouse: while set, this point is used instead of the cursor, so real
    /// mouse movement can't change the notch's state. Real clicks are ignored too; use `simulateClick()`.
    var simulatedCursor: CGPoint? {
        didSet { evaluate() }
    }

    private var cursorLocation: CGPoint { simulatedCursor ?? NSEvent.mouseLocation }

    /// Runs exactly what a real left click at the (simulated) cursor would.
    func simulateClick() {
        evaluate()
        if isInside { onClick?() }
    }
    #else
    private var cursorLocation: CGPoint { NSEvent.mouseLocation }
    #endif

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
        if isInSecondary { isInSecondary = false; onSecondaryChanged?(false) }
    }

    /// Re-check after the hot rect changes (phase change, screen change).
    func evaluate() {
        let p = cursorLocation
        let inside = Self.contains(hotRect(), p)
        let strip = secondaryRect()
        let second = !inside && !strip.isNull && !strip.isEmpty && Self.contains(strip, p)
        let secondChanged = second != isInSecondary
        isInSecondary = second
        if inside != isInside {
            isInside = inside
            onInsideChanged?(inside)
        }
        if secondChanged { onSecondaryChanged?(second) }
        let watching = isInside || isInSecondary
        if watching, insideCheck == nil {
            insideCheck = Timer.scheduledTimer(withTimeInterval: Self.insideCheckInterval, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.evaluate() }
            }
        } else if !watching {
            insideCheck?.invalidate(); insideCheck = nil
        }
    }

    private func clicked() {
        #if DEBUG
        guard simulatedCursor == nil else { return }
        #endif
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
