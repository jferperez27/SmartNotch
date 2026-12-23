import SwiftUI

/// The Now Playing page. It opens as a turntable; clicking the lyrics expands them into the
/// sing-along view, and its little cover brings the record back.
struct NowPlayingExpandedView: View {
    @ObservedObject var media: MediaService
    /// nil while the lyrics feature is switched off.
    var lyrics: LyricsService? = nil
    var artScale: Double = 1.0

    var body: some View {
        if let lyrics, let np = media.nowPlaying {
            WithLyrics(media: media, lyrics: lyrics, np: np, artScale: artScale)
        } else {
            TurntableView(media: media, artScale: artScale)
        }
    }

    private struct WithLyrics: View {
        @ObservedObject var media: MediaService
        @ObservedObject var lyrics: LyricsService
        let np: NowPlaying
        let artScale: Double

        var body: some View {
            let face = NowPlayingFace.shown(expanded: lyrics.expanded, panelOpen: lyrics.panelOpen, state: lyrics.state)
            ZStack {
                switch face {
                case .turntable:
                    TurntableView(media: media, lyrics: lyrics, artScale: artScale)
                        .transition(.opacity.combined(with: .scale(scale: 0.96, anchor: .bottomLeading)))
                case .singAlong:
                    SingAlongView(media: media, lyrics: lyrics, np: np)
                        .transition(.opacity.combined(with: .scale(scale: 1.04)))
                }
            }
            .animation(.smooth(duration: 0.35), value: face)
            // Fetch only while lyrics are wanted, and follow track changes while they are.
            .onAppear { if lyrics.panelOpen { lyrics.load(for: np) } }
            .onChange(of: lyrics.panelOpen) { _, open in if open { lyrics.load(for: np) } }
            .onChange(of: np.trackID) { _, _ in if lyrics.panelOpen { lyrics.load(for: np) } }
        }
    }
}

enum AccentInk {
    /// The artwork's color, mixed toward white so words in it stay readable: accents can be very dark.
    static func readable(_ accent: Color) -> Color {
        accent == .white ? .white : Color(nsColor: NSColor(accent).blended(withFraction: 0.45, of: .white) ?? .white)
    }
}

struct LyricsToggle: View {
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

struct MediaControls: View {
    @ObservedObject var media: MediaService
    let isPlaying: Bool
    var spacing: CGFloat = 12

    var body: some View {
        HStack(spacing: spacing) {
            ControlButton(symbol: "backward.fill", size: 15) { media.send(.previous) }
            ControlButton(symbol: isPlaying ? "pause.fill" : "play.fill", size: 21) { media.send(.togglePlayPause) }
            ControlButton(symbol: "forward.fill", size: 15) { media.send(.next) }
        }
        .disabled(media.nowPlaying == nil)
        .opacity(media.nowPlaying == nil ? 0.35 : 1)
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
