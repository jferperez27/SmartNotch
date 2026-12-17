import SwiftUI

struct JoinButton: View {
    let url: URL
    var body: some View {
        Button { NSWorkspace.shared.open(url) } label: {
            Label("Join", systemImage: "video.fill")
                .font(.notch(10.5, .bold)).labelStyle(.titleAndIcon)
                .foregroundStyle(.black)
                .padding(.horizontal, 10).padding(.vertical, 4)
                .background(Capsule().fill(StatTone.good))
        }
        .buttonStyle(PressScaleStyle())
        .help(url.host ?? url.absoluteString)
    }
}

/// Peek content when a meeting is within 15 minutes: title, countdown, one-click Join.
struct EventPeekContent: View {
    let event: CalendarEvent
    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "calendar").font(.system(size: 13, weight: .semibold)).foregroundStyle(.white.opacity(0.7))
            VStack(alignment: .leading, spacing: 0) {
                MarqueeText(text: event.title, font: .notch(12, .semibold), height: 15)
                TimelineView(.periodic(from: .now, by: 1)) { ctx in
                    Text(CalendarLogic.countdownText(until: event.start, now: ctx.date))
                        .font(.notchDigits(10, .medium)).foregroundStyle(.white.opacity(0.6))
                }
            }
            if let url = event.joinURL { JoinButton(url: url) }
        }
        .padding(.horizontal, 22)
    }
}

struct CalendarTabView: View {
    @ObservedObject var calendar: CalendarService

    var body: some View {
        switch calendar.access {
        case .denied:
            message("Calendar access is off", "Allow it in System Settings → Privacy & Security → Calendars")
        case .unknown where calendar.events.isEmpty:
            message("Waiting for calendar access…", nil)
        default:
            let upcoming = calendar.events.filter { $0.end > Date() && !$0.isAllDay }.prefix(3)
            if upcoming.isEmpty {
                message("Nothing coming up", "No events in the next 36 hours")
            } else {
                VStack(spacing: 6) {
                    ForEach(Array(upcoming)) { e in
                        HStack(spacing: 10) {
                            Text(e.start, format: .dateTime.hour().minute()).font(.notchDigits(11, .semibold))
                                .frame(width: 54, alignment: .leading).foregroundStyle(.white.opacity(0.65))
                            Text(e.title).font(.notch(12, .medium)).lineLimit(1)
                            Spacer(minLength: 4)
                            if let url = e.joinURL { JoinButton(url: url) }
                        }
                        .padding(.horizontal, 10).padding(.vertical, 6)
                        .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(.white.opacity(0.06)))
                    }
                }
            }
        }
    }

    private func message(_ title: String, _ sub: String?) -> some View {
        VStack(spacing: 4) {
            Image(systemName: "calendar").font(.system(size: 20, weight: .semibold))
            Text(title).font(.notch(12, .medium))
            if let sub { Text(sub).font(.notch(10)).foregroundStyle(.white.opacity(0.35)) }
        }
        .foregroundStyle(.white.opacity(0.45))
    }
}
