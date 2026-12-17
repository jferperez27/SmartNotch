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
    var onChange: ((TransientActivity?) -> Void)?

    func register(_ kind: TransientActivity.Kind, source: ActivityEventSource) {
        if enabled.contains(kind) { sources[kind]?.stop() }
        sources[kind] = source
        subscriptions[kind] = source.events.sink { [weak self] in self?.present($0) }
        if enabled.contains(kind) { source.start() }
    }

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
        current = activity
        onChange?(activity)
        clearTask?.cancel()
        clearTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(activity.duration * 1e9))
            guard !Task.isCancelled else { return }
            self?.dismiss()
        }
    }

    func dismiss() {
        clearTask?.cancel(); clearTask = nil
        guard current != nil else { return }
        current = nil
        onChange?(nil)
    }
}

extension TransientActivity.Kind {
    static let allCasesList: [TransientActivity.Kind] = [.charging, .bluetooth, .focus, .timer, .volume, .brightness, .agent, .message, .mail]
}
