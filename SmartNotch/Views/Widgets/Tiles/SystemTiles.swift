import SwiftUI

// MARK: CPU — a pillar per core

struct CPUTile: View {
    @ObservedObject var stats: StatsService
    let wide: Bool

    var body: some View {
        let c = stats.snapshot.cpu, tone = c.map { StatTone.load($0.total) } ?? .white
        TileScaffold(name: "CPU",
                     value: TileValue(value: c.map { StatFormat.percent($0.total) } ?? "—", word: c.map { TileLogic.loadWord($0.total) } ?? " ", tone: tone),
                     wide: wide) {
            CorePillars(cores: c?.cores ?? [], tint: tone == .white ? TileInk.cpu : tone)
        }
        .retainingStats(stats, [.cpu])
    }
}

struct CorePillars: View {
    let cores: [CoreLoad]
    let tint: Color

    var body: some View {
        let e = cores.filter(\.isEfficiency), p = cores.filter { !$0.isEfficiency }
        // Efficiency cores stand shorter: they do less.
        let shown = e.map { (usage: $0.usage, small: true) } + p.map { (usage: $0.usage, small: false) }
        GeometryReader { g in
            let n = max(shown.count, 8), split: CGFloat = e.isEmpty || p.isEmpty ? 0 : 4
            let pitch = (g.size.width - split) / CGFloat(n), w = max(1.5, pitch - (pitch > 5 ? 2 : 1))
            ZStack(alignment: .bottomLeading) {
                ForEach(0..<n, id: \.self) { i in
                    let core = i < shown.count ? shown[i] : (usage: 0, small: false)
                    let h = g.size.height * (core.small ? 0.72 : 1)
                    ZStack(alignment: .bottom) {
                        Capsule().fill(TileInk.empty)
                        Capsule().fill(core.small && tint == TileInk.cpu ? TileInk.cpuEfficiency : tint)
                            .frame(height: max(w, h * min(1, core.usage / 100)))
                    }
                    .frame(width: w, height: h)
                    .offset(x: CGFloat(i) * pitch + (i >= e.count ? split : 0))
                }
            }
            .frame(width: g.size.width, height: g.size.height, alignment: .bottomLeading)
        }
        .animation(.easeOut(duration: 0.4), value: cores)
    }
}

// MARK: GPU — triangles, lit from the center

struct GPUTile: View {
    @ObservedObject var stats: StatsService
    let wide: Bool

    var body: some View {
        let u = stats.snapshot.gpu?.utilization, tone = u.map(StatTone.load) ?? .white
        TileScaffold(name: "GPU",
                     value: TileValue(value: u.map(StatFormat.percent) ?? "—", word: u.map(TileLogic.loadWord) ?? " ", tone: tone),
                     wide: wide) {
            Gem(fraction: (u ?? 0) / 100, tint: tone == .white ? nil : tone)
        }
        .retainingStats(stats, [.gpu])
    }
}

struct Gem: View {
    let fraction: Double
    /// Replaces the gem's own colors when the load is worth noticing.
    let tint: Color?
    /// 54 triangles in a tile; a wing only has room for the first cut's six.
    var triangles = Self.fine
    private static let fine = TileLogic.gem(3)
    static let coarse = TileLogic.gem(1)

    var body: some View {
        Canvas { ctx, size in
            let r = min(size.width / 2, size.height / 3.0.squareRoot()), all = triangles
            let lit = Int((fraction * Double(all.count)).rounded(.up))
            let glow = GraphicsContext.Shading.linearGradient(
                Gradient(colors: tint.map { [$0, $0] } ?? [TileInk.gpu, TileInk.gpuDeep]),
                startPoint: CGPoint(x: size.width / 2 - r, y: 0), endPoint: CGPoint(x: size.width / 2 + r, y: size.height))
            for (i, t) in all.enumerated() {
                // Shrunk about its middle, to leave a seam.
                let c = CGPoint(x: t.points.map(\.x).reduce(0, +) / 3, y: t.points.map(\.y).reduce(0, +) / 3)
                let path = Path { p in
                    p.addLines(t.points.map {
                        CGPoint(x: size.width / 2 + (c.x + ($0.x - c.x) * 0.86) * r, y: size.height / 2 + (c.y + ($0.y - c.y) * 0.86) * r)
                    })
                    p.closeSubpath()
                }
                if i < lit {
                    ctx.fill(path, with: glow)
                    if t.pointsUp { ctx.fill(path, with: .color(.white.opacity(0.22))) }   // facets catch the light
                } else {
                    ctx.fill(path, with: .color(TileInk.empty))
                }
            }
        }
    }
}

