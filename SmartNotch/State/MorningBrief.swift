import Foundation

/// Everything the morning card (or the smaller Welcome back card) shows. Each section is
/// optional and only appears when it has something to say.
struct MorningBrief: Equatable {
    var kind: ArrivalCardKind
    /// "Good morning, Alex" / "Welcome back".
    var title: String
    /// "Thursday, December 17" (morning) or "You were away 1 h 20 min" (welcome back).
    var subtitle: String
    var weather: WeatherLine?
    var calendar: CalendarSummary?
    var remindersDue: [String] = []
    var recap: [RecapItem] = []
    /// Welcome back: the same things one by one, with when they happened.
    var moments: [AwayMoment] = []
    /// Already seen: open straight to the finished card, without the wake-up.
    var settled = false
    /// The moment to draw the card for; nil is the real time. Set by demos.
    var asOf: Date?
    /// How long the user was away (Welcome back counts up to it).
    var away: TimeInterval = 0
    /// Shown only when low and unplugged.
    var batteryPercent: Int?

    struct WeatherLine: Equatable {
        var temperature: String
        var condition: String
        var symbol: String
        var high: String?
    }

    struct CalendarSummary: Equatable {
        var count: Int
        var first: String?
        var firstTime: Date?
        var freeStretches: [String]
        /// Welcome back: "Next: Design review at 2:30 PM".
        var next: String?
        /// Today's events for the day-timeline bar (morning).
        var spans: [Span] = []
        /// Welcome back: the next event, drawn as a countdown.
        var nextTitle: String?
        var nextStart: Date?
    }

    struct Span: Equatable, Hashable {
        var title: String
        var start: Date
        var end: Date
    }
}

enum MorningBriefBuilder {
    /// Today's remaining (morning) or upcoming (welcome back) events, with notable free time.
    static func calendar(_ events: [CalendarEvent], now: Date, dayStartHour: Int, kind: ArrivalCardKind,
                         calendar cal: Calendar = .current) -> MorningBrief.CalendarSummary? {
        let dayEnd = endOfDay(now, dayStartHour: dayStartHour, calendar: cal)
        let today = events.filter { !$0.isAllDay && !$0.isDeclined && $0.end > now && $0.start < dayEnd }
            .sorted { $0.start < $1.start }
        let f = Date.FormatStyle.dateTime.hour().minute()
        if kind == .welcomeBack {
            guard let next = today.first(where: { $0.start > now }) else { return nil }
            return MorningBrief.CalendarSummary(count: today.count, first: nil, firstTime: nil, freeStretches: [],
                                                next: "Next: \(next.title) at \(next.start.formatted(f))",
                                                nextTitle: next.title, nextStart: next.start)
        }
        guard !today.isEmpty else { return nil }
        return MorningBrief.CalendarSummary(count: today.count, first: today[0].title, firstTime: today[0].start,
                                            freeStretches: freeStretches(today, now: now, calendar: cal), next: nil,
                                            spans: today.map { MorningBrief.Span(title: $0.title, start: $0.start, end: $0.end) })
    }

    /// Gaps of at least `minimum` between events in working hours (9–18), as "Free 1–3 PM".
    static func freeStretches(_ events: [CalendarEvent], now: Date, minimum: TimeInterval = 2 * 3600,
                              calendar cal: Calendar = .current) -> [String] {
        guard let open = cal.date(bySettingHour: 9, minute: 0, second: 0, of: now),
              let close = cal.date(bySettingHour: 18, minute: 0, second: 0, of: now) else { return [] }
        var cursor = max(open, now)
        var out: [String] = []
        let f = Date.FormatStyle.dateTime.hour().minute()
        func gap(until end: Date) {
            let e = min(end, close)
            if e.timeIntervalSince(cursor) >= minimum { out.append("Free \(cursor.formatted(f))–\(e.formatted(f))") }
        }
        for ev in events.sorted(by: { $0.start < $1.start }) {
            if ev.start > cursor { gap(until: ev.start) }
            cursor = max(cursor, ev.end)
            if cursor >= close { break }
        }
        if cursor < close { gap(until: close) }
        return Array(out.prefix(2))
    }

    /// The hours the timeline bar covers: 8 AM–6 PM, widened to fit the day's events, whole hours.
    static func timelineWindow(_ spans: [MorningBrief.Span], now: Date, calendar cal: Calendar = .current) -> ClosedRange<Date> {
        let open = cal.date(bySettingHour: 8, minute: 0, second: 0, of: now) ?? now
        let close = cal.date(bySettingHour: 18, minute: 0, second: 0, of: now) ?? now
        let lo = min(open, spans.map(\.start).min() ?? open)
        let hi = max(close, spans.map(\.end).max() ?? close)
        let floorHour = cal.dateInterval(of: .hour, for: lo)?.start ?? lo
        let ceilHour = cal.dateInterval(of: .hour, for: hi.addingTimeInterval(-1))?.end ?? hi
        return floorHour...ceilHour
    }

    static func endOfDay(_ now: Date, dayStartHour: Int, calendar cal: Calendar = .current) -> Date {
        let shifted = cal.date(byAdding: .hour, value: -dayStartHour, to: now) ?? now
        let startOfLogical = cal.startOfDay(for: shifted)
        return cal.date(byAdding: .hour, value: 24 + dayStartHour, to: startOfLogical) ?? now.addingTimeInterval(86400)
    }

    static func weather(_ r: WeatherReport?) -> MorningBrief.WeatherLine? {
        guard let r else { return nil }
        return MorningBrief.WeatherLine(temperature: WeatherText.temperature(r.temperature, r.unit), condition: r.condition.text,
                                        symbol: r.condition.symbol, high: r.high.map { WeatherText.temperature($0, r.unit) })
    }

    /// Low and unplugged only: otherwise the battery isn't news.
    static func battery(_ b: BatteryStats?, lowAt threshold: Int) -> Int? {
        guard let b, !b.isPluggedIn else { return nil }
        let p = Int(b.percent.rounded())
        return p <= threshold ? p : nil
    }
}
