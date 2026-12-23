import Foundation
import Combine

/// Merges the transient activity sources, shows one at a time, and clears it after its duration.
/// A source is only started while its kind is enabled, so a disabled activity costs nothing.
@MainActor
final class ActivityCenter: ObservableObject {
    @Published private(set) var current: TransientActivity?
    private var sources: [TransientActivity.Kind: ActivityEventSource] = [:]
    private var subscriptions: [TransientActivity.Kind: AnyCancellable] = [:]
    private(set) var enabled: Set<TransientActivity.Kind> = []
    private var clearTask: Task<Void, Never>?
    /// A critical alert interrupted by a short one (volume, brightness…): shown again afterwards.
    private var parked: TransientActivity?
    var onChange: ((TransientActivity?) -> Void)?

    func register(_ kind: TransientActivity.Kind, source: ActivityEventSource) {
        if enabled.contains(kind) { sources[kind]?.stop() }
        sources[kind] = source
        subscriptions[kind] = source.events.sink { [weak self] in self?.present($0) }
        if enabled.contains(kind) { source.start() }
    }

    func source(for kind: TransientActivity.Kind) -> ActivityEventSource? { sources[kind] }

    func setEnabled(_ kinds: Set<TransientActivity.Kind>) {
        for kind in TransientActivity.Kind.allCasesList {
            let was = enabled.contains(kind), now = kinds.contains(kind)
            guard was != now else { continue }
            now ? sources[kind]?.start() : sources[kind]?.stop()
        }
        enabled = kinds
        if let c = current, !kinds.contains(c.kind), c.kind != .timer, c.kind != .volume, c.kind != .brightness { dismiss() }
    }

    func present(_ activity: TransientActivity) {
        // The timer completion is user-initiated and always allowed; sources respect their toggle.
        guard activity.kind == .timer || activity.kind == .volume || activity.kind == .brightness || enabled.contains(activity.kind) else { return }
        if let c = current, c.urgency >= .critical, activity.urgency < c.urgency { parked = c }
        show(activity)
    }

    private func show(_ activity: TransientActivity) {
        current = activity
        onChange?(activity)
        clearTask?.cancel()
        clearTask = nil
        guard activity.duration.isFinite else { return }   // stays until dismissed
        clearTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(activity.duration * 1e9))
            guard !Task.isCancelled else { return }
            self?.finish()
        }
    }

    /// The current activity ran its course: bring back a parked critical alert, if any.
    private func finish() {
        if let p = parked, enabled.contains(p.kind) {
            parked = nil
            show(p)
        } else {
            dismiss()
        }
    }

    /// An alert of this kind is showing or waiting its turn.
    func waiting(_ kind: TransientActivity.Kind) -> Bool { current?.kind == kind || parked?.kind == kind }

    /// The pointer reached the notch: alerts that wait to be seen are done.
    func pointerArrived() {
        if parked?.dismissesOnHover == true { parked = nil }
        if current?.dismissesOnHover == true { dismiss() }
    }

    func dismiss() {
        clearTask?.cancel(); clearTask = nil
        parked = nil
        guard current != nil else { return }
        current = nil
        onChange?(nil)
    }
}

extension TransientActivity.Kind {
    static let allCasesList: [TransientActivity.Kind] = [.charging, .bluetooth, .focus, .timer, .volume, .brightness, .agent, .message, .mail, .lowBattery, .thermal, .memoryPressure, .network, .weatherAlert, .rainSoon, .hello]
}
