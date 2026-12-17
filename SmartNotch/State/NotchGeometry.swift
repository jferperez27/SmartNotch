import AppKit

/// A plain-value snapshot of the bits of `NSScreen` that geometry needs, so the
/// math can be unit-tested without real displays.
struct ScreenInfo: Equatable {
    var displayID: CGDirectDisplayID
    var frame: CGRect
    var visibleFrame: CGRect
    var safeAreaTop: CGFloat
    var auxiliaryTopLeft: CGRect?
    var auxiliaryTopRight: CGRect?
    var isBuiltIn: Bool = false

    init(displayID: CGDirectDisplayID, frame: CGRect, visibleFrame: CGRect? = nil,
         safeAreaTop: CGFloat = 0, auxiliaryTopLeft: CGRect? = nil,
         auxiliaryTopRight: CGRect? = nil, isBuiltIn: Bool = false) {
        self.displayID = displayID
        self.frame = frame
        self.visibleFrame = visibleFrame ?? frame
        self.safeAreaTop = safeAreaTop
        self.auxiliaryTopLeft = auxiliaryTopLeft
        self.auxiliaryTopRight = auxiliaryTopRight
        self.isBuiltIn = isBuiltIn
    }

    init(_ screen: NSScreen) {
        let key = NSDeviceDescriptionKey("NSScreenNumber")
        let id = (screen.deviceDescription[key] as? NSNumber)?.uint32Value ?? 0
        self.init(displayID: id,
                  frame: screen.frame,
                  visibleFrame: screen.visibleFrame,
                  safeAreaTop: screen.safeAreaInsets.top,
                  auxiliaryTopLeft: screen.auxiliaryTopLeftArea,
                  auxiliaryTopRight: screen.auxiliaryTopRightArea,
                  isBuiltIn: CGDisplayIsBuiltin(id) != 0)
    }
}

/// Where the (hardware or synthetic) notch sits on one display, in global screen coordinates.
struct NotchMetrics: Equatable {
    var displayID: CGDirectDisplayID
    var screenFrame: CGRect
    /// Flush with the top edge of the screen.
    var notchRect: CGRect
    var isSynthetic: Bool

    var notchSize: CGSize { notchRect.size }
}

enum NotchGeometry {
    /// Size of the synthetic pill drawn on displays without a hardware notch.
    static let syntheticWidth: CGFloat = 170
    static let fallbackMenuBarHeight: CGFloat = 24

    /// Returns nil when the display has no hardware notch and the synthetic pill is disabled.
    static func metrics(for screen: ScreenInfo, syntheticEnabled: Bool) -> NotchMetrics? {
        if let hw = hardwareNotch(for: screen) {
            return NotchMetrics(displayID: screen.displayID, screenFrame: screen.frame,
                                notchRect: hw, isSynthetic: false)
        }
        guard syntheticEnabled else { return nil }
        let menuBar = screen.frame.maxY - screen.visibleFrame.maxY
        let height = menuBar > 8 ? menuBar : fallbackMenuBarHeight
        let rect = CGRect(x: screen.frame.midX - syntheticWidth / 2,
                          y: screen.frame.maxY - height,
                          width: syntheticWidth, height: height)
        return NotchMetrics(displayID: screen.displayID, screenFrame: screen.frame,
                            notchRect: rect, isSynthetic: true)
    }

    /// The aux-area widths are used rather than their origins so this works whether the
    /// system reports them in screen-local or global coordinates.
    static func hardwareNotch(for screen: ScreenInfo) -> CGRect? {
        guard screen.safeAreaTop > 0,
              let left = screen.auxiliaryTopLeft, let right = screen.auxiliaryTopRight,
              left.width > 0, right.width > 0 else { return nil }
        let width = screen.frame.width - left.width - right.width
        guard width > 0 else { return nil }
        return CGRect(x: screen.frame.minX + left.width,
                      y: screen.frame.maxY - screen.safeAreaTop,
                      width: width, height: screen.safeAreaTop)
    }

    /// Frame of the fixed-size transparent panel that hosts the notch UI, pinned to the top
    /// of the screen and centered on the notch.
    static func panelFrame(for metrics: NotchMetrics, panelSize: CGSize) -> CGRect {
        var x = metrics.notchRect.midX - panelSize.width / 2
        x = min(max(x, metrics.screenFrame.minX), max(metrics.screenFrame.minX, metrics.screenFrame.maxX - panelSize.width))
        return CGRect(x: x, y: metrics.screenFrame.maxY - panelSize.height,
                      width: panelSize.width, height: panelSize.height)
    }

    // MARK: Display reconciliation

    struct Plan: Equatable {
        var add: [NotchMetrics] = []
        var update: [NotchMetrics] = []
        var remove: [CGDirectDisplayID] = []
    }

    /// Diffs the connected displays against the displays that currently own a panel.
    static func plan(screens: [ScreenInfo], existing: [CGDirectDisplayID: NotchMetrics],
                     syntheticEnabled: Bool, isEnabled: (CGDirectDisplayID) -> Bool = { _ in true }) -> Plan {
        var plan = Plan()
        var wanted = Set<CGDirectDisplayID>()
        for screen in screens where isEnabled(screen.displayID) {
            guard let m = metrics(for: screen, syntheticEnabled: syntheticEnabled) else { continue }
            wanted.insert(m.displayID)
            if let old = existing[m.displayID] {
                if old != m { plan.update.append(m) }
            } else {
                plan.add.append(m)
            }
        }
        plan.remove = existing.keys.filter { !wanted.contains($0) }.sorted()
        return plan
    }
}
