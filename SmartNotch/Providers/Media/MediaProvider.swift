import Foundation
import Combine

/// Source of "what's playing". Implementations must be quiet (no timers, no polling) while
/// paused/stopped; `stop()` must release every resource.
@MainActor
protocol MediaProvider: AnyObject {
    var nowPlaying: NowPlaying? { get }
    var nowPlayingPublisher: AnyPublisher<NowPlaying?, Never> { get }
    func start()
    func stop()
    func send(_ command: MediaCommand)
}
