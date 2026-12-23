import Foundation

/// The calendar page's reading of a week: its days, what a moment looks like, and how
/// overlapping events share the tape. Pure.
struct CalendarWeek {
    static let dayCount = 7

    let days: [DateInterval]
    /// Timed events you haven't declined, by start.
    let timed: [CalendarEvent]
    let allDay: [CalendarEvent]
    let calendar: Calendar

    init(_ events: [CalendarEvent], now: Date, calendar: Calendar = .current) {
        self.calendar = calendar
        days = Self.days(from: now, calendar: calendar)
        let going = events.filter { !$0.isDeclined }
        timed = going.filter { !$0.isAllDay }.sorted { ($0.start, $0.end) < ($1.start, $1.end) }
        allDay = going.filter(\.isAllDay)
    }

    /// Today and the six days after it. Days are calendar days, so one may last 23 or 25 hours.
    static func days(from now: Date, calendar: Calendar = .current) -> [DateInterval] {
        let today = calendar.startOfDay(for: now)
        let starts = (0...dayCount).map { calendar.date(byAdding: .day, value: $0, to: today) ?? today.addingTimeInterval(Double($0) * 86400) }
        return zip(starts, starts.dropFirst()).map { DateInterval(start: $0, end: $1) }
    }

    func dayIndex(of date: Date) -> Int {
        days.lastIndex { $0.start <= date } ?? 0
    }

    /// Keeps the needle inside the week.
    func clamped(_ date: Date) -> Date {
        min(max(date, days[0].start), days[days.count - 1].end.addingTimeInterval(-60))
    }

    func timed(on day: Int) -> [CalendarEvent] {
        timed.filter { $0.start < days[day].end && $0.end > days[day].start }
    }

    func allDay(on day: Int) -> [CalendarEvent] {
        allDay.filter { $0.start < days[day].end && $0.end > days[day].start }
    }

    /// Where the needle goes when a day is picked: just before its first event, or mid-morning.
    func opening(of day: Int) -> Date {
        guard let first = timed.first(where: { days[day].contains($0.start) && $0.start < days[day].end }) else {
            return calendar.date(bySettingHour: 9, minute: 0, second: 0, of: days[day].start) ?? days[day].start
        }
        return max(days[day].start, first.start.addingTimeInterval(-1800))
    }

    // MARK: Status

    struct Status: Equatable {
        /// "Free until 11:30 AM", or the event's title while it's on.
        var headline: String
        var detail: String
        /// What's on, else what's next that day: the one Join and the place belong to.
        var event: CalendarEvent?
        var busy: Bool
    }

    /// `at` is nil while the needle rests on now.
    func status(at: Date?, now: Date, time: (Date) -> String, day: (Date) -> String) -> Status {
        let t = at ?? now, index = dayIndex(of: t), end = days[index].end
        let current = timed.last { $0.start <= t && $0.end > t }
        let next = timed.first { $0.start > t && $0.start < end }
        // Away from now, say which moment this is.
        let prefix = at.map { "\(day($0)) \(time($0)). " } ?? ""
        if let current {
            let then = at != nil ? "" : next.map { ", then \($0.title) at \(time($0.start))" } ?? ""
            return Status(headline: current.title, detail: "\(prefix)Until \(time(current.end))\(then)", event: current, busy: true)
        }
        if let next {
            let detail = at == nil ? "\(next.title) is next, in \(Self.span(next.start.timeIntervalSince(now)))" : "\(prefix)Next: \(next.title)"
            return Status(headline: "Free until \(time(next.start))", detail: detail, event: next, busy: false)
        }
        let any = !timed(on: index).isEmpty
        let headline = !any ? "Nothing planned" : index == 0 ? "Nothing else today" : "Nothing after this"
        let detail: String
        if at != nil { detail = "\(day(t)) \(time(t))" }
        else if let later = timed.first(where: { $0.start >= end }) { detail = "Next: \(later.title), \(day(later.start)) \(time(later.start))" }
        else { detail = "Nothing in the next week" }
        return Status(headline: headline, detail: detail, event: nil, busy: false)
    }

    static func span(_ seconds: TimeInterval) -> String {
        let m = max(1, Int((seconds / 60).rounded(.up)))
        return m < 60 ? "\(m) min" : StatFormat.duration(minutes: m)
    }

    // MARK: Tape

    struct Block: Equatable, Identifiable {
        var event: CalendarEvent
        /// Overlapping events are stacked: this one's row, of how many.
        var lane: Int
        var lanes: Int
        /// Recurring events share an identifier, so the start is part of it.
        var id: String { MeetingAlertLogic.key(event) }
    }

    func blocks() -> [Block] {
        var out: [Block] = [], cluster: [Block] = [], laneEnds: [Date] = [], clusterEnd = Date.distantPast
        func close() {
            out += cluster.map { Block(event: $0.event, lane: $0.lane, lanes: laneEnds.count) }
            cluster = []; laneEnds = []
        }
        for e in timed {
            if e.start >= clusterEnd { close() }
            let lane = laneEnds.firstIndex { $0 <= e.start } ?? laneEnds.count
            if lane == laneEnds.count { laneEnds.append(e.end) } else { laneEnds[lane] = e.end }
            cluster.append(Block(event: e, lane: lane, lanes: 1))
            clusterEnd = max(clusterEnd, e.end)
        }
        close()
        return out
    }

    // MARK: Day columns

    /// The hours a day column covers; anything earlier or later sits at its edge.
    static let columnHours = 7.0...22.0

    /// Top and bottom of an event in its day's column, 0…1.
    func column(_ e: CalendarEvent, on day: Int) -> (top: Double, bottom: Double) {
        (columnPosition(e.start, on: day), columnPosition(e.end, on: day))
    }

    func columnPosition(_ date: Date, on day: Int) -> Double {
        if date < days[day].start { return 0 }
        if date >= days[day].end { return 1 }
        let c = calendar.dateComponents([.hour, .minute], from: date)
        let h = Double(c.hour ?? 0) + Double(c.minute ?? 0) / 60
        return min(1, max(0, (h - Self.columnHours.lowerBound) / (Self.columnHours.upperBound - Self.columnHours.lowerBound)))
    }
}
