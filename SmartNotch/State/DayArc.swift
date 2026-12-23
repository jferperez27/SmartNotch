import CoreGraphics
import Foundation

/// Where things sit on the greeting's arc (0 = left end, 1 = right end). Pure, so the crowded
/// cases are tests rather than surprises.
struct DayArc: Equatable {
    struct Event: Equatable {
        var title: String
        var start: Date
        var u: Double
        /// False when a neighbour's label is too close: the dot stays, its text moves to the tooltip.
        var labelled: Bool
    }

    /// One or more things missed, close enough together to share a badge.
    struct Moment: Equatable {
        var items: [AwayMoment]
        var u: Double
        /// Where in the time away it happened (0–1): when the sun passes it.
        var share: Double

        var title: String {
            if items.count == 1 { return items[0].detail }
            let same = Set(items.map(\.kind)).count == 1
            switch items[0].kind {
            case .messages where same: return "\(items.count) messages"
            case .mail where same: return "\(items.count) emails"
            default: return "\(items.count) things"
            }
        }
        /// Nil when the badge covers different kinds.
        var kind: RecapItem.Kind? { Set(items.map(\.kind)).count == 1 ? items[0].kind : nil }
    }

    var now: Double
    /// Where the sun was when the user left (Welcome back).
    var left: Double?
    var events: [Event] = []
    var moments: [Moment] = []

    /// Widest an event's label may be.
    static let labelWidth: CGFloat = 90
    static let badgeSpacing: CGFloat = 58
    static let backLeft = 0.10, backNow = 0.56

    init(brief b: MorningBrief, now: Date, width: CGFloat, calendar cal: Calendar = .current) {
        let w = Double(max(1, width))
        if b.kind == .welcomeBack {
            // Not to scale: the time away and what's next each get their own stretch, so 45
            // minutes away before an event at 6 PM still reads.
            self.now = Self.backNow
            left = Self.backLeft
            let away = max(1, b.away), since = now.addingTimeInterval(-away)
            for m in b.moments.sorted(by: { $0.at < $1.at }) {
                let share = Ease.clamp(m.at.timeIntervalSince(since) / away)
                // Clear of the sun, which ends up at `backNow`.
                let u = min(Ease.mix(Self.backLeft, Self.backNow, share), Self.backNow - 30 / w)
                if var last = moments.last, (u - last.u) * w < Double(Self.badgeSpacing) {
                    last.items.append(m)
                    moments[moments.count - 1] = last
                } else {
                    moments.append(Moment(items: [m], u: u, share: share))
                }
            }
            if let title = b.calendar?.nextTitle, let start = b.calendar?.nextStart, start > now {
                let ahead = Ease.clamp(start.timeIntervalSince(now) / (4 * 3600), 0.3, 1)
                events = [Event(title: title, start: start, u: Self.backNow + 0.34 * ahead, labelled: true)]
            }
            return
        }
        let spans = b.calendar?.spans ?? []
        let hour = cal.dateInterval(of: .hour, for: now)?.start ?? now
        let lo = hour.addingTimeInterval(-3600)
        let sixPM = cal.date(bySettingHour: 18, minute: 0, second: 0, of: now) ?? now
        let hi = max(sixPM, now.addingTimeInterval(4 * 3600), (spans.map(\.start).max() ?? now).addingTimeInterval(3600))
        let place = { (d: Date) in 0.02 + 0.96 * d.timeIntervalSince(lo) / hi.timeIntervalSince(lo) }
        self.now = place(now)
        var labelsEnd = -Double.infinity
        for s in spans.sorted(by: { $0.start < $1.start }) where s.start >= lo {
            let u = place(s.start), x = u * w
            // Something already under way doesn't take a label from what's still to come.
            let half = Self.labelHalfWidth(s.title)
            let labelled = s.start > now && x - half >= labelsEnd + 8
            if labelled { labelsEnd = x + half }
            events.append(Event(title: s.title, start: s.start, u: u, labelled: labelled))
        }
    }

    /// Half of about how wide a label draws: its title, or the time under a short one.
    static func labelHalfWidth(_ title: String) -> Double { min(Double(labelWidth), max(48, Double(title.count) * 6.2)) / 2 }

    /// How wide the nth missed thing's label may be without touching its neighbours'.
    func momentRoom(_ i: Int, width: CGFloat) -> CGFloat {
        var gap = 2 * (now - moments[i].u) * Double(width) + 24   // the sun has no label of its own
        if i > 0 { gap = min(gap, (moments[i].u - moments[i - 1].u) * Double(width)) }
        if i + 1 < moments.count { gap = min(gap, (moments[i + 1].u - moments[i].u) * Double(width)) }
        return CGFloat(min(110, max(Double(Self.badgeSpacing), gap) - 4))
    }

    /// Height of the arc above its ends at `u`, as a share of its peak.
    static func lift(_ u: Double) -> Double { 4 * u * (1 - u) }
}
