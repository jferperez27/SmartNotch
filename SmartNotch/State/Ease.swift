import Foundation

/// Easing and mixing as plain functions, so what's drawn at a given moment can be tested without
/// drawing anything.
enum Ease {
    static func clamp(_ x: Double, _ lo: Double = 0, _ hi: Double = 1) -> Double { min(hi, max(lo, x)) }
    static func mix(_ a: Double, _ b: Double, _ k: Double) -> Double { a + (b - a) * k }
    /// 0 before `a`, 1 after `b`, linear between.
    static func ramp(_ t: Double, _ a: Double, _ b: Double) -> Double { clamp((t - a) / (b - a)) }
    static func inOut(_ k: Double) -> Double { k < 0.5 ? 4 * k * k * k : 1 - pow(-2 * k + 2, 3) / 2 }
    static func out(_ k: Double) -> Double { 1 - pow(1 - k, 3) }
    /// When `inOut` reaches `v`.
    static func inOutInverse(_ v: Double) -> Double { v < 0.5 ? cbrt(v / 4) : 1 - cbrt(2 * (1 - v)) / 2 }
    /// Step response of a SwiftUI spring (`damping` below 1): 0 at rest, overshoots, settles at 1.
    static func spring(_ t: Double, _ response: Double = 0.4, _ damping: Double = 0.8) -> Double {
        guard t > 0 else { return 0 }
        let w = 2 * Double.pi / response, d = w * (1 - damping * damping).squareRoot()
        return 1 - exp(-damping * w * t) * (cos(d * t) + damping * w / d * sin(d * t))
    }
}
