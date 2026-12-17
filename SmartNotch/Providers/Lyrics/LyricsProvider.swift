import Foundation

struct LyricsQuery: Equatable, Hashable {
    var title: String
    var artist: String
    var album: String
    var duration: TimeInterval

    init(_ np: NowPlaying) {
        title = np.title; artist = np.artist; album = np.album; duration = np.duration
    }

    init(title: String, artist: String, album: String = "", duration: TimeInterval = 0) {
        self.title = title; self.artist = artist; self.album = album; self.duration = duration
    }
}

/// Looks up lyrics for a track. Returns nil when the source has nothing for it.
protocol LyricsProvider: Sendable {
    func lyrics(for query: LyricsQuery) async throws -> Lyrics?
}

/// LRCLIB (lrclib.net): a free, keyless lyrics database with time-synced lyrics.
/// Tries an exact match on title, artist, album and duration first, then falls back to a search.
struct LRCLibLyricsProvider: LyricsProvider {
    var base = URL(string: "https://lrclib.net/api")!
    var session: URLSession = .shared

    struct Record: Decodable {
        var trackName: String?
        var artistName: String?
        var duration: Double?
        var instrumental: Bool?
        var plainLyrics: String?
        var syncedLyrics: String?
    }

    func lyrics(for q: LyricsQuery) async throws -> Lyrics? {
        guard !q.title.isEmpty else { return nil }
        if !q.artist.isEmpty, let exact = try await get(q) { return exact }
        return try await search(q)
    }

    private func get(_ q: LyricsQuery) async throws -> Lyrics? {
        var items = [URLQueryItem(name: "track_name", value: q.title), URLQueryItem(name: "artist_name", value: q.artist)]
        if !q.album.isEmpty { items.append(URLQueryItem(name: "album_name", value: q.album)) }
        if q.duration > 0 { items.append(URLQueryItem(name: "duration", value: String(Int(q.duration.rounded())))) }
        guard let data = try await fetch("get", items) else { return nil }
        return Self.lyrics(from: try JSONDecoder().decode(Record.self, from: data))
    }

    private func search(_ q: LyricsQuery) async throws -> Lyrics? {
        var items = [URLQueryItem(name: "track_name", value: q.title)]
        if !q.artist.isEmpty { items.append(URLQueryItem(name: "artist_name", value: q.artist)) }
        guard let data = try await fetch("search", items) else { return nil }
        let records = try JSONDecoder().decode([Record].self, from: data)
        return Self.best(records, for: q).flatMap(Self.lyrics(from:))
    }

    /// Prefers synced lyrics, then the closest duration (within 10 s when the duration is known).
    static func best(_ records: [Record], for q: LyricsQuery) -> Record? {
        let candidates = records.filter { r in
            guard q.duration > 0, let d = r.duration else { return true }
            return abs(d - q.duration) <= 10
        }
        return candidates.min { a, b in
            let sa = a.syncedLyrics?.isEmpty == false, sb = b.syncedLyrics?.isEmpty == false
            if sa != sb { return sa }
            let da = abs((a.duration ?? q.duration) - q.duration), db = abs((b.duration ?? q.duration) - q.duration)
            return da < db
        }
    }

    static func lyrics(from r: Record) -> Lyrics? {
        let out = Lyrics(synced: LRCParser.parse(r.syncedLyrics ?? ""),
                         plain: (r.plainLyrics ?? "").trimmingCharacters(in: .whitespacesAndNewlines),
                         instrumental: r.instrumental ?? false)
        return out.isEmpty ? nil : out
    }

    /// nil on 404 (no match); throws on other failures so they aren't cached as "no lyrics".
    private func fetch(_ path: String, _ items: [URLQueryItem]) async throws -> Data? {
        var comps = URLComponents(url: base.appendingPathComponent(path), resolvingAgainstBaseURL: false)!
        comps.queryItems = items
        var req = URLRequest(url: comps.url!, timeoutInterval: 10)
        req.setValue("SmartNotch", forHTTPHeaderField: "User-Agent")
        let (data, response) = try await session.data(for: req)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        if status == 404 { return nil }
        guard (200..<300).contains(status) else { throw URLError(.badServerResponse) }
        return data
    }
}
