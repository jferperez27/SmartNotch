import CoreGraphics
import Foundation

/// Where things sit on the Now Playing turntable. The needle crosses from the record's outer groove
/// to its label as the song plays, so its distance from the center is the position in the song.
struct Tonearm: Equatable {
    var center: CGPoint
    var radius: CGFloat
    var pivot: CGPoint
    var length: CGFloat

    /// Needle's distance from the center at the start and the end of a song.
    var outer: CGFloat { radius * 0.92 }
    var inner: CGFloat { radius * 0.52 }

    /// The turntable in a page of `size`: the record sits low on the left, running off the bottom.
    init(in size: CGSize, scale: Double) {
        radius = 128 * CGFloat(min(1.15, max(0.6, scale)))
        center = CGPoint(x: 120, y: size.height - 14)
        pivot = CGPoint(x: 288, y: 22)
        length = 190
    }

    /// Radians from the pivot to a needle `r` from the center (clockwise from pointing right).
    private func angle(atRadius r: CGFloat) -> Double {
        let dx = Double(center.x - pivot.x), dy = Double(center.y - pivot.y), d = hypot(dx, dy), l = Double(length)
        let cosine = Ease.clamp((l * l + d * d - Double(r * r)) / (2 * l * d), -1, 1)
        return atan2(dy, dx) + acos(cosine)
    }

    func angle(at progress: Double) -> Double { angle(atRadius: outer + (inner - outer) * CGFloat(Ease.clamp(progress))) }

    /// Lifted clear of the record: nothing is playing.
    var parked: Double { angle(atRadius: radius + 26) }

    func needle(at angle: Double) -> CGPoint {
        CGPoint(x: pivot.x + length * CGFloat(cos(angle)), y: pivot.y + length * CGFloat(sin(angle)))
    }

    /// The position in the song for a needle dragged to `p`.
    func progress(at p: CGPoint) -> Double {
        Ease.clamp(Double((hypot(p.x - center.x, p.y - center.y) - outer) / (inner - outer)))
    }
}

/// Which face of the Now Playing page to show.
enum NowPlayingFace: Equatable {
    case turntable, singAlong

    /// Sing-along needs words. It stays put while the next song's are being looked up, so it doesn't
    /// flicker between tracks, and gives way to the turntable when there turn out to be none.
    static func shown(expanded: Bool, panelOpen: Bool, state: LyricsService.State) -> NowPlayingFace {
        guard expanded, panelOpen else { return .turntable }
        switch state {
        case .unavailable, .failed: return .turntable
        case .loaded(let l) where !l.isSynced && l.plain.isEmpty: return .turntable
        case .idle, .loading, .loaded: return .singAlong
        }
    }
}
