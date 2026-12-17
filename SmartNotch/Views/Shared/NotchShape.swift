import SwiftUI

/// The notch silhouette. The top edge spans the full rect and runs flush with the screen
/// edge; the body below is inset by `topRadius` on each side, joined by concave (inverted)
/// quarter-circles so the shape flares into the bezel. Bottom corners are convex.
struct NotchShape: Shape {
    var topRadius: CGFloat
    var bottomRadius: CGFloat

    var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { AnimatablePair(topRadius, bottomRadius) }
        set { topRadius = newValue.first; bottomRadius = newValue.second }
    }

    func path(in rect: CGRect) -> Path {
        let t = max(0, min(topRadius, rect.width / 2, rect.height / 2))
        let bodyWidth = rect.width - 2 * t
        let b = max(0, min(bottomRadius, bodyWidth / 2, rect.height - t))
        let l = rect.minX + t, r = rect.maxX - t

        var p = Path()
        p.move(to: CGPoint(x: rect.minX, y: rect.minY))
        p.addArc(tangent1End: CGPoint(x: l, y: rect.minY), tangent2End: CGPoint(x: l, y: rect.minY + t), radius: t)
        p.addLine(to: CGPoint(x: l, y: rect.maxY - b))
        p.addArc(tangent1End: CGPoint(x: l, y: rect.maxY), tangent2End: CGPoint(x: l + b, y: rect.maxY), radius: b)
        p.addLine(to: CGPoint(x: r - b, y: rect.maxY))
        p.addArc(tangent1End: CGPoint(x: r, y: rect.maxY), tangent2End: CGPoint(x: r, y: rect.maxY - b), radius: b)
        p.addLine(to: CGPoint(x: r, y: rect.minY + t))
        p.addArc(tangent1End: CGPoint(x: r, y: rect.minY), tangent2End: CGPoint(x: rect.maxX, y: rect.minY), radius: t)
        p.closeSubpath()
        return p
    }
}

/// Blur + scale + fade used for every content reveal.
struct BlurScaleModifier: ViewModifier {
    var amount: CGFloat // 0 = fully shown, 1 = fully hidden
    func body(content: Content) -> some View {
        content
            .opacity(1 - amount)
            .blur(radius: 6 * amount)
            .scaleEffect(1 - 0.04 * amount, anchor: .top)
    }
}

extension AnyTransition {
    static var notchReveal: AnyTransition {
        .modifier(active: BlurScaleModifier(amount: 1), identity: BlurScaleModifier(amount: 0))
    }
}
