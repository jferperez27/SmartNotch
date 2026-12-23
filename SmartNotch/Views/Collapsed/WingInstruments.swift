import SwiftUI

// The wings are drawn like the Home tiles: each widget is a small picture of the thing it measures,
// with one number beside it. The right wing mirrors the left, so any two widgets look balanced.

enum WingSide { case left, right }

/// Picture at the outer edge, then the number, then a light word nearest the camera.
struct InstrumentRow<Glyph: View>: View {
    let side: WingSide
    var value: String
    var tone: Color = .white
    var label: String? = nil
    @ViewBuilder let glyph: Glyph

    var body: some View {
        HStack(spacing: 6) {
            if side == .left { glyph.accessibilityHidden(true); words } else { words; glyph.accessibilityHidden(true) }
        }
        .padding(side == .left ? .trailing : .leading, 4)   // clear of the camera
    }

    private var words: some View {
        HStack(alignment: .firstTextBaseline, spacing: 4) {
            if side == .left { number; word } else { word; number }
        }
    }
    private var number: some View {
        Text(value).font(.notchDigits(13, .bold)).foregroundStyle(tone).lineLimit(1).minimumScaleFactor(0.75).layoutPriority(1)
    }
    @ViewBuilder private var word: some View {
        if let label { Text(label).font(.notch(11, .semibold)).foregroundStyle(TileInk.quiet).lineLimit(1) }
    }
}

/// Track title over artist.
struct TrackLines: View {
    let track: NowPlaying
    let side: WingSide
    var dimmed = false

    var body: some View {
        VStack(alignment: side == .left ? .leading : .trailing, spacing: -1) {
            // As wide as the title when it fits, so on the right it still sits against the edge.
            MarqueeText(text: track.title, font: .notch(11, .semibold), height: 14).frame(maxWidth: TitleRoom.measure(track.title) + 1)
            Text(track.artist).font(.notch(10)).foregroundStyle(TileInk.quiet).lineLimit(1)
        }
        .opacity(dimmed ? 0.62 : 1)
    }
}

/// Three rising waves, warmer and stronger with the temperature.
struct HeatWaves: View {
    /// 0 cool … 1 very hot.
    let level: Double
    let tint: Color?

    var body: some View {
        Canvas { ctx, size in
            let step = size.width / 3, h = size.height
            let warm = [Color(red: 1, green: 0.80, blue: 0.54), Color(red: 1, green: 0.66, blue: 0.36), Color(red: 1, green: 0.54, blue: 0.30)]
            for i in 0..<3 {
                let x = step * (Double(i) + 0.5)
                let wave = Path { p in
                    p.addLines((0...16).map { n in
                        let u = Double(n) / 16
                        return CGPoint(x: x + sin(u * 2.6 * .pi) * 1.7, y: 1.2 + (h - 2.4) * u)
                    })
                }
                ctx.stroke(wave, with: .color((tint ?? warm[i]).opacity(tint == nil ? 0.45 + 0.55 * level : 1)),
                           style: StrokeStyle(lineWidth: 2.3, lineCap: .round, lineJoin: .round))
            }
        }
    }
}

/// The battery itself, filled to its charge.
struct ChargeGlyph: View {
    let level: Double
    let tint: Color
    let charging: Bool

    var body: some View {
        HStack(spacing: 1.2) {
            RoundedRectangle(cornerRadius: 4, style: .continuous).stroke(.white.opacity(0.5), lineWidth: 1.2)
                .overlay(alignment: .leading) {
                    RoundedRectangle(cornerRadius: 2.2, style: .continuous).fill(tint)
                        .frame(width: max(3, 20 * min(1, max(0, level)))).padding(2)
                }
                .overlay {
                    if charging {
                        Image(systemName: "bolt.fill").font(.system(size: 9, weight: .black)).foregroundStyle(.white)
                            .shadow(color: .black, radius: 1)
                    }
                }
                .frame(width: 24, height: 13)
            Capsule().fill(.white.opacity(0.5)).frame(width: 1.8, height: 5)
        }
    }
}

/// The sky right now in a porthole: the sun or moon on its way over a horizon.
struct SkyPorthole: View {
    let date: Date

    var body: some View {
        let sky = TileLogic.sky(at: date)
        Canvas { ctx, size in
            let w = size.width, h = size.height, horizon = h * 0.72
            ctx.fill(Path(CGRect(origin: .zero, size: size)),
                     with: .linearGradient(Gradient(colors: SkyView.colors(night: sky.night, u: sky.u)), startPoint: .zero, endPoint: CGPoint(x: 0, y: h)))
            let u = min(1, max(0, sky.u)), r = w * 0.15
            let c = CGPoint(x: w * (0.2 + 0.6 * u), y: horizon - r * 0.4 - h * 0.36 * 4 * u * (1 - u))
            let disc = Path(ellipseIn: CGRect(x: c.x - r, y: c.y - r, width: 2 * r, height: 2 * r))
            if sky.night {
                ctx.fill(disc.subtracting(Path(ellipseIn: CGRect(x: c.x - r * 0.3, y: c.y - r * 1.3, width: 2 * r, height: 2 * r))), with: .color(GreetingColors.moon))
            } else {
                ctx.fill(disc, with: .color(GreetingColors.sun))
            }
            ctx.fill(Path(CGRect(x: 0, y: horizon, width: w, height: h - horizon)), with: .color(.black.opacity(0.4)))
        }
        .clipShape(Circle())
        .overlay(Circle().strokeBorder(.white.opacity(0.18), lineWidth: 0.75))
    }
}

