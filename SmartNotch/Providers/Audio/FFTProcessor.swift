import Accelerate

/// Thin Accelerate wrapper: Hann-windowed real FFT → magnitude spectrum. The band grouping and
/// normalization that the UI depends on live in the pure, tested `AudioAnalyzer`.
final class FFTProcessor {
    let size: Int
    private let log2n: vDSP_Length
    private let setup: FFTSetup
    private var window: [Float]

    init?(size: Int = 1024) {
        guard size.nonzeroBitCount == 1 else { return nil }   // power of two
        self.size = size
        log2n = vDSP_Length(log2(Double(size)))
        guard let s = vDSP_create_fftsetup(log2n, FFTRadix(kFFTRadix2)) else { return nil }
        setup = s
        window = [Float](repeating: 0, count: size)
        vDSP_hann_window(&window, vDSP_Length(size), Int32(vDSP_HANN_NORM))
    }

    deinit { vDSP_destroy_fftsetup(setup) }

    func magnitudes(_ samples: [Float]) -> [Float] {
        guard samples.count >= size else { return [] }
        var windowed = [Float](repeating: 0, count: size)
        vDSP_vmul(Array(samples.prefix(size)), 1, window, 1, &windowed, 1, vDSP_Length(size))
        let half = size / 2
        var real = [Float](repeating: 0, count: half)
        var imag = [Float](repeating: 0, count: half)
        var mags = [Float](repeating: 0, count: half)
        real.withUnsafeMutableBufferPointer { r in
            imag.withUnsafeMutableBufferPointer { im in
                var split = DSPSplitComplex(realp: r.baseAddress!, imagp: im.baseAddress!)
                windowed.withUnsafeBytes { raw in
                    if let base = raw.bindMemory(to: DSPComplex.self).baseAddress {
                        vDSP_ctoz(base, 2, &split, 1, vDSP_Length(half))
                    }
                }
                vDSP_fft_zrip(setup, &split, 1, log2n, FFTDirection(FFT_FORWARD))
                vDSP_zvmags(&split, 1, &mags, 1, vDSP_Length(half))
            }
        }
        var out = [Float](repeating: 0, count: half)
        var count = Int32(half)
        vvsqrtf(&out, mags, &count)
        return out
    }
}