// MARK: Memory — a shelf of blocks

struct MemoryTile: View {
    @ObservedObject var stats: StatsService
    let wide: Bool

    var body: some View {
        let m = stats.snapshot.memory
        let tight = m.map { $0.pressure != .normal } ?? false
        let tone = m.flatMap { $0.pressure == .normal ? nil : StatTone.memoryPressure($0.pressure) }
        let free = TileLogic.split(m.map { StatFormat.gigabytes(TileLogic.memoryFree($0)) } ?? "—")
        TileScaffold(name: "Memory",
                     value: TileValue(value: free.value, unit: free.unit, word: m == nil ? " " : tight ? "free, tight" : "free", tone: tone ?? .white),
                     wide: wide) {
            MemoryBlocks(blocks: m.map { TileLogic.memoryBlocks($0) } ?? Array(repeating: .free, count: 16), tint: tone)
        }
        .help(m.map { "Apps \(StatFormat.gigabytes($0.app)), system \(StatFormat.gigabytes($0.wired)), compressed \(StatFormat.gigabytes($0.compressed)), of \(StatFormat.bytes($0.total))" } ?? "")
        .retainingStats(stats, [.memory])
    }
}

struct MemoryBlocks: View {
    let blocks: [TileLogic.MemoryBlock]
    let tint: Color?
    var gap: CGFloat = 2.5

    var body: some View {
        Canvas { ctx, size in
            let w = (size.width - 3 * gap) / 4, h = (size.height - 3 * gap) / 4
            for (i, b) in blocks.enumerated() {   // stacked from the bottom, like a shelf filling up
                let rect = CGRect(x: CGFloat(i % 4) * (w + gap), y: size.height - CGFloat(i / 4 + 1) * h - CGFloat(i / 4) * gap, width: w, height: h)
                ctx.fill(Path(roundedRect: rect, cornerRadius: min(3.5, h * 0.35)), with: .color(color(b)))
            }
        }
    }

    private func color(_ b: TileLogic.MemoryBlock) -> Color {
        switch b {
        case .free: return TileInk.empty
        case .app: return tint ?? TileInk.memory
        case .wired: return tint?.opacity(0.7) ?? TileInk.memoryWired
        case .compressed: return tint?.opacity(0.85) ?? TileInk.memoryCompressed
        }
    }
}

// MARK: Network — rain and sparks

struct NetworkTile: View {
    @ObservedObject var stats: StatsService
    let wide: Bool

    var body: some View {
        let n = stats.snapshot.network
        TileScaffold(name: "Network",
                     value: VStack(alignment: .leading, spacing: 1) {
                         speed("↓", TileInk.down, n?.downBps)
                         speed("↑", TileInk.up, n?.upBps)
                     },
                     wide: wide) {
            TrafficRain(down: TileLogic.trafficLevel(n?.downBps ?? 0), up: TileLogic.trafficLevel(n?.upBps ?? 0))
        }
        .help(n.map { "Downloading \(StatFormat.rate($0.downBps)), uploading \(StatFormat.rate($0.upBps))" } ?? "")
        .retainingStats(stats, [.network])
    }

