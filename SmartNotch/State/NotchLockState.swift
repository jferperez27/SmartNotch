import CoreGraphics
import Combine

/// Which notches are locked open. By default the lock is per display: locking the notch on your
/// MacBook leaves the one on your external monitor alone. With scope `.allDisplays`, locking any
/// notch locks them all.
@MainActor
final class NotchLockState: ObservableObject {
    enum Scope: String, Codable, CaseIterable, Identifiable {
        case thisDisplay, allDisplays
        var id: String { rawValue }
        var title: String { self == .thisDisplay ? "Only the display you clicked" : "Every display" }
    }

    @Published private(set) var lockedDisplays: Set<CGDirectDisplayID> = []
    @Published private(set) var allLocked = false
    var scope: Scope = .thisDisplay {
        didSet { if scope != oldValue { unlockAll() } }   // switching scope starts from a clean slate
    }

    func isLocked(_ display: CGDirectDisplayID) -> Bool { allLocked || lockedDisplays.contains(display) }

    var isAnyLocked: Bool { allLocked || !lockedDisplays.isEmpty }

    func setLocked(_ on: Bool, display: CGDirectDisplayID) {
        switch scope {
        case .allDisplays:
            allLocked = on
            lockedDisplays.removeAll()
        case .thisDisplay:
            if on { lockedDisplays.insert(display) } else { lockedDisplays.remove(display) }
        }
    }

    func toggle(_ display: CGDirectDisplayID) { setLocked(!isLocked(display), display: display) }

    func unlockAll() {
        allLocked = false
        lockedDisplays.removeAll()
    }

    /// Forget displays that were disconnected.
    func retain(only displays: Set<CGDirectDisplayID>) {
        let kept = lockedDisplays.intersection(displays)
        if kept != lockedDisplays { lockedDisplays = kept }
    }
}
