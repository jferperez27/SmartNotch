import SwiftUI

/// Decorative equalizer. Heights come from layered sines, not audio, and the view stops
/// redrawing entirely when not playing.
struct VisualizerBars: View {
    var isPlaying: Bool
    var color: Color
    var barCount = 4
    var height: CGFloat = 16
    var barWidth: CGFloat = 3
    /// When non-nil (audio-reactive mode on), heights follow these 0…1 levels instead of the sine.
    var realLevels: [Float]? = nil

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: !isPlaying && realLevels == nil)) { ctx in
            let t = ctx.date.timeIntervalSinceReferenceDate
            HStack(alignment: .center, spacing: 2.5) {
                ForEach(0..<barCount, id: \.self) { i in
                    Capsule()
                        .fill(color)
                        .frame(width: barWidth, height: max(barWidth, height * barLevel(i, t)))
                        .animation(.easeOut(duration: 0.08), value: realLevels?[safe: i])
                }
            }
            .frame(height: height)
        }
        .animation(NotchMotion.spring, value: isPlaying)
    }

    private func barLevel(_ i: Int, _ t: Double) -> CGFloat {
        if let real = realLevels, i < real.count { return CGFloat(max(0.06, real[i])) }
        return Self.level(bar: i, t: t, playing: isPlaying)
    }

    static func level(bar i: Int, t: Double, playing: Bool) -> CGFloat {
        guard playing else { return 0.18 }
        let f = Double(i)
        let v = 0.5 + 0.28 * sin(t * (3.1 + f * 1.3) + f) + 0.22 * sin(t * (6.7 - f * 0.9) + f * 2.1)
        return CGFloat(min(1, max(0.2, v)))
    }
}

private extension Array {
    subscript(safe index: Int) -> Element? { indices.contains(index) ? self[index] : nil }
}
