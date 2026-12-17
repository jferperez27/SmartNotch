import Foundation
import Combine

/// Feeds the visualizer live levels when the audio-reactive setting is on and a visualizer is
/// on screen. Capture runs only while active, so it costs nothing otherwise.
@MainActor
final class AudioLevelService: ObservableObject {
    @Published private(set) var levels: [Float] = []
    /// True while real capture is actually running (so the UI knows to use real levels).
    @Published private(set) var isActive = false

    private(set) var provider: AudioLevelProviding
    private var cancellable: AnyCancellable?
    private var wantActive = false
    let bandCount: Int

    init(provider: AudioLevelProviding, bandCount: Int = 4) {
        self.provider = provider
        self.bandCount = bandCount
        (provider as? SystemAudioLevelProvider)?.onFailure = { [weak self] in self?.handleFailure() }
    }

    func setActive(_ on: Bool) {
        guard on != wantActive else { return }
        wantActive = on
        if on {
            cancellable = provider.levelsPublisher.sink { [weak self] in self?.levels = $0 }
            provider.start(bandCount: bandCount)
            isActive = true
        } else {
            provider.stop()
            cancellable = nil
            isActive = false
            levels = []
        }
    }

    func use(_ newProvider: AudioLevelProviding) {
        let was = wantActive
        setActive(false)
        provider = newProvider
        (provider as? SystemAudioLevelProvider)?.onFailure = { [weak self] in self?.handleFailure() }
        setActive(was)
    }

    /// Capture failed (e.g. no Screen Recording permission): stop and let the bars go decorative.
    private func handleFailure() {
        provider.stop()
        cancellable = nil
        isActive = false
        levels = []
    }
}
