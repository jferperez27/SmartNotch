import AppKit
import SwiftUI

/// One cycle of a looping motion, played by Core Animation.
///
/// A `TimelineView(.animation)` makes SwiftUI lay out and render the *whole* notch again for every
/// frame, which cost 4–8% of a core whenever a title scrolled or a ring span. Here the content is
/// drawn once into its own layer and the window server moves that layer: the app does no work per
/// frame. Use this for anything that repeats for as long as it's on screen.
struct LoopMotion: Equatable {
    /// Where the content is at one moment of the cycle. Scale and rotation are about its center.
    struct Step: Equatable {
        var x: CGFloat = 0
        var y: CGFloat = 0
        var scale: CGFloat = 1
        var degrees: CGFloat = 0
        var opacity: CGFloat = 1
    }

    /// Joined by straight lines, evenly spaced unless `keyTimes` (0…1) says otherwise.
    var steps: [Step]
    var keyTimes: [Double]? = nil
    var duration: Double
    /// Media time at which the first cycle began. The default is shared, so a loop that is rebuilt
    /// (a resize, a new window) carries on where it was.
    var start: CFTimeInterval = Self.epoch

    static let epoch: CFTimeInterval = CACurrentMediaTime()
    static let framesPerSecond: Float = 30

    /// Samples `step` (given 0…1 through the cycle) finely enough for straight lines to look smooth.
    static func sampled(duration: Double, step: (Double) -> Step) -> LoopMotion {
        let n = max(8, Int((duration * 24).rounded(.up)))
        return LoopMotion(steps: (0...n).map { step(Double($0) / Double(n)) }, duration: duration)
    }

    /// A full clockwise turn. In small steps, because 0° and 360° are the same transform: going
    /// straight from one to the other doesn't move at all.
    static func turn(duration: Double) -> LoopMotion {
        sampled(duration: duration) { Step(degrees: 360 * CGFloat($0)) }
    }

    static func animation(_ keyPath: String, values: [Any], keyTimes: [Double]? = nil,
                          duration: Double, start: CFTimeInterval = epoch) -> CAKeyframeAnimation {
        let a = CAKeyframeAnimation(keyPath: keyPath)
        a.values = values
        a.keyTimes = keyTimes.map { $0.map { NSNumber(value: $0) } }
        a.calculationMode = .linear
        a.duration = duration
        a.beginTime = start
        a.repeatCount = .infinity
        a.isRemovedOnCompletion = false
        // These are small, slow movements: no need for the display's full 120 Hz.
        a.preferredFrameRateRange = CAFrameRateRange(minimum: 15, maximum: framesPerSecond, preferred: framesPerSecond)
        return a
    }

    /// The layer transform for `step`, about the layer's center whatever its anchor point is.
    static func transform(_ s: Step, size: CGSize, anchor: CGPoint) -> CATransform3D {
        let cx = (0.5 - anchor.x) * size.width, cy = (0.5 - anchor.y) * size.height
        var t = CATransform3DMakeTranslation(-cx, -cy, 0)
        t = CATransform3DConcat(t, CATransform3DMakeScale(s.scale, s.scale, 1))
        t = CATransform3DConcat(t, CATransform3DMakeRotation(s.degrees * .pi / 180, 0, 0, 1))
        return CATransform3DConcat(t, CATransform3DMakeTranslation(cx + s.x, cy + s.y, 0))
    }
}

/// Shows `content`, drawn once, moving through `motion` forever.
struct LoopingView<Content: View>: NSViewRepresentable {
    let motion: LoopMotion
    /// Width to lay the content out at, when it's wider than the space it moves in.
    var contentWidth: CGFloat? = nil
    /// Holds the motion where it is, and carries on from there.
    var paused = false
    @ViewBuilder let content: Content

    func makeNSView(context: Context) -> LoopingHostView<Content> { LoopingHostView(content: content) }

    func updateNSView(_ view: LoopingHostView<Content>, context: Context) {
        view.host.rootView = content
        view.contentWidth = contentWidth
        view.motion = motion
        view.paused = paused
    }
}

