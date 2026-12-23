import SwiftUI

/// The calendar page: a week of small day columns above one continuous tape of hours. The needle
/// rests on now; pull the tape or pick a day to look elsewhere.
struct CalendarWeekView: View {
    let events: [CalendarEvent]
    /// Where the needle is; nil while it rests on now.
    @State private var looking: Date?
    @State private var grabbed: Date?
    static let pitch: CGFloat = 100   // points per hour

    var body: some View {
        TimelineView(.everyMinute) { ctx in
            content(CalendarWeek(events, now: ctx.date), now: ctx.date)
        }
    }

    private func content(_ week: CalendarWeek, now: Date) -> some View {
        let needle = week.clamped(looking ?? now), day = week.dayIndex(of: needle)
        let status = week.status(at: looking.map { _ in Self.rounded(needle) }, now: now, time: Self.time, day: Self.day)
        return VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: 16) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(status.headline).font(.notchDigits(22, .bold)).minimumScaleFactor(0.7).lineLimit(1)
                    Text(status.detail).font(.notchDigits(12, .medium)).foregroundStyle(TileInk.quiet).lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                WeekStrip(week: week, now: now, selected: day) { picked in
                    withAnimation(.easeInOut(duration: 0.35)) { looking = picked == 0 ? nil : week.opening(of: picked) }
                }
            }
            Spacer(minLength: 6)
            DayTape(week: week, now: now, needle: needle, pitch: Self.pitch) { e in
                withAnimation(.easeInOut(duration: 0.25)) { looking = week.clamped(e.start) }
            }
            .contentShape(Rectangle())
            .gesture(pull(week, from: needle))
            .accessibilityElement()
            .accessibilityLabel("Time")
            .accessibilityValue("\(status.headline). \(status.detail)")
            .accessibilityAdjustableAction { direction in
                looking = week.clamped(needle.addingTimeInterval(direction == .increment ? 1800 : -1800))
            }
            Spacer(minLength: 6)
            footer(status, allDay: week.allDay(on: day))
        }
    }

    private func footer(_ status: CalendarWeek.Status, allDay: [CalendarEvent]) -> some View {
        HStack(spacing: 8) {
            if let e = status.event {
                if let url = e.joinURL { JoinButton(url: url) }
                Text(MeetingCard.place(e).map { "\(e.title), \($0)" } ?? e.title)
                    .font(.notch(11.5, .medium)).foregroundStyle(TileInk.quiet).lineLimit(1)
            }
            Spacer(minLength: 8)
            if let first = allDay.first {
                Text("All day: \(first.title)\(allDay.count > 1 ? " and \(allDay.count - 1) more" : "")")
                    .font(.notch(11.5, .medium)).foregroundStyle(TileInk.quiet).lineLimit(1)
            }
            if looking != nil {
                TileChip(title: "Back to now") { withAnimation(.easeInOut(duration: 0.35)) { looking = nil } }.fixedSize()
            }
        }
        .frame(height: 22)
    }

    private func pull(_ week: CalendarWeek, from needle: Date) -> some Gesture {
        DragGesture(minimumDistance: 3)
            .onChanged { v in
                let start = grabbed ?? needle
                grabbed = start
                looking = week.clamped(start.addingTimeInterval(-Double(v.translation.width / Self.pitch) * 3600))
            }
            .onEnded { _ in
                grabbed = nil
                // Let go on now and it's now again.
                if let l = looking, abs(l.timeIntervalSinceNow) < 300 { withAnimation(.easeOut(duration: 0.2)) { looking = nil } }
            }
    }

    /// Five-minute steps, so the words don't flicker while the tape moves.
    private static func rounded(_ d: Date) -> Date { Date(timeIntervalSinceReferenceDate: (d.timeIntervalSinceReferenceDate / 300).rounded() * 300) }
    private static func time(_ d: Date) -> String { d.formatted(.dateTime.hour().minute()) }
    private static func day(_ d: Date) -> String { d.formatted(.dateTime.weekday(.wide)) }
}

/// Seven days side by side, each a small column of its events.
private struct WeekStrip: View {
    let week: CalendarWeek
    let now: Date
    let selected: Int
    let pick: (Int) -> Void
    private static let width: CGFloat = 38, columnHeight: CGFloat = 40

    var body: some View {
        HStack(spacing: 4) {
            ForEach(week.days.indices, id: \.self) { i in
                Button { pick(i) } label: { column(i) }
                    .buttonStyle(PressScaleStyle())
                    .help(week.days[i].start.formatted(.dateTime.weekday(.wide).month().day()))
                    .accessibilityLabel(week.days[i].start.formatted(.dateTime.weekday(.wide).month().day()))
                    .accessibilityValue("\(week.timed(on: i).count) events")
                    .accessibilityAddTraits(i == selected ? .isSelected : [])
            }
        }
    }

