import SwiftUI

/// Turns config + live state into the per-phase views. Used by the real notch and by the
/// settings preview, so what you configure is exactly what you get.
@MainActor
struct NotchContentBuilder {
    var config: DisplayConfig
    var plan: WingPlan
    var env: WidgetEnvironment
    var expanded: ExpandedModel
    var lock: NotchLockState
    var display: CGDirectDisplayID
    var openSettings: () -> Void = {}

    func factory() -> NotchContentFactory {
        let (config, plan, env, expanded, openSettings) = (self.config, self.plan, self.env, self.expanded, self.openSettings)
        let (lock, display) = (self.lock, self.display)
        return NotchContentFactory(
            wings: { AnyView(WingsContainer(layout: $0, left: plan.leftLive ? plan.left : .none,
                                            right: plan.rightLive ? plan.right : .none, env: env,
                                            activity: env.activity)) },
            peek: { AnyView(PeekContainer(kind: config.slots.peek, env: env, layout: $0, calendarEnabled: config.extras.calendar)) },
            expanded: { AnyView(ExpandedContainer(layout: $0, env: env, model: expanded, lock: lock, display: display, openSettings: openSettings)
            ) },
            dock: { _ in AnyView(NotchDock(model: expanded, lock: lock, display: display, openSettings: openSettings)) },
            lyrics: { layout in
                guard let lyrics = env.lyrics else { return AnyView(EmptyView()) }
                return AnyView(LyricsStrip(media: env.media, lyrics: lyrics, style: layout.lyricsStyle,
                                           height: layout.lyricsStrip, maxWidth: layout.lyricsMaxWidth)
                )
            })
    }
}
