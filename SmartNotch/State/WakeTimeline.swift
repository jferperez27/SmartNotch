import CoreGraphics
import Foundation

/// The expanded greeting: the sun (or moon) rises asleep, opens one eye and then the other,
/// smiles, then shrinks into its place on the day's arc while the day appears around it. Coming
/// back during the day it pops up happy, then travels through the time that was missed.
struct WakeTimeline: Equatable {
    var welcomeBack: Bool
    var night: Bool

    /// Everything has settled; nothing animates after this.
    var duration: Double { welcomeBack ? 4.8 : 4.6 }
    /// Stayed at least this long: the greeting has been seen, and won't play again.
    static let seenAfter: Double = 3.2

    /// When the disc leaves the horizon for its place on the arc.
    var settleAt: Double { welcomeBack ? 1.45 : 2.55 }
    /// Welcome back: when it starts moving through the time away, and how long that takes.
    var travelAt: Double { settleAt + 0.65 }
    static let travelTime: Double = 1.5

    func rise(_ t: Double) -> Double { Ease.spring(t - 0.15, 0.8, 0.78) }
    func settle(_ t: Double) -> Double { Ease.spring(t - settleAt, 0.8, 0.86) }
    func sky(_ t: Double) -> Double { Ease.ramp(t, 0.05, 0.75) }
    func title(_ t: Double) -> Double { Ease.clamp(Ease.spring(t - (welcomeBack ? 0.75 : 1.25), 0.55, 0.82)) }
    func details(_ t: Double) -> Double { Ease.clamp(Ease.spring(t - settleAt - 0.35, 0.55, 0.82)) }
    /// Share of the time away the sun has crossed.
    func travel(_ t: Double) -> Double {
        welcomeBack ? Ease.inOut(Ease.ramp(t, travelAt, travelAt + Self.travelTime)) : 1
    }
    /// A happy double hop on coming back (points, upwards negative).
    func hop(_ t: Double) -> Double {
        welcomeBack ? -9 * abs(sin(2 * .pi * Ease.ramp(t, 0.65, 1.25))) : 0
    }
    /// The nth upcoming event springs in.
    func event(_ i: Int, _ t: Double) -> Double {
        Ease.spring(t - (welcomeBack ? travelAt + 1.6 : settleAt + 0.45) - Double(i) * 0.1, 0.45, 0.65)
    }
    /// Something missed springs in as the sun passes it (`share`: where in the time away, 0–1).
    func moment(at share: Double, _ t: Double) -> Double {
        Ease.spring(t - travelAt - Self.travelTime * Ease.inOutInverse(Ease.clamp(share)), 0.42, 0.55)
    }
    func star(_ i: Int, _ t: Double) -> Double {
        let at = 0.45 + Double(i) * 0.05
        return night ? 0.75 * Ease.ramp(t, at, at + 0.3) * (1 - 0.75 * Ease.clamp(settle(t))) : 0
    }

    struct Face: Equatable {
        /// 0 closed – 1 wide open.
        var left: Double, right: Double
        /// Sideways glance, in the face's own points.
        var glance: Double
        /// Eyes curved into a smile.
        var happy: Bool
        /// Fades as the disc shrinks onto the arc.
        var opacity: Double
    }

    func face(_ t: Double) -> Face {
        func blink(_ at: Double) -> Double { min(1, abs(t - at) / 0.09) }
        var l: Double, r: Double, glance = 0.0
        if welcomeBack {
            l = Ease.spring(t - 0.4, 0.28, 0.55); r = l
        } else if night {
            // Evening: never more than half awake, with one slow blink.
            l = 0.62 * Ease.out(Ease.ramp(t, 0.75, 1.15)) * blink(1.5); r = l
        } else {
            let wide = 0.5 * Ease.inOut(Ease.ramp(t, 1.27, 1.41))
            l = (0.5 * Ease.inOut(Ease.ramp(t, 0.75, 0.97)) + wide) * blink(2.2)
            r = (0.5 * Ease.inOut(Ease.ramp(t, 1.05, 1.25)) + wide) * blink(2.2)
        }
        if !welcomeBack {
            func look(_ from: Double, _ to: Double) -> Double { Ease.spring(t - from, 0.25, 0.9) - Ease.spring(t - to, 0.25, 0.9) }
            glance = -6 * look(1.5, 1.75) + 6 * look(1.75, 2.05)
        }
        return Face(left: max(0, l), right: max(0, r), glance: glance, happy: t >= (welcomeBack ? 0.66 : 2.34),
                    opacity: 1 - Ease.ramp(t, settleAt + 0.05, settleAt + 0.3))
    }
}

/// The quiet hello in the wings: an emblem rolls out from behind the camera, the greeting slides
/// out the other side, then swaps for the one fact worth knowing.
enum HelloTimeline {
    /// How long it stays before tucking away.
    static let duration: Double = 5
    /// Nothing moves after this.
    static let settled: Double = 3.4
    static func roll(_ t: Double) -> Double { Ease.spring(t - 0.1, 0.7, 0.72) }
    static func greeting(_ t: Double) -> Double { Ease.spring(t - 0.45, 0.55, 0.85) }
    static func swap(_ t: Double) -> Double { Ease.spring(t - 2.5, 0.42, 0.85) }
    static func ring(_ t: Double) -> Double { Ease.inOut(Ease.ramp(t, 0.6, 1.8)) }
    static func dot(_ i: Int, _ t: Double) -> Double { Ease.spring(t - 2.6 - Double(i) * 0.1, 0.42, 0.55) }
    static func hint(_ t: Double) -> Double { Ease.ramp(t, 2.9, 3.2) }
}
