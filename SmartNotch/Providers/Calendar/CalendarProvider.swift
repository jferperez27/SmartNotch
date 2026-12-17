import Foundation
import Combine
import EventKit

struct CalendarEvent: Equatable, Identifiable {
    var id: String
    var title: String
    var start: Date
    var end: Date
    var location: String?
    var joinURL: URL?
    var isAllDay = false
}

enum CalendarAccess: Equatable { case unknown, granted, denied }

@MainActor
protocol CalendarProvider: AnyObject {
    var events: [CalendarEvent] { get }
    var access: CalendarAccess { get }
    var updates: AnyPublisher<Void, Never> { get }
    /// Starts observing. Must not touch EventKit (or prompt) before this is called.
    func start()
    func stop()
}

enum MeetingLinkExtractor {
    private static let hosts = ["zoom.us", "zoom.com", "zoomgov.com", "meet.google.com", "teams.microsoft.com", "teams.live.com",
                                "webex.com", "whereby.com", "meet.jit.si", "gotomeeting.com", "gotomeet.me", "bluejeans.com",
                                "around.co", "chime.aws", "slack.com/huddle", "facetime.apple.com"]

    /// First recognisable video-meeting URL in the event's URL field, then notes, then location.
    static func link(from fields: [String?]) -> URL? {
        guard let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue) else { return nil }
        for field in fields.compactMap({ $0 }) where !field.isEmpty {
            let range = NSRange(field.startIndex..., in: field)
            for match in detector.matches(in: field, range: range) {
                guard let url = match.url, let scheme = url.scheme, ["http", "https"].contains(scheme) else { continue }
                let s = url.absoluteString.lowercased()
                if hosts.contains(where: { s.contains($0) }) { return url }
            }
        }
        return nil
    }
}

enum CalendarLogic {
    static let window: TimeInterval = 15 * 60
    /// The Join button stays useful for a few minutes after the start time.
    static let grace: TimeInterval = 5 * 60

    /// The event that deserves the peek: starting within 15 minutes, or started under 5 minutes ago.
    static func imminent(_ events: [CalendarEvent], now: Date) -> CalendarEvent? {
        events.filter { !$0.isAllDay && $0.start <= now.addingTimeInterval(window) && now < $0.start.addingTimeInterval(grace) }
            .min { $0.start < $1.start }
    }

    /// When the imminent-state could next change, so the UI can sleep until exactly then.
    static func nextBoundary(_ events: [CalendarEvent], now: Date) -> Date? {
        events.filter { !$0.isAllDay }.flatMap { [$0.start.addingTimeInterval(-window), $0.start.addingTimeInterval(grace)] }
            .filter { $0 > now }.min()
    }

    static func countdownText(until start: Date, now: Date) -> String {
        let secs = Int(start.timeIntervalSince(now).rounded(.up))
        if secs <= 0 { return "now" }
        if secs < 60 { return "in \(secs)s" }
        return "in \((secs + 59) / 60) min"
    }
}

@MainActor
final class EventKitCalendarProvider: CalendarProvider {
    private(set) var events: [CalendarEvent] = []
    private(set) var access: CalendarAccess = .unknown
    private let subject = PassthroughSubject<Void, Never>()
    var updates: AnyPublisher<Void, Never> { subject.eraseToAnyPublisher() }
    private var store: EKEventStore?
    private var observer: NSObjectProtocol?

    func start() {
        guard store == nil else { return }
        let store = EKEventStore()
        self.store = store
        Task { [weak self] in
            let granted = (try? await store.requestFullAccessToEvents()) ?? false
            guard let self, self.store === store else { return }
            access = granted ? .granted : .denied
            if granted {
                observer = NotificationCenter.default.addObserver(forName: .EKEventStoreChanged, object: store, queue: .main) { [weak self] _ in
                    MainActor.assumeIsolated { self?.reload() }
                }
                reload()
            } else {
                subject.send()
            }
        }
    }

    func stop() {
        if let observer { NotificationCenter.default.removeObserver(observer) }
        observer = nil
        store = nil
        events = []
    }

    private func reload() {
        guard let store else { return }
        let now = Date()
        let pred = store.predicateForEvents(withStart: now.addingTimeInterval(-CalendarLogic.grace), end: now.addingTimeInterval(36 * 3600), calendars: nil)
        events = store.events(matching: pred)
            .filter { $0.status != .canceled }
            .sorted { $0.startDate < $1.startDate }
            .map { e in
                CalendarEvent(id: e.eventIdentifier ?? UUID().uuidString, title: e.title ?? "Event", start: e.startDate, end: e.endDate,
                              location: e.location,
                              joinURL: MeetingLinkExtractor.link(from: [e.url?.absoluteString, e.notes, e.location]),
                              isAllDay: e.isAllDay)
            }
        subject.send()
    }
}

@MainActor
final class MockCalendarProvider: CalendarProvider {
    var events: [CalendarEvent] = []
    var access: CalendarAccess = .granted
    private let subject = PassthroughSubject<Void, Never>()
    var updates: AnyPublisher<Void, Never> { subject.eraseToAnyPublisher() }
    private(set) var isRunning = false

    func start() { isRunning = true; subject.send() }
    func stop() { isRunning = false }

    func setEvents(_ e: [CalendarEvent]) { events = e; subject.send() }

    /// An event `minutes` from now with a Zoom link, for the DEBUG menu.
    func addEvent(inMinutes minutes: Double, title: String = "Design review") {
        let start = Date().addingTimeInterval(minutes * 60)
        setEvents(events + [CalendarEvent(id: UUID().uuidString, title: title, start: start, end: start.addingTimeInterval(1800),
                                          location: nil, joinURL: URL(string: "https://zoom.us/j/123456789"))])
    }
}
