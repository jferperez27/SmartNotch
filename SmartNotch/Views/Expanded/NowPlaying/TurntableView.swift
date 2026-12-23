import SwiftUI

/// Now Playing as a turntable. The record turns while music plays and the tonearm is the progress
/// bar: it moves inwards with the song, and dragging it seeks. Clicking the record plays or pauses.
struct TurntableView: View {
    @ObservedObject var media: MediaService
    var lyrics: LyricsService? = nil
    var artScale: Double = 1
    /// Where the needle is being held, 0…1.
    @State private var held: Double?

    var body: some View {
        let np = media.nowPlaying
        GeometryReader { geo in
            let deck = Tonearm(in: geo.size, scale: artScale)
            ZStack(alignment: .topLeading) {
                RadialGradient(colors: [media.accent.opacity(np == nil ? 0 : 0.38), .clear], center: .center, startRadius: 0, endRadius: deck.radius * 1.7)
                    .frame(width: deck.radius * 3.4, height: deck.radius * 3.4).position(deck.center)
                    .allowsHitTesting(false)
                platter(deck, playing: np?.isPlaying ?? false)
                TimelineView(.animation(minimumInterval: 1, paused: !(np?.isPlaying ?? false) || held != nil)) { ctx in
                    arm(deck, np: np, at: ctx.date)
                }
                details(np)
                    .padding(.leading, 346)
                    .frame(width: geo.size.width, height: geo.size.height)
            }
            .coordinateSpace(name: "deck")
        }
    }

    // MARK: The deck

    private func platter(_ deck: Tonearm, playing: Bool) -> some View {
        PlatterDisc(image: media.artwork, size: deck.radius * 2, playing: playing)
            .contentShape(Circle())
            .onTapGesture { if media.nowPlaying != nil { media.send(.togglePlayPause) } }
            .help(media.nowPlaying == nil ? "" : playing ? "Pause" : "Play")
            .position(deck.center)
            .accessibilityHidden(true)   // the buttons say the same
    }

    private func arm(_ deck: Tonearm, np: NowPlaying?, at date: Date) -> some View {
        let progress = held ?? np?.progress(at: date) ?? 0
        let angle = np == nil ? deck.parked : deck.angle(at: progress)
        let canSeek = (np?.duration ?? 0) > 0
        return ZStack {
            ArmView(length: deck.length, tint: AccentInk.readable(media.accent), held: held != nil)
                .rotationEffect(.radians(angle), anchor: ArmView.anchor(deck.length))
                .position(ArmView.position(deck))
                .allowsHitTesting(false)
            Circle().fill(.clear).contentShape(Circle()).frame(width: 44, height: 44)
                .position(deck.needle(at: angle))
                .gesture(seek(deck, np), including: canSeek ? .all : .none)
                .help(canSeek ? "Drag to move through the song" : "")
        }
        // Swings over for a new song and when music starts or stops. Not for ordinary progress: a
        // running animation would redraw the notch every frame.
        .animation(.smooth(duration: 0.6), value: np?.trackID)
        .accessibilityElement()
        .accessibilityLabel("Position in song")
        .accessibilityValue(np.map { "\(TimeFormat.clock($0.elapsed(at: date))) of \(TimeFormat.clock($0.duration))" } ?? "")
        .accessibilityAdjustableAction { direction in
            guard let np, canSeek else { return }
            let step: TimeInterval = direction == .increment ? 10 : -10
            media.send(.seek(min(np.duration, max(0, np.elapsed(at: Date()) + step))))
        }
    }

    private func seek(_ deck: Tonearm, _ np: NowPlaying?) -> some Gesture {
        DragGesture(minimumDistance: 2, coordinateSpace: .named("deck"))
            .onChanged { held = deck.progress(at: $0.location) }
            .onEnded { v in
                guard let np else { held = nil; return }
                let p = deck.progress(at: v.location)
                held = p
                media.send(.seek(p * np.duration))
                Task {   // until the player reports its new position
                    try? await Task.sleep(nanoseconds: 400_000_000)
                    held = nil
                }
            }
    }

