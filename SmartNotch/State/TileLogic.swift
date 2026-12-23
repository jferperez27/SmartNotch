import CoreGraphics
import Foundation

/// The numbers behind the drawn tiles (`Views/Widgets/Tiles`). Pure, so the pictures can be tested.
enum TileLogic {
    // MARK: Words

    static func loadWord(_ percent: Double) -> String {
        percent >= 90 ? "Flat out" : percent >= 70 ? "Busy" : percent >= 30 ? "Working" : "Relaxed"
    }

    static func heatWord(_ celsius: Double) -> String {
        celsius >= 95 ? "Very hot" : celsius >= 80 ? "Hot" : celsius >= 55 ? "Warm" : "Cool"
    }

    static func batteryWord(_ b: BatteryStats) -> String {
        let time = b.minutesRemaining.flatMap { $0 > 0 ? StatFormat.duration(minutes: $0) : nil }
        if b.isCharging { return time.map { "Full in \($0)" } ?? "Charging" }
        if b.isPluggedIn { return "Plugged in" }
        return time.map { "\($0) left" } ?? "On battery"
    }

    /// "5:09 PM" → "5:09", "6 PM" → "6"; 24-hour times are left alone.
    static func withoutPeriod(_ time: String) -> String {
        time.trimmingCharacters(in: CharacterSet(charactersIn: "0123456789").inverted)
    }

    // MARK: Memory blocks

    enum MemoryBlock: Equatable { case app, wired, compressed, free }

    /// `count` equal blocks of the Mac's memory, in use first. Each takes the kind at its middle.
    static func memoryBlocks(_ m: MemoryStats, count: Int = 16) -> [MemoryBlock] {
        guard m.total > 0 else { return Array(repeating: .free, count: count) }
        let app = Double(m.app), wired = app + Double(m.wired), used = wired + Double(m.compressed)
        return (0..<count).map { i in
            let at = (Double(i) + 0.5) / Double(count) * Double(m.total)
            return at < app ? .app : at < wired ? .wired : at < used ? .compressed : .free
        }
    }

    static func memoryFree(_ m: MemoryStats) -> UInt64 { m.total > m.used ? m.total - m.used : 0 }

    // MARK: Network

    /// 0 (idle) … 5, a step per tenfold: speeds span too many sizes for a linear scale.
    static func trafficLevel(_ bytesPerSec: Double) -> Int {
        guard bytesPerSec >= 1000 else { return 0 }
        return min(5, Int(log10(bytesPerSec / 1000).rounded(.down)) + 1)
    }

    /// "4.6 MB/s" → ("4.6", "MB/s"), so the unit can be drawn smaller.
    static func split(_ text: String) -> (value: String, unit: String) {
        let p = text.split(separator: " ", maxSplits: 1).map(String.init)
        return (p.first ?? text, p.count > 1 ? p[1] : "")
    }

    // MARK: GPU gem

    struct Triangle: Equatable {
        /// Corners in a hexagon of radius 1 around the origin.
        var points: [CGPoint]
        var pointsUp: Bool
    }

    /// A hexagon cut into 6·n² triangles, ordered from its center outwards.
    static func gem(_ n: Int) -> [Triangle] {
        let side = 1 / Double(n), h = side * 3.0.squareRoot() / 2
        var out: [Triangle] = []
        for row in -n..<n {
            // Lattice points along this row's lower and upper edges.
            func x(_ i: Int, _ r: Int) -> Double { (Double(i) + Double(r) / 2) * side }
            func inside(_ i: Int, _ r: Int) -> Bool { abs(i) <= n && abs(r) <= n && abs(i + r) <= n }
            func p(_ i: Int, _ r: Int) -> CGPoint { CGPoint(x: x(i, r), y: Double(r) * h) }
            for i in (-2 * n)...(2 * n) {
                if inside(i, row), inside(i + 1, row), inside(i, row + 1) {
                    out.append(Triangle(points: [p(i, row), p(i + 1, row), p(i, row + 1)], pointsUp: false))
                }
                if inside(i + 1, row), inside(i, row + 1), inside(i + 1, row + 1) {
                    out.append(Triangle(points: [p(i + 1, row), p(i, row + 1), p(i + 1, row + 1)], pointsUp: true))
                }
            }
        }
        func rank(_ t: Triangle) -> (Double, Double) {
            let cx = t.points.map(\.x).reduce(0, +) / 3, cy = t.points.map(\.y).reduce(0, +) / 3
            return ((Double(cx * cx + cy * cy) * 1000).rounded(), atan2(Double(cy), Double(cx)))
        }
        return out.sorted { rank($0) < rank($1) }
    }

