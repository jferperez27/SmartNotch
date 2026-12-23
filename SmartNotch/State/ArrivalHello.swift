import CoreGraphics
import Foundation

/// What the wings say when you come back, before anything opens.
struct ArrivalHello: Equatable {
    var welcomeBack: Bool
    var night: Bool
    /// "Morning, Alex" / "Welcome back".
    var greeting: String
    /// Replaces the greeting after a moment: "Standup at 9:30 AM". Nil keeps the greeting.
    var fact: String?
    /// Beside the emblem: the temperature (morning). Welcome back counts up `away` instead.
    var detail: String?
    var away: TimeInterval = 0
    /// Welcome back: kinds of things missed, shown as badges.
    var missed: [RecapItem.Kind] = []
    /// There's a full greeting behind it, so the ⌘ hint shows. The introduction's hello has none.
    var offersMore = true
    /// The notch itself says it, with its own face instead of the sun. It has just woken up, so nothing
    /// rolls out: this is where the wake-up animation ends.
    var awake = false

    init(brief b: MorningBrief, now: Date, calendar: Calendar = .current) {
        welcomeBack = b.kind == .welcomeBack
        night = Self.isNight(now, calendar: calendar)
        greeting = Self.short(b.title)
        away = b.away
        detail = b.weather?.temperature
        var kinds: [RecapItem.Kind] = []
        for r in b.recap where !kinds.contains(r.kind) { kinds.append(r.kind) }
        if welcomeBack { missed = Array(kinds.prefix(3)) }
        fact = Self.fact(b, now: now)
    }

    /// "Good morning, Alex" → "Morning, Alex".
    static func short(_ title: String) -> String {
        guard title.hasPrefix("Good ") else { return title }
        let rest = title.dropFirst(5)
        return rest.prefix(1).uppercased() + rest.dropFirst()
    }

    static func isNight(_ now: Date, calendar: Calendar = .current) -> Bool {
        TileLogic.isNight(now, calendar: calendar)
    }

    /// The next event, else reminders due, else what was missed, else the conditions.
    static func fact(_ b: MorningBrief, now: Date) -> String? {
        let f = Date.FormatStyle.dateTime.hour().minute()
        if b.kind == .welcomeBack {
            if let title = b.calendar?.nextTitle, let start = b.calendar?.nextStart, start > now {
                return "\(clip(title)) in \(ArrivalLogic.durationText(max(60, start.timeIntervalSince(now).rounded(.up))))"
            }
        } else if let next = b.calendar?.spans.first(where: { $0.start > now }) {
            return "\(clip(next.title)) at \(next.start.formatted(f))"
        }
        if !b.remindersDue.isEmpty { return b.remindersDue.count == 1 ? "1 reminder due" : "\(b.remindersDue.count) reminders due" }
        if let r = b.recap.first { return clip(r.line, 26) }
        return b.weather?.condition
    }

    static func clip(_ s: String, _ limit: Int = 16) -> String {
        s.count <= limit ? s : s.prefix(limit - 1).trimmingCharacters(in: .whitespaces) + "…"
    }

    static let emblem: CGFloat = 18
    static let maxWing: CGFloat = 200

    /// Both wings share one width, so the shape stays centered under the camera.
    var wingWidth: CGFloat {
        let text = max(TitleRoom.measure(greeting), fact.map(TitleRoom.measure) ?? 0)
        let right = WingsContainer.edgeInset + text + 12
        let beside = welcomeBack ? max(TitleRoom.measure(ArrivalLogic.durationText(away)), CGFloat(missed.count) * 18)
                                 : detail.map(TitleRoom.measure) ?? 0
        // Edge, emblem, what's beside it, the ⌘ key, and air before the camera.
        let left = WingsContainer.edgeInset + Self.emblem + 8 + beside + 8 + 18 + 8
        return min(Self.maxWing, max(100, ceil(max(left, right))))
    }
}