    // MARK: Words and buttons

    private func details(_ np: NowPlaying?) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(np?.title ?? "Nothing playing").font(.notch(16, .bold)).lineLimit(2).minimumScaleFactor(0.85)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(np.map { $0.artist.isEmpty ? $0.album : $0.artist } ?? "Put something on").font(.notch(12, .medium))
                        .foregroundStyle(.white.opacity(0.68)).lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .help(np.map { [$0.title, $0.artist, $0.album].filter { !$0.isEmpty }.joined(separator: "\n") } ?? "")
                VStack(alignment: .trailing, spacing: 6) {
                    HStack(spacing: 6) {
                        if np != nil, let lyrics { LyricsSwitch(lyrics: lyrics) }
                        SourceAppButton(bundleID: np?.sourceBundleID)
                    }
                }
            }
            Spacer(minLength: 4)
            if let np, let lyrics { LyricPeek(lyrics: lyrics, np: np, accent: media.accent) }
            Spacer(minLength: 4)
            HStack(spacing: 0) {
                MediaControls(media: media, isPlaying: np?.isPlaying ?? false).padding(.leading, -7)
                Spacer(minLength: 8)
                if let np { time(np) }
            }
        }
    }

    private func time(_ np: NowPlaying) -> some View {
        TimelineView(.animation(minimumInterval: 1, paused: !np.isPlaying || held != nil)) { ctx in
            let at = held.map { $0 * np.duration } ?? np.elapsed(at: ctx.date)
            Text(np.duration > 0 ? "\(TimeFormat.clock(at)) of \(TimeFormat.clock(np.duration))" : TimeFormat.clock(at))
                .font(.notchDigits(11.5, .semibold))
                .foregroundStyle(held == nil ? .white.opacity(0.68) : AccentInk.readable(media.accent))
        }
        .accessibilityHidden(true)
    }
}

private struct PlatterDisc: View {
    let image: NSImage?
    let size: CGFloat
    let playing: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Group {
            if reduceMotion { disc } else { LoopingView(motion: SleeveAndDisc.turning, paused: !playing) { disc } }
        }
        .frame(width: size, height: size)
        .background(Circle().fill(Color(white: 0.17)).padding(-1))   // the platter's rim
    }

    private var disc: some View { Disc(image: image, size: size, label: 0.45, grooves: 8) }
}

/// The arm, drawn pointing right from its pivot.
private struct ArmView: View {
    let length: CGFloat
    let tint: Color
    let held: Bool
    private static let tail: CGFloat = 40

    static func anchor(_ length: CGFloat) -> UnitPoint { UnitPoint(x: tail / (length + tail + 10), y: 0.5) }
    /// Puts the pivot where the deck has it.
    static func position(_ deck: Tonearm) -> CGPoint {
        CGPoint(x: deck.pivot.x - tail + (deck.length + tail + 10) / 2, y: deck.pivot.y)
    }

    var body: some View {
        Canvas { ctx, size in
            let y = size.height / 2, x = Self.tail
            func block(_ r: CGRect, _ radius: CGFloat, _ c: Color) { ctx.fill(Path(roundedRect: r, cornerRadius: radius), with: .color(c)) }
            block(CGRect(x: x - 17, y: y - 17, width: 34, height: 34), 17, Color(white: 0.15))
            ctx.stroke(Path(ellipseIn: CGRect(x: x - 17, y: y - 17, width: 34, height: 34)), with: .color(Color(white: 0.32)), lineWidth: 1)
            block(CGRect(x: x - 34, y: y - 7, width: 18, height: 14), 4, Color(white: 0.55))
            var tube = Path()
            tube.move(to: CGPoint(x: x - 20, y: y)); tube.addLine(to: CGPoint(x: x + length - 8, y: y))
            ctx.stroke(tube, with: .color(.black.opacity(0.45)), style: StrokeStyle(lineWidth: 6.5, lineCap: .round))
            ctx.stroke(tube, with: .color(Color(white: 0.86)), style: StrokeStyle(lineWidth: 3.5, lineCap: .round))
            block(CGRect(x: x - 6, y: y - 6, width: 12, height: 12), 6, Color(white: 0.55))
            let grow: CGFloat = held ? 2 : 0
            block(CGRect(x: x + length - 13 - grow, y: y - 5.5 - grow, width: 22 + 2 * grow, height: 11 + 2 * grow), 3, tint)
        }
        .frame(width: length + Self.tail + 10, height: 44)
    }
}

