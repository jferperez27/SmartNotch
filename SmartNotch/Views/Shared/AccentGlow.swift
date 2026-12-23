import SwiftUI

/// A soft, slowly breathing glow in the notch's accent color — a native stylistic flourish
/// (no third-party animation library). Shown behind content in the peek/expanded states.
struct AccentGlow: View {
    var color: Color
    var active: Bool

    var body: some View {
        LoopingView(motion: Self.breathing) {
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .fill(
                    RadialGradient(colors: [color.opacity(Self.brightest), .clear],
                                   center: .bottom, startRadius: 2, endRadius: 150)
                )
                .blur(radius: 18)
        }
        .opacity(active ? 1 : 0)
        .animation(.easeInOut(duration: 0.5), value: active)
    }

    private static let brightest = 0.32, dimmest = 0.22
    private static let breathing = LoopMotion.sampled(duration: 5.7) { p in
        let pulse = 0.5 + 0.5 * sin(p * 2 * .pi)
        return .init(opacity: (dimmest + (brightest - dimmest) * pulse) / brightest)
    }
}

/// The severe-weather glow: a soft bloom outside the notch's outline (drawn behind it) and a
/// crisp colored edge (drawn over it). Pulses while `glow.pulsing`; otherwise it is static and
/// the timeline is paused, so a steady glow costs nothing per frame.
struct AlertGlowRing: View {
    enum Layer { case bloom, edge }
    let glow: AlertGlow
    let shape: NotchShape
    let layer: Layer

    var body: some View {
        let color = glow.urgency.tint
        let speed = glow.urgency == .critical ? 4.2 : 2.6
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: !glow.pulsing)) { ctx in
            let p = glow.pulsing ? 0.5 + 0.5 * sin(ctx.date.timeIntervalSinceReferenceDate * speed) : 0.55
            switch layer {
            case .bloom:
                ZStack {
                    shape.stroke(color.opacity(0.30 + 0.45 * p), lineWidth: 10).blur(radius: 10)
                    shape.stroke(color.opacity(0.45 + 0.4 * p), lineWidth: 3).blur(radius: 3)
                }
            case .edge:
                shape.stroke(color.opacity(0.55 + 0.45 * p), lineWidth: 1.5)
            }
        }
        .allowsHitTesting(false)
    }
}