    /// Both directions at one size: a big number wouldn't leave room for its unit.
    private func speed(_ arrow: String, _ tint: Color, _ rate: Double?) -> some View {
        HStack(spacing: 3) {
            Text(arrow).foregroundStyle(tint)
            Text(rate.map(StatFormat.rate) ?? "—")
        }
        .font(.notchDigits(wide ? 12 : 11, .bold)).lineLimit(1).minimumScaleFactor(0.75)
    }
}

/// Drops fall for what's coming in and rise for what's going out; more and faster with more traffic.
/// Core Animation moves them (see `LoopMotion`), and they restart only when a level changes.
struct TrafficRain: NSViewRepresentable {
    let down: Int
    let up: Int
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeNSView(context: Context) -> TrafficRainView { TrafficRainView() }
    func updateNSView(_ v: TrafficRainView, context: Context) {
        v.state = .init(down: down, up: up, still: reduceMotion)
    }
}

final class TrafficRainView: LayerMotionView {
    struct State: Equatable { var down = 0, up = 0, still = false }
    var state = State() { didSet { if state != oldValue { setNeedsRebuild() } } }
    private var drops: [CALayer] = []

    override func rebuild() {
        layer?.masksToBounds = true
        drops.forEach { $0.removeFromSuperlayer() }
        drops = []
        // Two thirds for what comes in, the rest for what goes out.
        let columns = max(6, Int(bounds.width / 7)), falling = columns * 2 / 3, pitch = bounds.width / CGFloat(columns)
        for c in 0..<columns {
            let isDown = c < falling
            add(column: c, x: (CGFloat(c) + 0.5) * pitch, level: isDown ? state.down : state.up, falls: isDown,
                color: NSColor(isDown ? TileInk.down : TileInk.up))
        }
    }

    private func add(column c: Int, x: CGFloat, level: Int, falls: Bool, color: NSColor) {
        let h = bounds.height
        let rail = CALayer()   // the column itself, so an idle network still has its shape
        rail.frame = CGRect(x: x - 0.75, y: 0, width: 1.5, height: h)
        rail.cornerRadius = 0.75
        rail.backgroundColor = color.withAlphaComponent(0.16).cgColor
        layer?.addSublayer(rail); drops.append(rail)
        guard level > 0 else { return }
        let length = 7 + CGFloat(level) * 2.5, duration = 2.6 - Double(level) * 0.36
        for k in 0..<(level >= 3 ? 2 : 1) {
            let phase = (Double(c) * 0.618 + Double(k) * 0.5).truncatingRemainder(dividingBy: 1)
            let d = CAGradientLayer()   // bright at the head, fading behind
            let head = color.cgColor, tail = color.withAlphaComponent(0).cgColor
            d.colors = falls ? [tail, head] : [head, tail]
            d.cornerRadius = 1.25
            d.bounds = CGRect(x: 0, y: 0, width: 2.5, height: length)
            let from = falls ? -length / 2 : h + length / 2, to = falls ? h + length / 2 : -length / 2
            d.position = CGPoint(x: x, y: from + (to - from) * phase)
            if !state.still {
                d.add(LoopMotion.animation("position.y", values: [from, to].map { NSNumber(value: Double($0)) },
                                           duration: duration, start: LoopMotion.epoch - phase * duration), forKey: "loop")
            }
            layer?.addSublayer(d); drops.append(d)
        }
    }
}

// MARK: Battery — the tile is the battery

struct BatteryTile: View {
    @ObservedObject var stats: StatsService
    let wide: Bool

