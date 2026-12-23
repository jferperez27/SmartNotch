import Foundation

/// Lyrics for whatever is playing. Fetches lazily: only when the lyrics panel asks for a track,
/// so nothing goes over the network while lyrics aren't on screen. Results are cached per track.
@MainActor
final class LyricsService: ObservableObject {
    enum State: Equatable {
        case idle
        case loading
        case loaded(Lyrics)
        case unavailable
        case failed
    }

    @Published private(set) var state: State = .idle
    /// Whether the Now Playing page shows lyrics at all. On by default; survives collapse.
    @Published var panelOpen = true
    /// Whether the Now Playing page shows the lyrics large (sing-along) instead of the turntable.
    @Published var expanded = false
    /// The pointer is over the strip under the notch, which then fades out of the way.
    @Published var stripHovered = false

    private let provider: LyricsProvider
    private var cache: [String: Lyrics?] = [:]
    private var cacheOrder: [String] = []
    private let cacheLimit = 64
    private var currentID: String?
    private var task: Task<Void, Never>?
    private var current: NowPlaying?

    init(provider: LyricsProvider = LRCLibLyricsProvider()) { self.provider = provider }

    /// Shows lyrics for `np`, fetching them if they aren't cached. Safe to call repeatedly.
    func load(for np: NowPlaying?) {
        guard let np, !np.title.isEmpty else {
            task?.cancel(); currentID = nil; current = nil; state = .idle
            return
        }
        let id = np.trackID
        current = np
        if id == currentID, state != .failed { return }
        task?.cancel()
        currentID = id
        if let hit = cache[id] {
            state = hit.map(State.loaded) ?? .unavailable
            return
        }
        state = .loading
        let query = LyricsQuery(np)
        task = Task { [weak self, provider] in
            let result: Result<Lyrics?, Error>
            do { result = .success(try await provider.lyrics(for: query)) } catch { result = .failure(error) }
            guard !Task.isCancelled else { return }
            self?.finish(id: id, result)
        }
    }

    private func finish(id: String, _ result: Result<Lyrics?, Error>) {
        guard id == currentID else { return }
        switch result {
        case .success(let lyrics):
            store(id, lyrics)
            state = lyrics.map(State.loaded) ?? .unavailable
        case .failure:
            // Not cached: the next look at the panel retries.
            state = .failed
        }
    }

    private func store(_ id: String, _ lyrics: Lyrics?) {
        if cache.updateValue(lyrics, forKey: id) == nil { cacheOrder.append(id) }
        while cacheOrder.count > cacheLimit { cache.removeValue(forKey: cacheOrder.removeFirst()) }
    }

    /// Called when the feature is switched off: drop everything and stop any request.
    func reset() {
        task?.cancel(); task = nil
        currentID = nil
        state = .idle
        panelOpen = true
        cache = [:]; cacheOrder = []
        current = nil
    }
}
