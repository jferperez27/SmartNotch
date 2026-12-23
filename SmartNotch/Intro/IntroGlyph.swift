import SwiftUI

/// The gesture, acted out in miniature beside the words. Each moving part is drawn once and moved by
/// Core Animation; with Reduce Motion they hold the pose that says the most.
struct IntroGlyph: View {
    enum Kind { case hello, name, point, page, lock, hold, add, done }
    let kind: Kind
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    static let size = CGSize(width: 62, height: 50)
    private static let period = 2.6

    var body: some View {
        ZStack(alignment: .topLeading) { drawing }
            .frame(width: Self.size.width, height: Self.size.height, alignment: .topLeading)
            .background(.white.opacity(0.08))
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .accessibilityHidden(true)
    }

    @ViewBuilder private var drawing: some View {
        switch kind {
        case .hello:
            draw { p in
                p.fill(Self.hanging(x: 8, width: 46, height: 35, radius: 11), with: .color(.black))
                var face = WakeUpTimeline.Face.beside
                face.at = CGPoint(x: 31, y: 21)
                face.scale = 0.66
                NotchFace.draw(p, face)
            }
        case .name:
            draw { p in
                p.stroke(Path(roundedRect: CGRect(x: 9, y: 15, width: 44, height: 20), cornerRadius: 7), with: .color(.white.opacity(0.45)), lineWidth: 1.5)
                var line = Path(); line.move(to: CGPoint(x: 16, y: 25)); line.addLine(to: CGPoint(x: 31, y: 25))
                p.stroke(line, with: .color(.white), style: StrokeStyle(lineWidth: 3.5, lineCap: .round))
            }
            moving([.init(), .init(), .init(opacity: 0), .init(opacity: 0)], [0, 0.5, 0.5, 1], rest: .init(), duration: 1.1) { p in
                p.fill(Path(CGRect(x: 37, y: 19.5, width: 2, height: 11)), with: .color(GreetingColors.sun))
            }
        case .point:
            draw { p in p.fill(Self.hanging(x: 20, width: 22, height: 9, radius: 3), with: .color(.white)) }
            moving([.init(opacity: 0), .init(opacity: 0), .init(), .init(), .init(opacity: 0)], [0, 0.4, 0.5, 0.9, 1], rest: .init()) { p in
                p.fill(Self.hanging(x: 8, width: 46, height: 19, radius: 5), with: .color(.white))
            }
            cursor(CGPoint(x: 31, y: 11), from: CGSize(width: 14, height: 22))
        case .page:
            draw { p in
                p.fill(Path(roundedRect: CGRect(x: 6, y: 19, width: 50, height: 13), cornerRadius: 6.5), with: .color(.black))
                for x in [15.0, 31, 47] { p.fill(Path(ellipseIn: CGRect(x: x - 2.5, y: 23, width: 5, height: 5)), with: .color(.white.opacity(0.5))) }
            }
            moving([.init(x: -16), .init(x: -16), .init(), .init(), .init(x: -16)], [0, 0.35, 0.5, 0.9, 1], rest: .init()) { p in
                p.fill(Path(roundedRect: CGRect(x: 24, y: 21, width: 14, height: 9), cornerRadius: 4.5), with: .color(.white))
            }
            cursor(CGPoint(x: 31, y: 27), from: CGSize(width: 13, height: 9))
        case .lock:
            moving([.init(y: -4), .init(y: -4), .init(), .init(), .init(y: -4)], [0, 0.35, 0.45, 0.9, 1], rest: .init()) { p in
                var s = Path(); s.move(to: CGPoint(x: 25, y: 24)); s.addLine(to: CGPoint(x: 25, y: 17))
                s.addArc(center: CGPoint(x: 31, y: 17), radius: 6, startAngle: .degrees(180), endAngle: .degrees(0), clockwise: false)
                s.addLine(to: CGPoint(x: 37, y: 24))
                p.stroke(s, with: .color(.white), lineWidth: 3)
            }
            draw { p in p.fill(Path(roundedRect: CGRect(x: 21, y: 22, width: 20, height: 16), cornerRadius: 4), with: .color(.white)) }
        case .hold:
            moving([.init(), .init(), .init(degrees: -4), .init(degrees: 4), .init(degrees: -4), .init(degrees: 4), .init()],
                   [0, 0.45, 0.55, 0.65, 0.75, 0.85, 1], rest: .init(degrees: -4)) { p in
                p.fill(Path(roundedRect: CGRect(x: 19, y: 11, width: 24, height: 28), cornerRadius: 6), with: .color(GreetingColors.event))
            }
            moving([.init(scale: 0.3), .init(scale: 1, opacity: 0), .init(scale: 1, opacity: 0)], [0, 0.45, 1], rest: .init(scale: 0.6)) { p in
                p.stroke(Path(ellipseIn: CGRect(x: 20, y: 14, width: 22, height: 22)), with: .color(.white), lineWidth: 2.5)
            }
            draw { p in Self.drawCursor(&p, at: CGPoint(x: 31, y: 25)) }
        case .add:
            draw { p in
                p.fill(Path(roundedRect: CGRect(x: 8, y: 17, width: 13, height: 18), cornerRadius: 4), with: .color(.white))
                p.fill(Path(roundedRect: CGRect(x: 25, y: 17, width: 13, height: 18), cornerRadius: 4), with: .color(.white))
                p.stroke(Path(roundedRect: CGRect(x: 42.5, y: 17.5, width: 12, height: 17), cornerRadius: 4), with: .color(.white),
                         style: StrokeStyle(lineWidth: 1, dash: [3, 2.5]))
                var plus = Path(); plus.move(to: CGPoint(x: 48.5, y: 23)); plus.addLine(to: CGPoint(x: 48.5, y: 29))
                plus.move(to: CGPoint(x: 45.5, y: 26)); plus.addLine(to: CGPoint(x: 51.5, y: 26))
                p.stroke(plus, with: .color(.white), style: StrokeStyle(lineWidth: 1.7, lineCap: .round))
            }
        case .done:
            draw { p in
                var tick = Path(); tick.move(to: CGPoint(x: 22, y: 26)); tick.addLine(to: CGPoint(x: 29, y: 33)); tick.addLine(to: CGPoint(x: 41, y: 18))
                p.stroke(tick, with: .color(StatTone.good), style: StrokeStyle(lineWidth: 4.5, lineCap: .round, lineJoin: .round))
            }
        }
    }

