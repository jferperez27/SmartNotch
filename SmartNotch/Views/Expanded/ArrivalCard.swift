import SwiftUI

/// The full greeting. The sun (or, in the evening, the moon) rises still half asleep, wakes up and
/// smiles, then shrinks into its place on an arc of your day, with your events along it. Coming
/// back during the day, it travels through the time you were away and what you missed appears as it
/// passes. Plays once (`WakeTimeline`), then nothing is animating. With Reduce Motion on, or when
/// it has been seen, it opens on the finished card.
struct ArrivalCard: View {
    let brief: MorningBrief
    @State private var opened = Date()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let now = brief.asOf ?? opened
        let night = ArrivalHello.isNight(now)
        let line = WakeTimeline(welcomeBack: brief.kind == .welcomeBack, night: night)
        GeometryReader { geo in
            let arc = DayArc(brief: brief, now: now, width: geo.size.width)
            OneShotTimeline(duration: line.duration, skip: reduceMotion || brief.settled) { t in
                Scene(brief: brief, arc: arc, line: line, now: now, size: geo.size, t: t)
            }
        }
    }

    private struct Scene: View {
        let brief: MorningBrief
        let arc: DayArc
        let line: WakeTimeline
        let now: Date
        let size: CGSize
        let t: Double

        private var night: Bool { line.night }
        private var body_: Color { night ? GreetingColors.moon : GreetingColors.sun }
        private var w: Double { Double(size.width) }
        /// The horizon, which bends into the day's arc. Leaves room below for labels near its ends.
        private var base: Double { Double(size.height) - 34 }
        private var peak: Double { min(48, max(20, base - 64)) }
        private var settle: Double { line.settle(t) }
        private func x(_ u: Double) -> Double { u * w }
        private func y(_ u: Double) -> Double { base - peak * settle * DayArc.lift(u) }
        /// Where the sun is on the arc right now.
        private var sunU: Double { arc.left.map { Ease.mix($0, arc.now, line.travel(t)) } ?? arc.now }

        var body: some View {
            let m = settle, radius = max(1, Ease.mix(40, 8, m))
            let low = base + radius + 24
            let sunX = Ease.mix(w / 2, x(sunU), m)
            let sunY = Ease.mix(Ease.mix(low, base - 23, line.rise(t)) + line.hop(t), y(sunU), m)

            ZStack(alignment: .topLeading) {
                sky(x: sunX, y: min(sunY, base + 30))
                if night { stars }
                arcLine
                disc(radius: radius).position(x: sunX, y: sunY)
                    .frame(width: w, height: Double(size.height))
                    // Hidden below the horizon until it leaves it.
                    .mask(alignment: .top) {
                        Rectangle().frame(width: w + 200, height: Ease.mix(base, Double(size.height) + 40, Ease.clamp(m * 3)) + 60).offset(y: -60)
                    }
                marks
                header
            }
            .frame(width: size.width, height: size.height, alignment: .topLeading)
            .accessibilityElement(children: .contain)
        }

        // MARK: Sky

        private func sky(x: Double, y: Double) -> some View {
            let m = Ease.clamp(settle), r = Ease.mix(320, 190, m)
            let tint = night ? Color(red: 0.43, green: 0.53, blue: 0.86).opacity(0.36) : Color(red: 1.0, green: 0.65, blue: 0.24).opacity(0.5)
            return ZStack(alignment: .top) {
                RadialGradient(colors: [tint, .clear], center: .center, startRadius: 0, endRadius: r)
                    .frame(width: 2 * r, height: 2 * r)
                    .position(x: x, y: y)
                    .frame(width: w, height: Double(size.height))
                    .opacity(line.sky(t) * (line.welcomeBack ? 0.7 : 1) * Ease.mix(1, 0.6, m))
                // Stays black beside the camera, so the notch still reads as one shape.
                LinearGradient(colors: [.black, .black, .black.opacity(0)], startPoint: .top, endPoint: .bottom)
                    .frame(width: w + 120, height: 64).offset(y: -52)
            }
            .frame(width: w, height: Double(size.height))
            .allowsHitTesting(false).accessibilityHidden(true)
        }

        private static let starSpots: [(Double, Double)] = [(0.02, 0.52), (0.08, 0.42), (0.27, 0.10), (0.29, 0.44), (0.37, 0.56), (0.62, 0.40),
                                                            (0.71, 0.14), (0.72, 0.46), (0.81, 0.34), (0.93, 0.44), (0.20, 0.62), (0.98, 0.62)]
        private var stars: some View {
            ForEach(0..<Self.starSpots.count, id: \.self) { i in
                Circle().fill(.white).frame(width: 2, height: 2)
                    .opacity(line.star(i, t))
                    .position(x: Self.starSpots[i].0 * w, y: Self.starSpots[i].1 * Double(size.height))
            }
            .allowsHitTesting(false).accessibilityHidden(true)
        }

        // MARK: Sun and moon

        private func disc(radius r: Double) -> some View {
            let face = line.face(t)
            return ZStack {
                Circle().fill(body_)
                if night {
                    // A full moon while it has a face; a crescent once it's a mark on the arc.
                    Circle().fill(Color(red: 0.06, green: 0.07, blue: 0.12)).offset(x: 0.68 * r, y: -0.28 * r).opacity(Ease.clamp(settle))
                }
                if face.opacity > 0 { FaceView(face: face, color: night ? Color(red: 0.16, green: 0.20, blue: 0.35) : Color(red: 0.29, green: 0.16, blue: 0.02))
                    .scaleEffect(0.62 * r / 41).offset(y: -7 * r / 41).opacity(face.opacity) }
            }
            .frame(width: 2 * r, height: 2 * r)
            .clipShape(Circle())
            .shadow(color: body_.opacity(0.5), radius: 5)
            .allowsHitTesting(false).accessibilityHidden(true)
        }

        private var arcLine: some View {
            ZStack {
                Path { p in
                    p.move(to: CGPoint(x: 0, y: base))
                    p.addQuadCurve(to: CGPoint(x: w, y: base), control: CGPoint(x: w / 2, y: base - 2 * peak * settle))
                }
                .stroke(.white.opacity(0.28), style: StrokeStyle(lineWidth: 1.5, lineCap: .round))
                .opacity(Ease.ramp(t, 0.1, 0.55))
                if let left = arc.left, t > line.travelAt {
                    Path { p in
                        for i in 0...24 {
                            let u = Ease.mix(left, sunU, Double(i) / 24), pt = CGPoint(x: x(u), y: y(u))
                            i == 0 ? p.move(to: pt) : p.addLine(to: pt)
                        }
                    }
                    .stroke(body_, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                }
            }
            .allowsHitTesting(false).accessibilityHidden(true)
        }

        // MARK: What's on the arc

        private var marks: some View {
            ZStack(alignment: .topLeading) {
                ForEach(Array(arc.moments.enumerated()), id: \.offset) { i, m in
                    mark(u: m.u, k: line.moment(at: m.share, t), drop: 13, width: arc.momentRoom(i, width: size.width), title: m.title, detail: time(m.items.last?.at ?? now)) {
                        MissedBadge(kind: m.kind, size: 20)
                    }
                    .help(m.items.map { "\(time($0.at))  \(RecapItem(kind: $0.kind, count: 1, detail: $0.detail).line)" }.joined(separator: "\n"))
                }
                ForEach(Array(arc.events.enumerated()), id: \.offset) { i, e in
                    mark(u: e.u, k: line.event(i, t), drop: 8, width: line.welcomeBack ? 120 : DayArc.labelWidth,
                         title: e.labelled ? e.title : nil, detail: line.welcomeBack ? countdown(e.start) : time(e.start)) {
                        Circle().fill(GreetingColors.event).frame(width: 8, height: 8)
                    }
                    .help("\(time(e.start))  \(e.title)")
                }
            }
        }

        /// A dot or badge centered on the arc, with its label hanging below.
        private func mark<Dot: View>(u: Double, k: Double, drop: CGFloat, width: CGFloat, title: String?, detail: String,
                                     @ViewBuilder dot: () -> Dot) -> some View {
            // Labels near the ends slide inwards rather than off the notch.
            let labelX = title == nil ? 0 : min(max(x(u), Double(width) / 2 - 8), w - Double(width) / 2 + 8) - x(u)
            return dot()
                .frame(width: 22, height: 22)
                .overlay(alignment: .top) {
                    if let title {
                        VStack(spacing: 0) {
                            Text(title).font(.notch(10.5, .semibold)).foregroundStyle(.white)
                            Text(detail).font(.notchDigits(10)).foregroundStyle(.white.opacity(0.65))
                        }
                        .lineLimit(1).minimumScaleFactor(0.85)
                        .frame(width: width)
                        .offset(x: labelX, y: 11 + drop)
                    }
                }
                .contentShape(Rectangle())
                .scaleEffect(max(0.01, k))
                .opacity(Ease.clamp(k))
                .position(x: x(u), y: y(u))
        }

        private func time(_ d: Date) -> String { d.formatted(.dateTime.hour().minute()) }
        private func countdown(_ d: Date) -> String {
            "in \(ArrivalLogic.durationText(max(60, d.timeIntervalSince(now).rounded(.up))))"
        }

        // MARK: Words

        private var header: some View {
            let k = line.title(t), m = settle, d = line.details(t)
            return ZStack(alignment: .topLeading) {
                Text(brief.title)
                    .font(.notch(26, .bold)).lineLimit(1)
                    .minimumScaleFactor(0.6)
                    .blur(radius: 6 * (1 - k)).opacity(k)
                    .modifier(CenterToLeading(k: m, endScale: 18.0 / 26, width: size.width))
                Text(line.welcomeBack ? "Away \(ArrivalLogic.durationText(brief.away * line.travel(t)))" : brief.subtitle)
                    .font(.notchDigits(11)).foregroundStyle(.white.opacity(0.68)).lineLimit(1)
                    .offset(y: 25 + 8 * (1 - d)).opacity(d)
                HStack(alignment: .top, spacing: 6) {
                    chips
                    if let c = brief.weather {
                        VStack(alignment: .trailing, spacing: 0) {
                            HStack(spacing: 5) {
                                Image(systemName: c.symbol).symbolRenderingMode(.multicolor).font(.system(size: 13, weight: .semibold))
                                Text(c.temperature).font(.notchDigits(17, .bold))
                            }
                            if let h = c.high { Text("High \(h)").font(.notchDigits(10.5)).foregroundStyle(.white.opacity(0.68)) }
                        }
                        .padding(.leading, 6)
                        .help(c.condition)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .trailing)
                .padding(.trailing, 30)   // clear of the close button
                .offset(y: 8 * (1 - d)).opacity(d)
            }
        }

        @ViewBuilder private var chips: some View {
            // Welcome back shows these on the arc instead, when it knows the times.
            if brief.moments.isEmpty || !line.welcomeBack {
                ForEach(brief.recap.prefix(4), id: \.self) { r in
                    GreetingChip(symbol: r.kind.symbol, tint: r.kind.tint, text: r.count > 1 ? "\(r.count)" : nil).help(r.line)
                }
            }
            if !brief.remindersDue.isEmpty {
                GreetingChip(symbol: "checklist", tint: StatTone.orange, text: "\(brief.remindersDue.count)")
                    .help("Reminders due today:\n" + brief.remindersDue.joined(separator: "\n"))
            }
            if let b = brief.batteryPercent {
                GreetingChip(symbol: "battery.25", tint: StatTone.warn, text: "\(b)%").help("Battery \(b)%, not charging")
            }
        }
    }
}

/// Slides a line of text from centered (k = 0) to its place at the leading edge (k = 1), scaling
/// it down on the way.
private struct CenterToLeading: ViewModifier {
    let k: Double
    let endScale: Double
    let width: CGFloat

    func body(content: Content) -> some View {
        content
            .fixedSize(horizontal: true, vertical: false)
            .alignmentGuide(.leading) { d in (d.width / 2 - width / 2) * (1 - k) }
            .scaleEffect(Ease.mix(1, endScale, k), anchor: UnitPoint(x: 0.5 * (1 - k), y: 0))
    }
}

/// The two eyes, drawn at the size of a 41-point sun before scaling.
private struct FaceView: View {
    let face: WakeTimeline.Face
    let color: Color

    var body: some View {
        HStack(spacing: 28) { eye(face.left); eye(face.right) }
            .offset(x: face.glance)
    }

    private func eye(_ open: Double) -> some View {
        let h = max(4, 30 * open)
        return ZStack {
            if face.happy {
                Path { p in
                    p.move(to: CGPoint(x: 0, y: 12))
                    p.addQuadCurve(to: CGPoint(x: 20, y: 12), control: CGPoint(x: 10, y: -4))
                }
                .stroke(color, style: StrokeStyle(lineWidth: 5.5, lineCap: .round))
                .frame(width: 20, height: 14)
            } else {
                Capsule().fill(color).frame(width: 20, height: h).offset(y: (1 - min(1, open)) * 5)
            }
        }
        .frame(width: 20, height: 30)
    }
}

private struct GreetingChip: View {
    let symbol: String
    let tint: Color
    let text: String?

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: symbol).font(.system(size: 9.5, weight: .bold)).foregroundStyle(tint)
            if let text { Text(text).font(.notchDigits(11, .bold)) }
        }
        .padding(.horizontal, 7).frame(height: 20)
        .background(Capsule().fill(.white.opacity(0.09)))
        .contentShape(Capsule())
    }
}
