import SwiftUI

// MARK: Clock — the sky right now

struct SkyClockTile: View {
    let wide: Bool

    var body: some View {
        TimelineView(.everyMinute) { ctx in
            let sky = TileLogic.sky(at: ctx.date)
            VStack(alignment: .leading, spacing: 0) {
                Spacer(minLength: 0)
                // The small tile has no room for AM/PM; its sky says which it is.
                Text(wide ? ctx.date.formatted(.dateTime.hour().minute()) : TileLogic.withoutPeriod(ctx.date.formatted(.dateTime.hour().minute())))
                    .font(.notchDigits(wide ? 28 : 22, .bold)).lineLimit(1).minimumScaleFactor(0.6)
                Text(ctx.date, format: wide ? .dateTime.weekday(.wide).month(.abbreviated).day() : .dateTime.weekday(.abbreviated).day())
                    .font(.notch(10.5, .semibold)).foregroundStyle(.white.opacity(0.75)).lineLimit(1).minimumScaleFactor(0.8)
            }
            .padding(10)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .background { TileBleed { SkyView(night: sky.night, u: sky.u) } }
            .accessibilityElement(children: .combine)
        }
    }
}

struct SkyView: View {
    let night: Bool
    let u: Double

    private static let stars: [(Double, Double, Double)] = [(0.12, 0.16, 0.7), (0.34, 0.40, 0.4), (0.52, 0.10, 0.5), (0.72, 0.46, 0.7), (0.88, 0.18, 0.5), (0.22, 0.58, 0.35), (0.62, 0.62, 0.3)]

    var body: some View {
        Canvas { ctx, size in
            let w = size.width, h = size.height, base = h * 0.60, peak = h * 0.42
            func at(_ u: Double) -> CGPoint { CGPoint(x: 12 + (w - 24) * u, y: base - peak * 4 * u * (1 - u)) }
            let full = Path(CGRect(origin: .zero, size: size))
            ctx.fill(full, with: .linearGradient(Gradient(colors: Self.colors(night: night, u: u)), startPoint: .zero, endPoint: CGPoint(x: 0, y: h)))
            if night {
                for s in Self.stars {
                    ctx.fill(Path(ellipseIn: CGRect(x: s.0 * w, y: s.1 * h, width: 1.6, height: 1.6)), with: .color(.white.opacity(s.2)))
                }
            }
            func path(_ from: Double, _ to: Double) -> Path {
                Path { p in p.addLines((0...24).map { at(Ease.mix(from, to, Double($0) / 24)) }) }
            }
            ctx.stroke(path(0, 1), with: .color(.white.opacity(0.22)), style: StrokeStyle(lineWidth: 1.5, lineCap: .round, dash: [1, 4]))
            let ink = night ? GreetingColors.moon : GreetingColors.sun
            ctx.stroke(path(0, u), with: .color(ink.opacity(0.7)), style: StrokeStyle(lineWidth: 1.5, lineCap: .round))
            let c = at(u), r: CGFloat = 7
            ctx.fill(Path(ellipseIn: CGRect(x: c.x - 26, y: c.y - 26, width: 52, height: 52)),
                     with: .radialGradient(Gradient(colors: [ink.opacity(0.5), ink.opacity(0)]), center: c, startRadius: 0, endRadius: 26))
            let disc = Path(ellipseIn: CGRect(x: c.x - r, y: c.y - r, width: 2 * r, height: 2 * r))
            if night {
                let bite = Path(ellipseIn: CGRect(x: c.x - r + 0.68 * r, y: c.y - r - 0.28 * r, width: 2 * r, height: 2 * r))
                ctx.fill(disc.subtracting(bite), with: .color(ink))
            } else {
                ctx.fill(disc, with: .color(ink))
            }
        }
    }

    /// Dark enough for white text at any hour; warm near the ends of the day.
    static func colors(night: Bool, u: Double) -> [Color] {
        if night { return [Color(red: 0.05, green: 0.06, blue: 0.17), Color(red: 0.13, green: 0.14, blue: 0.32)] }
        let edge = pow(abs(u - 0.5) * 2, 3)   // 0 at midday, 1 at dawn and dusk
        func mix(_ a: (Double, Double, Double), _ b: (Double, Double, Double)) -> Color {
            Color(red: Ease.mix(a.0, b.0, edge), green: Ease.mix(a.1, b.1, edge), blue: Ease.mix(a.2, b.2, edge))
        }
        return [mix((0.10, 0.30, 0.56), (0.17, 0.15, 0.36)), mix((0.17, 0.42, 0.64), (0.58, 0.27, 0.24))]
    }
}

// MARK: Calendar — how long you're free

struct AgendaTile: View {
    @ObservedObject var calendar: CalendarService
    let wide: Bool

