import SwiftUI

/// Now Playing as a record: it slides out of its sleeve and turns while music plays, and goes back
/// in when it stops. The room takes the color of the artwork.
struct RecordTile: View {
    @ObservedObject var media: MediaService
    let wide: Bool
    /// Clicking the record opens the Now Playing page.
    var open: () -> Void = {}

    var body: some View {
        let np = media.nowPlaying, playing = np?.isPlaying ?? false
        Group {
            if wide {
                HStack(spacing: 12) {
                    SleeveAndDisc(image: media.artwork, size: 88, playing: playing).contentShape(Rectangle()).onTapGesture(perform: open)
                    VStack(alignment: .leading, spacing: 5) {
                        titles(np, size: 13)
                        Spacer(minLength: 0)
                        scrub(np)
                        controls(playing, spacing: 6)
                    }
                    .frame(maxWidth: .infinity)
                }
            } else {
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 8) {
                        SleeveAndDisc(image: media.artwork, size: 42, playing: playing).contentShape(Rectangle()).onTapGesture(perform: open)
                        titles(np, size: 12)
                    }
                    Spacer(minLength: 0)
                    scrub(np)
                    controls(playing, spacing: 14)
                }
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .background { TileBleed { room } }
    }

    @ViewBuilder private var room: some View {
        if let image = media.artwork {
            GeometryReader { g in
                Image(nsImage: image).resizable().aspectRatio(contentMode: .fill)
                    .frame(width: g.size.width, height: g.size.height)
                    .blur(radius: 28, opaque: true)
                    .overlay(.black.opacity(0.52))   // keeps white text readable on any artwork
            }
            .transition(.opacity).id(image.hashValue)
        }
    }

    private func titles(_ np: NowPlaying?, size: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            MarqueeText(text: np?.title ?? "Nothing playing", font: .notch(size, .bold), height: 17)
            MarqueeText(text: np?.artist ?? "Put something on", font: .notch(10.5, .medium), color: .white.opacity(0.72), height: 14)
        }
    }

    @ViewBuilder private func scrub(_ np: NowPlaying?) -> some View {
        if let np, np.duration > 0 {
            TimelineView(.animation(minimumInterval: 1, paused: !np.isPlaying)) { ctx in
                ScrubBar(progress: np.progress(at: ctx.date), accent: .white.opacity(0.9)) { media.send(.seek($0 * np.duration)) }
                    .help("\(TimeFormat.clock(np.elapsed(at: ctx.date))) of \(TimeFormat.clock(np.duration))")
            }
        }
    }

    private func controls(_ playing: Bool, spacing: CGFloat) -> some View {
        HStack(spacing: spacing) {
            ControlButton(symbol: "backward.fill", size: 12) { media.send(.previous) }
            ControlButton(symbol: playing ? "pause.fill" : "play.fill", size: 17) { media.send(.togglePlayPause) }
            ControlButton(symbol: "forward.fill", size: 12) { media.send(.next) }
        }
        .frame(maxWidth: .infinity)
        .disabled(media.nowPlaying == nil)
        .opacity(media.nowPlaying == nil ? 0.35 : 1)
    }
}

struct SleeveAndDisc: View {
    let image: NSImage?
    let size: CGFloat
    let playing: Bool
    /// The record comes out to the left.
    var mirrored = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// One turn at 33⅓ rpm is 1.8 s; slower reads better at this size.
    static let turning = LoopMotion.turn(duration: 3.6)

    var body: some View {
        let out = size * 0.28, disc = size * 0.94
        ZStack(alignment: mirrored ? .trailing : .leading) {
            Group {
                if !reduceMotion {
                    LoopingView(motion: Self.turning, paused: !playing) { Disc(image: image, size: disc) }
                } else {
                    Disc(image: image, size: disc)
                }
            }
            .frame(width: disc, height: disc)
            // In a wing it's a small black disc on black: an edge makes it visible.
            .overlay { if size < 30 { Circle().strokeBorder(.white.opacity(0.42), lineWidth: 0.9) } }
            .offset(x: (playing ? size - disc + out : size * 0.03) * (mirrored ? -1 : 1))
            ArtworkSleeve(image: image, size: size)
        }
        .frame(width: size + out, height: size, alignment: mirrored ? .trailing : .leading)
        .animation(NotchMotion.spring, value: playing)
        .accessibilityHidden(true)
    }
}

private struct ArtworkSleeve: View {
    let image: NSImage?
    let size: CGFloat

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: size * 0.08, style: .continuous)
        ZStack {
            if let image {
                Image(nsImage: image).resizable().aspectRatio(contentMode: .fill).transition(.opacity).id(image.hashValue)
            } else {
                LinearGradient(colors: [Color(white: 0.24), Color(white: 0.15)], startPoint: .topLeading, endPoint: .bottomTrailing)
                    .overlay(Image(systemName: "music.note").font(.system(size: size * 0.36, weight: .semibold)).foregroundStyle(.white.opacity(0.4)))
            }
        }
        .frame(width: size, height: size)
        .clipShape(shape)
        .overlay(shape.strokeBorder(.white.opacity(0.14), lineWidth: 0.75))
        .shadow(color: .black.opacity(0.5), radius: 4, x: 2)
        .animation(.easeInOut(duration: 0.35), value: image?.hashValue)
    }
}

/// A record with the artwork as its label.
struct Disc: View {
    let image: NSImage?
    let size: CGFloat
    var label = 0.36
    var grooves = 4

    var body: some View {
        ZStack {
            Circle().fill(Color(white: 0.07))
            ForEach(0..<grooves, id: \.self) { i in
                Circle().stroke(.white.opacity(0.09), lineWidth: 0.6).padding(size * (0.05 + 0.22 / Double(grooves) * Double(i)))
            }
            // Light on the grooves: it makes the turning visible.
            Circle().fill(AngularGradient(stops: [.init(color: .white.opacity(0), location: 0), .init(color: .white.opacity(0.26), location: 0.08),
                                                  .init(color: .white.opacity(0), location: 0.16), .init(color: .white.opacity(0), location: 0.5),
                                                  .init(color: .white.opacity(0.2), location: 0.58), .init(color: .white.opacity(0), location: 0.66)], center: .center))
            Group {
                if let image { Image(nsImage: image).resizable().aspectRatio(contentMode: .fill) } else { Color(white: 0.35) }
            }
            .frame(width: size * label, height: size * label).clipShape(Circle())
            Circle().fill(.black).frame(width: size * 0.05)
        }
        .frame(width: size, height: size)
    }
}
