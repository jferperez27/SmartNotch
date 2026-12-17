import Foundation
import Combine

/// Wraps a `CalendarProvider`; computes which event is "imminent" and sleeps until exactly
/// the next moment that answer could change (no polling).
@MainActor
final class CalendarService: ObservableObject {
    @Published private(set) var events: [CalendarEvent] = []
    @Published private(set) var imminent: CalendarEvent?
    @Published private(set) var access: CalendarAccess = .unknown

    private(set) var provider: CalendarProvider
    var now: () -> Date = Date.init
    /// Fired when a new event enters the 15-minute window.
    var onEventBecameImminent: ((CalendarEvent) -> Void)?

    private var cancellable: AnyCancellable?
    private var boundaryTask: Task<Void, Never>?
    private(set) var isRunning = false

    init(provider: CalendarProvider) {
        self.provider = provider
    }

    func setEnabled(_ on: Bool) {
        guard on != isRunning else { return }
        isRunning = on
        if on {
            cancellable = provider.updates.sink { [weak self] in self?.refresh() }
            provider.start()
        } else {
            provider.stop()
            cancellable = nil
            boundaryTask?.cancel(); boundaryTask = nil
            events = []; imminent = nil
        }
    }

    func use(_ newProvider: CalendarProvider) {
        let wasRunning = isRunning
        setEnabled(false)
        provider = newProvider
        setEnabled(wasRunning)
    }

    func refresh() {
        events = provider.events
        access = provider.access
        let previous = imminent?.id
        imminent = CalendarLogic.imminent(events, now: now())
        if let imminent, imminent.id != previous { onEventBecameImminent?(imminent) }
        scheduleBoundary()
    }

    private func scheduleBoundary() {
        boundaryTask?.cancel()
        guard let next = CalendarLogic.nextBoundary(events, now: now()) else { return }
        boundaryTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(max(0.1, next.timeIntervalSince(self?.now() ?? Date())) * 1e9))
            guard !Task.isCancelled else { return }
            self?.refresh()
        }
    }
}