    var body: some View {
        TimelineView(.everyMinute) { ctx in
            let now = ctx.date, a = TileLogic.agenda(calendar.events, now: now)
            VStack(alignment: .leading, spacing: 0) {
                if calendar.access == .denied {
                    TileName(text: "Calendar")
                    Spacer(minLength: 0)
                    Text("Allow calendar access in Settings").font(.notch(11, .semibold)).foregroundStyle(TileInk.quiet)
                } else {
                    Text(a.headline).font(.notchDigits(wide ? 20 : 15, .bold)).lineLimit(1).minimumScaleFactor(0.7)
                        .foregroundStyle(a.current == nil ? .white : StatTone.orange)
                    Spacer(minLength: 4)
                    HStack(spacing: 8) {
                        if let e = a.current ?? a.next { line(e, now: now) }
                        if wide, a.current != nil, let e = a.next { line(e, now: now) }
                        join(a, now: now)
                    }
                    Spacer(minLength: 6)
                    HoursStrip(blocks: a.blocks, now: now, step: wide ? 1 : 2).frame(height: 36)
                }
            }
            .padding(10)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
    }

    private func line(_ e: CalendarEvent, now: Date) -> some View {
        let started = e.start <= now, today = Calendar.current.isDate(e.start, inSameDayAs: now)
        return VStack(alignment: .leading, spacing: 0) {
            Text(e.title).font(.notch(11.5, .semibold)).lineLimit(1)
            Text(started ? "until \(e.end.formatted(.dateTime.hour().minute()))"
                 : today ? "at \(e.start.formatted(.dateTime.hour().minute()))"
                 : e.start.formatted(.dateTime.weekday(.abbreviated).hour().minute()))
                .font(.notchDigits(10.5)).foregroundStyle(TileInk.quiet).lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// Only around the start, like the meeting peek.
    @ViewBuilder private func join(_ a: TileLogic.Agenda, now: Date) -> some View {
        if let e = CalendarLogic.imminent([a.current, a.next].compactMap { $0 }, now: now), let url = e.joinURL {
            TileChip(title: "Join", tint: StatTone.good, help: "Join \(e.title)") { NSWorkspace.shared.open(url) }
        }
    }
}

/// The next six hours to scale: events are blocks, and the gaps between them are yours.
private struct HoursStrip: View {
    let blocks: [TileLogic.Agenda.Block]
    let now: Date
    /// Hours between labels.
    let step: Int

    var body: some View {
        GeometryReader { g in
            let w = g.size.width
            ZStack(alignment: .topLeading) {
                RoundedRectangle(cornerRadius: 6, style: .continuous).fill(TileInk.empty).frame(height: 20)
                ForEach(blocks, id: \.id) { b in
                    RoundedRectangle(cornerRadius: 5, style: .continuous).fill(b.from == 0 ? StatTone.orange : GreetingColors.event)
                        .frame(width: max(4, w * (b.to - b.from) - 1), height: 20).offset(x: w * b.from)
                }
                Capsule().fill(.white).frame(width: 2.5, height: 26).offset(x: -1, y: -3)   // now
                ForEach(hours, id: \.self) { d in
                    let x = w * d.timeIntervalSince(now) / TileLogic.agendaWindow
                    Text(TileLogic.withoutPeriod(d.formatted(.dateTime.hour()))).font(.notchDigits(10)).foregroundStyle(TileInk.quiet)
                        .fixedSize().position(x: x, y: 30)
                }
            }
        }
        .accessibilityHidden(true)
    }

    /// Whole hours in the window, clear of its ends.
    private var hours: [Date] {
        let cal = Calendar.current
        guard let first = cal.dateInterval(of: .hour, for: now)?.end else { return [] }
        return stride(from: 0, to: 6, by: step).map { first.addingTimeInterval(Double($0) * 3600) }
            .filter { (900...(TileLogic.agendaWindow - 600)).contains($0.timeIntervalSince(now)) }
    }
}

// MARK: Timer — a tape you pull

struct TapeTimerTile: View {
    @ObservedObject var timer: TimerService
    /// Minutes under the needle while the tape is being pulled.
    @State private var pulled: Int?
    @State private var grabbed: Double?

    var body: some View {
        TimelineView(.animation(minimumInterval: 1, paused: !timer.isRunning)) { ctx in content(now: ctx.date) }
    }

    private func content(now: Date) -> some View {
        let left = timer.shown(at: now), pomodoro = timer.isActive && timer.state.mode == .pomodoro
        let stopwatch = timer.isActive && timer.state.mode == .stopwatch
        let ink = !timer.isActive || timer.state.stage == .focus ? StatTone.orange : StatTone.good
        return VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline) {
                if let pulled {
                    Text("\(pulled):00").font(.notchDigits(24, .bold))
                    Spacer(minLength: 0)
                    Text(pulled > 0 ? "Let go" : "Pull left").font(.notch(10.5, .semibold)).foregroundStyle(TileInk.quiet)
                } else if timer.isActive {
                    Text(TimeFormat.clock(left)).font(.notchDigits(24, .bold)).opacity(timer.isRunning ? 1 : 0.55)
                    Spacer(minLength: 0)
                    if pomodoro || stopwatch || !timer.isRunning {
                        Text(!timer.isRunning ? "Paused" : stopwatch ? "Stopwatch" : timer.state.stage.title).font(.notch(10.5, .semibold)).foregroundStyle(ink)
                    }
                } else {
                    Text("Pull to set").font(.notch(15, .bold)).frame(height: 29)
                }
            }
            .lineLimit(1).minimumScaleFactor(0.7)
            Spacer(minLength: 0)
            TimerTape(minutes: pulled.map(Double.init) ?? left / 60, ink: ink, hint: pulled == nil && !timer.isActive)
                .contentShape(Rectangle())
                .gesture(pull(from: left / 60), including: pomodoro || stopwatch ? .none : .all)
                .accessibilityHidden(true)
            Spacer(minLength: 0)
            HStack(spacing: 6) {
                if timer.isActive {
                    TileChip(symbol: timer.isRunning ? "pause.fill" : "play.fill", help: timer.isRunning ? "Pause" : "Resume") {
                        timer.isRunning ? timer.pause() : timer.resume()
                    }
                    TileChip(symbol: "xmark", help: "Cancel timer") { timer.reset() }
                } else {
                    TileChip(title: "5m") { timer.startCountdown(5 * 60) }
                    TileChip(title: "15m") { timer.startCountdown(15 * 60) }
                    TileChip(title: "Focus", tint: StatTone.orange, help: "Start a Pomodoro") { timer.startPomodoro() }
                }
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func pull(from minutes: Double) -> some Gesture {
        DragGesture(minimumDistance: 3)
            .onChanged { v in
                let start = grabbed ?? minutes   // a running timer keeps counting under your finger
                grabbed = start
                pulled = TileLogic.wound(from: start, by: v.translation.width)
            }
            .onEnded { _ in
                if let m = pulled { m > 0 ? timer.startCountdown(Double(m) * 60) : timer.reset() }
                pulled = nil; grabbed = nil
            }
    }
}

// MARK: Market — above or below yesterday

struct PriceTile: View {
    @ObservedObject var market: MarketService

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            TileName(text: market.quote?.displaySymbol ?? "Market")
            if let q = market.quote {
                Text(String(format: "%.2f", q.price)).font(.notchDigits(22, .bold)).lineLimit(1).minimumScaleFactor(0.6)
                Text(String(format: "%@ %.2f%% today", q.change >= 0 ? "Up" : "Down", abs(q.changePercent)))
                    .font(.notchDigits(10.5, .semibold)).foregroundStyle(q.change >= 0 ? StatTone.good : StatTone.bad).lineLimit(1)
                PriceChart(prices: market.history, close: q.previousClose).padding(.top, 6).padding(.horizontal, -10).padding(.bottom, -2)
                    .help(String(format: "Dashed line: previous close, %.2f", q.previousClose)).accessibilityHidden(true)
            } else {
                Spacer(minLength: 0)
                Text("Waiting for a price").font(.notch(11, .semibold)).foregroundStyle(TileInk.quiet)
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

/// Filled between the price and the previous close: green above the line, red below it.
struct PriceChart: View {
    let prices: [Double]
    let close: Double

    var body: some View {
        Canvas { ctx, size in
            let s = TileLogic.priceScale(prices, close: close), h = size.height - 6
            func y(_ v: Double) -> CGFloat { 3 + h * (1 - v) }
            let line = y(s.close), pts = s.prices.enumerated().map { CGPoint(x: size.width * Double($0) / Double(max(1, s.prices.count - 1)), y: y($1)) }
            if pts.count > 1 {
                let price = Path { $0.addLines(pts) }
                var area = price
                area.addLine(to: CGPoint(x: size.width, y: line)); area.addLine(to: CGPoint(x: 0, y: line)); area.closeSubpath()
                for (rect, ink) in [(CGRect(x: 0, y: 0, width: size.width, height: line), StatTone.good),
                                    (CGRect(x: 0, y: line, width: size.width, height: size.height - line), StatTone.bad)] {
                    ctx.drawLayer { c in
                        c.clip(to: Path(rect))
                        c.fill(area, with: .color(ink.opacity(0.22)))
                        c.stroke(price, with: .color(ink), style: StrokeStyle(lineWidth: 1.8, lineCap: .round, lineJoin: .round))
                    }
                }
            }
            ctx.stroke(Path { $0.move(to: CGPoint(x: 0, y: line)); $0.addLine(to: CGPoint(x: size.width, y: line)) },
                       with: .color(.white.opacity(0.45)), style: StrokeStyle(lineWidth: 1, dash: [2, 3]))
        }
    }
}
