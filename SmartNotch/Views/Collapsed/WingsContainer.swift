import SwiftUI

struct WingsContainer: View {
    static let edgeInset: CGFloat = 13
    let layout: NotchLayout
    let left: WidgetKind
    let right: WidgetKind
    let env: WidgetEnvironment
    @ObservedObject var activity: ActivityCenter

    var body: some View {
        Group {
            if let a = activity.current {
                ActivityWings(activity: a, layout: layout)
                    .transition(.opacity)
            } else {
                HStack(spacing: 0) {
                    // Content hugs the outer edges, so a widened (symmetric) wing reads as intentional
                    // space around the notch rather than a gap.
                    WingWidgetView(kind: left, env: env, side: .left)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.leading, Self.edgeInset)
                        .frame(width: layout.leftWing)
                    Spacer(minLength: layout.notch.width)
                    WingWidgetView(kind: right, env: env, side: .right,
                                   rotationOffset: WingPlanner.rotationOffset(rightWing: true, bothRotating: left == .rotating && right == .rotating,
                                                                              count: env.rotationItems.count))
                        .frame(maxWidth: .infinity, alignment: .trailing)
                        .padding(.trailing, Self.edgeInset)
                        .frame(width: layout.rightWing)
                }
            }
        }
        .frame(height: layout.notch.height)
        .animation(.easeOut(duration: 0.2), value: activity.current)
    }
}
