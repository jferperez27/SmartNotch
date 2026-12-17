import Foundation
import Combine

struct Quote: Equatable {
    var symbol: String
    var price: Double
    var previousClose: Double
    var name: String? = nil
    /// Futures trade on the CME Globex schedule, not stock-market hours.
    var isFuture = false
    var change: Double { price - previousClose }
    var changePercent: Double { previousClose == 0 ? 0 : change / previousClose * 100 }
    /// "MGC=F" → "MGC", "^GSPC" → "GSPC".
    var displaySymbol: String { Quote.displaySymbol(symbol) }

    static func displaySymbol(_ s: String) -> String {
        var out = s.uppercased()
        if out.hasSuffix("=F") { out.removeLast(2) }
        return out.trimmingCharacters(in: CharacterSet(charactersIn: "^"))
    }
}

/// Pluggable market data. No real source is wired up yet; only the mock exists.
@MainActor
protocol QuoteProvider: AnyObject {
    var quote: Quote? { get }
    var history: [Double] { get }
    var updates: AnyPublisher<Void, Never> { get }
    func start(symbol: String)
    func stop()
}

@MainActor
final class MockQuoteProvider: QuoteProvider {
    private(set) var quote: Quote?
    private(set) var history: [Double] = []
    private let subject = PassthroughSubject<Void, Never>()
    var updates: AnyPublisher<Void, Never> { subject.eraseToAnyPublisher() }
    private var timer: Timer?
    private var step = 0
    private var base = 187.5
    private(set) var isRunning = false
    var autoRun = true

    func start(symbol: String) {
        isRunning = true
        step = 0
        history = []
        // Futures-style symbols get gold-like prices so demos look plausible.
        let future = symbol.uppercased().hasSuffix("=F")
        base = future ? 4192.0 : 187.5
        quote = Quote(symbol: symbol, price: base, previousClose: base * 0.9935, isFuture: future)
        tick()
        guard autoRun else { return }
        timer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
    }

    func stop() { timer?.invalidate(); timer = nil; isRunning = false }

    func tick() {
        step += 1
        guard var q = quote else { return }
        q.price = base + base * 0.0017 * sin(Double(step) * 0.45) + Double(step % 7) * base * 0.0003
        quote = q
        history.append(q.price)
        if history.count > 60 { history.removeFirst(history.count - 60) }
        subject.send()
    }
}

/// CME Globex hours for futures such as MGC (Micro Gold): open Sunday 18:00 ET through Friday
/// 17:00 ET, with a one-hour maintenance halt 17:00–18:00 ET Monday–Thursday. Exchange holidays
/// are not modelled.
enum FuturesSession {
    private static var calendar: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = MarketSession.timeZone
        return c
    }

    static func isOpen(at date: Date) -> Bool {
        let comps = calendar.dateComponents([.weekday, .hour], from: date)
        let wd = comps.weekday ?? 1, h = comps.hour ?? 0   // 1 = Sunday … 7 = Saturday
        switch wd {
        case 7: return false                 // Saturday
        case 1: return h >= 18               // Sunday evening open
        case 6: return h < 17                // Friday close
        default: return h != 17              // Mon–Thu: daily halt at 17:00
        }
    }

    static func state(at date: Date) -> MarketSession.State {
        if isOpen(at: date) {
            return .open(closesIn: nextTransition(after: date).timeIntervalSince(date))
        }
        return .closed(opensIn: nextTransition(after: date).timeIntervalSince(date))
    }

    /// Steps forward by the hour until the open/closed state flips (at most a weekend's worth).
    static func nextTransition(after date: Date) -> Date {
        let cal = calendar
        let start = isOpen(at: date)
        var t = cal.nextDate(after: date, matching: DateComponents(minute: 0, second: 0), matchingPolicy: .nextTime) ?? date
        for _ in 0..<80 {
            if isOpen(at: t) != start { return t }
            t = t.addingTimeInterval(3600)
        }
        return t
    }
}

/// Countdown to the next NYSE regular-session open (09:30 America/New_York, Mon–Fri).
/// Exchange holidays are not modelled.
enum MarketSession {
    static let timeZone = TimeZone(identifier: "America/New_York")!

    private static var calendar: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = timeZone
        return c
    }

    enum State: Equatable {
        case open(closesIn: TimeInterval)
        case closed(opensIn: TimeInterval)
    }

    static func state(at date: Date) -> State {
        let cal = calendar
        let comps = cal.dateComponents([.weekday, .hour, .minute], from: date)
        let minutes = (comps.hour ?? 0) * 60 + (comps.minute ?? 0)
        let isWeekday = (2...6).contains(comps.weekday ?? 1)
        let open = 9 * 60 + 30, close = 16 * 60
        if isWeekday, minutes >= open, minutes < close {
            let closeDate = cal.date(bySettingHour: 16, minute: 0, second: 0, of: date)!
            return .open(closesIn: closeDate.timeIntervalSince(date))
        }
        return .closed(opensIn: nextOpen(after: date).timeIntervalSince(date))
    }

    static func nextOpen(after date: Date) -> Date {
        let cal = calendar
        var day = date
        for _ in 0..<8 {
            let wd = cal.component(.weekday, from: day)
            if (2...6).contains(wd), let open = cal.date(bySettingHour: 9, minute: 30, second: 0, of: day), open > date {
                return open
            }
            day = cal.date(byAdding: .day, value: 1, to: cal.startOfDay(for: day))!
        }
        return date
    }

    static func countdownText(_ interval: TimeInterval) -> String {
        let m = Int(interval / 60)
        if m >= 24 * 60 { return "\(m / (24 * 60))d \((m / 60) % 24)h" }
        return m >= 60 ? "\(m / 60)h \(m % 60)m" : "\(max(0, m))m"
    }
}
