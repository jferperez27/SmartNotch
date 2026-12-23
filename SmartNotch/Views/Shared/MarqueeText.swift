import SwiftUI

enum MarqueeMath {
    static let speed: CGFloat = 28   // pt/s
    static let hold: Double = 1.4    // s paused at each end

    /// Ping-pong with a hold at both ends. Returns 0 when the text fits.
    static func offset(at t: Double, overflow: CGFloat) -> CGFloat {
        guard overflow > 0 else { return 0 }
        let travel = Double(overflow / speed)
        let cycle = 2 * hold + 2 * travel
        let p = t.truncatingRemainder(dividingBy: cycle)
        if p < hold { return 0 }
        if p < hold + travel { return overflow * CGFloat((p - hold) / travel) }
        if p < 2 * hold + travel { return overflow }
        return overflow * CGFloat(1 - (p - 2 * hold - travel) / travel)
    }

    /// The same path as a loop for Core Animation to play.
    static func motion(overflow: CGFloat, start: CFTimeInterval) -> LoopMotion {
        let travel = Double(overflow / speed)
        let cycle = 2 * hold + 2 * travel
        return LoopMotion(steps: [.init(), .init(), .init(x: -overflow), .init(x: -overflow), .init()],
                          keyTimes: [0, hold / cycle, (hold + travel) / cycle, (2 * hold + travel) / cycle, 1],
                          duration: cycle, start: start)
    }
}

/// Single-line text that scrolls only when it doesn't fit.
struct MarqueeText: View {
    let text: String
    var font: Font = .notch(13, .semibold)
    var color: Color = .white
    var height: CGFloat = 18

    @State private var textWidth: CGFloat = 0
    @State private var start = CACurrentMediaTime()

    var body: some View {
        GeometryReader { geo in
            // Under a point is rounding, not a title that doesn't fit.
            let extra = textWidth - geo.size.width
            let overflow = extra >= 1 ? extra : 0
            // Always laid out, to measure it; hidden while the moving copy stands in for it.
            label
                .background(GeometryReader { g in
                    Color.clear.onAppear { textWidth = g.size.width }
                        .onChange(of: g.size.width) { _, w in textWidth = w }
                })
                .opacity(overflow > 0 ? 0 : 1)
                .frame(width: geo.size.width, alignment: .leading)
                .overlay {
                    if overflow > 0 {
                        LoopingView(motion: MarqueeMath.motion(overflow: overflow, start: start), contentWidth: textWidth) { label }
                    }
                }
            .mask(edgeFade(active: overflow > 0))
        }
        .frame(height: height)
        .onChange(of: text) { _, _ in start = CACurrentMediaTime() }
    }

    private var label: some View {
        Text(text).font(font).foregroundStyle(color).lineLimit(1).fixedSize()
    }

    private func edgeFade(active: Bool) -> some View {
        HStack(spacing: 0) {
            LinearGradient(colors: [.clear, .black], startPoint: .leading, endPoint: .trailing).frame(width: active ? 8 : 0)
            Rectangle()
            LinearGradient(colors: [.black, .clear], startPoint: .leading, endPoint: .trailing).frame(width: active ? 8 : 0)
        }
    }
}
