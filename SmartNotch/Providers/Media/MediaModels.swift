import Foundation

enum PlaybackState: String, Equatable {
    case playing, paused, stopped
}

enum MediaCommand: Equatable {
    case play, pause, togglePlayPause, next, previous
    case seek(TimeInterval)
}

struct NowPlaying: Equatable {
    var title: String
    var artist: String
    var album: String
    var artworkData: Data?
    var duration: TimeInterval
    /// Elapsed time as of `referenceDate`; use `elapsed(at:)` for the live value.
    var elapsedAtReference: TimeInterval
    var referenceDate: Date
    var rate: Double
    var state: PlaybackState
    var sourceBundleID: String?

    var isPlaying: Bool { state == .playing }
    var trackID: String { "\(title)|\(artist)|\(album)" }

    /// Extrapolates the playhead so nobody has to poll for progress.
    func elapsed(at date: Date) -> TimeInterval {
        var t = elapsedAtReference
        if state == .playing { t += max(0, date.timeIntervalSince(referenceDate)) * (rate == 0 ? 1 : rate) }
        if duration > 0 { t = min(t, duration) }
        return max(0, t)
    }

    func progress(at date: Date) -> Double {
        duration > 0 ? min(1, elapsed(at: date) / duration) : 0
    }
}
