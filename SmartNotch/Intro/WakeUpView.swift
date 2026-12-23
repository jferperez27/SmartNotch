import CoreText
import SwiftUI

/// Paints `WakeUpTimeline`, one frame at a time.
struct WakeUpView: View {
    let line: WakeUpTimeline
    let start: Date

    var body: some View {
        TimelineView(.animation) { ctx in
            let t = min(WakeUpTimeline.duration, max(0, ctx.date.timeIntervalSince(start)))
            Canvas { g, size in
                g.translateBy(x: size.width / 2, y: 0)
                paint(&g, t)
            }
        }
        .accessibilityHidden(true)
    }

    private static let light = Color(red: 1, green: 0.89, blue: 0.66)
    private static let dust = Color(red: 0.78, green: 0.75, blue: 0.71)

    private func paint(_ g: inout GraphicsContext, _ t: Double) {
        let b = line.body(t)
        glow(g, at: CGPoint(x: 0, y: 40), radius: 260, Self.light, line.flash(t))
        glow(g, at: CGPoint(x: 0, y: 80), radius: 260, GreetingColors.sun, line.warmth(t))
        if let k = line.rays(t) { rays(g, k, y: b.height * 0.4) }
        specks(g, line.burstDust(t))

        let shape = Self.outline(b)
        g.drawLayer { l in
            if b.height > line.notch.height + 3 { l.addFilter(.shadow(color: .black.opacity(0.45), radius: 12, y: 6)) }
            l.fill(shape, with: .color(.black))
        }
        let strain = line.strain(t)
        if strain > 0 { seams(g, strain, b) }
        specks(g, line.clingingDust(t))
        NotchFace.draw(g, line.face(t))
        if let k = line.huff(t) { huff(g, k, b) }
        hello(g, t)
    }

    // MARK: Pieces

    static func outline(_ b: WakeUpTimeline.Body) -> Path {
        guard b.bulge != 0 || b.left != 0 || b.right != 0 else {
            return NotchShape(topRadius: b.topRadius, bottomRadius: b.bottomRadius)
                .path(in: CGRect(x: b.x - b.half - b.topRadius, y: 0, width: 2 * (b.half + b.topRadius), height: b.height))
        }
        let l = b.x - b.half, r = b.x + b.half, h = b.height, q = b.bottomRadius, s = min(b.half * 0.44, 46), m = b.x + b.bulgeX
        var p = Path()
        p.move(to: CGPoint(x: l, y: 0))
        p.addQuadCurve(to: CGPoint(x: l, y: h - q), control: CGPoint(x: l - 2 * b.left, y: h * 0.55))
        p.addQuadCurve(to: CGPoint(x: l + q, y: h), control: CGPoint(x: l, y: h))
        p.addLine(to: CGPoint(x: max(l + q, m - 2 * s), y: h))
        p.addCurve(to: CGPoint(x: m, y: h + b.bulge), control1: CGPoint(x: m - s, y: h), control2: CGPoint(x: m - s * 0.7, y: h + b.bulge))
        p.addCurve(to: CGPoint(x: min(r - q, m + 2 * s), y: h), control1: CGPoint(x: m + s * 0.7, y: h + b.bulge), control2: CGPoint(x: m + s, y: h))
        p.addLine(to: CGPoint(x: r - q, y: h))
        p.addQuadCurve(to: CGPoint(x: r, y: h - q), control: CGPoint(x: r, y: h))
        p.addQuadCurve(to: CGPoint(x: r, y: 0), control: CGPoint(x: r + 2 * b.right, y: h * 0.55))
        p.closeSubpath()
        return p
    }

    private func glow(_ g: GraphicsContext, at c: CGPoint, radius: Double, _ color: Color, _ opacity: Double) {
        guard opacity > 0.005 else { return }
        g.fill(Path(ellipseIn: CGRect(x: c.x - radius, y: c.y - radius, width: 2 * radius, height: 2 * radius)),
               with: .radialGradient(Gradient(colors: [color.opacity(opacity), color.opacity(0)]), center: c, startRadius: 0, endRadius: radius))
    }

