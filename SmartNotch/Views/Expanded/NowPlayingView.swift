import SwiftUI

struct NowPlayingExpandedView: View {
    @ObservedObject var media: MediaService
    /// nil while the lyrics feature is switched off.
    var lyrics: LyricsService? = nil
    var artScale: Double = 1.0

    var body: some View {
        if let np = media.nowPlaying {
            if let lyrics {
                LyricsAwareNowPlaying(media: media, lyrics: lyrics, np: np, artScale: artScale)
            } else {
                standard(np)
            }
        } else {
            VStack(spacing: 6) {
                Image(systemName: "music.note").font(.system(size: 22, weight: .semibold))
                Text("Nothing playing").font(.notch(12, .medium))
            }
            .foregroundStyle(.white.opacity(0.4))
        }
    }

    private func standard(_ np: NowPlaying) -> some View {
        NowPlayingLayout(media: media, np: np, artScale: artScale) {
            SourceAppButton(bundleID: np.sourceBundleID)
        }
    }
}

/// Artwork, then title, progress and controls. With `lyricsPanel`, the lyrics get a third column
/// beside the controls, so both are on screen together.
private struct NowPlayingLayout<Accessory: View>: View {
    @ObservedObject var media: MediaService
    let np: NowPlaying
    let artScale: Double
    var lyricsPanel: AnyView? = nil
    @ViewBuilder let accessory: () -> Accessory

    /// Width of the title/progress/controls column while lyrics share the row.
    static var controlsWidthWithLyrics: CGFloat { 196 }

    var body: some View {
        HStack(alignment: .center, spacing: 16) {
            ArtworkView(image: media.artwork, size: 92 * artScale, cornerRadius: 14 * artScale, isPlaying: np.isPlaying, accent: media.accent)
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .top, spacing: 8) {
                    VStack(alignment: .leading, spacing: 1) {
                        MarqueeText(text: np.title, font: .notch(15, .bold), height: 20)
                        MarqueeText(text: np.artist.isEmpty ? np.album : np.artist,
                                    font: .notch(12, .medium), color: .white.opacity(0.6), height: 16)
                    }
                    if lyricsPanel == nil { accessory() }
                }
                Spacer(minLength: 6)
                ProgressSection(media: media, np: np)
                MediaControls(media: media, isPlaying: np.isPlaying)
                    .padding(.top, 2)
            }
            .frame(width: lyricsPanel == nil ? nil : Self.controlsWidthWithLyrics)
            .frame(height: 92 * artScale)
            if let lyricsPanel {
                Rectangle().fill(.white.opacity(0.08)).frame(width: 1, height: 72 * artScale)
                HStack(alignment: .top, spacing: 6) {
                    lyricsPanel.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                    accessory()
                }
                .frame(height: 92 * artScale)
                .transition(.opacity.combined(with: .move(edge: .trailing)))
            }
        }
    }
}

private struct LyricsAwareNowPlaying: View {
    @ObservedObject var media: MediaService
    @ObservedObject var lyrics: LyricsService
    let np: NowPlaying
    let artScale: Double

    /// The column stays away for songs with no lyrics rather than holding an empty message.
    private var showsColumn: Bool {
        guard lyrics.panelOpen else { return false }
        switch lyrics.state {
        case .unavailable, .failed: return false
        default: return true
        }
    }

    private var toggleHelp: String {
        switch lyrics.state {
        case .unavailable where lyrics.panelOpen: return "No lyrics for this song"
        case .failed where lyrics.panelOpen: return "Couldn't load lyrics"
        default: return lyrics.panelOpen ? "Hide lyrics" : "Show lyrics"
        }
    }

    var body: some View {
        NowPlayingLayout(media: media, np: np, artScale: artScale,
                         lyricsPanel: showsColumn ? AnyView(LyricsPanel(lyrics: lyrics, np: np, accent: media.accent)) : nil) {
            VStack(spacing: 6) {
                SourceAppButton(bundleID: np.sourceBundleID)
                LyricsToggle(on: lyrics.panelOpen, help: toggleHelp) {
                    lyrics.panelOpen.toggle()
                }
            }
        }
        .animation(.smooth(duration: 0.3), value: showsColumn)
        // Fetch only while the panel is open, and follow track changes while it is.
        .onAppear { if lyrics.panelOpen { lyrics.load(for: np) } }
        .onChange(of: lyrics.panelOpen) { _, open in if open { lyrics.load(for: np) } }
        .onChange(of: np.trackID) { _, _ in if lyrics.panelOpen { lyrics.load(for: np) } }
    }
}

private struct LyricsToggle: View {
    let on: Bool
    var help: String
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: on ? "quote.bubble.fill" : "quote.bubble")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.white.opacity(on ? 0.95 : (hovering ? 0.8 : 0.5)))
                .frame(width: 20, height: 18)
                .contentTransition(.symbolEffect(.replace))
        }
        .buttonStyle(PressScaleStyle())
        .onHover { hovering = $0 }
        .help(help)
    }
}

/// Synced lyrics as a three-line window (previous, current, next) that slides as the song plays.
/// Plain lyrics scroll; other states get a short message.
private struct LyricsPanel: View {
    @ObservedObject var lyrics: LyricsService
    let np: NowPlaying
    let accent: Color

