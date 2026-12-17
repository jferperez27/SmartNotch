import SwiftUI

/// Artwork in a wing. When symmetric wings give it extra room, it grows into art + title/artist
/// instead of leaving black space beside the notch.
struct ArtWing: View {
    @ObservedObject var media: MediaService
    static let titleThreshold: CGFloat = 90

    var body: some View {
        GeometryReader { g in
            HStack(spacing: 7) {
                ArtworkView(image: media.artwork, size: 22, cornerRadius: 6, isPlaying: media.isPlaying, accent: media.accent)
                if g.size.width >= Self.titleThreshold, let np = media.nowPlaying {
                    VStack(alignment: .leading, spacing: -1) {
                        MarqueeText(text: np.title, font: .notch(10.5, .semibold), height: 13)
                        Text(np.artist).font(.notch(8.5)).foregroundStyle(.white.opacity(0.55)).lineLimit(1)
                    }
                    .transition(.opacity)
                }
            }
            .frame(width: g.size.width, height: g.size.height, alignment: .leading)
            .animation(.easeOut(duration: 0.25), value: g.size.width >= Self.titleThreshold)
        }
    }
}

/// Decorative visualizer in the right wing.
struct VisualizerWing: View {
    @ObservedObject var media: MediaService
    @ObservedObject var audio: AudioLevelService
    var body: some View {
        VisualizerBars(isPlaying: media.isPlaying, color: media.accent, height: 15,
                       realLevels: audio.isActive ? audio.levels : nil)
    }
}

/// Peek content: current track, also used for the track-change toast.
struct NowPlayingPeek: View {
    @ObservedObject var media: MediaService
    let layout: NotchLayout

    var body: some View {
        VStack(spacing: 0) {
            Spacer(minLength: layout.notch.height)
            if let np = media.nowPlaying {
                HStack(spacing: 9) {
                    ArtworkView(image: media.artwork, size: 24, cornerRadius: 6, isPlaying: np.isPlaying, accent: media.accent)
                    VStack(alignment: .leading, spacing: 0) {
                        MarqueeText(text: np.title, font: .notch(12, .semibold), height: 15)
                        MarqueeText(text: np.artist, font: .notch(10), color: .white.opacity(0.55), height: 12)
                    }
                    VisualizerBars(isPlaying: np.isPlaying, color: media.accent, height: 12, barWidth: 2.5)
                }
                .padding(.horizontal, 22)
                .frame(height: layout.peekHeightBelowNotch)
            } else {
                Text("Nothing playing")
                    .font(.notch(11)).foregroundStyle(.white.opacity(0.45))
                    .frame(height: layout.peekHeightBelowNotch)
            }
        }
    }
}
