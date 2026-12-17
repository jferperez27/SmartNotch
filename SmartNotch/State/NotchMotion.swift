import SwiftUI

/// The one place animation constants live. Every size/shape change uses `spring`;
/// content uses `fade`, sequenced around the spring by `NotchViewModel`.
enum NotchMotion {
    static let spring = Animation.interactiveSpring(response: 0.40, dampingFraction: 0.80, blendDuration: 0.25)
    static let fade = Animation.easeOut(duration: 0.18)

    /// Content appears once the shape has covered roughly 70% of its travel.
    static let revealDelay: TimeInterval = 0.15
    /// Content leaves this long before the shape starts collapsing.
    static let hideLead: TimeInterval = 0.12

    /// Bottom corner radius of the physical notch cutout.
    static let hardwareBottomRadius: CGFloat = 9
}
