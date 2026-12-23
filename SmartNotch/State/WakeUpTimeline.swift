import CoreGraphics
import Foundation

/// The very first launch: the notch looks like any other until something knocks from inside. It
/// strains, bursts out in a cloud of dust, glares at the camera, sneezes itself clean, sees you and
/// shouts hello, then settles beside the camera for the introduction. Everything is a function of
/// time in points, x from the notch's middle and y down from the top of the screen, so
/// `WakeUpView` only paints.
struct WakeUpTimeline: Equatable {
    /// The notch at rest, which is where it all starts.
    var notch = CGSize(width: 208, height: 37)
    /// How wide each wing is when it's over (see `ArrivalHello.wingWidth`).
    var wing: CGFloat = 100
    /// The eyes' middle beside the camera, from the shape's left edge.
    var eyesInset: CGFloat = 26

    static let strainAt = 1.7, burstAt = 2.65, inhaleAt = 4.3, sneezeAt = 4.95, wowAt = 5.6, helloAt = 6.45
    /// It starts moving into its place beside the camera: the introduction takes over from here.
    static let settleAt = 8.4
    static let duration = 9.3

    // MARK: Shape

    struct Body: Equatable {
        var half: Double, height: Double
        var x = 0.0
        /// How far the bottom edge is pushed out, and where along it.
        var bulge = 0.0, bulgeX = 0.0
        /// How far each side is pushed out (negative: pulled in).
        var left = 0.0, right = 0.0
        var topRadius = 0.0, bottomRadius = 9.0
    }

    func free(_ t: Double) -> Bool { t >= Self.burstAt }
    func strain(_ t: Double) -> Double { free(t) ? 0 : Ease.ramp(t, Self.strainAt, 2.6) }
    private func inhale(_ t: Double) -> Double { t < Self.sneezeAt ? Ease.inOut(Ease.ramp(t, Self.inhaleAt, 4.92)) : 0 }
    func settle(_ t: Double) -> Double { Ease.spring(t - Self.settleAt, 0.55, 0.8) }

    func body(_ t: Double) -> Body {
        var b = Body(half: notch.width / 2, height: notch.height)
        let s = strain(t)
        if !free(t) {
            // Two knocks below, one each side, one more, then it leans on the edge.
            b.bulge = Self.kick(t, 0.45, 13, 0.24) + Self.kick(t, 0.7, 10, 0.22) + Self.kick(t, 1.42, 20, 0.26)
                + s * s * 46 + sin(t * 75) * 2 * s
            b.bulgeX = t < 0.45 ? 0 : t < 0.68 ? -46 : t < 1 ? 44 : 0
            b.left = Self.kick(t, 1.05, 9, 0.2) - s * 5
            b.right = Self.kick(t, 1.22, 9, 0.2) - s * 5
            b.x = s > 0 ? sin(t * 61) * 1.6 * s : 0
            return b
        }
        let hop = t > 7 && t < 8 ? abs(sin((t - 7) * .pi * 2)) : 0, i = inhale(t)
        b.height += Self.moves(t, from: 23, [(2.65, 81, 0.42, 0.38), (3.4, 63, 0.4, 0.7), (4.95, 47, 0.13, 0.75),
                                             (5.1, 75, 0.45, 0.42), (6.2, 55, 0.25, 0.8), (6.45, 99, 0.36, 0.42)]) + i * 20 + hop * 14
        b.half += Self.moves(t, from: -8, [(2.65, 54, 0.42, 0.38), (3.4, 30, 0.4, 0.7), (4.95, 52, 0.13, 0.6),
                                           (5.1, 36, 0.45, 0.5), (6.2, 48, 0.25, 0.8), (6.45, 42, 0.36, 0.42)]) + i * 10 - hop * 5
        b.x = Self.shiver(t, 3, 7, 0.4) + sin(t * 50) * 1.6 * i
        let k = settle(t)
        b.half = Ease.mix(b.half, notch.width / 2 + wing, k)
        b.height = max(notch.height, Ease.mix(b.height, notch.height, k))
        let grown = Ease.clamp((b.height - notch.height) / 60)
        b.topRadius = 12 * grown
        b.bottomRadius = Ease.mix(9, 26, Ease.clamp((b.height - notch.height) / 80))
        return b
    }

    // MARK: Face

    struct Face: Equatable {
        /// 0 closed – 1.25 wide open.
        var left: Double, right: Double
        /// Annoyed: slanted lids, 0–1.
        var cross = 0.0
        /// Where it's looking.
        var gaze = CGVector.zero
        /// Eyes curved into a smile, or screwed shut.
        var happy = false, squeezed = false
        /// 0 none – 1.25 shouting.
        var mouth = 0.0
        var opacity = 1.0
        var at = CGPoint.zero
        var scale = 1.2

