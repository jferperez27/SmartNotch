import SwiftUI

/// What the notch shows on hover, chosen by the `peek` slot.
struct PeekContainer: View {
    let kind: WidgetKind
    let env: WidgetEnvironment
    let layout: NotchLayout
    var calendarEnabled = true
    @ObservedObject private var calendar: CalendarService

    init(kind: WidgetKind, env: WidgetEnvironment, layout: NotchLayout, calendarEnabled: Bool = true) {
        self.kind = kind; self.env = env; self.layout = layout; self.calendarEnabled = calendarEnabled
        _calendar = ObservedObject(wrappedValue: env.calendar)
    }

    var body: some View {
        VStack(spacing: 0) {
            // The band beside the hardware notch: otherwise dead black while the peek is open.
            PeekBands(kind: kind, media: env.media, calendar: calendar, calendarEnabled: calendarEnabled,
                      notchWidth: layout.notch.width)
                .frame(height: layout.notch.height)
            content.frame(height: layout.peekHeightBelowNotch)
        }
    }

    @ViewBuilder private var content: some View {
        // A meeting starting soon outranks whatever the peek slot normally shows.
        if calendarEnabled, let event = calendar.imminent {
            EventPeekContent(event: event)
        } else {
            slotContent
        }
    }

    @ViewBuilder private var slotContent: some View {
        switch kind {
        case .nowPlayingTitle, .nowPlayingArt, .visualizer:
            MediaPeekContent(media: env.media)
        case .clock:
            ClockPeekContent()
        case .cpu, .gpu, .memory, .network, .battery, .temps:
            StatPeekContent(kind: kind, stats: env.stats)
        case .nextEvent:
            if let e = calendar.imminent { EventPeekContent(event: e) } else { NextEventIdle(calendar: calendar) }
        case .timer:
            TimerWing(timer: env.timer).scaleEffect(1.15)
        case .market:
            MarketWing(market: env.market).scaleEffect(1.1)
        case .rotating:
            RotatingWing(env: env).scaleEffect(1.1)
        case .agents:
            AgentWing(store: env.agents).scaleEffect(1.15)
        case .none:
            EmptyView()
        }
    }
}

/// Now-playing line; falls back to the clock when nothing is playing so peek is never blank.
struct MediaPeekContent: View {
    @ObservedObject var media: MediaService
    var body: some View {
        if let np = media.nowPlaying {
            HStack(spacing: 9) {
                ArtworkView(image: media.artwork, size: 24, cornerRadius: 6, isPlaying: np.isPlaying, accent: media.accent)
                VStack(alignment: .leading, spacing: 0) {
                    MarqueeText(text: np.title, font: .notch(12, .semibold), height: 15)
                    MarqueeText(text: np.artist, font: .notch(10), color: .white.opacity(0.55), height: 12)
                }
            }
            .padding(.horizontal, 22)
        } else {
            ClockPeekContent()
        }
    }
}

struct ClockPeekContent: View {
    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { ctx in
            HStack(spacing: 8) {
                Text(ctx.date, format: .dateTime.hour().minute()).font(.notchDigits(16, .bold))
                Text(ctx.date, format: .dateTime.weekday(.abbreviated).month(.abbreviated).day())
                    .font(.notch(11)).foregroundStyle(.white.opacity(0.55))
            }
        }
    }
}

struct StatPeekContent: View {
    let kind: WidgetKind
    @ObservedObject var stats: StatsService
    var body: some View {
        // The peek shows briefly, so it holds its own demand for as long as it's on screen.
        StatWing(kind: kind, stats: stats)
            .scaleEffect(1.15)
            .retainingStats(stats, kind.metric.map { [$0] } ?? [])
    }
}

/// `nextEvent` peek when nothing is imminent: the next event of the day, if any.
struct NextEventIdle: View {
    @ObservedObject var calendar: CalendarService
    var body: some View {
        if let e = calendar.events.first(where: { $0.end > Date() && !$0.isAllDay }) {
            HStack(spacing: 8) {
                Image(systemName: "calendar").foregroundStyle(.white.opacity(0.6))
                Text(e.title).font(.notch(11, .semibold)).lineLimit(1)
                Text(e.start, format: .dateTime.hour().minute()).font(.notchDigits(10)).foregroundStyle(.white.opacity(0.55))
            }
            .padding(.horizontal, 22)
        } else {
            Text("No upcoming events").font(.notch(11)).foregroundStyle(.white.opacity(0.45))
        }
    }
}

/// Content for the two strips of the peek that sit beside the hardware notch.
/// Media: source app on the left, live visualizer on the right. Imminent meeting: calendar on the
/// left, countdown on the right. Anything else leaves them empty.
struct PeekBands: View {
    let kind: WidgetKind
    @ObservedObject var media: MediaService
    @ObservedObject var calendar: CalendarService
    let calendarEnabled: Bool
    let notchWidth: CGFloat

    var body: some View {
        HStack(spacing: 0) {
            left.frame(maxWidth: .infinity)
            Color.clear.frame(width: notchWidth)
            right.frame(maxWidth: .infinity)
        }
        .padding(.horizontal, 10)
    }

    private var mode: Mode {
        if calendarEnabled, let e = calendar.imminent { return .event(e) }
        if kind.usesMedia, let np = media.nowPlaying { return .media(np) }
        return .none
    }

    private enum Mode { case media(NowPlaying), event(CalendarEvent), none }

    @ViewBuilder private var left: some View {
        switch mode {
        case .media(let np):
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 5) { SourceAppIcon(bundleID: np.sourceBundleID); label("NOW PLAYING") }
                SourceAppIcon(bundleID: np.sourceBundleID)
            }
        case .event:
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 5) { Image(systemName: "calendar").font(.system(size: 11, weight: .semibold)); label("UP NEXT") }
                Image(systemName: "calendar").font(.system(size: 11, weight: .semibold))
            }
            .foregroundStyle(.white.opacity(0.75))
        case .none:
            EmptyView()
        }
    }

    @ViewBuilder private var right: some View {
        switch mode {
        case .media(let np):
            VisualizerBars(isPlaying: np.isPlaying, color: media.accent, height: 13, barWidth: 2.5)
        case .event(let e):
            TimelineView(.periodic(from: .now, by: 1)) { ctx in
                Text(CalendarLogic.countdownText(until: e.start, now: ctx.date))
                    .font(.notchDigits(10, .semibold)).foregroundStyle(StatTone.good)
            }
        case .none:
            EmptyView()
        }
    }

    private func label(_ text: String) -> some View {
        Text(text).font(.notch(7.5, .bold)).tracking(0.6).foregroundStyle(.white.opacity(0.5)).fixedSize()
    }
}

/// The playing app's icon, small and non-interactive (the expanded view has the clickable one).
struct SourceAppIcon: View {
    let bundleID: String?
    var body: some View {
        if let bundleID, let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) {
            Image(nsImage: NSWorkspace.shared.icon(forFile: url.path)).resizable()
                .frame(width: 15, height: 15)
        } else {
            Image(systemName: "music.note").font(.system(size: 10, weight: .semibold)).foregroundStyle(.white.opacity(0.6))
        }
    }
}
