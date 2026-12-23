import AppKit
import SwiftUI
import Combine

/// UI-facing wrapper around a swappable `MediaProvider`: decodes artwork once per track,
/// derives the accent color, and announces track changes.
@MainActor
final class MediaService: ObservableObject {
    @Published private(set) var nowPlaying: NowPlaying?
    @Published private(set) var artwork: NSImage?
    @Published private(set) var accent: Color = .white

    /// Fires when a different track starts (not on pause/resume or seeks).
    let trackChanged = PassthroughSubject<NowPlaying, Never>()

    /// Accent behavior setting: derive from artwork, or stay white.
    var accentFromArtwork = true {
        didSet {
            guard accentFromArtwork != oldValue else { return }
            withAnimation(.easeInOut(duration: 0.4)) { accent = accentFromArtwork ? (artworkAccent ?? .white) : .white }
        }
    }
    private var artworkAccent: Color?

    private(set) var provider: MediaProvider
    private var cancellable: AnyCancellable?
    private var demanded = false
    /// Artwork bytes last decoded. Compared by content (a cheap length check first), not by hash.
    private var lastArtwork: Data?

    init(provider: MediaProvider) {
        self.provider = provider
        subscribe()
    }

    var isPlaying: Bool { nowPlaying?.isPlaying ?? false }

    /// Providers only run while something visible needs them.
    func setDemanded(_ on: Bool) {
        guard on != demanded else { return }
        demanded = on
        on ? provider.start() : provider.stop()
    }

    func use(_ newProvider: MediaProvider) {
        provider.stop()
        provider = newProvider
        lastArtwork = nil
        nowPlaying = nil; artwork = nil
        subscribe()
        if demanded { provider.start() }
    }

    func send(_ command: MediaCommand) { provider.send(command) }

    private func subscribe() {
        cancellable = provider.nowPlayingPublisher
            .receive(on: DispatchQueue.main)
            .sink { [weak self] in self?.apply($0) }
    }

    private func apply(_ new: NowPlaying?) {
        let old = nowPlaying
        nowPlaying = new
        if let data = new?.artworkData {
            if data != lastArtwork {
                lastArtwork = data
                if let img = NSImage(data: data) {
                    artwork = img
                    artworkAccent = AccentExtractor.dominantColor(of: img).map { Color(nsColor: $0) }
                    if accentFromArtwork, let c = artworkAccent { withAnimation(.easeInOut(duration: 0.5)) { accent = c } }
                }
            }
        } else if new == nil || new?.artworkData == nil {
            lastArtwork = nil
            artwork = nil
            artworkAccent = nil
            withAnimation(.easeInOut(duration: 0.5)) { accent = .white }
        }
        if let new, new.trackID != old?.trackID, new.isPlaying { trackChanged.send(new) }
    }
}
