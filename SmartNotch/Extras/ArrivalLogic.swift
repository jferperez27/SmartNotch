import Foundation

/// What to show when the user comes back to the Mac (unlock or wake).
enum ArrivalCardKind: Equatable { case none, morning, welcomeBack }

/// The rules for the morning card and "Welcome back". Pure, so each scenario is a unit test.
enum ArrivalLogic {
    struct Settings: Equatable {
        var morning = true
        /// The day starts at this hour; before it, it still counts as the previous day.
        var dayStartHour = 5
        /// The Mac must have been asleep or locked at least this long.
        var morningMinAway: TimeInterval = 4 * 3600
        /// Don't show the morning card after noon.
        var morningOffAfterNoon = false
        var welcomeBack = true
        var welcomeBackMinAway: TimeInterval = 45 * 60
        /// "During the day" for Welcome back: from day start until this hour.
        var dayEndHour = 22
    }

    /// The day a moment belongs to, with the day starting at `dayStartHour` ("2026-12-17").
    static func logicalDay(_ date: Date, dayStartHour: Int, calendar: Calendar = .current) -> String {
        let shifted = calendar.date(byAdding: .hour, value: -dayStartHour, to: date) ?? date
        let c = calendar.dateComponents([.year, .month, .day], from: shifted)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }

    /// - Morning card: the first return of a new day (a day start fell while away), after at least
    ///   `morningMinAway`, not already shown today, and (optionally) before noon.
    /// - Welcome back: otherwise, after `welcomeBackMinAway` during the day. Never instead of a
    ///   morning card that is due.
    static func decide(awaySince: Date, now: Date, lastMorningDay: String?, settings s: Settings,
                       calendar: Calendar = .current) -> ArrivalCardKind {
        let away = now.timeIntervalSince(awaySince)
        guard away > 0 else { return .none }
        let today = logicalDay(now, dayStartHour: s.dayStartHour, calendar: calendar)
        let hour = calendar.component(.hour, from: now)
        let crossedDayStart = logicalDay(awaySince, dayStartHour: s.dayStartHour, calendar: calendar) != today
        if s.morning, crossedDayStart, away >= s.morningMinAway, lastMorningDay != today,
           !(s.morningOffAfterNoon && hour >= 12) {
            return .morning
        }
        let daytime = hour >= s.dayStartHour && hour < s.dayEndHour
        if s.welcomeBack, away >= s.welcomeBackMinAway, daytime { return .welcomeBack }
        return .none
    }

    static func greeting(at date: Date, calendar: Calendar = .current) -> String {
        switch calendar.component(.hour, from: date) {
        case 0..<12: return "Good morning"
        case 12..<17: return "Good afternoon"
        default: return "Good evening"
        }
    }

    /// "Alex Rivera" → "Alex"; empty → nil.
    static func firstName(_ fullName: String) -> String? {
        fullName.split(whereSeparator: { $0 == " " }).first.map(String.init)
    }

    /// "1 h 20 min", "45 min", "9 h".
    static func durationText(_ t: TimeInterval) -> String {
        let m = Int(t / 60)
        if m < 60 { return "\(m) min" }
        let h = m / 60, r = m % 60
        return r == 0 || h >= 6 ? "\(h) h" : "\(h) h \(r) min"
    }
}

/// What SmartNotch itself saw while the user was away: its own alerts, nothing read from other
/// apps' notifications. Bounded.
struct AwayLog: Equatable {
    enum Entry: Equatable {
        case message(from: String)
        case mail(from: String)
        case agent(name: String, state: AgentStatus.State)
        case weather(event: String)
    }

    private(set) var entries: [Entry] = []
    /// When each entry was recorded, in step with `entries`.
    private var times: [Date] = []
    static let limit = 100

    mutating func record(_ e: Entry, at date: Date = Date()) {
        entries.append(e)
        times.append(date)
        let extra = entries.count - Self.limit
        if extra > 0 { entries.removeFirst(extra); times.removeFirst(extra) }
    }

