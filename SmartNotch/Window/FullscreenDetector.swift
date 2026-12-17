import AppKit

struct WindowInfo: Equatable {
    var ownerPID: Int32
    var ownerName: String
    var layer: Int
    /// Quartz global coordinates (origin top-left of the primary display).
    var bounds: CGRect
}

enum FullscreenDetector {
    /// A display is "in fullscreen" when a normal-layer window of another app covers it, either
    /// edge to edge or edge to edge below the camera housing (which is how macOS places
    /// fullscreen windows on notched displays).
    static func fullscreenDisplays(windows: [WindowInfo], screens: [ScreenInfo], primaryHeight: CGFloat,
                                   ignoringPID: Int32) -> Set<CGDirectDisplayID> {
        var result = Set<CGDirectDisplayID>()
        for screen in screens {
            let f = screen.frame
            let top = primaryHeight - f.maxY            // Cocoa → Quartz
            for w in windows where w.layer == 0 && w.ownerPID != ignoringPID {
                let b = w.bounds
                guard abs(b.width - f.width) <= 1, abs(b.minX - f.minX) <= 1 else { continue }
                let fullHeight = abs(b.height - f.height) <= 1 && abs(b.minY - top) <= 1
                let belowNotch = screen.safeAreaTop > 0
                    && abs(b.height - (f.height - screen.safeAreaTop)) <= 1 && abs(b.minY - (top + screen.safeAreaTop)) <= 1
                if fullHeight || belowNotch { result.insert(screen.displayID); break }
            }
        }
        return result
    }

    static func currentWindows() -> [WindowInfo] {
        let raw = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        return raw.compactMap { d in
            guard let pid = d[kCGWindowOwnerPID as String] as? Int32,
                  let layer = d[kCGWindowLayer as String] as? Int,
                  let bd = d[kCGWindowBounds as String] as? NSDictionary,
                  let rect = CGRect(dictionaryRepresentation: bd) else { return nil }
            return WindowInfo(ownerPID: pid, ownerName: d[kCGWindowOwnerName as String] as? String ?? "", layer: layer, bounds: rect)
        }
    }
}

/// Re-evaluates on Space / app / screen changes only. No polling.
@MainActor
final class FullscreenMonitor {
    var onChange: ((Set<CGDirectDisplayID>) -> Void)?
    private(set) var displays: Set<CGDirectDisplayID> = []
    private var observers: [NSObjectProtocol] = []
    private var pending: Task<Void, Never>?

    func start() {
        guard observers.isEmpty else { return }
        let ws = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.activeSpaceDidChangeNotification, NSWorkspace.didActivateApplicationNotification] {
            observers.append(ws.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.schedule() }
            })
        }
        observers.append(NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification,
                                                                object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.schedule() }
        })
        evaluate()
    }

    func stop() {
        observers.forEach { NSWorkspace.shared.notificationCenter.removeObserver($0); NotificationCenter.default.removeObserver($0) }
        observers.removeAll()
        pending?.cancel()
        if !displays.isEmpty { displays = []; onChange?([]) }
    }

    /// Entering/leaving fullscreen animates for ~0.7s; check immediately and again after it settles.
    private func schedule() {
        evaluate()
        pending?.cancel()
        pending = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 900_000_000)
            guard !Task.isCancelled else { return }
            self?.evaluate()
        }
    }

    func evaluate() {
        let primaryHeight = NSScreen.screens.first?.frame.height ?? 0
        let now = FullscreenDetector.fullscreenDisplays(
            windows: FullscreenDetector.currentWindows(), screens: NSScreen.screens.map(ScreenInfo.init),
            primaryHeight: primaryHeight, ignoringPID: ProcessInfo.processInfo.processIdentifier)
        guard now != displays else { return }
        displays = now
        onChange?(now)
    }
}
