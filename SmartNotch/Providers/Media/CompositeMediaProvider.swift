import AppKit
import Combine

/// Prefers the MediaRemote adapter, which sees every app that reports Now Playing to macOS
/// (Spotify, Apple Music, browsers, third-party players…). Falls back to
/// Spotify/Music scripting only if the adapter can't run, and keeps trying to get back to it:
/// every minute while in fallback, and right after the Mac wakes.
@MainActor
final class CompositeMediaProvider: MediaProvider {
    private let adapter = AdapterMediaProvider()
    private let fallback = ScriptingMediaProvider()
    private let subject = CurrentValueSubject<NowPlaying?, Never>(nil)
    private var cancellable: AnyCancellable?
    private(set) var usingFallback = false
    private var running = false
    private var retryTask: Task<Void, Never>?
    private var wakeObserver: NSObjectProtocol?
    static let fallbackRetryInterval: TimeInterval = 60

    var nowPlaying: NowPlaying? { subject.value }
    var nowPlayingPublisher: AnyPublisher<NowPlaying?, Never> { subject.eraseToAnyPublisher() }
    var activeDescription: String { usingFallback ? "AppleScript fallback (Spotify, Music)" : "MediaRemote adapter (all apps)" }

    func start() {
        guard !running else { return }
        running = true
        usingFallback = false
        adapter.onFailure = { [weak self] in self?.adapterFailed() }
        adapter.onFirstEvent = { [weak self] in self?.adapterRecovered() }
        bind(to: adapter)
        adapter.restartFresh()
        wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.didWake() }
        }
    }

    func stop() {
        running = false
        retryTask?.cancel(); retryTask = nil
        if let wakeObserver { NSWorkspace.shared.notificationCenter.removeObserver(wakeObserver) }
        wakeObserver = nil
        adapter.stop()
        fallback.stop()
        cancellable = nil
    }

    private func adapterFailed() {
        guard running else { return }
        if !usingFallback {
            usingFallback = true
            bind(to: fallback)
            fallback.start()
        }
        scheduleRetry()
    }

    /// The adapter delivered an event: if we were on the fallback, switch back.
    private func adapterRecovered() {
        guard running, usingFallback else { return }
        usingFallback = false
        retryTask?.cancel(); retryTask = nil
        fallback.stop()
        bind(to: adapter)
        subject.send(adapter.nowPlaying)
    }

    private func scheduleRetry() {
        retryTask?.cancel()
        retryTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(Self.fallbackRetryInterval * 1e9))
            guard !Task.isCancelled, let self, self.running, self.usingFallback else { return }
            self.adapter.restartFresh()   // on success → adapterRecovered; on failure → adapterFailed → retry again
        }
    }

    private func didWake() {
        guard running, !adapter.isRunning else { return }
        adapter.restartFresh()
    }

    private func bind(to provider: MediaProvider) {
        cancellable = provider.nowPlayingPublisher.sink { [weak self] in self?.subject.send($0) }
    }

    func send(_ command: MediaCommand) {
        (usingFallback ? fallback as MediaProvider : adapter).send(command)
    }
}
