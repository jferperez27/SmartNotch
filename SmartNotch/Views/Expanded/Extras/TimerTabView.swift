import SwiftUI

/// The timer page: a tape to pull for any length, and during a Pomodoro the session laid out on
/// the clock.
struct TimerTabView: View {
    @ObservedObject var timer: TimerService
    @ObservedObject var calendar: CalendarService

    var body: some View {
        if timer.isActive && timer.state.mode == .pomodoro {
            FocusPlanPanel(timer: timer, calendar: calendar)
        } else {
            TapePanel(timer: timer, calendar: calendar)
        }
    }

    static func clockTime(_ date: Date) -> String { date.formatted(.dateTime.hour().minute()) }
}

/// "1h 5m focused today", once there's a minute to speak of.
private struct FocusedToday: View {
    let seconds: TimeInterval
    var body: some View {
        if seconds >= 60 {
            Text("\(StatFormat.duration(minutes: Int(seconds / 60))) focused today")
                .font(.notchDigits(11)).foregroundStyle(TileInk.quiet).lineLimit(1)
        }
    }
}

// MARK: Tape

private struct TapePanel: View {
    @ObservedObject var timer: TimerService
    @ObservedObject var calendar: CalendarService
    /// Minutes under the needle while the tape is being pulled.
    @State private var pulled: Int?
    @State private var grabbed: Double?
    private static let pitch: CGFloat = 9

    var body: some View {
        TimelineView(.animation(minimumInterval: 0.25, paused: !timer.isRunning)) { ctx in content(now: ctx.date) }
    }

    private func content(now: Date) -> some View {
        let shown = timer.shown(at: now), stopwatch = timer.isActive && timer.state.mode == .stopwatch
        return VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Text(TimeFormat.clock(pulled.map { Double($0) * 60 } ?? shown)).font(.notchDigits(38, .bold))
                    .foregroundStyle(.white.opacity(pulled != nil || timer.isRunning ? 1 : timer.isActive ? 0.55 : 0.35))
                Text(caption(now: now, stopwatch: stopwatch)).font(.notchDigits(12, .semibold)).foregroundStyle(TileInk.quiet)
                Spacer(minLength: 0)
                FocusedToday(seconds: timer.focusedToday(at: now))
            }
            .lineLimit(1)
            Spacer(minLength: 0)
            TimerTape(minutes: pulled.map(Double.init) ?? shown / 60, ink: StatTone.orange,
                      hint: pulled == nil && !timer.isActive, pitch: Self.pitch, tape: 34)
                .contentShape(Rectangle())
                .gesture(pull(from: shown / 60), including: stopwatch ? .none : .all)
                .accessibilityHidden(true)
            Spacer(minLength: 0)
            HStack(spacing: 6) { if timer.isActive { controls(stopwatch: stopwatch) } else { presets } }
        }
    }

    private func caption(now: Date, stopwatch: Bool) -> String {
        if let pulled { return pulled > 0 ? "Let go to start" : "Pull left" }
        if !timer.isActive { return "Pull the tape left to set" }
        if !timer.isRunning { return "Paused" }
        return stopwatch ? "Stopwatch" : "Ends \(TimerTabView.clockTime(now.addingTimeInterval(timer.remaining(at: now))))"
    }

    @ViewBuilder private func controls(stopwatch: Bool) -> some View {
        TileChip(title: timer.isRunning ? "Pause" : "Resume") { timer.isRunning ? timer.pause() : timer.resume() }
        if !stopwatch {
            TileChip(title: "+1m", help: "Add a minute") { timer.add(60) }
            TileChip(title: "+5m", help: "Add five minutes") { timer.add(5 * 60) }
        }
        TileChip(title: stopwatch ? "Reset" : "Cancel") { timer.reset() }
    }

    @ViewBuilder private var presets: some View {
        ForEach([5, 10, 15, 30, 45], id: \.self) { m in
            TileChip(title: "\(m)m", help: "Start a \(m)-minute timer") { timer.startCountdown(TimeInterval(m * 60)) }
        }
        // Re-checked every minute: the timeline above stands still while nothing runs.
        TimelineView(.everyMinute) { _ in
            let now = Date()
            HStack(spacing: 6) {
                if let e = FocusPlan.nextMeeting(calendar.events, at: now.addingTimeInterval(60)),
                   e.start.timeIntervalSince(now) <= Double(TileLogic.tapeMax) * 60 {
                    TileChip(title: "Until \(TimerTabView.clockTime(e.start))", help: "Until \(e.title) starts") {
                        timer.startCountdown(e.start.timeIntervalSince(Date()))
                    }
                }
                TileChip(title: "Stopwatch") { timer.startStopwatch() }
            }
        }
        Spacer(minLength: 0)
        TileChip(title: "Focus 25 / 5", tint: StatTone.orange, help: "25-minute focus rounds with breaks") { timer.startPomodoro() }
    }

    private func pull(from minutes: Double) -> some Gesture {
        DragGesture(minimumDistance: 3)
            .onChanged { v in
                let start = grabbed ?? minutes   // a running timer keeps counting under your finger
                grabbed = start
                pulled = TileLogic.wound(from: start, by: v.translation.width, pitch: Self.pitch)
            }
            .onEnded { _ in
                if let m = pulled { m > 0 ? timer.startCountdown(Double(m) * 60) : timer.reset() }
                pulled = nil; grabbed = nil
            }
    }
}

