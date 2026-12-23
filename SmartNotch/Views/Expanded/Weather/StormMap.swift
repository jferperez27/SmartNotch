import SwiftUI

/// Radar over a dark map, with the warned areas, where the storm is heading, and you.
/// Laid out at `RadarViewport.size`; the summary shows a crop of it.
struct StormMap: View {
    let viewport: RadarViewport
    let alert: WeatherAlert
    let kind: StormStory.Kind
    /// Other storm warnings to outline.
    let others: [WeatherAlert]
    let you: Coordinate?
    let basemap: NSImage?
    let frame: NSImage?
    /// The moment shown: the rotation is placed for the newest scan, so it hides on older ones.
    let markerTime: Date?

    static func tint(_ event: String) -> Color { event.lowercased().contains("tornado") ? StatTone.bad : StatTone.warn }

    var body: some View {
        ZStack(alignment: .topLeading) {
            Color(white: 0.12)
            if let basemap { Image(nsImage: basemap).resizable() }
            if let frame { Image(nsImage: frame).resizable().interpolation(.medium).opacity(0.62) }
            Canvas { g, _ in draw(&g) }
            if let storm {
                let p = viewport.point(storm)
                RotationMark(spins: kind == .tornadoWarning).position(p)
                label(kind == .tornadoWarning ? "Rotation" : "Storm", 11).position(x: p.x, y: p.y + 30)
            }
            if let you {
                Circle().fill(Color(red: 0.04, green: 0.52, blue: 1)).overlay(Circle().strokeBorder(.white, lineWidth: 2.5))
                    .frame(width: 17, height: 17).shadow(color: .black.opacity(0.6), radius: 2)
                    .overlay(alignment: .leading) { label("You", 12).offset(x: 22) }
                    .position(viewport.point(GeoPoint(you)))
            }
        }
        .frame(width: RadarViewport.size.width, height: RadarViewport.size.height)
        .clipped()
        .accessibilityElement()
        .accessibilityLabel("Radar map around you")
    }

    private var storm: GeoPoint? {
        guard kind == .tornadoWarning || kind == .stormWarning, let markerTime, let m = alert.storm.motion else { return nil }
        return StormStory.position(m, near: you, at: markerTime)
    }

    private func label(_ s: String, _ size: CGFloat) -> some View {
        Text(s).font(.notch(size, .bold)).foregroundStyle(.white).fixedSize()
            .shadow(color: .black, radius: 1).shadow(color: .black, radius: 2)
    }

    private func path(_ outline: [GeoPoint]) -> Path {
        Path { p in p.addLines(outline.map(viewport.point)); p.closeSubpath() }
    }

    private func draw(_ g: inout GraphicsContext) {
        // Tornado warnings last, on top of the wider storm warnings around them.
        for a in others.filter({ $0.id != alert.id && $0.outline.count > 2 }).sorted(by: { !$0.event.hasPrefix("Tornado") && $1.event.hasPrefix("Tornado") }) {
            g.stroke(path(a.outline), with: .color(Self.tint(a.event)), lineWidth: 1.5)
        }
        guard alert.outline.count > 2 else { return }
        let area = path(alert.outline), tint = Self.tint(alert.event)
        g.fill(area, with: .color(tint.opacity(0.10)))
        if let storm, let m = alert.storm.motion, m.kilometresPerHour > 0 {
            var inside = g
            inside.clip(to: area)
            let ahead = m.kilometresPerHour * 0.75   // the next 45 minutes, if it holds its course
            let edge = stride(from: -14.0, through: 14.0, by: 4).map { viewport.point(Geo.move(storm, heading: m.heading + $0, kilometres: ahead)) }
            let cone = Path { p in p.move(to: viewport.point(storm)); p.addLines([viewport.point(storm)] + edge); p.closeSubpath() }
            inside.fill(cone, with: .color(.white.opacity(0.26)))
            inside.stroke(cone, with: .color(.white.opacity(0.8)), style: StrokeStyle(lineWidth: 1, dash: [4, 4]))
        }
        g.stroke(area, with: .color(.white), lineWidth: 4.5)
        g.stroke(area, with: .color(tint), lineWidth: 2.5)
    }
}

/// Two arrows' worth of arc turning counterclockwise, as storms do here; a plain ring for a storm
/// without reported rotation.
private struct RotationMark: View {
    let spins: Bool

    var body: some View {
        ZStack {
            if spins {
                LoopingView(motion: Self.spin) {
                    ZStack {
                        arcs.stroke(.black, style: StrokeStyle(lineWidth: 6.5, lineCap: .round))
                        arcs.stroke(.white, style: StrokeStyle(lineWidth: 3.5, lineCap: .round))
                    }
                    .frame(width: 40, height: 40)
                }
                .frame(width: 40, height: 40)
            } else {
                Circle().stroke(.black, lineWidth: 6).frame(width: 22, height: 22)
                Circle().stroke(.white, lineWidth: 3).frame(width: 22, height: 22)
            }
            Circle().fill(.white).overlay(Circle().stroke(.black, lineWidth: 1)).frame(width: 7, height: 7)
        }
    }

    private var arcs: Path {
        Path { p in
            for start in [0.0, 180.0] {
                let c = CGPoint(x: 20, y: 20)
                p.move(to: CGPoint(x: 20 + 14 * cos(start * .pi / 180), y: 20 + 14 * sin(start * .pi / 180)))
                p.addArc(center: c, radius: 14, startAngle: .degrees(start), endAngle: .degrees(start + 100), clockwise: false)
            }
        }
    }

    private static let spin = LoopMotion.sampled(duration: 3) { .init(degrees: -360 * CGFloat($0)) }
}