    // MARK: Sky

    static func isNight(_ date: Date, calendar: Calendar = .current) -> Bool {
        let h = calendar.component(.hour, from: date)
        return h >= 18 || h < 5
    }

    /// Where the sun (day) or moon (night) is on its way across the clock tile, 0…1. Night is
    /// 6 PM to 5 AM, not the real sunset.
    static func sky(at date: Date, calendar: Calendar = .current) -> (night: Bool, u: Double) {
        let c = calendar.dateComponents([.hour, .minute], from: date)
        let h = Double(c.hour ?? 0) + Double(c.minute ?? 0) / 60
        if isNight(date, calendar: calendar) { return (true, ((h < 12 ? h + 24 : h) - 18) / 11) }
        return (false, (h - 5) / 13)
    }

    // MARK: Calendar

    struct Agenda: Equatable {
        struct Block: Equatable { var id: String; var from: Double; var to: Double }
        var current: CalendarEvent?
        var next: CalendarEvent?
        var blocks: [Block]
        /// "Free for 1h 15m" / "Busy for 20m" / "Nothing else today".
        var headline: String
    }

    static let agendaWindow: TimeInterval = 6 * 3600

    /// What the next hours look like. `blocks` are shares of `agendaWindow` from `now`.
    static func agenda(_ events: [CalendarEvent], now: Date, calendar: Calendar = .current) -> Agenda {
        let list = events.filter { !$0.isAllDay && !$0.isDeclined && $0.end > now }.sorted { $0.start < $1.start }
        let current = list.first { $0.start <= now }, next = list.first { $0.start > now }
        let blocks = list.filter { $0.start < now.addingTimeInterval(agendaWindow) }.map { e in
            Agenda.Block(id: e.id, from: max(0, e.start.timeIntervalSince(now) / agendaWindow),
                         to: min(1, e.end.timeIntervalSince(now) / agendaWindow))
        }
        func span(_ d: Date) -> String { StatFormat.duration(minutes: max(1, Int((d.timeIntervalSince(now) / 60).rounded(.up)))) }
        let headline: String
        if current != nil {
            // Back-to-back events are one busy stretch.
            var until = now
            for e in list where e.start <= until { until = max(until, e.end) }
            headline = "Busy for \(span(until))"
        } else if let next, calendar.isDate(next.start, inSameDayAs: now) || next.start.timeIntervalSince(now) < agendaWindow {
            headline = "Free for \(span(next.start))"
        } else {
            headline = "Nothing else today"
        }
        return Agenda(current: current, next: next, blocks: blocks, headline: headline)
    }

    // MARK: Timer tape

    static let tapePitch: CGFloat = 6
    static let tapeMax = 180

    /// Minutes set after pulling the tape by `dx` (leftwards winds it up).
    static func wound(from minutes: Double, by dx: CGFloat, pitch: CGFloat = tapePitch) -> Int {
        min(tapeMax, max(0, Int((minutes - Double(dx / pitch)).rounded())))
    }

    // MARK: Market

    /// Heights (0 bottom … 1 top) of a price series and of yesterday's close, on one scale.
    static func priceScale(_ prices: [Double], close: Double) -> (prices: [Double], close: Double) {
        let lo = min(prices.min() ?? close, close), hi = max(prices.max() ?? close, close)
        guard hi > lo else { return (prices.map { _ in 0.5 }, 0.5) }
        return (prices.map { ($0 - lo) / (hi - lo) }, (close - lo) / (hi - lo))
    }
}