    private func column(_ i: Int) -> some View {
        let start = week.days[i].start, on = i == selected
        return VStack(spacing: 3) {
            HStack(spacing: 3) {
                Text(start, format: .dateTime.weekday(.narrow)).foregroundStyle(TileInk.quiet)
                Text(start, format: .dateTime.day()).foregroundStyle(.white.opacity(on ? 1 : 0.8))
            }
            .font(.notchDigits(11, .semibold)).lineLimit(1).fixedSize()
            ZStack(alignment: .top) {
                Color.clear
                ForEach(week.timed(on: i), id: \.start) { e in
                    let c = week.column(e, on: i)
                    RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                        .fill(e.end <= now ? .white.opacity(0.3) : GreetingColors.event.opacity(on ? 1 : 0.6))
                        .frame(width: Self.width - 12, height: max(2, (c.bottom - c.top) * Self.columnHeight - 1))
                        .offset(y: min(c.top * Self.columnHeight, Self.columnHeight - 2))
                }
                if i == 0 {
                    Capsule().fill(.white).frame(width: Self.width - 6, height: 1.5)
                        .offset(y: week.columnPosition(now, on: 0) * Self.columnHeight - 0.75)
                }
            }
            .frame(height: Self.columnHeight)
        }
        .padding(.vertical, 4)
        .frame(width: Self.width)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(.white.opacity(on ? 0.16 : 0.05)))
        .contentShape(Rectangle())
    }
}

/// The hours around the needle, to scale. Days run on into each other at midnight.
private struct DayTape: View {
    let week: CalendarWeek
    let now: Date
    let needle: Date
    let pitch: CGFloat
    let open: (CalendarEvent) -> Void
    private static let bar: CGFloat = 44

    var body: some View {
        GeometryReader { g in
            let w = g.size.width, mid = w * 0.2
            let x = { (d: Date) in mid + CGFloat(d.timeIntervalSince(needle) / 3600) * pitch }
            ZStack(alignment: .topLeading) {
                RoundedRectangle(cornerRadius: 8, style: .continuous).fill(.white.opacity(0.07)).frame(height: Self.bar)
                ZStack(alignment: .topLeading) {
                    Color.clear
                    ForEach(week.blocks().filter { x($0.event.end) > 0 && x($0.event.start) < w }) { b in
                        block(b, from: x(b.event.start), to: x(b.event.end))
                    }
                }
                .frame(width: w, height: Self.bar)
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                ForEach(hours(from: needle.addingTimeInterval(-Double(mid / pitch) * 3600), count: Int(w / pitch) + 2), id: \.self) { h in
                    hour(h, x: x(h), width: w)
                }
                if abs(x(now) - mid) > 1, (0...w).contains(x(now)) {
                    Capsule().fill(.white.opacity(0.45)).frame(width: 2, height: Self.bar).offset(x: x(now) - 1)
                }
                Capsule().fill(.white).frame(width: 2.5, height: Self.bar + 8).offset(x: mid - 1.25, y: -4)
            }
        }
        .frame(height: Self.bar + 16)
    }

    private func block(_ b: CalendarWeek.Block, from: CGFloat, to: CGFloat) -> some View {
        let past = b.event.end <= now, h = Self.bar / CGFloat(b.lanes)
        let width = max(3, to - from - 2)
        // A title stays readable while its event slides off the left edge.
        let hidden = max(0, -from), room = width - hidden - 8
        return RoundedRectangle(cornerRadius: 6, style: .continuous)
            .fill(past ? Color(white: 0.26) : GreetingColors.event)
            .overlay(alignment: .leading) {
                Text(b.event.title).font(.notch(b.lanes > 2 ? 9.5 : 11.5, .semibold)).lineLimit(b.lanes == 1 && b.event.title.contains(" ") ? 2 : 1)
                    .minimumScaleFactor(0.75)
                    .foregroundStyle(past ? .white.opacity(0.8) : Color(red: 0.02, green: 0.13, blue: 0.25))
                    .frame(width: max(0, room), alignment: .leading)
                    .offset(x: hidden + 5)
                    .opacity(room > 24 && b.lanes < 4 ? 1 : 0)
            }
            .frame(width: width, height: h - (b.lanes > 1 ? 1 : 0))
            .contentShape(Rectangle())
            .onTapGesture { open(b.event) }
            .help(b.event.title)
            .offset(x: from, y: h * CGFloat(b.lane))
    }

    private func hour(_ d: Date, x: CGFloat, width: CGFloat) -> some View {
        let midnight = week.calendar.component(.hour, from: d) == 0
        return Text(midnight ? d.formatted(.dateTime.weekday(.abbreviated)) : TileLogic.withoutPeriod(d.formatted(.dateTime.hour())))
            .font(.notchDigits(10.5, midnight ? .bold : .regular)).foregroundStyle(midnight ? .white : TileInk.quiet)
            .fixedSize().position(x: x, y: Self.bar + 10)
            .opacity(x > 10 && x < width - 10 ? 1 : 0)
    }

    private func hours(from: Date, count: Int) -> [Date] {
        guard let first = week.calendar.dateInterval(of: .hour, for: from)?.start else { return [] }
        return (0...count).map { first.addingTimeInterval(Double($0) * 3600) }
    }
}