    private func rays(_ g: GraphicsContext, _ k: Double, y: Double) {
        var p = Path()
        for i in 0..<13 {
            let a = Double.pi * (Double(i) + 0.5) / 13, from = line.notch.width / 2 + 36 + 80 * Ease.out(k), to = from + 34 * (1 - k) + 4
            p.move(to: CGPoint(x: cos(a) * from, y: y + sin(a) * from * 0.62))
            p.addLine(to: CGPoint(x: cos(a) * to, y: y + sin(a) * to * 0.62))
        }
        g.stroke(p, with: .color(Self.light), style: StrokeStyle(lineWidth: 3.5 * (1 - k), lineCap: .round))
    }

    private func specks(_ g: GraphicsContext, _ all: [WakeUpTimeline.Speck]) {
        for s in all where s.opacity > 0 {
            g.fill(Path(ellipseIn: CGRect(x: s.at.x - s.radius, y: s.at.y - s.radius, width: 2 * s.radius, height: 2 * s.radius)),
                   with: .color(Self.dust.opacity(s.opacity)))
        }
    }

    /// Light leaking from the seams while it strains.
    private func seams(_ g: GraphicsContext, _ k: Double, _ b: WakeUpTimeline.Body) {
        var p = Path()
        for s in [-1.0, 1] {
            p.move(to: CGPoint(x: s * (b.half + 4) + b.x, y: 8))
            p.addLine(to: CGPoint(x: s * (b.half + 5 + 3 * k) + b.x, y: line.notch.height - 9))
        }
        g.stroke(p, with: .color(GreetingColors.sun.opacity(0.35 * k)), style: StrokeStyle(lineWidth: 8 * k, lineCap: .round))
        g.stroke(p, with: .color(Self.light.opacity(0.9 * k)), style: StrokeStyle(lineWidth: 2 + k, lineCap: .round))
    }

    private func huff(_ g: GraphicsContext, _ k: Double, _ b: WakeUpTimeline.Body) {
        for s in [-1.0, 1] {
            for (gap, r) in [(0.0, 5.0), (9, 3.6)] {
                let x = s * (b.half + 8 + Ease.out(k) * 24 + gap * k), size = r * (0.6 + k)
                g.fill(Path(ellipseIn: CGRect(x: x - size, y: b.height - 26 - 6 * k - size, width: 2 * size, height: 2 * size)),
                       with: .color(.white.opacity(0.6 * (1 - k))))
            }
        }
    }

    private func hello(_ g: GraphicsContext, _ t: Double) {
        let small = line.smallHello(t)
        if small < 1 {
            for (i, glyph) in Self.word.enumerated() {
                guard let l = line.letter(i, of: Self.word.count, x: glyph.x, t) else { continue }
                var c = g
                c.opacity = 1 - small
                c.translateBy(x: l.at.x, y: l.at.y)
                c.rotate(by: .radians(l.angle))
                c.scaleBy(x: l.scale, y: l.scale)
                c.stroke(glyph.path, with: .color(.black), style: StrokeStyle(lineWidth: 13, lineJoin: .round))
                c.fill(glyph.path, with: .color(GreetingColors.sun))
            }
        }
        if small > 0 {
            var c = g
            c.opacity = small
            c.draw(Text("Hello").font(.notch(11, .semibold)).foregroundStyle(.white),
                   at: CGPoint(x: line.notch.width / 2 + line.wing - WingsContainer.edgeInset, y: line.notch.height / 2), anchor: .trailing)
        }
    }

