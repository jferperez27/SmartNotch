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

/// The tape running back to zero, and what's left.
struct TimerWing: View {
    @ObservedObject var timer: TimerService
    var side: WingSide = .left
    var body: some View {
        if timer.isActive {
            TimelineView(.animation(minimumInterval: 0.5, paused: !timer.isRunning)) { ctx in
                let left = timer.shown(at: ctx.date)
                let ending = timer.isRunning && timer.state.mode != .stopwatch && left < 60
                let ink = ending ? StatTone.warn : timer.state.stage == .focus ? StatTone.orange : StatTone.good
                InstrumentRow(side: side, value: TimeFormat.clock(left),
                              tone: !timer.isRunning ? .white.opacity(0.5) : ending ? StatTone.warn : .white) {
                    TimerTape(minutes: left / 60, ink: ink, hint: false, pitch: 4, needle: 0.66)
                        .frame(width: 30, height: 20, alignment: .top).clipped()
                }
            }
        }
    }
}

/// The meeting about to start.
struct EventWing: View {
    @ObservedObject var calendar: CalendarService
    var side: WingSide = .left
    var body: some View {
        if let e = calendar.imminent {
            TimelineView(.periodic(from: .now, by: 15)) { ctx in EventRow(event: e, now: ctx.date, side: side) }
        }
    }
}

struct EventRow: View {
    let event: CalendarEvent
    let now: Date
    let side: WingSide
    var body: some View {
        let minutes = event.start.timeIntervalSince(now) / 60
        InstrumentRow(side: side, value: WingLogic.until(event.start, now: now), tone: minutes <= 0 ? StatTone.warn : .white, label: event.title) {
            ApproachStrip(minutes: minutes).frame(width: 28, height: 20)
        }
    }
}

/// The day's price around yesterday's close, and the change. Says when the market opens while it's closed.
struct MarketWing: View {
    @ObservedObject var market: MarketService
    var side: WingSide = .left
    var body: some View {
        if let q = market.quote {
            TimelineView(.periodic(from: .now, by: 30)) { ctx in
                let opens = opensIn(q, ctx.date)
                InstrumentRow(side: side,
                              value: opens == nil ? String(format: "%@%.2f%%", q.change >= 0 ? "+" : "−", abs(q.changePercent)) : q.displaySymbol,
                              tone: opens != nil ? .white : q.change >= 0 ? StatTone.good : StatTone.bad,
                              label: opens.map { "opens " + $0 } ?? q.displaySymbol) {
                    PriceChart(prices: market.history, close: q.previousClose).frame(width: 30, height: 20)
                }
            }
        }
    }

    /// Futures follow CME Globex hours; equities follow NYSE hours.
    static func session(_ q: Quote, _ now: Date) -> MarketSession.State {
        q.isFuture ? FuturesSession.state(at: now) : MarketSession.state(at: now)
    }

    private func opensIn(_ q: Quote, _ now: Date) -> String? {
        if case .closed(let wait) = Self.session(q, now) { return MarketSession.countdownText(wait) }
        return nil
    }
}