        /// How it looks beside the camera.
        static let beside = Face(left: 1, right: 1, happy: true, scale: 0.52)
    }

    func face(_ t: Double) -> Face {
        guard free(t) else { return Face(left: 0, right: 0, opacity: 0) }
        let b = body(t)
        let blink = [3.95, 5.3, 5.5, 6.12].map { min(1, abs(t - $0) / 0.09) }.min()!
        let open = t > 5.1 ? 1.25 : Ease.mix(0.8, 0.3, inhale(t))
        var f = Face(left: max(0, open * Ease.spring(t - 3.15, 0.25, 0.7) * blink),
                     right: max(0, open * Ease.spring(t - 3.3, 0.25, 0.7) * blink))
        f.squeezed = t < 3.15 || t > 4.78 && t < 5.16
        f.happy = t > Self.helloAt
        f.cross = t < Self.inhaleAt ? Ease.ramp(t, 3.3, 3.45) : 0
        f.gaze = CGVector(dx: Self.moves(t, from: 0, [(5.62, -9, 0.24, 0.9), (5.88, 9, 0.24, 0.9), (6.12, 0, 0.2, 0.9)]),
                          dy: Self.moves(t, from: 0, [(3.4, -7, 0.25, 0.9), (4.95, 0, 0.12, 0.9)]))
        if t > Self.helloAt {
            f.mouth = Ease.clamp(Ease.spring(t - Self.helloAt, 0.24, 0.5), 0, 1.25) * (1 - 0.62 * Ease.ramp(t, 7, 7.2))
                * (1 - Ease.ramp(t, Self.settleAt - 0.15, Self.settleAt))
        }
        let up = Ease.mix(34, 56, t > Self.helloAt ? Ease.spring(t - Self.helloAt, 0.3, 0.7) : 0)
        let k = settle(t)
        f.at = CGPoint(x: Ease.mix(b.x, eyesInset - notch.width / 2 - wing, k),
                       y: Ease.mix(b.height - up * (1 - k), notch.height / 2, k))
        f.scale = Ease.mix(1.2, Face.beside.scale, k)
        // The camera can't show pixels: no face until there's room below it, or beside it.
        if t < 3 { f.opacity = Ease.ramp(b.height - notch.height, 44, 56) }
        return f
    }

    // MARK: Light and dust

    /// The flash as it breaks out, and the warmth of the hello.
    func flash(_ t: Double) -> Double { free(t) ? 0.75 * exp(-(t - Self.burstAt) * 2.4) : 0 }
    func warmth(_ t: Double) -> Double { 0.42 * Ease.ramp(t, Self.helloAt, Self.helloAt + 0.25) * (1 - Ease.ramp(t, Self.settleAt, Self.settleAt + 0.4)) }
    /// 0–1 as the rays fly out; nil when there are none.
    func rays(_ t: Double) -> Double? {
        [Self.burstAt, Self.helloAt].lazy.map { (t - $0) / 0.55 }.first { $0 > 0 && $0 < 1 }
    }
    /// An annoyed huff from both sides, 0–1.
    func huff(_ t: Double) -> Double? { t > 3.7 && t < 4.3 ? (t - 3.7) / 0.6 : nil }

    struct Speck: Equatable { var at: CGPoint, radius: Double, opacity: Double }

    /// Dust billowing out from behind the notch as it expands. None before: nothing gives it away.
    func burstDust(_ t: Double) -> [Speck] {
        let k = t - Self.burstAt
        guard k > 0, k < 1.7 else { return [] }
        return (0..<90).map { i in
            let a = Double.pi * (0.02 + 0.96 * Self.noise(i + 200)), d = (90 + 330 * Self.noise(i + 300)) * (1 - exp(-k * 3.2)) / 1.5
            return Speck(at: CGPoint(x: cos(a) * (notch.width / 2 + d), y: 26 + sin(a) * (34 + d * 0.8) + 34 * k * k),
                         radius: (3 + 8 * Self.noise(i + 400)) * (0.7 + k * 0.9),
                         opacity: (0.35 + 0.45 * Self.noise(i + 500)) * (1 - k / 1.7))
        }
    }

