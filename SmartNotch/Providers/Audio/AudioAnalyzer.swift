import Foundation

/// Pure DSP helpers for the audio-reactive visualizer, isolated so they can be unit-tested
/// without any audio hardware.
enum AudioAnalyzer {
    static func rms(_ samples: [Float]) -> Float {
        guard !samples.isEmpty else { return 0 }
        let sum = samples.reduce(Float(0)) { $0 + $1 * $1 }
        return (sum / Float(samples.count)).squareRoot()
    }

    /// Group a magnitude spectrum into `bandCount` log-spaced bands, each normalized to 0…1
    /// against the loudest band so the bars always use the full height.
    static func groupBands(spectrum: [Float], bandCount: Int) -> [Float] {
        guard bandCount > 0 else { return [] }
        guard spectrum.count >= bandCount else { return Array(repeating: 0, count: bandCount) }
        let n = spectrum.count
        var bands = [Float](repeating: 0, count: bandCount)
        for b in 0..<bandCount {
            let lo = min(n - 1, Int(pow(Double(n), Double(b) / Double(bandCount))))
            let hi = max(lo + 1, min(n, Int(pow(Double(n), Double(b + 1) / Double(bandCount)))))
            let slice = spectrum[lo..<hi]
            bands[b] = slice.isEmpty ? 0 : slice.reduce(0, +) / Float(slice.count)
        }
        let mx = bands.max() ?? 0
        if mx > 0 { for i in bands.indices { bands[i] /= mx } }
        return bands
    }

    /// Per-band attack/release smoothing so bars rise fast and fall gently (no flicker).
    static func smooth(previous: [Float], target: [Float], rise: Float = 0.55, fall: Float = 0.18) -> [Float] {
        guard previous.count == target.count else { return target }
        return zip(previous, target).map { p, t in
            let k = t > p ? rise : fall
            return p + (t - p) * k
        }
    }
}
