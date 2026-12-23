import SwiftUI

/// Ambient "always changing" widget: cycles through its configured items on a timer so the
/// notch keeps feeding you different information while you work.
struct RotatingWing: View {
    let env: WidgetEnvironment
    var side: WingSide = .right
    /// Shifts the cycle (the right wing, when both wings rotate; see `WingPlanner.rotationOffset`).
    var offset = 0
    /// Dots at the outer edge saying which item is up.
    var showsPips = false

    var body: some View {
        let items = env.rotationItems.isEmpty ? [.clock] : env.rotationItems
        let interval = max(2, env.rotationInterval)
        TimelineView(.periodic(from: .now, by: interval)) { ctx in
            let idx = (Int(ctx.date.timeIntervalSinceReferenceDate / interval) + offset) % items.count
            // The container (not the item) carries the animation so insertion and removal run as one
            // crossfade: the old item drifts up and blurs out while the new one rises in.
            ZStack(alignment: alignment) {
                RotatingItem(kind: items[idx], env: env, side: side)
                    .id(idx)
                    .transition(.rotatingSwap)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: alignment)
            // A fixed, short curve: a spring keeps the whole notch re-rendering at the display's
            // full rate for about a second until it settles, every few seconds, all day.
            .animation(.easeOut(duration: 0.35), value: idx)
            .overlay(alignment: alignment) {
                if showsPips, (2...5).contains(items.count) {
                    RotationPips(count: items.count, index: idx).offset(x: (side == .left ? -1 : 1) * (WingsContainer.edgeInset / 2 + 1))
                }
            }
        }
    }

    private var alignment: Alignment { side == .left ? .leading : .trailing }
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
    let side: WingSide

    var body: some View {
        switch kind {
        case .nowPlayingArt, .nowPlayingTitle, .visualizer: RotatingNowPlaying(media: env.media, side: side)
        case .nextEvent: RotatingEvent(calendar: env.calendar, side: side)
        case .rotating, .none: EmptyView()
        default: WingWidgetView(kind: kind, env: env, side: side)
        }
    }
}

private struct RotatingNowPlaying: View {
    @ObservedObject var media: MediaService
    let side: WingSide
    var body: some View {
        if media.nowPlaying != nil {
            ArtWing(media: media, side: side)
        } else {
            InstrumentRow(side: side, value: "", label: "Not playing") {
                Image(systemName: "music.note").font(.system(size: 13, weight: .semibold)).foregroundStyle(TileInk.quiet)
            }
        }
    }
}

private struct RotatingEvent: View {
    @ObservedObject var calendar: CalendarService
    let side: WingSide
    var body: some View {
        let now = Date()
        if let e = calendar.events.first(where: { $0.end > now && !$0.isAllDay }) {
            EventRow(event: e, now: now, side: side)
        } else {
            InstrumentRow(side: side, value: "", label: "No events") { ApproachStrip(minutes: nil).frame(width: 28, height: 20) }
        }
    }
}
