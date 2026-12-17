import SwiftUI

/// A soft, slowly breathing glow in the notch's accent color — a native stylistic flourish
/// (no third-party animation library). Shown behind content in the peek/expanded states.
struct AccentGlow: View {
    var color: Color
    var active: Bool

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 20, paused: !active)) { ctx in
            let t = ctx.date.timeIntervalSinceReferenceDate
            let pulse = 0.5 + 0.5 * sin(t * 1.1)           // 0…1 breathing
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .fill(
                    RadialGradient(colors: [color.opacity(0.22 + 0.10 * pulse), .clear],
                                   center: .bottom, startRadius: 2, endRadius: 150)
                )
                .blur(radius: 18)
                .opacity(active ? 1 : 0)
                .animation(.easeInOut(duration: 0.5), value: active)
        }
    }
}