/// An event drawing closer to the "now" line.
struct ApproachStrip: View {
    /// Minutes to the start; nil when there's no event.
    let minutes: Double?

    var body: some View {
        Canvas { ctx, size in
            let w = size.width, h = size.height
            for i in 0..<4 {
                ctx.fill(Path(roundedRect: CGRect(x: 6 + Double(i) * 7, y: h - 3.5, width: 1.2, height: 3.5), cornerRadius: 0.6), with: .color(.white.opacity(0.5)))
            }
            if let minutes {
                let x = 2 + WingLogic.approach(minutes: minutes) * (w - 12)
                let ink = minutes <= 0 ? StatTone.warn : GreetingColors.event
                ctx.fill(Path(roundedRect: CGRect(x: x, y: 3, width: w - x, height: 10), cornerRadius: 3), with: .color(ink))
            }
            ctx.fill(Path(roundedRect: CGRect(x: 0, y: 0, width: 2, height: h), cornerRadius: 1), with: .color(.white))
        }
    }
}

/// The agent's character walking its steps.
struct AgentSteps: View {
    let agent: AgentStatus
    let state: AgentDisplayState
    private static let dots = 7

    var body: some View {
        let fraction = state == .done ? 1 : AgentLogic.fraction(agent), ink = state.color(agent.resolvedProvider)
        let lit = Int(((fraction ?? 0) * Double(Self.dots)).rounded())
        VStack(alignment: .leading, spacing: 2) {
            AgentMark(provider: agent.resolvedProvider, size: 14, tile: false)
                .offset(x: 18 * (fraction ?? 0.5))
                .animation(.easeOut(duration: 0.4), value: fraction)
            Group {
                if state == .running, agent.thinking || fraction == nil {
                    ThinkingDots(color: ink, dot: 2.6).frame(width: 32)
                } else {
                    HStack(spacing: 1.2) {
                        ForEach(0..<Self.dots, id: \.self) { i in Capsule().fill(i < lit ? ink : .white.opacity(0.16)).frame(height: 2.4) }
                    }
                }
            }
            .frame(width: 32, height: 4)
        }
        .frame(width: 32, height: 20)
    }
}

/// Which item of the rotation is showing.
struct RotationPips: View {
    let count: Int
    let index: Int

    var body: some View {
        VStack(spacing: 2.2) {
            ForEach(0..<count, id: \.self) { i in Circle().fill(.white.opacity(i == index ? 1 : 0.3)).frame(width: 2.4, height: 2.4) }
        }
        .accessibilityHidden(true)
    }
}

/// The numbers behind the wing pictures. Pure, so they can be tested.
enum WingLogic {
    /// At most `limit` pillars, averaging neighbours of the same kind: a wing has no room for one per core.
    static func pillars(_ cores: [CoreLoad], limit: Int = 8) -> [CoreLoad] {
        guard cores.count > limit else { return cores }
        let e = cores.filter(\.isEfficiency), p = cores.filter { !$0.isEfficiency }
        func grouped(_ list: [CoreLoad], into n: Int) -> [CoreLoad] {
            guard n > 0, !list.isEmpty else { return [] }
            return (0..<n).map { i in
                let part = list[(i * list.count / n)..<((i + 1) * list.count / n)]
                return CoreLoad(index: part.first?.index ?? 0, usage: part.map(\.usage).reduce(0, +) / Double(max(1, part.count)), isEfficiency: list[0].isEfficiency)
            }
        }
        let share = e.isEmpty ? 0 : p.isEmpty ? limit : min(limit - 1, max(1, Int((Double(limit * e.count) / Double(cores.count)).rounded())))
        return grouped(e, into: min(e.count, share)) + grouped(p, into: min(p.count, limit - share))
    }

    /// Where an event stands on the strip: 0 at "now", 1 at 15 minutes away or more.
    static func approach(minutes: Double) -> Double { min(1, max(0, minutes / 15)) }

    /// "Now", "8m", or the start time ("2:30") when it's over an hour away.
    static func until(_ start: Date, now: Date) -> String {
        let secs = start.timeIntervalSince(now)
        if secs <= 0 { return "Now" }
        if secs <= 3600 { return "\(Int((secs / 60).rounded(.up)))m" }
        return TileLogic.withoutPeriod(start.formatted(.dateTime.hour().minute()))
    }
}
