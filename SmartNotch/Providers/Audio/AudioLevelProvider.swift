import Foundation
import Combine

/// Source of live per-band audio levels (0…1) for the visualizer. Must stay silent (no capture)
/// until `start`, and release everything on `stop`.
@MainActor
protocol AudioLevelProviding: AnyObject {
    var levels: [Float] { get }
    var levelsPublisher: AnyPublisher<[Float], Never> { get }
    func start(bandCount: Int)
    func stop()
}

/// Deterministic levels for tests and the Settings preview: layered sines per band, stepped by `tick`.
@MainActor
final class MockAudioLevelProvider: AudioLevelProviding {
    private let subject = CurrentValueSubject<[Float], Never>([])
    private var timer: Timer?
    private var step = 0
    private var bands = 4
    private(set) var isRunning = false
    var autoRun = true

    var levels: [Float] { subject.value }
    var levelsPublisher: AnyPublisher<[Float], Never> { subject.eraseToAnyPublisher() }

    func start(bandCount: Int) {
        bands = max(1, bandCount)
        isRunning = true
        tick()
        guard autoRun else { return }
        timer = Timer.scheduledTimer(withTimeInterval: 1.0 / 20, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
    }

    func stop() { timer?.invalidate(); timer = nil; isRunning = false; subject.send([]) }

    func tick() {
        step += 1
        let t = Double(step) / 20
        let out = (0..<bands).map { i -> Float in
            let f = Double(i)
            let v = 0.5 + 0.35 * sin(t * (3 + f) + f) + 0.15 * sin(t * (7 - f))
            return Float(min(1, max(0.05, v)))
        }
        subject.send(out)
    }
}