    var body: some View {
        let b = stats.snapshot.battery, level = (b?.percent ?? 0) / 100
        let tone = b.map(StatTone.battery) ?? .white, ink = tone == .white ? StatTone.good : tone
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 3) {
                TileName(text: "Battery")
                if b?.isCharging == true || b?.isPluggedIn == true { Image(systemName: "bolt.fill").font(.system(size: 9, weight: .bold)) }
            }
            Spacer(minLength: 0)
            TileValue(value: b.map { StatFormat.percent($0.percent) } ?? "—", word: b.map(TileLogic.batteryWord) ?? "No battery",
                      tone: tone == StatTone.good ? .white : tone, size: wide ? 28 : 20)
        }
        .padding(10)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background {
            TileBleed {
                GeometryReader { g in
                    // Charge stands up in a small tile and lies along a wide one.
                    let across = wide ? g.size.width * level : g.size.width, up = wide ? g.size.height : g.size.height * level
                    ZStack(alignment: wide ? .leading : .bottom) {
                        Color.clear
                        LinearGradient(colors: [ink.opacity(0.42), ink.opacity(0.16)], startPoint: wide ? .trailing : .top, endPoint: wide ? .leading : .bottom)
                            .overlay(alignment: wide ? .trailing : .top) {
                                Rectangle().fill(ink).frame(width: wide ? 2 : nil, height: wide ? nil : 2)
                            }
                            .frame(width: across, height: up)
                    }
                    .animation(.easeOut(duration: 0.5), value: level)
                }
            }
        }
        .overlay(alignment: wide ? .trailing : .top) {   // the terminal
            Capsule().fill(.white.opacity(0.35)).frame(width: wide ? 3 : 20, height: wide ? 26 : 3).padding(wide ? .trailing : .top, 3)
        }
        .retainingStats(stats, [.battery])
    }
}

// MARK: Temperature — heat coming up

struct HeatTile: View {
    @ObservedObject var stats: StatsService
    let wide: Bool
    private static let range = 30.0...100.0

    var body: some View {
        let t = stats.snapshot.sensors?.headline
        let k = t.map { Ease.ramp($0, Self.range.lowerBound, Self.range.upperBound) } ?? 0
        let ink = Self.color(k)
        VStack(alignment: .leading, spacing: 0) {
            TileName(text: "Heat")
            Spacer(minLength: 0)
            TileValue(value: t.map { wide ? StatFormat.temp($0) : "\(Int($0.rounded()))°" } ?? "—", word: t.map(TileLogic.heatWord) ?? " ", size: wide ? 28 : 19)
        }
        .padding(10)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .overlay(alignment: .trailing) { scale(k, ink).padding(.vertical, 12).padding(.trailing, 9).accessibilityHidden(true) }
        .background {
            TileBleed {
                GeometryReader { g in
                    EllipticalGradient(colors: [ink.opacity(t == nil ? 0 : 0.75), ink.opacity(0)], center: .bottom, startRadiusFraction: 0, endRadiusFraction: 0.35 + 0.65 * k)
                        .frame(width: g.size.width * 1.4, height: g.size.height).offset(x: -g.size.width * 0.2)
                }
            }
        }
        .retainingStats(stats, [.sensors])
    }

    /// Marks from 30° to 100°, with a bead where the temperature is.
    private func scale(_ k: Double, _ ink: Color) -> some View {
        GeometryReader { g in
            ForEach(0..<8, id: \.self) { i in
                Capsule().fill(.white.opacity(0.28)).frame(width: i % 7 == 0 ? 7 : 4, height: 1.5)
                    .frame(width: 12, alignment: .trailing)
                    .position(x: 6, y: g.size.height * (1 - Double(i) / 7))
            }
            Circle().fill(ink).frame(width: 8, height: 8).shadow(color: ink, radius: 3)
                .position(x: 5, y: g.size.height * (1 - k))
                .animation(.easeOut(duration: 0.5), value: k)
        }
        .frame(width: 12)
    }

    /// Cool blue, through amber, to red.
    static func color(_ k: Double) -> Color {
        let stops: [(Double, Double, Double)] = [(0.30, 0.62, 1.0), (0.32, 0.80, 0.76), (1.0, 0.72, 0.28), (1.0, 0.30, 0.24)]
        let x = Ease.clamp(k) * 3, i = min(2, Int(x)), f = x - Double(i), a = stops[i], b = stops[i + 1]
        return Color(red: Ease.mix(a.0, b.0, f), green: Ease.mix(a.1, b.1, f), blue: Ease.mix(a.2, b.2, f))
    }
}
