import SwiftUI

/// Ambient "always changing" widget: cycles through its configured items on a timer so the
/// notch keeps feeding you different information while you work.
struct RotatingWing: View {
    let env: WidgetEnvironment

    var body: some View {
        let items = env.rotationItems.isEmpty ? [.clock] : env.rotationItems
        let interval = max(2, env.rotationInterval)
        TimelineView(.periodic(from: .now, by: interval)) { ctx in
            let idx = Int(ctx.date.timeIntervalSinceReferenceDate / interval) % items.count
            // The container (not the item) carries the animation so insertion and removal run as one
            // crossfade: the old item drifts up and blurs out while the new one rises in.
            ZStack(alignment: .trailing) {
                RotatingItem(kind: items[idx], env: env)
                    .id(idx)
                    .transition(.rotatingSwap)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .trailing)
            .animation(.spring(response: 0.55, dampingFraction: 0.86), value: idx)
        }
    }
}

private struct SwapModifier: ViewModifier {
    var y: CGFloat
    var amount: CGFloat     // 0 = shown, 1 = hidden
    func body(content: Content) -> some View {
        content.offset(y: y).blur(radius: 5 * amount).opacity(1 - amount)
    }
}

extension AnyTransition {
    /// Soft vertical swap used by the rotating widget.
    static var rotatingSwap: AnyTransition {
        .asymmetric(insertion: .modifier(active: SwapModifier(y: 9, amount: 1), identity: SwapModifier(y: 0, amount: 0)),
                    removal: .modifier(active: SwapModifier(y: -9, amount: 1), identity: SwapModifier(y: 0, amount: 0)))
    }
}

private struct RotatingItem: View {
    let kind: WidgetKind
    let env: WidgetEnvironment

    var body: some View {
        switch kind {
        case .nowPlayingArt, .nowPlayingTitle, .visualizer:
            RotatingNowPlaying(media: env.media)
        case .cpu, .gpu, .memory, .network, .battery, .temps:
            StatWing(kind: kind, stats: env.stats)
        case .nextEvent:
            RotatingEvent(calendar: env.calendar)
        case .clock:
            ClockWing()
        case .timer:
            TimerWing(timer: env.timer)
        case .market:
            MarketWing(market: env.market)
        case .agents:
            AgentWing(store: env.agents)
        case .rotating, .none:
            EmptyView()
        }
    }
}

private struct RotatingNowPlaying: View {
    @ObservedObject var media: MediaService
    var body: some View {
        HStack(spacing: 7) {
            if let np = media.nowPlaying {
                ArtworkView(image: media.artwork, size: 18, cornerRadius: 5, isPlaying: np.isPlaying, accent: media.accent)
                VStack(alignment: .leading, spacing: -1) {
                    MarqueeText(text: np.title, font: .notch(10.5, .semibold), height: 13).frame(width: 92)
                    Text(np.artist).font(.notch(8.5)).foregroundStyle(.white.opacity(0.55)).lineLimit(1)
                }
            } else {
                Image(systemName: "music.note").font(.system(size: 11)).foregroundStyle(.white.opacity(0.5))
                Text("Not playing").font(.notch(10)).foregroundStyle(.white.opacity(0.45))
            }
        }
    }
}

private struct RotatingEvent: View {
    @ObservedObject var calendar: CalendarService
    var body: some View {
        if let e = calendar.events.first(where: { $0.end > Date() && !$0.isAllDay }) {
            HStack(spacing: 6) {
                Image(systemName: "calendar").font(.system(size: 10)).foregroundStyle(.white.opacity(0.6))
                VStack(alignment: .leading, spacing: -1) {
                    Text(e.title).font(.notch(10.5, .semibold)).lineLimit(1).frame(maxWidth: 90, alignment: .leading)
                    Text(e.start, format: .dateTime.hour().minute()).font(.notchDigits(8.5)).foregroundStyle(.white.opacity(0.55))
                }
            }
        } else {
            HStack(spacing: 6) {
                Image(systemName: "calendar").font(.system(size: 10)).foregroundStyle(.white.opacity(0.5))
                Text("No events").font(.notch(10)).foregroundStyle(.white.opacity(0.45))
            }
        }
    }
}
