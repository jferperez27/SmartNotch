import Foundation

struct LyricLine: Equatable {
    /// Seconds from the start of the track.
    var time: TimeInterval
    var text: String
}

/// Lyrics for one track. Synced lyrics have a timestamp per line; plain lyrics don't.
struct Lyrics: Equatable {
    var synced: [LyricLine] = []
    var plain: String = ""
    var instrumental = false

    var isSynced: Bool { !synced.isEmpty }
    var isEmpty: Bool { synced.isEmpty && plain.isEmpty && !instrumental }

    /// Lines switch this much early: by the time one has animated in and been noticed, it's being sung.
    var lead: TimeInterval {
        return 0.25
    }

    /// Index of the line to show at `date`, or nil before the first.
    func lineIndex(for np: NowPlaying, at date: Date) -> Int? { lineIndex(at: np.elapsed(at: date) + lead) }

    /// The moments from `now` on when the current line changes, `now` first, so a view can redraw
    /// exactly then instead of polling (which shows lines up to a poll late).
    func lineChanges(for np: NowPlaying, from now: Date) -> [Date] {
        guard np.isPlaying else { return [now] }
        let position = np.elapsed(at: now) + lead
        let rate = np.rate > 0 ? np.rate : 1
        // A hair late, so the line's own start time has definitely been reached when it's looked up.
        return [now] + synced.filter { $0.time > position }.map { now.addingTimeInterval(($0.time - position) / rate + 0.005) }
    }

    /// Index of the line being sung at `time`, or nil before the first line starts.
    func lineIndex(at time: TimeInterval) -> Int? {
        guard let first = synced.first, time >= first.time else { return nil }
        // Binary search for the last line whose start is <= time.
        var lo = 0, hi = synced.count - 1
        while lo < hi {
            let mid = (lo + hi + 1) / 2
            if synced[mid].time <= time { lo = mid } else { hi = mid - 1 }
        }
        return lo
    }
}

/// Parses LRC text ("[01:23.45]line"). Handles several timestamps on one line, `[mm:ss]`,
/// `[mm:ss.xx]` and `[mm:ss:xx]`, an `[offset:±ms]` tag, and skips other metadata tags.
enum LRCParser {
    static func parse(_ text: String) -> [LyricLine] {
        var out: [LyricLine] = []
        var offset: TimeInterval = 0
        for raw in text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline) {
            var rest = Substring(raw).trimmingCharacters(in: .whitespaces)[...]
            var times: [TimeInterval] = []
            while rest.hasPrefix("["), let close = rest.firstIndex(of: "]") {
                let tag = rest[rest.index(after: rest.startIndex)..<close]
                if let t = timestamp(tag) {
                    times.append(t)
                } else if tag.lowercased().hasPrefix("offset:"), let ms = Double(tag.dropFirst(7).trimmingCharacters(in: .whitespaces)) {
                    // A positive offset makes lyrics appear sooner.
                    offset = ms / 1000
                }
                rest = rest[rest.index(after: close)...]
            }
            let line = rest.trimmingCharacters(in: .whitespaces)
            for t in times { out.append(LyricLine(time: t, text: line)) }
        }
        return out
            .map { LyricLine(time: max(0, $0.time - offset), text: $0.text) }
            .sorted { $0.time < $1.time }
    }

    private static func timestamp(_ tag: Substring) -> TimeInterval? {
        let parts = tag.split(separator: ":", omittingEmptySubsequences: false)
        guard parts.count == 2 || parts.count == 3, let min = Int(parts[0]), min >= 0 else { return nil }
        var seconds: Double
        if parts.count == 3 {
            guard let s = Int(parts[1]), let frac = Int(parts[2]) else { return nil }
            seconds = Double(s) + Double(frac) / pow(10, Double(parts[2].count))
        } else {
            guard let s = Double(parts[1]) else { return nil }
            seconds = s
        }
        guard seconds >= 0, seconds < 60 else { return nil }
        return Double(min) * 60 + seconds
    }
}
