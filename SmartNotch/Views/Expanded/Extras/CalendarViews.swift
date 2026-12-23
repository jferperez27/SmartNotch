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
        case .unknown where calendar.week.isEmpty:
            message("Waiting for calendar access…", nil)
        default:
            CalendarWeekView(events: calendar.week)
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
