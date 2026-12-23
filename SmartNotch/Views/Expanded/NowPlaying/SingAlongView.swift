import SwiftUI

/// The lyrics, large, in a room lit by the artwork. The notch's bottom edge is the progress bar,
/// and the little cover goes back to the turntable.
struct SingAlongView: View {
    @ObservedObject var media: MediaService
    @ObservedObject var lyrics: LyricsService
    let np: NowPlaying

    var body: some View {
        VStack(spacing: 8) {
            words.frame(maxWidth: .infinity, maxHeight: .infinity)
            bar
        }
        .background { room }
        .overlay(alignment: .bottom) { edge }
    }

    // MARK: Words

    @ViewBuilder private var words: some View {
        switch lyrics.state {
        case .loaded(let l) where l.isSynced:
            TimelineView(.explicit(l.lineChanges(for: np, from: .now))) { ctx in
                lines(l, l.lineIndex(for: np, at: ctx.date) ?? -1)
            }
        case .loaded(let l):
            ScrollView(.vertical, showsIndicators: false) {
                Text(l.plain).font(.notch(15, .semibold)).lineSpacing(4).multilineTextAlignment(.center).frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
            }
            .mask(LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .black, location: 0.12),
                                         .init(color: .black, location: 0.88), .init(color: .clear, location: 1)], startPoint: .top, endPoint: .bottom))
        default:
            // Between songs: say what's coming on while its words are looked up.
            VStack(spacing: 4) {
                Text(np.title).font(.notch(24, .bold)).lineLimit(2).minimumScaleFactor(0.6).multilineTextAlignment(.center)
                Text("Finding lyrics…").font(.notch(12.5, .medium)).foregroundStyle(.white.opacity(0.75))
            }
        }
    }

    private func lines(_ l: Lyrics, _ i: Int) -> some View {
        ZStack {
            VStack(spacing: 5) {
                small(i >= 0 ? l.text(at: i - 1) : " ", 0.62)
                Text(l.text(at: i)).font(.notch(26, .bold)).lineLimit(2).minimumScaleFactor(0.6).multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                small(l.text(at: i + 1), 0.78)
            }
            .id(i).transition(.lyricLine)
        }
        .animation(.smooth(duration: 0.35), value: i)
    }

    private func small(_ text: String, _ opacity: Double) -> some View {
        Text(text).font(.notch(12.5, .medium)).foregroundStyle(.white.opacity(opacity)).lineLimit(1)
    }

    // MARK: Bar

    private var bar: some View {
        HStack(spacing: 16) {
            Button { lyrics.expanded = false } label: {
                HStack(spacing: 9) {
                    SleeveAndDisc(image: media.artwork, size: 32, playing: np.isPlaying)
                    VStack(alignment: .leading, spacing: 0) {
                        Text(np.title).font(.notch(12, .semibold))
                        Text(np.artist.isEmpty ? np.album : np.artist).font(.notch(11, .medium)).foregroundStyle(.white.opacity(0.78))
                    }
                    .lineLimit(1)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(PressScaleStyle())
            .help("Back to the record")
            .accessibilityLabel("Back to the record")
            .frame(maxWidth: .infinity, alignment: .leading)
            MediaControls(media: media, isPlaying: np.isPlaying, spacing: 8)
            HStack(spacing: 8) {
                TimelineView(.animation(minimumInterval: 1, paused: !np.isPlaying)) { ctx in
                    let at = np.elapsed(at: ctx.date)
                    Text(np.duration > 0 ? "-" + TimeFormat.clock(max(0, np.duration - at)) : TimeFormat.clock(at))
                        .font(.notchDigits(11.5, .semibold))
                }
                SourceAppButton(bundleID: np.sourceBundleID)
            }
            .frame(maxWidth: .infinity, alignment: .trailing)
        }
        .frame(height: 34)
    }

    /// Fills the page out to the notch's edges; black at the top so the camera stays part of the shape.
    private var room: some View {
        ZStack {
            if let image = media.artwork {
                GeometryReader { g in
                    Image(nsImage: image).resizable().aspectRatio(contentMode: .fill)
                        .frame(width: g.size.width, height: g.size.height)
                        .clipped()
                        .blur(radius: 46, opaque: true)
                        .clipped()
                }
                .transition(.opacity).id(image.hashValue)
            } else {
                Color(white: 0.16)
            }
            LinearGradient(stops: [.init(color: .black, location: 0), .init(color: .black.opacity(0.62), location: 0.32),
                                   .init(color: .black.opacity(0.6), location: 1)], startPoint: .top, endPoint: .bottom)
        }
        .padding(.horizontal, -ExpandedContainer.sideInset).padding(.bottom, -ExpandedContainer.bottomInset).padding(.top, -10)
        .allowsHitTesting(false).accessibilityHidden(true)
    }

    @ViewBuilder private var edge: some View {
        if np.duration > 0 {
            TimelineView(.animation(minimumInterval: 1, paused: !np.isPlaying)) { ctx in
                EdgeScrubber(progress: np.progress(at: ctx.date), tint: AccentInk.readable(media.accent)) { media.send(.seek($0 * np.duration)) }
            }
            .padding(.horizontal, -ExpandedContainer.sideInset)
            .offset(y: ExpandedContainer.bottomInset)
        }
    }
}

/// Progress along the very bottom of the notch, thicker under the pointer; drag or click to seek.
private struct EdgeScrubber: View {
    let progress: Double
    let tint: Color
    let onSeek: (Double) -> Void
    @State private var held: Double?
    @State private var hovering = false

    var body: some View {
        GeometryReader { g in
            let at: (DragGesture.Value) -> Double = { Ease.clamp(Double($0.location.x / max(1, g.size.width))) }
            ZStack(alignment: .bottomLeading) {
                Color.clear
                Rectangle().fill(.white.opacity(0.22)).frame(height: hovering || held != nil ? 8 : 4)
                Rectangle().fill(tint).frame(width: g.size.width * (held ?? progress), height: hovering || held != nil ? 8 : 4)
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { held = at($0) }.onEnded { onSeek(at($0)); held = nil })
        }
        .frame(height: 12)
        .onHover { hovering = $0 }
        .animation(.easeOut(duration: 0.15), value: hovering)
        .accessibilityElement()
        .accessibilityLabel("Position in song")
        .accessibilityValue("\(Int(progress * 100)) percent")
        .accessibilityAdjustableAction { onSeek(Ease.clamp(progress + ($0 == .increment ? 0.05 : -0.05))) }
    }
}
