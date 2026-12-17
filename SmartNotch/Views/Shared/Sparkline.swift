import SwiftUI

/// Minimal line chart for the last 60 samples. `maxValue` fixes the scale (percentages);
/// nil auto-scales (rates).
struct Sparkline: View {
    var values: [Double]
    var color: Color = .white
    var maxValue: Double? = nil
    var fill = true
    /// Samples that span the full width. Live stats use the 60-sample history; a finished series
    /// (e.g. today's intraday quotes) passes its own count so it fills the chart.
    var capacity = SampleHistory.capacity

    var body: some View {
        GeometryReader { geo in
            let pts = Self.points(values, in: geo.size, maxValue: maxValue, capacity: capacity)
            ZStack {
                if pts.count > 1 {
                    // Baseline for the part of the window that has no samples yet.
                    Path { p in
                        p.move(to: CGPoint(x: 0, y: geo.size.height - 0.75))
                        p.addLine(to: CGPoint(x: pts[0].x, y: geo.size.height - 0.75))
                    }
                    .stroke(color.opacity(0.18), lineWidth: 1)
                    if fill {
                        Path { p in
                            p.move(to: CGPoint(x: pts[0].x, y: geo.size.height))
                            pts.forEach { p.addLine(to: $0) }
                            p.addLine(to: CGPoint(x: pts[pts.count - 1].x, y: geo.size.height))
                            p.closeSubpath()
                        }
                        .fill(LinearGradient(colors: [color.opacity(0.28), color.opacity(0)], startPoint: .top, endPoint: .bottom))
                    }
                    Path { p in
                        p.move(to: pts[0])
                        pts.dropFirst().forEach { p.addLine(to: $0) }
                    }
                    .stroke(color.opacity(0.9), style: StrokeStyle(lineWidth: 1.2, lineCap: .round, lineJoin: .round))
                } else {
                    Rectangle().fill(color.opacity(0.15)).frame(height: 1).frame(maxHeight: .infinity, alignment: .bottom)
                }
            }
        }
    }

    /// Right-aligned so a half-filled history grows in from the right edge, like Stats.
    static func points(_ values: [Double], in size: CGSize, maxValue: Double?, capacity: Int = SampleHistory.capacity) -> [CGPoint] {
        guard values.count > 1 else { return [] }
        let top = max(maxValue ?? (values.max() ?? 1), 0.000_001)
        let step = size.width / CGFloat(max(capacity, values.count) - 1)
        let startX = size.width - step * CGFloat(values.count - 1)
        return values.enumerated().map { i, v in
            CGPoint(x: startX + CGFloat(i) * step,
                    y: size.height - CGFloat(min(1, max(0, v / top))) * (size.height - 1.5) - 0.75)
        }
    }
}

/// Circular gauge used in detail views.
struct RingGauge: View {
    var fraction: Double
    var color: Color = .white
    var lineWidth: CGFloat = 6

    var body: some View {
        ZStack {
            Circle().stroke(.white.opacity(0.12), lineWidth: lineWidth)
            Circle().trim(from: 0, to: CGFloat(min(1, max(0.001, fraction))))
                .stroke(color, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .animation(.easeOut(duration: 0.4), value: fraction)
        }
    }
}

/// Thin horizontal usage bar.
struct UsageBar: View {
    var fraction: Double
    var color: Color = .white
    var height: CGFloat = 4

    var body: some View {
        GeometryReader { g in
            ZStack(alignment: .leading) {
                Capsule().fill(.white.opacity(0.12))
                Capsule().fill(color).frame(width: max(height, g.size.width * min(1, max(0, fraction))))
            }
        }
        .frame(height: height)
        .animation(.easeOut(duration: 0.4), value: fraction)
    }
}
