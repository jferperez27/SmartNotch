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
    /// You declined the invitation.
    var isDeclined = false
}

enum CalendarAccess: Equatable { case unknown, granted, denied }

@MainActor
protocol CalendarProvider: AnyObject {
    /// Today from midnight and the six days after it, by start time.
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
                                "around.co", "chime.aws", "facetime.apple.com"]

    /// First recognisable video-meeting URL in the event's URL field, then notes, then location.
    static func link(from fields: [String?]) -> URL? {
        guard let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue) else { return nil }
        for field in fields.compactMap({ $0 }) where !field.isEmpty {
            let range = NSRange(field.startIndex..., in: field)
            for match in detector.matches(in: field, range: range) {
                guard let url = match.url, let scheme = url.scheme, ["http", "https"].contains(scheme) else { continue }
                if isMeeting(unwrapped(url)) { return url }
            }
        }
        return nil
    }

    /// Judged by the site the link goes to, not by what's in it: anyone can send an invitation, and
    /// "https://evil.example/?zoom.us" must not get a Join button.
    static func isMeeting(_ url: URL) -> Bool {
        guard let host = url.host?.lowercased() else { return false }
        if on(host, "slack.com") { return url.path.lowercased().contains("/huddle") }
        return hosts.contains { on(host, $0) }
    }

    private static func on(_ host: String, _ domain: String) -> Bool { host == domain || host.hasSuffix("." + domain) }

    /// Outlook and Google wrap links in invitations; look at where they lead.
    private static func unwrapped(_ url: URL) -> URL {
        guard let host = url.host?.lowercased() else { return url }
        let parameter: String
        if on(host, "safelinks.protection.outlook.com") { parameter = "url" }
        else if host == "www.google.com" || host == "google.com", url.path == "/url" { parameter = "q" }
        else { return url }
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems
        return items?.first { $0.name == parameter }?.value.flatMap(URL.init(string:)) ?? url
    }
}

/// "Meeting starting soon": one peek per event occurrence, `lead` before it starts. Pure.
enum MeetingAlertLogic {
    /// Identifies one occurrence (recurring events share an identifier across occurrences).
    static func key(_ e: CalendarEvent) -> String { "\(e.id)@\(Int(e.start.timeIntervalSince1970))" }

    static func eligible(_ e: CalendarEvent) -> Bool { !e.isAllDay && !e.isDeclined }

    /// The event to announce now: eligible, within `lead` of its start and not started yet, not
    /// announced before. If several qualify, the one starting first.
    static func due(_ events: [CalendarEvent], now: Date, lead: TimeInterval, announced: Set<String>) -> CalendarEvent? {
        events.filter { eligible($0) && $0.start.addingTimeInterval(-lead) <= now && now < $0.start && !announced.contains(key($0)) }
            .min { $0.start < $1.start }
    }

    /// When the next event crosses its lead time, so the service can sleep until then.
    static func nextCheck(_ events: [CalendarEvent], now: Date, lead: TimeInterval) -> Date? {
        events.filter(eligible).map { $0.start.addingTimeInterval(-lead) }.filter { $0 > now }.min()
    }
}

enum CalendarLogic {
    /// How far ahead "what's next" looks; only the calendar page shows the rest of the week.
    static let soonWindow: TimeInterval = 36 * 3600

    static func soon(_ events: [CalendarEvent], now: Date) -> [CalendarEvent] {
        events.filter { $0.end > now.addingTimeInterval(-grace) && $0.start < now.addingTimeInterval(soonWindow) }
    }

    /// When the next event comes within `soonWindow`.
    static func nextSoon(_ events: [CalendarEvent], now: Date) -> Date? {
        events.map { $0.start.addingTimeInterval(-soonWindow) }.filter { $0 >= now }.min()?.addingTimeInterval(1)
    }

    static let window: TimeInterval = 15 * 60
    /// The Join button stays useful for a few minutes after the start time.
    static let grace: TimeInterval = 5 * 60

    /// The event that deserves the peek: starting within 15 minutes, or started under 5 minutes ago.
    static func imminent(_ events: [CalendarEvent], now: Date) -> CalendarEvent? {
        events.filter { !$0.isAllDay && !$0.isDeclined && $0.start <= now.addingTimeInterval(window) && now < $0.start.addingTimeInterval(grace) }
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
    private var observers: [NSObjectProtocol] = []

    func start() {
        guard store == nil else { return }
        let store = EKEventStore()
        self.store = store
        Task { [weak self] in
            let granted = (try? await store.requestFullAccessToEvents()) ?? false
            guard let self, self.store === store else { return }
            access = granted ? .granted : .denied
            if granted {
                // Midnight brings a new last day into the week.
                observers = [(Notification.Name.EKEventStoreChanged, store as Any?), (.NSCalendarDayChanged, nil)].map { name, object in
                    NotificationCenter.default.addObserver(forName: name, object: object, queue: .main) { [weak self] _ in
                        MainActor.assumeIsolated { self?.reload() }
                    }
                }
                reload()
            } else {
                subject.send()
            }
        }
    }

    func stop() {
        observers.forEach(NotificationCenter.default.removeObserver)
        observers = []
        store = nil
        events = []
    }

    private func reload() {
        guard let store else { return }
        let days = CalendarWeek.days(from: Date())
        let pred = store.predicateForEvents(withStart: days.first!.start, end: days.last!.end, calendars: nil)
        events = store.events(matching: pred)
            .filter { $0.status != .canceled }
            .sorted { $0.startDate < $1.startDate }
            .map { e in
                CalendarEvent(id: e.eventIdentifier ?? UUID().uuidString, title: e.title ?? "Event", start: e.startDate, end: e.endDate,
                              location: e.location,
                              joinURL: MeetingLinkExtractor.link(from: [e.url?.absoluteString, e.notes, e.location]),
                              isAllDay: e.isAllDay,
                              isDeclined: e.attendees?.first(where: \.isCurrentUser)?.participantStatus == .declined)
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
    func addEvent(inMinutes minutes: Double, title: String = "Design review", link: Bool = true) {
        let start = Date().addingTimeInterval(minutes * 60)
        setEvents(events + [CalendarEvent(id: UUID().uuidString, title: title, start: start, end: start.addingTimeInterval(1800),
                                          location: link ? nil : "Riverton Café, 2nd floor",
                                          joinURL: link ? URL(string: "https://zoom.us/j/123456789") : nil)])
    }
}