    /// "Hello!" as outlines, each letter centered on its own middle, `x` from the word's.
    static let word: [(path: Path, x: Double)] = {
        let system = NSFont.systemFont(ofSize: 54, weight: .heavy)
        let font = system.fontDescriptor.withDesign(.rounded).flatMap { NSFont(descriptor: $0, size: 54) } ?? system
        let letters: [(CGPath, CGFloat)] = "Hello!".utf16.compactMap { unit in
            var u = unit, glyph = CGGlyph()
            guard CTFontGetGlyphsForCharacters(font, &u, &glyph, 1) else { return nil }
            var flip = CGAffineTransform(scaleX: 1, y: -1)
            guard let path = CTFontCreatePathForGlyph(font, glyph, &flip) else { return nil }
            return (path, CGFloat(CTFontGetAdvancesForGlyphs(font, .horizontal, &glyph, nil, 1)) + 2)
        }
        var x = -letters.reduce(0) { $0 + $1.1 } / 2
        return letters.map { path, width in
            defer { x += width }
            return (Path(path).applying(CGAffineTransform(translationX: -width / 2, y: 0)), x + width / 2)
        }
    }()
}

/// The notch's own face: the greeting sun's eyes, in white, and a mouth only for shouting hello.
enum NotchFace {
    /// Room for the face beside the camera.
    static let wingWidth: CGFloat = 24

    static func draw(_ g: GraphicsContext, _ f: WakeUpTimeline.Face) {
        guard f.opacity > 0 else { return }
        var g = g
        g.opacity = f.opacity
        g.translateBy(x: f.at.x, y: f.at.y)
        g.scaleBy(x: f.scale, y: f.scale)
        g.translateBy(x: f.gaze.dx, y: f.gaze.dy)
        let ink = GraphicsContext.Shading.color(.white)
        for side in [-1.0, 1] {
            var e = g
            e.translateBy(x: side * 16, y: 0)
            var p = Path()
            if f.squeezed {
                p.move(to: CGPoint(x: side * 5.5, y: -6)); p.addLine(to: CGPoint(x: -side * 4.5, y: 0)); p.addLine(to: CGPoint(x: side * 5.5, y: 6))
                e.stroke(p, with: ink, style: StrokeStyle(lineWidth: 3.4, lineCap: .round, lineJoin: .round))
            } else if f.happy {
                // A blink on the way to a smile still closes the eye.
                p.move(to: CGPoint(x: -7, y: 4)); p.addQuadCurve(to: CGPoint(x: 7, y: 4), control: CGPoint(x: 0, y: -9))
                e.stroke(p, with: ink, style: StrokeStyle(lineWidth: 3.6, lineCap: .round))
            } else {
                let open = side < 0 ? f.left : f.right, h = max(3, 20 * open), w = 13 + max(0, open - 1) * 4
                if f.cross > 0.02, open > 0.25 {
                    // The lid comes down at a slant, lowest towards the middle.
                    let y = -h / 2 + h * 0.34 * f.cross, tilt = 7.5 * f.cross * -side
                    p.move(to: CGPoint(x: -20, y: y - tilt)); p.addLine(to: CGPoint(x: 20, y: y + tilt))
                    p.addLine(to: CGPoint(x: 20, y: 30)); p.addLine(to: CGPoint(x: -20, y: 30)); p.closeSubpath()
                    e.clip(to: p)
                }
                e.fill(Path(roundedRect: CGRect(x: -w / 2, y: -h / 2 + (1 - min(1, open)) * 3, width: w, height: h), cornerRadius: min(w, h) / 2), with: ink)
            }
        }
        if f.mouth > 0.02 {
            let w = 9 + 5 * f.mouth, h = 17 * f.mouth
            var m = Path()
            m.move(to: CGPoint(x: -w, y: 15)); m.addQuadCurve(to: CGPoint(x: w, y: 15), control: CGPoint(x: 0, y: 18))
            m.addCurve(to: CGPoint(x: -w, y: 15), control1: CGPoint(x: w, y: 15 + h * 1.25), control2: CGPoint(x: -w, y: 15 + h * 1.25))
            m.closeSubpath()
            g.fill(m, with: ink)
            var tongue = g
            tongue.clip(to: m)
            tongue.fill(Path(ellipseIn: CGRect(x: -w * 0.62, y: 15 + h * 0.63, width: w * 1.24, height: h * 0.84)),
                        with: .color(Color(red: 1, green: 0.49, blue: 0.42)))
        }
    }
}