/// A view whose layers are arranged by `rebuild()`: when its size changes, when it enters a window
/// (Core Animation drops animations from layers that leave one), or on `setNeedsRebuild()`.
class LayerMotionView: NSView {
    private var builtSize: CGSize?

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.masksToBounds = false
    }
    required init?(coder: NSCoder) { fatalError("not used") }

    override var isFlipped: Bool { true }
    /// Purely decorative: clicks belong to whatever is around it.
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func rebuild() {}

    func setNeedsRebuild() { builtSize = nil; needsLayout = true }

    override func layout() {
        super.layout()
        guard builtSize != bounds.size, bounds.width > 0, bounds.height > 0 else { return }
        builtSize = bounds.size
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        rebuild()
        CATransaction.commit()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window != nil { setNeedsRebuild() }
    }
}

final class LoopingHostView<Content: View>: LayerMotionView {
    let host: NSHostingView<Content>
    var motion: LoopMotion? { didSet { if motion != oldValue { setNeedsRebuild() } } }
    var paused = false {
        didSet {
            guard paused != oldValue, let layer = host.layer else { return }
            if paused {
                let now = layer.convertTime(CACurrentMediaTime(), from: nil)
                layer.speed = 0
                layer.timeOffset = now
            } else {
                let stopped = layer.timeOffset
                layer.speed = 1; layer.timeOffset = 0; layer.beginTime = 0
                layer.beginTime = layer.convertTime(CACurrentMediaTime(), from: nil) - stopped
            }
        }
    }
    var contentWidth: CGFloat? { didSet { if contentWidth != oldValue { setNeedsRebuild() } } }

    init(content: Content) {
        host = NSHostingView(rootView: content)
        super.init(frame: .zero)
        host.sizingOptions = []
        host.safeAreaRegions = []   // the notch's own safe area must not push the content down
        host.wantsLayer = true
        addSubview(host)
    }
    required init?(coder: NSCoder) { fatalError("not used") }

    override func rebuild() {
        host.frame = CGRect(x: 0, y: 0, width: contentWidth ?? bounds.width, height: bounds.height)
        guard let layer = host.layer, let motion else { return }
        layer.removeAnimation(forKey: "loop.transform")
        layer.removeAnimation(forKey: "loop.opacity")
        let still = LoopMotion.Step()
        if motion.steps.contains(where: { $0.x != 0 || $0.y != 0 || $0.scale != 1 || $0.degrees != 0 }) {
            let values = motion.steps.map {
                NSValue(caTransform3D: LoopMotion.transform($0, size: host.frame.size, anchor: layer.anchorPoint))
            }
            layer.add(LoopMotion.animation("transform", values: values, keyTimes: motion.keyTimes,
                                           duration: motion.duration, start: motion.start), forKey: "loop.transform")
        }
        if motion.steps.contains(where: { $0.opacity != still.opacity }) {
            layer.add(LoopMotion.animation("opacity", values: motion.steps.map { NSNumber(value: Double($0.opacity)) },
                                           keyTimes: motion.keyTimes, duration: motion.duration, start: motion.start), forKey: "loop.opacity")
        }
    }
}

/// `content` showing only through a soft band of light that sweeps across it.
struct SweepingView<Content: View>: NSViewRepresentable {
    @ViewBuilder let content: Content
    func makeNSView(context: Context) -> SweepingHostView<Content> { SweepingHostView(content: content) }
    func updateNSView(_ view: SweepingHostView<Content>, context: Context) { view.host.rootView = content }
}

final class SweepingHostView<Content: View>: LayerMotionView {
    let host: NSHostingView<Content>
    private let band = CAGradientLayer()

    init(content: Content) {
        host = NSHostingView(rootView: content)
        super.init(frame: .zero)
        host.sizingOptions = []
        host.safeAreaRegions = []
        host.wantsLayer = true
        addSubview(host)
        band.colors = [CGColor.clear, CGColor.white, CGColor.clear]
        band.startPoint = CGPoint(x: 0, y: 0.5)
        band.endPoint = CGPoint(x: 1, y: 0.5)
        layer?.mask = band
    }
    required init?(coder: NSCoder) { fatalError("not used") }

    override func rebuild() {
        host.frame = bounds
        band.frame = bounds
        band.locations = [-0.5, -0.3, -0.1]
        band.add(LoopMotion.animation("locations", values: [[-0.5, -0.3, -0.1], [1.1, 1.3, 1.5]], duration: 1.8), forKey: "loop")
    }
}
