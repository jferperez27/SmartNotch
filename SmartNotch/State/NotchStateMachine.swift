import Foundation

/// The four visual states of the notch, ordered by how much room they take.
enum NotchPhase: Int, CaseIterable, Comparable, Codable, CustomStringConvertible {
    case idle, wings, peek, expanded

    static func < (a: NotchPhase, b: NotchPhase) -> Bool { a.rawValue < b.rawValue }

    var description: String {
        switch self {
        case .idle: return "idle"
        case .wings: return "wings"
        case .peek: return "peek"
        case .expanded: return "expanded"
        }
    }
}

struct HoverTiming: Codable, Equatable {
    /// Cursor must dwell this long before the notch peeks. Filters out fast passes to the menu bar.
    var peekDwell: TimeInterval = 0.12
    /// Total dwell (from entering) before hover alone expands the notch.
    var expandDwell: TimeInterval = 0.35
    var collapseDelay: TimeInterval = 0.4
    var hoverExpands: Bool = true
    /// When false (no peek widget configured) hovering goes straight to expanded.
    var peekEnabled: Bool = true

    init() {}
    init(peekDwell: TimeInterval, expandDwell: TimeInterval, collapseDelay: TimeInterval,
         hoverExpands: Bool, peekEnabled: Bool = true) {
        self.peekDwell = peekDwell; self.expandDwell = expandDwell; self.collapseDelay = collapseDelay
        self.hoverExpands = hoverExpands; self.peekEnabled = peekEnabled
    }
    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        peekDwell = try c.value(.peekDwell, 0.12)
        expandDwell = try c.value(.expandDwell, 0.35)
        collapseDelay = try c.value(.collapseDelay, 0.4)
        hoverExpands = try c.value(.hoverExpands, true)
        peekEnabled = try c.value(.peekEnabled, true)
    }
}

enum NotchTimer: Hashable {
    case peekDwell, expandDwell, collapse, transientPeekEnd
}

enum NotchEvent: Equatable {
    case hoverEntered
    case hoverExited
    case click
    case timerFired(NotchTimer)
    /// A live activity (media playing, timer running...) wants the wings visible.
    case liveActivityChanged(Bool)
    /// Peek without hover (e.g. a track-change toast), then fall back.
    case transientPeek(duration: TimeInterval)
    /// Open fully without hover (a ⌘ tap on a greeting), then fall back. Hovering keeps it open until
    /// the pointer leaves, like a normal expand.
    case transientExpand(duration: TimeInterval)
    /// Debug / settings preview: jump straight to a phase.
    case forcePhase(NotchPhase)
    case collapseNow
    /// Lock the expanded view open (true) or release it (false).
    case setPinned(Bool)
    /// Hold the expanded view open while something inside it has keyboard focus (typing a reply).
    case setHeld(Bool)
}

enum NotchEffect: Hashable {
    case schedule(NotchTimer, after: TimeInterval)
    case cancel(NotchTimer)
}

/// Pure value-type state machine. It owns no timers: it returns effects and the view model
/// executes them, which keeps every transition deterministic and unit-testable.
struct NotchStateMachine: Equatable {
    private(set) var phase: NotchPhase = .idle
    private(set) var isHovering = false
    var isHoveringNow: Bool { isHovering }
    private(set) var hasLiveActivity = false
    /// Ambient mode: rest as the wings strip instead of collapsing to the bare notch.
    var ambientMode = false
    /// Locked open: leaving the notch, toasts ending and `collapseNow` don't close it.
    private(set) var isPinned = false
    /// Held open while typing: like a pin, but not shown on the lock button and released on its own.
    private(set) var isHeld = false
    private var staysOpen: Bool { isPinned || isHeld }
    /// Something is waiting to be opened (a greeting): hovering goes straight to it after the
    /// short dwell, skipping the peek, even when hovering normally only peeks.
    var opensOnHover = false
    var timing: HoverTiming

    init(timing: HoverTiming = HoverTiming()) { self.timing = timing }

    var restPhase: NotchPhase { (ambientMode || hasLiveActivity) ? .wings : .idle }

    @discardableResult
    mutating func handle(_ event: NotchEvent) -> [NotchEffect] {
        switch event {
        case .hoverEntered:
            guard !isHovering else { return [] }
            isHovering = true
            var fx: [NotchEffect] = [.cancel(.collapse), .cancel(.transientPeekEnd)]
            switch phase {
            case .expanded:
                break
            case .peek:
                if timing.hoverExpands {
                    fx.append(.schedule(.expandDwell, after: max(0.05, timing.expandDwell - timing.peekDwell)))
                }
            case .idle, .wings:
                if opensOnHover {
                    fx.append(.schedule(.expandDwell, after: timing.peekDwell))
                    return fx
                }
                if timing.peekEnabled { fx.append(.schedule(.peekDwell, after: timing.peekDwell)) }
                if timing.hoverExpands { fx.append(.schedule(.expandDwell, after: timing.expandDwell)) }
            }
            return fx

        case .hoverExited:
            guard isHovering else { return [] }
            isHovering = false
            var fx: [NotchEffect] = [.cancel(.peekDwell), .cancel(.expandDwell)]
            if phase >= .peek, !staysOpen { fx.append(.schedule(.collapse, after: timing.collapseDelay)) }
            return fx

        case .click:
            isHovering = true
            let wasExpanded = phase == .expanded
            phase = .expanded
            var fx: [NotchEffect] = [.cancel(.peekDwell), .cancel(.expandDwell),
                                     .cancel(.collapse), .cancel(.transientPeekEnd)]
            if wasExpanded { fx.removeAll() }
            return fx

        case .timerFired(let timer):
            switch timer {
            case .peekDwell:
                if isHovering, phase < .peek { phase = .peek }
            case .expandDwell:
                if isHovering, timing.hoverExpands || opensOnHover, phase < .expanded { phase = .expanded }
            case .collapse, .transientPeekEnd:
                if !isHovering, !staysOpen, phase > restPhase { phase = restPhase }
            }
            return []

        case .liveActivityChanged(let live):
            hasLiveActivity = live
            if phase < .peek { phase = restPhase }
            return []

        case .transientPeek(let duration):
            guard phase < .peek else { return [] }
            phase = .peek
            return [.schedule(.transientPeekEnd, after: duration)]

        case .transientExpand(let duration):
            guard phase < .expanded else { return [] }
            phase = .expanded
            // An open-ended expand (a tornado warning) stays until the pointer has come and gone.
            return isHovering || !duration.isFinite ? [] : [.schedule(.transientPeekEnd, after: duration)]

        case .forcePhase(let target):
            phase = target
            return NotchTimer.allCases.map { .cancel($0) }

        case .collapseNow:
            if !staysOpen { phase = restPhase }
            return NotchTimer.allCases.map { .cancel($0) }

        case .setPinned(let on):
            guard on != isPinned else { return [] }
            isPinned = on
            if on {
                phase = .expanded
                return [.cancel(.peekDwell), .cancel(.expandDwell), .cancel(.collapse), .cancel(.transientPeekEnd)]
            }
            // Released while the cursor is elsewhere: close after the usual delay.
            return isHovering || isHeld ? [] : [.schedule(.collapse, after: timing.collapseDelay)]

        case .setHeld(let on):
            guard on != isHeld else { return [] }
            isHeld = on
            if on { return phase == .expanded ? [.cancel(.collapse)] : [] }
            return isHovering || isPinned || phase < .peek ? [] : [.schedule(.collapse, after: timing.collapseDelay)]
        }
    }
}

extension NotchTimer: CaseIterable {}
