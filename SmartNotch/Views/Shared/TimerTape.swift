import SwiftUI

/// The timer drawn as a tape running back to zero under a needle. Used by the Home tile and,
/// larger, by the timer tab.
struct TimerTape: View, Animatable {
    /// Minutes under the needle.
    var minutes: Double
    let ink: Color
    /// Arrows beside the needle, saying which way to pull.
    let hint: Bool
    var pitch: CGFloat = TileLogic.tapePitch
    /// Height of the tape itself; the numbers hang below it.
    var tape: CGFloat = 20
    /// Where the needle stands, as a share of the width.
    var needle: CGFloat = 0.3
    var animatableData: Double { get { minutes } set { minutes = newValue } }

    var body: some View {
        Canvas { ctx, size in
            let mid = size.width * needle, ahead = size.width - mid
            // What's left of the timer, from the needle back to zero.
            let zero = mid - minutes * pitch
            let run = CGRect(x: max(0, zero), y: 2, width: mid - max(0, zero), height: tape - 4)
            if run.width > 0 { ctx.fill(Path(run), with: .linearGradient(Gradient(colors: [ink.opacity(0.08), ink.opacity(0.4)]), startPoint: CGPoint(x: 0, y: 0), endPoint: CGPoint(x: mid, y: 0))) }
            let reach = Int(ahead / pitch) + 2, center = Int(minutes.rounded())
            for m in max(0, center - reach)...(center + reach) {
                let x = zero + Double(m) * pitch, major = m % 5 == 0
                let fade = max(0, 1 - abs(x - mid) / (x < mid ? mid : ahead))
                let h = tape * (major ? 0.7 : 0.3)
                ctx.fill(Path(CGRect(x: x - 0.75, y: tape - 2 - h + (major ? 0 : -tape * 0.2), width: 1.5, height: h)), with: .color(.white.opacity((major ? 0.8 : 0.4) * (0.25 + 0.75 * fade))))
                if major {
                    ctx.draw(Text("\(m)").font(.notchDigits(10, .medium)).foregroundStyle(.white.opacity(0.65 * (0.3 + 0.7 * fade))), at: CGPoint(x: x, y: tape + 6))
                }
            }
            if hint {
                for i in 0..<3 {
                    let x = mid - 12 - Double(i) * 9, y = tape / 2
                    ctx.stroke(Path { $0.addLines([CGPoint(x: x + 4, y: y - 4), CGPoint(x: x, y: y), CGPoint(x: x + 4, y: y + 4)]) },
                               with: .color(ink.opacity(0.9 - 0.28 * Double(i))), style: StrokeStyle(lineWidth: 1.8, lineCap: .round, lineJoin: .round))
                }
            }
            ctx.fill(Path(roundedRect: CGRect(x: mid - 1.25, y: 0, width: 2.5, height: tape), cornerRadius: 1.25), with: .color(ink))
        }
        .frame(height: tape + 13)
        .clipped()
    }
}
