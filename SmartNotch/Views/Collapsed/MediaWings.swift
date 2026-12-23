import SwiftUI

/// The record in its sleeve. Beside anything but the visualizer the wing has room for the title and
/// artist too, so they fill it instead of black space.
struct ArtWing: View {
    @ObservedObject var media: MediaService
    var side: WingSide = .left
    static let titleThreshold: CGFloat = 76
    private static let sleeve: CGFloat = 20, spacing: CGFloat = 7
    /// Where the title starts: after the sleeve and the record showing past it.
    static let titleInset = (sleeve * 1.28).rounded(.up) + spacing

    var body: some View {
        GeometryReader { g in
            let roomy = g.size.width >= Self.titleThreshold
            HStack(spacing: Self.spacing) {
                if side == .left { record }
                if roomy, let np = media.nowPlaying { TrackLines(track: np, side: side).transition(.opacity) }
                if side == .right { record }
            }
            .frame(width: g.size.width, height: g.size.height, alignment: side == .left ? .leading : .trailing)
            .animation(.easeOut(duration: 0.25), value: roomy)
        }
    }

    private var record: some View {
        SleeveAndDisc(image: media.artwork, size: Self.sleeve, playing: media.isPlaying, mirrored: side == .right)
    }
}

/// Decorative visualizer.
struct VisualizerWing: View {
    @ObservedObject var media: MediaService
    @ObservedObject var audio: AudioLevelService
    var body: some View {
        VisualizerBars(isPlaying: media.isPlaying, color: media.isPlaying ? media.accent : TileInk.quiet, barCount: 5, height: 18,
                       live: audio.isActive ? audio.levelUpdates : nil)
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