/// Lyrics on or off.
private struct LyricsSwitch: View {
    @ObservedObject var lyrics: LyricsService

    var body: some View {
        LyricsToggle(on: lyrics.panelOpen, help: help) { lyrics.panelOpen.toggle() }
    }

    private var help: String {
        switch lyrics.state {
        case .unavailable where lyrics.panelOpen: return "No lyrics for this song"
        case .failed where lyrics.panelOpen: return "Couldn't load lyrics"
        default: return lyrics.panelOpen ? "Hide lyrics" : "Show lyrics"
        }
    }
}

/// The line being sung and the next one. Clicking opens the sing-along view.
private struct LyricPeek: View {
    @ObservedObject var lyrics: LyricsService
    let np: NowPlaying
    let accent: Color
    @State private var hovering = false

    var body: some View {
        if lyrics.panelOpen {
            switch lyrics.state {
            case .loaded(let l) where l.isSynced:
                expander {
                    TimelineView(.explicit(l.lineChanges(for: np, from: .now))) { ctx in
                        let i = l.lineIndex(for: np, at: ctx.date) ?? -1
                        ZStack(alignment: .leading) {
                            VStack(alignment: .leading, spacing: 1) {
                                Text(l.text(at: i)).font(.notch(14, .bold)).foregroundStyle(AccentInk.readable(accent))
                                Text(l.text(at: i + 1)).font(.notch(11.5, .medium)).foregroundStyle(.white.opacity(0.6))
                            }
                            .lineLimit(1).minimumScaleFactor(0.8)
                            .id(i).transition(.lyricLine)
                        }
                        .animation(.smooth(duration: 0.35), value: i)
                    }
                }
            case .loaded(let l) where !l.plain.isEmpty:
                expander { Text("Read the lyrics").font(.notch(13, .semibold)).foregroundStyle(AccentInk.readable(accent)) }
            case .loaded: quiet("Instrumental")
            case .idle, .loading: quiet("Finding lyrics…")
            case .unavailable, .failed: EmptyView()
            }
        }
    }

    private func quiet(_ text: String) -> some View {
        Text(text).font(.notch(12, .medium)).foregroundStyle(.white.opacity(0.6))
    }

    private func expander<V: View>(@ViewBuilder _ content: () -> V) -> some View {
        Button { lyrics.expanded = true } label: {
            HStack(spacing: 8) {
                content().frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: "arrow.up.left.and.arrow.down.right").font(.system(size: 10, weight: .bold))
                    .foregroundStyle(.white.opacity(hovering ? 0.95 : 0.5))
            }
            .padding(.horizontal, 8).padding(.vertical, 4)
            .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(.white.opacity(hovering ? 0.10 : 0)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.horizontal, -8)
        .onHover { hovering = $0 }
        .animation(.easeOut(duration: 0.15), value: hovering)
        .help("Sing along: show the lyrics large")
    }
}

extension Lyrics {
    /// The line at `i` as drawn: a note for a gap or before the first line, blank past the end.
    func text(at i: Int) -> String {
        guard synced.indices.contains(i) else { return i < 0 ? "♪" : " " }
        return synced[i].text.isEmpty ? "♪" : synced[i].text
    }
}