// MARK: Focus plan

private struct FocusPlanPanel: View {
    @ObservedObject var timer: TimerService
    @ObservedObject var calendar: CalendarService

    var body: some View {
        // While paused the plan still slides later, just slowly.
        TimelineView(.animation(minimumInterval: timer.isRunning ? 0.25 : 10)) { ctx in
            let now = ctx.date
            let plan = FocusPlan.make(timer.state, config: timer.config, now: now, events: calendar.events)
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(headline(now: now)).font(.notchDigits(20, .bold)).foregroundStyle(.white)
                        Text(plan.summary).font(.notchDigits(12, .medium)).foregroundStyle(TileInk.quiet)
                    }
                    Spacer(minLength: 12)
                    Text(TimeFormat.clock(timer.shown(at: now))).font(.notchDigits(38, .bold)).fixedSize()
                        .foregroundStyle(.white.opacity(timer.isRunning ? 1 : 0.55))
                }
                .lineLimit(1)
                Spacer(minLength: 0)
                PlanStrip(plan: plan, now: now).frame(height: 44)
                Spacer(minLength: 0)
                HStack(spacing: 6) {
                    TileChip(title: timer.isRunning ? "Pause" : "Resume") { timer.isRunning ? timer.pause() : timer.resume() }
                    TileChip(title: "Skip", help: timer.state.stage == .focus ? "Go to the break" : "Back to focus") { timer.skip() }
                    TileChip(title: "+5m", help: "Add five minutes") { timer.add(5 * 60) }
                    TileChip(title: "End", help: "End the session") { timer.reset() }
                    Spacer(minLength: 0)
                    FocusedToday(seconds: timer.focusedToday(at: now))
                }
            }
        }
    }

    private func headline(now: Date) -> String {
        guard timer.isRunning else { return "\(timer.state.stage.title) paused" }
        return "\(timer.state.stage.title) until \(TimerTabView.clockTime(now.addingTimeInterval(timer.remaining(at: now))))"
    }
}

/// The session on the clock: past stages gray, the current one bright, the rest dim, then the meeting.
private struct PlanStrip: View {
    let plan: FocusPlan
    let now: Date
    private static let bar: CGFloat = 26

    var body: some View {
        GeometryReader { g in
            let w = g.size.width
            ZStack(alignment: .topLeading) {
                RoundedRectangle(cornerRadius: 6, style: .continuous).fill(.white.opacity(0.06)).frame(height: Self.bar)
                ForEach(plan.blocks, id: \.start) { b in block(from: b.start, to: b.end, width: w, fill: fill(b)) }
                if let m = plan.meeting {
                    block(from: m.start, to: max(m.end, m.start.addingTimeInterval(300)), width: w, fill: GreetingColors.event)
                        .overlay(alignment: .leading) { meetingName(m, width: w) }
                }
                Capsule().fill(.white).frame(width: 2.5, height: Self.bar + 6).offset(x: w * plan.position(now) - 1.25, y: -3)
                ForEach(plan.ticks(), id: \.self) { d in
                    Text(TileLogic.withoutPeriod(TimerTabView.clockTime(d))).font(.notchDigits(10)).foregroundStyle(TileInk.quiet)
                        .fixedSize().position(x: w * plan.position(d), y: Self.bar + 11)
                }
            }
        }
        .accessibilityElement()
        .accessibilityLabel(plan.summary)
    }

    private func block(from: Date, to: Date, width: CGFloat, fill: Color) -> some View {
        let x = width * plan.position(from)
        return RoundedRectangle(cornerRadius: 5, style: .continuous).fill(fill)
            .frame(width: max(2, width * plan.position(to) - x - 2), height: Self.bar).offset(x: x)
    }

    private func meetingName(_ m: CalendarEvent, width: CGFloat) -> some View {
        let x = width * plan.position(m.start), room = width * plan.position(m.end) - x - 14
        return Text(m.title).font(.notch(10.5, .bold)).foregroundStyle(.black.opacity(0.8)).lineLimit(1)
            .frame(width: max(0, room), alignment: .leading).opacity(room > 30 ? 1 : 0).offset(x: x + 6)
    }

    private func fill(_ b: FocusPlan.Block) -> Color {
        let ink = b.stage == .focus ? StatTone.orange : StatTone.good
        switch b.part {
        case .past: return .white.opacity(b.stage == .focus ? 0.28 : 0.16)
        case .current: return ink
        case .ahead: return ink.opacity(0.38)
        }
    }
}