    mutating func clear() { entries = []; times = [] }
    var isEmpty: Bool { entries.isEmpty }

    /// What the card draws: messages and mail as counts with who sent them, each agent's last
    /// state, and each weather event once.
    var items: [RecapItem] {
        var out: [RecapItem] = []
        let messages = entries.compactMap { if case .message(let f) = $0 { return f } else { return nil } }
        if !messages.isEmpty { out.append(RecapItem(kind: .messages, count: messages.count, detail: Self.who(messages))) }
        let mails = entries.compactMap { if case .mail(let f) = $0 { return f } else { return nil } }
        if !mails.isEmpty { out.append(RecapItem(kind: .mail, count: mails.count, detail: Self.who(mails))) }
        var agentLast: [(String, AgentStatus.State)] = []
        for case .agent(let name, let state) in entries {
            agentLast.removeAll { $0.0 == name }
            agentLast.append((name, state))
        }
        for (name, state) in agentLast {
            switch state {
            case .waiting: out.append(RecapItem(kind: .agentWaiting, count: 1, detail: name))
            case .failed: out.append(RecapItem(kind: .agentFailed, count: 1, detail: name))
            case .done: out.append(RecapItem(kind: .agentDone, count: 1, detail: name))
            default: continue
            }
        }
        var events: [String] = []
        for case .weather(let e) in entries where !events.contains(e) { events.append(e) }
        out += events.map { RecapItem(kind: .weather, count: 1, detail: $0) }
        return out
    }

    /// Each thing worth a mark on the welcome-back arc, with when it happened: every message and
    /// email, each agent's last state, and each weather event's first notice.
    var moments: [AwayMoment] {
        var out: [AwayMoment] = []
        for (i, e) in entries.enumerated() {
            let at = times[i]
            switch e {
            case .message(let from): out.append(AwayMoment(kind: .messages, detail: from, at: at))
            case .mail(let from): out.append(AwayMoment(kind: .mail, detail: from, at: at))
            case .weather(let event):
                if !entries[..<i].contains(e) { out.append(AwayMoment(kind: .weather, detail: event, at: at)) }
            case .agent(let name, let state):
                let later = entries[(i + 1)...].contains { if case .agent(name, _) = $0 { return true } else { return false } }
                guard !later else { continue }
                switch state {
                case .done: out.append(AwayMoment(kind: .agentDone, detail: name, at: at))
                case .waiting: out.append(AwayMoment(kind: .agentWaiting, detail: name, at: at))
                case .failed: out.append(AwayMoment(kind: .agentFailed, detail: name, at: at))
                default: continue
                }
            }
        }
        return out
    }

    /// The same as sentences: "3 messages from Ana, Ben", "build is waiting for you", "Tornado Warning".
    var summary: [String] { items.map(\.line) }

    private static func who(_ senders: [String]) -> String {
        var unique: [String] = []
        for s in senders where !unique.contains(s) { unique.append(s) }
        return unique.prefix(3).joined(separator: ", ") + (unique.count > 3 ? " and \(unique.count - 3) more" : "")
    }
}

/// One thing that happened while the user was away, and when.
struct AwayMoment: Equatable, Hashable {
    var kind: RecapItem.Kind
    /// Who sent it, the agent's name, or the weather event.
    var detail: String
    var at: Date
}

/// What happened while the user was away, grouped by kind, as the card shows it.
struct RecapItem: Equatable, Hashable {
    enum Kind: Hashable { case messages, mail, agentDone, agentWaiting, agentFailed, weather }
    var kind: Kind
    var count: Int
    /// Who sent it, the agent's name, or the weather event.
    var detail: String

    var line: String {
        switch kind {
        case .messages: return "\(count) \(count == 1 ? "message" : "messages") from \(detail)"
        case .mail: return "\(count) \(count == 1 ? "email" : "emails") from \(detail)"
        case .agentDone: return "\(detail) finished"
        case .agentWaiting: return "\(detail) is waiting for you"
        case .agentFailed: return "\(detail) failed"
        case .weather: return detail
        }
    }
}