    private func draw(_ paint: @escaping (inout GraphicsContext) -> Void) -> some View {
        Canvas { context, _ in paint(&context) }.frame(width: Self.size.width, height: Self.size.height)
    }

    /// One part of the drawing, moved as a layer.
    @ViewBuilder private func moving(_ steps: [LoopMotion.Step], _ times: [Double], rest: LoopMotion.Step, duration: Double = period,
                                     _ paint: @escaping (inout GraphicsContext) -> Void) -> some View {
        if reduceMotion {
            draw(paint).scaleEffect(rest.scale).rotationEffect(.degrees(rest.degrees)).offset(x: rest.x, y: rest.y).opacity(rest.opacity)
        } else {
            LoopingView(motion: LoopMotion(steps: steps, keyTimes: times, duration: duration)) { draw(paint) }
                .frame(width: Self.size.width, height: Self.size.height)
        }
    }

    /// Comes in from `from` (relative to where it lands), rests there, and leaves.
    private func cursor(_ at: CGPoint, from d: CGSize) -> some View {
        let away = LoopMotion.Step(x: d.width, y: d.height)
        return moving([away, .init(), .init(), away], [0, 0.35, 0.9, 1], rest: .init()) { Self.drawCursor(&$0, at: at) }
    }

    private static func drawCursor(_ p: inout GraphicsContext, at o: CGPoint) {
        var c = Path()
        c.addLines([(0, 0), (0, 13), (3.5, 10), (5.8, 15), (8.1, 14), (5.8, 9), (10.4, 9)].map { CGPoint(x: o.x + $0.0, y: o.y + $0.1) })
        c.closeSubpath()
        p.fill(c, with: .color(.white))
        p.stroke(c, with: .color(.black), lineWidth: 0.8)
    }

    /// A notch: flush with the top, rounded below.
    private static func hanging(x: CGFloat, width: CGFloat, height: CGFloat, radius: CGFloat) -> Path {
        UnevenRoundedRectangle(bottomLeadingRadius: radius, bottomTrailingRadius: radius)
            .path(in: CGRect(x: x, y: 0, width: width, height: height))
    }
}

extension IntroGlyph.Kind {
    init(_ step: IntroStep) {
        switch step {
        case .hello: self = .hello
        case .name: self = .name
        case .open: self = .point
        case .page: self = .page
        case .lock: self = .lock
        case .arrange: self = .hold
        case .add: self = .add
        case .done: self = .done
        }
    }
}
