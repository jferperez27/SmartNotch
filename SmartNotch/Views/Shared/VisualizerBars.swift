import AppKit
import Combine
import SwiftUI

/// Decorative equalizer. Heights come from layered sines, not audio, unless `live` levels are
/// supplied. The bars are Core Animation layers (see `LoopMotion`): the decorative loop is played
/// by the window server, and live levels go straight to the layers, so neither re-renders the notch.
struct VisualizerBars: View {
    var isPlaying: Bool
    var color: Color
    var barCount = 4
    var height: CGFloat = 16
    var barWidth: CGFloat = 3
    /// When non-nil (audio-reactive mode on), heights follow these 0…1 levels instead of the sine.
    var live: PassthroughSubject<[Float], Never>? = nil

    static let spacing: CGFloat = 2.5
    static let resting: CGFloat = 0.18

    var body: some View {
        BarsLayerView(isPlaying: isPlaying, color: color, barCount: barCount, barWidth: barWidth, live: live)
            .frame(width: CGFloat(barCount) * barWidth + CGFloat(max(0, barCount - 1)) * Self.spacing, height: height)
    }

    /// Length of the decorative loop. Each sine makes a whole number of turns in it, so it repeats
    /// without a jump.
    static let loop: Double = 20

    static func level(bar i: Int, t: Double, playing: Bool) -> CGFloat {
        guard playing else { return resting }
        let f = Double(i)
        func whole(_ speed: Double) -> Double { (speed * loop / (2 * .pi)).rounded() * 2 * .pi / loop }
        let v = 0.5 + 0.28 * sin(t * whole(3.1 + f * 1.3) + f) + 0.22 * sin(t * whole(6.7 - f * 0.9) + f * 2.1)
        return CGFloat(min(1, max(0.2, v)))
    }
}

private struct BarsLayerView: NSViewRepresentable {
    let isPlaying: Bool
    let color: Color
    let barCount: Int
    let barWidth: CGFloat
    let live: PassthroughSubject<[Float], Never>?

    func makeNSView(context: Context) -> BarsView { BarsView(barCount: barCount, barWidth: barWidth) }

    func updateNSView(_ view: BarsView, context: Context) {
        view.color = NSColor(color).cgColor
        view.listen(to: live)
        view.isPlaying = isPlaying
    }
}

final class BarsView: LayerMotionView {
    private let bars: [CALayer]
    private let barWidth: CGFloat
    private var live: PassthroughSubject<[Float], Never>?
    private var cancellable: AnyCancellable?

    var color: CGColor = .white {
        didSet {
            guard color != oldValue else { return }
            CATransaction.begin()
            CATransaction.setAnimationDuration(0.4)
            bars.forEach { $0.backgroundColor = color }
            CATransaction.commit()
        }
    }
    var isPlaying = false { didSet { if isPlaying != oldValue { setNeedsRebuild() } } }

    init(barCount: Int, barWidth: CGFloat) {
        self.barWidth = barWidth
        bars = (0..<barCount).map { _ in CALayer() }
        super.init(frame: .zero)
        for b in bars {
            b.cornerRadius = barWidth / 2
            b.backgroundColor = color
            layer?.addSublayer(b)
        }
    }
    required init?(coder: NSCoder) { fatalError("not used") }

    func listen(to subject: PassthroughSubject<[Float], Never>?) {
        guard subject !== live else { return }
        live = subject
        cancellable = subject?.sink { [weak self] levels in
            MainActor.assumeIsolated { self?.show(levels) }
        }
        setNeedsRebuild()
    }

    private func barHeight(_ level: CGFloat) -> CGFloat { max(barWidth, bounds.height * level) }

    private func show(_ levels: [Float]) {
        CATransaction.begin()
        CATransaction.setAnimationDuration(0.08)
        for (b, l) in zip(bars, levels) { b.bounds.size.height = barHeight(CGFloat(max(0.06, l))) }
        CATransaction.commit()
    }

    override func rebuild() {
        for (i, b) in bars.enumerated() {
            let shown = b.presentation()?.bounds.height
            b.removeAllAnimations()
            b.position = CGPoint(x: barWidth / 2 + CGFloat(i) * (barWidth + VisualizerBars.spacing), y: bounds.midY)
            b.bounds = CGRect(x: 0, y: 0, width: barWidth, height: barHeight(VisualizerBars.resting))
            if live == nil, isPlaying {
                let n = Int(VisualizerBars.loop * 15)
                let heights = (0...n).map {
                    barHeight(VisualizerBars.level(bar: i, t: Double($0) / Double(n) * VisualizerBars.loop, playing: true))
                }
                b.add(LoopMotion.animation("bounds.size.height", values: heights.map { NSNumber(value: Double($0)) },
                                           duration: VisualizerBars.loop), forKey: "loop")
            } else if let shown, shown > 0 {
                // Settle from wherever the loop was.
                let a = CABasicAnimation(keyPath: "bounds.size.height")
                a.fromValue = shown
                a.duration = 0.3
                a.timingFunction = CAMediaTimingFunction(name: .easeOut)
                b.add(a, forKey: "settle")
            }
        }
    }
}
