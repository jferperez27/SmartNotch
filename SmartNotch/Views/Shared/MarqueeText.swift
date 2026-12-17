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
}

/// Single-line text that scrolls only when it doesn't fit.
struct MarqueeText: View {
    let text: String
    var font: Font = .notch(13, .semibold)
    var color: Color = .white
    var height: CGFloat = 18

    @State private var textWidth: CGFloat = 0
    @State private var startDate = Date()

    var body: some View {
        GeometryReader { geo in
            let overflow = max(0, textWidth - geo.size.width)
            TimelineView(.animation(minimumInterval: 1.0 / 30, paused: overflow == 0)) { ctx in
                Text(text)
                    .font(font)
                    .foregroundStyle(color)
                    .lineLimit(1)
                    .fixedSize()
                    .background(GeometryReader { g in
                        Color.clear.onAppear { textWidth = g.size.width }
                            .onChange(of: g.size.width) { _, w in textWidth = w }
                    })
                    .offset(x: -MarqueeMath.offset(at: ctx.date.timeIntervalSince(startDate), overflow: overflow))
                    .frame(width: geo.size.width, alignment: .leading)
            }
            .mask(edgeFade(active: overflow > 0))
        }
        .frame(height: height)
        .onChange(of: text) { _, _ in startDate = Date() }
    }

    private func edgeFade(active: Bool) -> some View {
        HStack(spacing: 0) {
            LinearGradient(colors: [.clear, .black], startPoint: .leading, endPoint: .trailing).frame(width: active ? 8 : 0)
            Rectangle()
            LinearGradient(colors: [.black, .clear], startPoint: .leading, endPoint: .trailing).frame(width: active ? 8 : 0)
        }
    }
}
