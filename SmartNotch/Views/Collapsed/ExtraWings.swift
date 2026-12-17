import SwiftUI

/// Circular progress ring.
struct ProgressRing: View {
    var progress: Double
    var color: Color = .white
    var lineWidth: CGFloat = 2.5
    var body: some View {
        ZStack {
            Circle().stroke(.white.opacity(0.18), lineWidth: lineWidth)
            Circle().trim(from: 0, to: CGFloat(min(1, max(0.005, progress))))
                .stroke(color, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                .rotationEffect(.degrees(-90))
        }
    }
}

/// Live countdown with a ring: the wing form of the timer.
struct TimerWing: View {
    @ObservedObject var timer: TimerService
    var body: some View {
        if timer.isActive {
            TimelineView(.animation(minimumInterval: 0.5, paused: !timer.isRunning)) { ctx in
                let now = ctx.date
                HStack(spacing: 6) {
                    ProgressRing(progress: timer.progress(at: now), color: timer.state.stage == .focus ? .white : StatTone.good)
                        .frame(width: 16, height: 16)
                    Text(TimeFormat.clock(timer.remaining(at: now).rounded(.up)))
                        .font(.notchDigits(12, .bold))
                        .foregroundStyle(timer.isRunning ? .white : .white.opacity(0.5))
                }
            }
        }
    }
}

struct EventWing: View {
    @ObservedObject var calendar: CalendarService
    var body: some View {
        if let e = calendar.imminent {
            TimelineView(.periodic(from: .now, by: 15)) { ctx in
                VStack(alignment: .leading, spacing: 0) {
                    Text(e.title).font(.notch(10.5, .semibold)).lineLimit(1)
                    Text(CalendarLogic.countdownText(until: e.start, now: ctx.date)).font(.notchDigits(9)).foregroundStyle(.white.opacity(0.6))
                }
                .frame(width: 104, alignment: .leading)
            }
        }
    }
}

/// One symbol: price, change, sparkline; falls back to the session countdown while the market is closed.
struct MarketWing: View {
    @ObservedObject var market: MarketService
    var body: some View {
        if let q = market.quote {
            HStack(spacing: 6) {
                Sparkline(values: Self.relative(market.history), color: q.change >= 0 ? StatTone.good : StatTone.bad, fill: false,
                          capacity: max(2, market.history.count))
                    .frame(width: 28, height: 14)
                VStack(alignment: .leading, spacing: -1) {
                    HStack(spacing: 3) {
                        Text(q.displaySymbol).font(.notch(8, .bold)).foregroundStyle(.white.opacity(0.55))
                        Text(String(format: "%.2f", q.price)).font(.notchDigits(11, .bold))
                            .contentTransition(.numericText(value: q.price))   // digits roll on each tick
                            .animation(.snappy, value: q.price)
                    }
                    TimelineView(.periodic(from: .now, by: 30)) { ctx in
                        Text(sub(q, ctx.date)).font(.notchDigits(8.5, .semibold)).foregroundStyle(subTone(q, ctx.date))
                    }
                }
            }
        }
    }

    /// Prices sit far from zero (≈4,000 for gold), so plot relative to the day's low to show movement.
    static func relative(_ values: [Double]) -> [Double] {
        guard let lo = values.min() else { return values }
        return values.map { $0 - lo + 0.0001 }
    }

    /// Futures follow CME Globex hours; equities follow NYSE hours.
    static func session(_ q: Quote, _ now: Date) -> MarketSession.State {
        q.isFuture ? FuturesSession.state(at: now) : MarketSession.state(at: now)
    }

    private func sub(_ q: Quote, _ now: Date) -> String {
        if case .closed(let opensIn) = Self.session(q, now) {
            return (q.isFuture ? "Opens " : "NY open ") + MarketSession.countdownText(opensIn)
        }
        return String(format: "%@ %.2f%%", q.change >= 0 ? "▲" : "▼", abs(q.changePercent))
    }
    private func subTone(_ q: Quote, _ now: Date) -> Color {
        if case .closed = Self.session(q, now) { return .white.opacity(0.55) }
        return q.change >= 0 ? StatTone.good : StatTone.bad
    }
}
