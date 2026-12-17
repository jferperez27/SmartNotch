import CoreGraphics

/// Target dimensions of the notch shape per phase. All values are *targets*; the single
/// spring in `NotchMotion` is what interpolates between them.
struct NotchLayout: Equatable {
    var notch: CGSize
    var leftWing: CGFloat = 0
    var rightWing: CGFloat = 0
    var expandedSize = CGSize(width: 560, height: 180)
    var peekHeightBelowNotch: CGFloat = 34
    var peekMinWidth: CGFloat = 340
    /// Height of the floating tab dock shown under the expanded notch (0 = tabs stay inline).
    var dockHeight: CGFloat = 0
    var dockGap: CGFloat = 8

    /// Visible black body (excludes the concave-flare overhang added by the top radius).
    func bodySize(for phase: NotchPhase) -> CGSize {
        switch phase {
        case .idle:
            return notch
        case .wings:
            return CGSize(width: notch.width + leftWing + rightWing, height: notch.height)
        case .peek:
            let wingsWidth = notch.width + max(leftWing, rightWing) * 2
            return CGSize(width: max(peekMinWidth, wingsWidth + 24),
                          height: notch.height + peekHeightBelowNotch)
        case .expanded:
            return CGSize(width: max(expandedSize.width, notch.width + 40),
                          height: max(expandedSize.height, notch.height + 60))
        }
    }

    /// Horizontal shift of the body's center relative to the notch center (asymmetric wings).
    func xOffset(for phase: NotchPhase) -> CGFloat {
        phase == .wings ? (rightWing - leftWing) / 2 : 0
    }

    func topRadius(for phase: NotchPhase) -> CGFloat {
        switch phase {
        case .idle, .wings: return 0
        case .peek: return 8
        case .expanded: return 14
        }
    }

    func bottomRadius(for phase: NotchPhase) -> CGFloat {
        switch phase {
        case .idle: return NotchMotion.hardwareBottomRadius
        case .wings: return NotchMotion.hardwareBottomRadius
        case .peek: return 16
        case .expanded: return 26
        }
    }

    /// Extra height below the body that still belongs to the notch (the dock), per phase.
    func accessoryHeight(for phase: NotchPhase) -> CGFloat {
        phase == .expanded && dockHeight > 0 ? dockGap + dockHeight : 0
    }

    /// Full frame width including the concave flares at the top corners.
    func frameSize(for phase: NotchPhase) -> CGSize {
        let b = bodySize(for: phase)
        return CGSize(width: b.width + 2 * topRadius(for: phase), height: b.height)
    }

    /// Rect of the body in global screen coordinates (top-aligned to the screen).
    func bodyRect(for phase: NotchPhase, metrics: NotchMetrics) -> CGRect {
        let b = bodySize(for: phase)
        let cx = metrics.notchRect.midX + xOffset(for: phase)
        return CGRect(x: cx - b.width / 2, y: metrics.screenFrame.maxY - b.height,
                      width: b.width, height: b.height)
    }
}
