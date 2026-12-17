import SwiftUI

struct NowPlayingExpandedView: View {
    @ObservedObject var media: MediaService
    var artScale: Double = 1.0

    var body: some View {
        if let np = media.nowPlaying {
            HStack(alignment: .center, spacing: 16) {
                ArtworkView(image: media.artwork, size: 92 * artScale, cornerRadius: 14 * artScale, isPlaying: np.isPlaying, accent: media.accent)
                VStack(alignment: .leading, spacing: 0) {
                    HStack(alignment: .top, spacing: 8) {
                        VStack(alignment: .leading, spacing: 1) {
                            MarqueeText(text: np.title, font: .notch(15, .bold), height: 20)
                            MarqueeText(text: np.artist.isEmpty ? np.album : np.artist,
                                        font: .notch(12, .medium), color: .white.opacity(0.6), height: 16)
                        }
                        SourceAppButton(bundleID: np.sourceBundleID)
                    }
                    Spacer(minLength: 6)
                    ProgressSection(media: media, np: np)
                    MediaControls(media: media, isPlaying: np.isPlaying)
                        .padding(.top, 2)
                }
                        .frame(height: 92 * artScale)
            }
        } else {
            VStack(spacing: 6) {
                Image(systemName: "music.note").font(.system(size: 22, weight: .semibold))
                Text("Nothing playing").font(.notch(12, .medium))
            }
            .foregroundStyle(.white.opacity(0.4))
        }
    }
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