    var body: some View {
        switch lyrics.state {
        case .loaded(let l) where l.isSynced: SyncedLyricsView(lyrics: l, np: np, accent: accent)
        case .loaded(let l) where l.instrumental && l.plain.isEmpty: message("Instrumental", symbol: "music.note")
        case .loaded(let l):
            ScrollView(.vertical, showsIndicators: false) {
                Text(l.plain).font(.notch(11, .medium)).foregroundStyle(.white.opacity(0.75))
                    .lineSpacing(2).frame(maxWidth: .infinity, alignment: .leading)
            }
        case .idle, .loading:
            HStack(spacing: 6) {
                ProgressView().controlSize(.small).scaleEffect(0.6)
                Text("Finding lyrics…").font(.notch(11, .medium)).foregroundStyle(.white.opacity(0.45))
            }
            .frame(maxHeight: .infinity)
        case .unavailable: message("No lyrics for this song", symbol: "text.badge.xmark")
        case .failed: message("Couldn't load lyrics", symbol: "wifi.exclamationmark")
        }
    }

    private func message(_ text: String, symbol: String) -> some View {
        Label(text, systemImage: symbol)
            .font(.notch(11.5, .medium))
            .foregroundStyle(.white.opacity(0.45))
            .frame(maxHeight: .infinity)
    }
}

private struct SyncedLyricsView: View {
    let lyrics: Lyrics
    let np: NowPlaying
    let accent: Color

    var body: some View {
        // Four ticks a second keeps line changes within ~0.25 s of the singer, and only while visible.
        TimelineView(.periodic(from: .now, by: 0.25)) { ctx in
            let current = lyrics.lineIndex(at: np.elapsed(at: ctx.date))
            LyricsWindow(lines: lyrics.synced, current: current, accent: accent)
        }
    }
}

private struct LyricsWindow: View {
    let lines: [LyricLine]
    /// nil before the first line: show a music note with the first line coming up.
    let current: Int?
    let accent: Color

    private struct Row: Identifiable { let id: Int; let text: String; let offset: Int }

    private var rows: [Row] {
        let c = current ?? -1
        // Always three rows (blank where there's no line) so the current line stays in the middle.
        return (c - 1...c + 1).map { i in
            let text: String
            if i == -1 { text = "♪" }
            else if lines.indices.contains(i) { text = lines[i].text.isEmpty ? "♪" : lines[i].text }
            else { text = " " }
            return Row(id: i, text: text, offset: i - c)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            ForEach(rows) { row in
                Text(row.text)
                    .font(.notch(row.offset == 0 ? 13 : 11, row.offset == 0 ? .bold : .medium))
                    .foregroundStyle(row.offset == 0 ? AnyShapeStyle(highlight) : AnyShapeStyle(.white.opacity(row.offset < 0 ? 0.3 : 0.5)))
                    .lineLimit(row.offset == 0 ? 2 : 1)
                    .truncationMode(.tail)
                    .minimumScaleFactor(0.8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .transition(.lyricLine)
            }
        }
        .frame(maxHeight: .infinity, alignment: .center)
        // Soft top and bottom edges, so lines fade in and out rather than being cut off.
        .mask(LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .black, location: 0.12),
                                     .init(color: .black, location: 0.88), .init(color: .clear, location: 1)],
                             startPoint: .top, endPoint: .bottom))
        .animation(.smooth(duration: 0.4), value: current)
    }

    /// The accent can be very dark; mix it toward white so the current line stays readable.
    private var highlight: Color { accent == .white ? .white : Color(nsColor: NSColor(accent).blended(withFraction: 0.45, of: .white) ?? .white) }
}

private struct ProgressSection: View {
    @ObservedObject var media: MediaService
    let np: NowPlaying

    var body: some View {
        // Redraws twice a second, and only while this view is on screen and playing.
        TimelineView(.periodic(from: .now, by: 0.5)) { ctx in
            let elapsed = np.elapsed(at: ctx.date)
            VStack(spacing: 1) {
                ScrubBar(progress: np.progress(at: ctx.date), accent: media.accent) { frac in
                    media.send(.seek(frac * np.duration))
                }
                HStack {
                    Text(TimeFormat.clock(elapsed))
                    Spacer()
                    Text("-" + TimeFormat.clock(max(0, np.duration - elapsed)))
                }
                .font(.notchDigits(10))
                .foregroundStyle(.white.opacity(0.45))
            }
        }
    }
}

struct MediaControls: View {
    @ObservedObject var media: MediaService
    let isPlaying: Bool

    var body: some View {
        HStack(spacing: 26) {
            ControlButton(symbol: "backward.fill", size: 15) { media.send(.previous) }
            ControlButton(symbol: isPlaying ? "pause.fill" : "play.fill", size: 20) { media.send(.togglePlayPause) }
            ControlButton(symbol: "forward.fill", size: 15) { media.send(.next) }
        }
        .frame(maxWidth: .infinity)
    }
}

struct ControlButton: View {
    let symbol: String
    let size: CGFloat
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: size, weight: .bold))
                .foregroundStyle(.white.opacity(hovering ? 1 : 0.85))
                .frame(width: 30, height: 24)
                .contentTransition(.symbolEffect(.replace))
        }
        .buttonStyle(PressScaleStyle())
        .onHover { hovering = $0 }
    }
}

struct PressScaleStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.86 : 1)
            .animation(.spring(response: 0.25, dampingFraction: 0.7), value: configuration.isPressed)
    }
}

/// Icon of the app currently playing; clicking it brings that app forward.
struct SourceAppButton: View {
    let bundleID: String?

    var body: some View {
        if let bundleID, let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) {
            Button {
                NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
            } label: {
                Image(nsImage: NSWorkspace.shared.icon(forFile: url.path))
                    .resizable().frame(width: 20, height: 20)
                    .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
            }
            .buttonStyle(PressScaleStyle())
            .help("Open \(url.deletingPathExtension().lastPathComponent)")
        }
    }
}
