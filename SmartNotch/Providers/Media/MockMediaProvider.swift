import AppKit
import Combine

/// Deterministic provider for tests and the DEBUG menu. Records every command it receives.
@MainActor
final class MockMediaProvider: MediaProvider {
    struct Track {
        var title: String, artist: String, album: String, duration: TimeInterval
        var cover: MockAlbumArt.Style
    }

    /// A small fictional library that reads like a real one (the long first title shows off the marquee).
    static let library: [Track] = [
        Track(title: "Somewhere Between the Static and the Sea", artist: "Wildwood Coast", album: "Coastlines",
              duration: 234, cover: .sunset(artist: "Wildwood Coast")),
        Track(title: "Late Bloomer", artist: "June Avenue", album: "Postcards",
              duration: 201, cover: .postcard(title: "Postcards", artist: "June Avenue")),
        Track(title: "Neon Rain", artist: "Kiyo", album: "After Midnight",
              duration: 178, cover: .bokeh(title: "After Midnight", artist: "Kiyo")),
        Track(title: "Paper Lanterns", artist: "The Quiet Hours", album: "Night Train",
              duration: 252, cover: .moon(title: "Night Train", artist: "The Quiet Hours")),
    ]

    private let subject = CurrentValueSubject<NowPlaying?, Never>(nil)
    private(set) var commands: [MediaCommand] = []
    private(set) var isStarted = false
    private var index = 0
    private var autoplay: Bool

    init(autoplay: Bool = true) { self.autoplay = autoplay }

    var nowPlaying: NowPlaying? { subject.value }
    var nowPlayingPublisher: AnyPublisher<NowPlaying?, Never> { subject.eraseToAnyPublisher() }

    func start() {
        isStarted = true
        if autoplay, subject.value == nil { load(index: 0, playing: true) }
    }

    func stop() { isStarted = false }

    func send(_ command: MediaCommand) {
        commands.append(command)
        guard var np = subject.value else { return }
        let now = Date()
        switch command {
        case .play, .pause, .togglePlayPause:
            let shouldPlay: Bool
            switch command {
            case .play: shouldPlay = true
            case .pause: shouldPlay = false
            default: shouldPlay = !np.isPlaying
            }
            np.elapsedAtReference = np.elapsed(at: now)
            np.referenceDate = now
            np.state = shouldPlay ? .playing : .paused
            np.rate = shouldPlay ? 1 : 0
            subject.send(np)
        case .next: load(index: index + 1, playing: true)
        case .previous: load(index: index - 1 + Self.library.count, playing: true)
        case .seek(let t):
            np.elapsedAtReference = t
            np.referenceDate = now
            subject.send(np)
        }
    }

    // MARK: Test / debug hooks

    func simulateTrackChange() { load(index: index + 1, playing: true) }
    func simulateStop() { subject.send(nil) }

    private func load(index i: Int, playing: Bool) {
        index = i % Self.library.count
        let t = Self.library[index]
        subject.send(NowPlaying(title: t.title, artist: t.artist, album: t.album,
                                artworkData: MockAlbumArt.png(t.cover),
                                duration: t.duration, elapsedAtReference: 0, referenceDate: Date(),
                                rate: playing ? 1 : 0, state: playing ? .playing : .paused,
                                sourceBundleID: "com.spotify.client"))
    }

    nonisolated static func artwork(colors: [NSColor]) -> Data? {
        let size = NSSize(width: 128, height: 128)
        let image = NSImage(size: size, flipped: false) { rect in
            NSGradient(colors: colors)?.draw(in: rect, angle: 315)
            NSColor.white.withAlphaComponent(0.25).setFill()
            NSBezierPath(ovalIn: rect.insetBy(dx: 40, dy: 40)).fill()
            return true
        }
        guard let tiff = image.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff) else { return nil }
        return rep.representation(using: .png, properties: [:])
    }
}