    /// Dust on the notch's edge: some shakes loose as it gets its bearings, the sneeze clears the rest
    /// and blows out a last puff of its own.
    func clingingDust(_ t: Double) -> [Speck] {
        guard free(t), t < Self.sneezeAt + 1.1 else { return [] }
        let b = body(t)
        var out: [Speck] = (0..<46).compactMap { i in
            let u = Self.noise(i), side = Self.noise(i + 44), loose = Self.noise(i + 20) < 0.35
            let k = t - (loose ? 2.95 + 0.5 * Self.noise(i + 88) : Self.sneezeAt), g = 2 + 3 * Self.noise(i + 70)
            guard k < 1.1 else { return nil }
            if k <= 0 {
                return Speck(at: CGPoint(x: Ease.mix(-b.half + 24, b.half - 24, u) + b.x, y: b.height - 1 + Self.noise(i + 5) * 2),
                             radius: g, opacity: 0.9 * Ease.ramp(t, 2.66, 2.78))
            }
            let x = Ease.mix(-120, 120, u), fade = 0.9 * (1 - k / 1.1)
            return loose ? Speck(at: CGPoint(x: x + (side - 0.5) * 40 * k, y: b.height + 2 + 150 * k * k), radius: g, opacity: fade)
                         : Speck(at: CGPoint(x: x * (1 + 1.1 * k), y: notch.height + 55 + (side - 0.2) * 70 * k + 130 * k * k), radius: g, opacity: fade)
        }
        let k = t - Self.sneezeAt
        if k > 0 {
            out += (0..<34).map { i in
                let a = Double.pi * (0.12 + 0.76 * Self.noise(i + 100)), d = (120 + 230 * Self.noise(i + 140)) * (1 - exp(-k * 3.4)) / 1.6
                return Speck(at: CGPoint(x: cos(a) * d * 1.5, y: notch.height + 29 + sin(a) * d),
                             radius: (3 + 7 * Self.noise(i + 8)) * (0.5 + k), opacity: 0.75 * (1 - k / 1.1))
            }
        }
        return out
    }

    // MARK: Hello!

    struct Letter: Equatable { var at: CGPoint, scale: Double, angle: Double }

    /// The nth of `count` letters tumbles out of the mouth to `x` (from the word's middle), then the
    /// word flies up to become the small Hello beside the camera. Nil while it's still inside.
    func letter(_ i: Int, of count: Int, x: Double, _ t: Double) -> Letter? {
        let z = Ease.spring(t - Self.helloAt - 0.03 - Double(i) * 0.055, 0.42, 0.45)
        guard z > 0.01 else { return nil }
        let fly = Ease.inOut(Ease.ramp(t, Self.settleAt, Self.settleAt + 0.42)), b = body(min(t, Self.settleAt))
        let bob = t > 7 && t < Self.settleAt ? sin((t - 7) * .pi * 4 - Double(i) * 0.7) * 4 * (1 - Ease.ramp(t, 7.8, 8.2)) : 0
        let out = Ease.mix(b.height - 30, b.height + 58, min(z, 1.15))
        let home = notch.width / 2 + wing - 33
        return Letter(at: CGPoint(x: Ease.mix(x, home + x * 0.2, fly), y: Ease.mix(out, notch.height / 2 + 4, fly) + bob),
                      scale: z * Ease.mix(1, 0.2, fly), angle: (Double(i) - Double(count - 1) / 2) * 0.045 * z * (1 - fly))
    }
    /// The big letters give way to the small word at the end of their flight.
    func smallHello(_ t: Double) -> Double { Ease.ramp(t, Self.settleAt + 0.3, Self.settleAt + 0.45) }

    // MARK: Reduce Motion

    /// Without the show: the eyes fade in beside the camera, blink, and smile.
    static func quietFace(_ t: Double) -> Face {
        var f = Face.beside
        f.opacity = Ease.ramp(t, 0.2, 0.7)
        f.happy = t > 1.6
        f.left = min(1, abs(t - 1.3) / 0.1); f.right = f.left
        return f
    }

    // MARK: Helpers

    /// Springs from value to value: each move is (when, to, response, damping).
    static func moves(_ t: Double, from start: Double, _ steps: [(Double, Double, Double, Double)]) -> Double {
        var x = start, last = start
        for (at, to, response, damping) in steps {
            x += (to - last) * Ease.spring(t - at, response, damping)
            last = to
        }
        return x
    }
    /// One push out and back.
    static func kick(_ t: Double, _ at: Double, _ size: Double, _ length: Double) -> Double {
        t > at && t < at + length ? size * sin(.pi * (t - at) / length) : 0
    }
    private static func shiver(_ t: Double, _ at: Double, _ size: Double, _ length: Double) -> Double {
        let k = (t - at) / length
        return k > 0 && k < 1 ? size * sin(.pi * 6 * k) * (1 - k) : 0
    }
    /// The same scatter every time, 0–1.
    static func noise(_ i: Int) -> Double {
        let x = sin(Double(i) * 127.1 + 11.7) * 43758.5453
        return x - x.rounded(.down)
    }
}
