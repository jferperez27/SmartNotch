import SwiftUI
import Combine

/// Drives one notch panel. Wraps the pure `NotchStateMachine`, executes its timer effects,
/// and sequences shape vs. content animation so nothing ever pops:
///  - growing:   shape springs open first, content fades in once the shape is ~70% there
///  - shrinking: content fades out first, then the shape springs closed
@MainActor
final class NotchViewModel: ObservableObject {
    /// Phase the shape is currently animating towards.
    @Published private(set) var shapePhase: NotchPhase = .idle
    /// Phase whose content is currently shown (`.idle` = no content).
    @Published private(set) var contentPhase: NotchPhase = .idle
    /// Announced once stored, not before like `@Published`: a redraw already under way would otherwise
    /// read the old size and not run again, leaving the notch at the previous page's height.
    private(set) var layout: NotchLayout { didSet { objectWillChange.send() } }
    /// Per-phase content builders; republished so the view refreshes when widgets change.
    @Published var content = NotchContentFactory.empty
    /// Accent color for the glow flourish (driven by album art).
    @Published var accentColor: Color = .white
    /// The pointer is on the notch (as the state machine sees it).
    var isHovering: Bool { machine.isHoveringNow }
    /// A severe-weather glow around the notch's outline (nil: none).
    @Published var alertGlow: AlertGlow?

    /// The open card paints its own sky, so the media glow stays out of it.
    @Published var hidesAccentGlow = false
    /// Light leaking out around the notch as a greeting opens (nil: none).
    @Published var dawnGlow: Color?

    /// The introduction is pointing at the notch itself.
    @Published var aimed = false

    /// Set while the file shelf is enabled; nil means dropped files are refused.
    var fileDrop: FileDropHandler?

    private(set) var machine: NotchStateMachine
    private var timers: [NotchTimer: Task<Void, Never>] = [:]
    private var choreography: Task<Void, Never>?

    /// Fires whenever the logical phase changes (used for haptics, mouse-event gating).
    var onPhaseChange: ((_ old: NotchPhase, _ new: NotchPhase) -> Void)?

    var phase: NotchPhase { machine.phase }
    var isPinned: Bool { machine.isPinned }

    init(notch: CGSize, timing: HoverTiming = HoverTiming()) {
        layout = NotchLayout(notch: notch)
        machine = NotchStateMachine(timing: timing)
    }

    // MARK: Input

    func send(_ event: NotchEvent) {
        let old = machine.phase
        let effects = machine.handle(event)
        for effect in effects { run(effect) }
        let new = machine.phase
        if new != old {
            present(new)
            onPhaseChange?(old, new)
        }
    }

    /// See `NotchStateMachine.opensOnHover`.
    func setOpensOnHover(_ on: Bool) { machine.opensOnHover = on }

    func setTiming(_ timing: HoverTiming) { machine.timing = timing }

    func setAmbientMode(_ on: Bool) {
        guard on != machine.ambientMode else { return }
        machine.ambientMode = on
        // Re-settle the resting phase immediately when ambient toggles.
        if !machine.isHoveringNow { send(.collapseNow) }
    }

    func setLayout(_ update: (inout NotchLayout) -> Void) {
        var l = layout
        update(&l)
        guard l != layout else { return }
        withAnimation(NotchMotion.spring) { layout = l }
    }

    // MARK: Timers

    private func run(_ effect: NotchEffect) {
        switch effect {
        case .cancel(let t):
            timers[t]?.cancel()
            timers[t] = nil
        case .schedule(let t, let delay):
            timers[t]?.cancel()
            timers[t] = Task { [weak self] in
                try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
                guard !Task.isCancelled else { return }
                self?.timers[t] = nil
                self?.send(.timerFired(t))
            }
        }
    }

    // MARK: Choreography

    private func present(_ target: NotchPhase) {
        choreography?.cancel()
        choreography = Task { [weak self] in
            guard let self else { return }
            if target > self.shapePhase {
                if self.contentPhase != .idle { withAnimation(NotchMotion.fade) { self.contentPhase = .idle } }
                withAnimation(NotchMotion.spring) { self.shapePhase = target }
                await self.sleep(NotchMotion.revealDelay)
                guard !Task.isCancelled else { return }
                withAnimation(NotchMotion.fade) { self.contentPhase = target }
            } else if target < self.shapePhase {
                withAnimation(NotchMotion.fade) { self.contentPhase = .idle }
                await self.sleep(NotchMotion.hideLead)
                guard !Task.isCancelled else { return }
                withAnimation(NotchMotion.spring) { self.shapePhase = target }
                await self.sleep(NotchMotion.revealDelay)
                guard !Task.isCancelled else { return }
                withAnimation(NotchMotion.fade) { self.contentPhase = target }
            } else if self.contentPhase != target {
                withAnimation(NotchMotion.fade) { self.contentPhase = target }
            }
        }
    }

    private func sleep(_ seconds: TimeInterval) async {
        try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
    }

    // MARK: Derived geometry for the view

    var bodySize: CGSize { layout.bodySize(for: shapePhase) }
    var frameSize: CGSize { layout.frameSize(for: shapePhase) }
    var topRadius: CGFloat { layout.topRadius(for: shapePhase) }
    var bottomRadius: CGFloat { layout.bottomRadius(for: shapePhase) }
    var xOffset: CGFloat { layout.xOffset(for: shapePhase) }
}

struct FileDropHandler {
    var perform: ([URL]) -> Bool
    /// Called as a drag enters / leaves the notch shape.
    var targeted: (Bool) -> Void
}
