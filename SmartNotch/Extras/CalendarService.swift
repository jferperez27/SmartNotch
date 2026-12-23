import Foundation
import Combine

/// Wraps a `CalendarProvider`; computes which event is "imminent" and sleeps until exactly
/// the next moment that answer could change (no polling).
@MainActor
final class CalendarService: ObservableObject {
    /// What's on now and over the next day and a half.
    @Published private(set) var events: [CalendarEvent] = []
    /// Everything from this morning through six days from now, for the calendar page.
    @Published private(set) var week: [CalendarEvent] = []
    @Published private(set) var imminent: CalendarEvent?
    @Published private(set) var access: CalendarAccess = .unknown

    private(set) var provider: CalendarProvider
    var now: () -> Date = Date.init
    /// Fired when a new event enters the 15-minute window.
    var onEventBecameImminent: ((CalendarEvent) -> Void)?
    /// How long before a meeting to announce it; nil = don't.
    var meetingLead: TimeInterval? { didSet { if meetingLead != oldValue, isRunning { refresh() } } }
    /// Fired once per event occurrence, `meetingLead` before it starts.
    var onMeetingSoon: ((CalendarEvent) -> Void)?
    private(set) var announcedMeetings: Set<String> = []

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
            events = []; week = []; imminent = nil
        }
    }

    func use(_ newProvider: CalendarProvider) {
        let wasRunning = isRunning
        setEnabled(false)
        provider = newProvider
        setEnabled(wasRunning)
    }

    func refresh() {
        week = provider.events
        events = CalendarLogic.soon(week, now: now())
        access = provider.access
        let previous = imminent?.id
        imminent = CalendarLogic.imminent(events, now: now())
        if let imminent, imminent.id != previous { onEventBecameImminent?(imminent) }
        if let lead = meetingLead {
            // Only remember occurrences still in the list, so the set never grows.
            announcedMeetings.formIntersection(events.map(MeetingAlertLogic.key))
            if let due = MeetingAlertLogic.due(events, now: now(), lead: lead, announced: announcedMeetings) {
                announcedMeetings.insert(MeetingAlertLogic.key(due))
                onMeetingSoon?(due)
            }
        }
        scheduleBoundary()
    }

    private func scheduleBoundary() {
        boundaryTask?.cancel()
        let meeting = meetingLead.flatMap { MeetingAlertLogic.nextCheck(events, now: now(), lead: $0) }
        guard let next = [CalendarLogic.nextBoundary(events, now: now()), CalendarLogic.nextSoon(week, now: now()), meeting].compactMap({ $0 }).min() else { return }
        boundaryTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(max(0.1, next.timeIntervalSince(self?.now() ?? Date())) * 1e9))
            guard !Task.isCancelled else { return }
            self?.refresh()
        }
    }
}
