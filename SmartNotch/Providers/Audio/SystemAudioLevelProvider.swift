import Foundation
import Combine
import ScreenCaptureKit
import CoreMedia

/// Processes audio sample buffers into smoothed bands off the main actor. The capture callback
/// is serial (one `sampleHandlerQueue`), so this needs no extra locking.
final class AudioSampleProcessor: @unchecked Sendable {
    private let fft: FFTProcessor?
    private let bandCount: Int
    private var smoothed: [Float] = []

    init?(bandCount: Int) {
        guard let fft = FFTProcessor(size: 1024) else { return nil }
        self.fft = fft
        self.bandCount = max(1, bandCount)
    }

    /// The bars redraw at 30 fps at most, so frames arriving faster are analysed (keeping the
    /// smoothing continuous) but not published: fewer main-thread hops and view updates.
    static let publishInterval: TimeInterval = 1.0 / 30
    private var lastPublished: TimeInterval = 0

    func process(_ sampleBuffer: CMSampleBuffer) -> [Float]? {
        guard let fft else { return nil }
        let spectrum = SystemAudioLevelProvider.withFloatSamples(from: sampleBuffer) { fft.magnitudes($0) } ?? []
        guard !spectrum.isEmpty else { return nil }
        let bands = AudioAnalyzer.groupBands(spectrum: spectrum, bandCount: bandCount)
        smoothed = AudioAnalyzer.smooth(previous: smoothed.count == bands.count ? smoothed : bands, target: bands)
        let now = ProcessInfo.processInfo.systemUptime
        guard now - lastPublished >= Self.publishInterval else { return nil }
        lastPublished = now
        return smoothed
    }
}

/// Holds the processor so the nonisolated capture callback can reach it without touching the
/// main actor. Set/cleared from the main actor; read on the serial audio queue.
final class ProcessorBox: @unchecked Sendable {
    private let lock = NSLock()
    private var processor: AudioSampleProcessor?
    func set(_ p: AudioSampleProcessor?) { lock.lock(); processor = p; lock.unlock() }
    func process(_ buffer: CMSampleBuffer) -> [Float]? { lock.lock(); defer { lock.unlock() }; return processor?.process(buffer) }
}

/// Real audio-reactive levels from system output, captured with ScreenCaptureKit. Opt-in
/// (needs Screen Recording permission); on any failure it calls `onFailure` so the visualizer
/// falls back to its decorative animation.
@MainActor
final class SystemAudioLevelProvider: NSObject, AudioLevelProviding, SCStreamOutput, SCStreamDelegate {
    private let subject = CurrentValueSubject<[Float], Never>([])
    var levels: [Float] { subject.value }
    var levelsPublisher: AnyPublisher<[Float], Never> { subject.eraseToAnyPublisher() }
    var onFailure: (() -> Void)?

    private var stream: SCStream?
    private let processorBox = ProcessorBox()
    private let sampleQueue = DispatchQueue(label: "dev.smartnotch.audio")

    func start(bandCount: Int) {
        guard stream == nil, let processor = AudioSampleProcessor(bandCount: bandCount) else { onFailure?(); return }
        processorBox.set(processor)
        Task { await configureAndStart() }
    }

    func stop() {
        stream?.stopCapture { _ in }
        stream = nil
        processorBox.set(nil)
        subject.send([])
    }

    private func configureAndStart() async {
        do {
            let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false)
            guard let display = content.displays.first else { onFailure?(); return }
            let filter = SCContentFilter(display: display, excludingWindows: [])
            let config = SCStreamConfiguration()
            config.capturesAudio = true
            config.excludesCurrentProcessAudio = true
            config.sampleRate = 44_100
            config.channelCount = 1
            config.width = 2; config.height = 2            // minimise the (unused) video path
            config.minimumFrameInterval = CMTime(value: 1, timescale: 1)
            let stream = SCStream(filter: filter, configuration: config, delegate: self)
            try stream.addStreamOutput(self, type: .audio, sampleHandlerQueue: sampleQueue)
            try await stream.startCapture()
            self.stream = stream
        } catch {
            onFailure?()
        }
    }

    nonisolated func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .audio, let bands = processorBox.process(sampleBuffer) else { return }
        Task { @MainActor in self.subject.send(bands) }
    }

    nonisolated func stream(_ stream: SCStream, didStopWithError error: Error) {
        Task { @MainActor in self.stream = nil; self.onFailure?() }
    }

    /// Runs `body` on the buffer's mono Float32 PCM in place (no copy).
    nonisolated static func withFloatSamples<T>(from sampleBuffer: CMSampleBuffer, _ body: (UnsafeBufferPointer<Float>) -> T) -> T? {
        var blockBuffer: CMBlockBuffer?
        var abl = AudioBufferList()
        let status = CMSampleBufferGetAudioBufferListWithRetainedBlockBuffer(
            sampleBuffer, bufferListSizeNeededOut: nil, bufferListOut: &abl,
            bufferListSize: MemoryLayout<AudioBufferList>.size, blockBufferAllocator: nil,
            blockBufferMemoryAllocator: nil, flags: 0, blockBufferOut: &blockBuffer)
        guard status == noErr, let data = abl.mBuffers.mData else { return nil }
        let count = Int(abl.mBuffers.mDataByteSize) / MemoryLayout<Float>.size
        guard count > 0 else { return nil }
        // `blockBuffer` keeps the memory alive until this returns.
        return withExtendedLifetime(blockBuffer) {
            body(UnsafeBufferPointer(start: data.bindMemory(to: Float.self, capacity: count), count: count))
        }
    }

    /// Extracts mono Float32 PCM from an audio `CMSampleBuffer`.
    nonisolated static func floatSamples(from sampleBuffer: CMSampleBuffer) -> [Float]? {
        var blockBuffer: CMBlockBuffer?
        var abl = AudioBufferList()
        let status = CMSampleBufferGetAudioBufferListWithRetainedBlockBuffer(
            sampleBuffer, bufferListSizeNeededOut: nil, bufferListOut: &abl,
            bufferListSize: MemoryLayout<AudioBufferList>.size, blockBufferAllocator: nil,
            blockBufferMemoryAllocator: nil, flags: 0, blockBufferOut: &blockBuffer)
        guard status == noErr, let data = abl.mBuffers.mData else { return nil }
        let count = Int(abl.mBuffers.mDataByteSize) / MemoryLayout<Float>.size
        guard count > 0 else { return nil }
        let ptr = data.bindMemory(to: Float.self, capacity: count)
        return Array(UnsafeBufferPointer(start: ptr, count: count))
    }
}
