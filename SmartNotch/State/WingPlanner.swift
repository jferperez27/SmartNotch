import AppKit

/// Facts about the world that the wing rules depend on.
struct RuntimeState: Equatable {
    var mediaPlaying = false
    /// A track is loaded (playing or paused); ambient mode shows it even when paused.
    var hasTrack = false
    var timerRunning = false
    var eventImminent = false
    /// Some agent is running, waiting, or just finished.
    var agentsActive = false
    /// An agent is waiting on you: its wing says so in words.
    var agentWaiting = false
    var activity: TransientActivity?
    /// Width of the playing title in a wing (`TitleRoom.measure`); 0 when nothing is playing.
    var titleWidth: CGFloat = 0
}

/// How wide a wing gets so a long title fits instead of scrolling.
enum TitleRoom {
    /// The widest a title can make a wing: about 30 characters. Longer ones still scroll, rather
    /// than covering the menu bar.
    static let maxWing: CGFloat = 230
    /// Clear space between the title and the notch.
    static let gap: CGFloat = 8

    /// Width of `title` in the wings' font (SF Pro Rounded semibold, at the larger of the two sizes used).
    static func measure(_ title: String) -> CGFloat {
        let base = NSFont.systemFont(ofSize: 11, weight: .semibold)
        let font = base.fontDescriptor.withDesign(.rounded).flatMap { NSFont(descriptor: $0, size: 11) } ?? base
        return ceil((title as NSString).size(withAttributes: [.font: font]).width)
    }

    /// The wing width `kind` needs for the whole title, or 0 if it wouldn't show it: album art only
    /// adds the title once the wing (`base` wide) has room beside the art.
    static func wing(_ kind: WidgetKind, base: CGFloat, titleWidth: CGFloat) -> CGFloat {
        guard titleWidth > 0 else { return 0 }
        let content: CGFloat
        switch kind {
        case .nowPlayingTitle: content = titleWidth
        case .nowPlayingArt where base - WingsContainer.edgeInset >= ArtWing.titleThreshold: content = ArtWing.titleInset + titleWidth
        default: return 0
        }
        return min(maxWing, WingsContainer.edgeInset + content + gap)
    }
}

/// What the wings should look like right now.
struct WingPlan: Equatable {
    var left: WidgetKind
    var right: WidgetKind
    var leftLive: Bool
    var rightLive: Bool
    /// A transient activity (charger, AirPods…) temporarily owns both wings.
    var activity: TransientActivity?
    /// When both wings are live, give them the same width so the shape stays centered under the notch.
    var symmetric = false
    /// See `RuntimeState.titleWidth`. Only affects widths, never which widgets show.
    var titleWidth: CGFloat = 0
    /// See `RuntimeState.agentWaiting`. Also only affects widths.
    var agentWaiting = false
    /// Room for "Needs you" beside the agent, and for how many others there are.
    static let agentWaitingWidth: CGFloat = 144

    var isLive: Bool { activity != nil || leftLive || rightLive }
    private var balanced: Bool { symmetric && leftLive && rightLive }
    var leftWidth: CGFloat { activity?.wingWidths.left ?? restingWidths.left }
    var rightWidth: CGFloat { activity?.wingWidths.right ?? restingWidths.right }

    /// Widths with no activity: each widget's own (matched when balanced), then widened for the title.
    private var restingWidths: (left: CGFloat, right: CGFloat) {
        var l = leftLive ? width(left) : 0, r = rightLive ? width(right) : 0
        if balanced { l = max(l, r); r = l }
        if leftLive { l = max(l, TitleRoom.wing(left, base: l, titleWidth: titleWidth)) }
        if rightLive { r = max(r, TitleRoom.wing(right, base: r, titleWidth: titleWidth)) }
        if balanced { l = max(l, r); r = l }
        return (l, r)
    }

    private func width(_ w: WidgetKind) -> CGFloat { w == .agents && agentWaiting ? Self.agentWaitingWidth : w.wingWidth }
}

enum WingPlanner {
    static func plan(config: DisplayConfig, state: RuntimeState) -> WingPlan {
        var left = config.slots.leftWing, right = config.slots.rightWing
        // A running timer is a live activity in its own right: it claims the right wing if no wing shows it.
        if state.timerRunning, config.extras.timer, left != .timer, right != .timer { right = .timer }
        (left, right) = prioritize(left: left, right: right, config: config, state: state)
        // The same widget on both sides is drawn once. Two rotations are fine: they never show the same item.
        if left == right, left != .rotating { right = .none }
        let ambient = config.behavior.ambientMode

        func live(_ w: WidgetKind) -> Bool {
            switch w {
            case .none: return false
            // Explicit, user-initiated or time-critical: exempt from "only while playing".
            case .timer: return config.extras.timer && state.timerRunning
            case .nextEvent: return config.extras.calendar && state.eventImminent
            case .agents: return config.extras.agents && state.agentsActive
            default: break
            }
            // Ambient mode keeps the strip alive regardless of the "only while playing" rule.
            if config.rules.wingsOnlyWhilePlaying && !ambient && !state.mediaPlaying { return false }
            switch w {
            case .nowPlayingArt, .visualizer, .nowPlayingTitle: return ambient ? state.hasTrack : state.mediaPlaying
            case .market: return config.extras.market
            case .rotating: return true   // always feeding info
            default: return true
            }
        }
        return WingPlan(left: left, right: right, leftLive: live(left), rightLive: live(right), activity: state.activity,
                        symmetric: config.behavior.symmetricWings, titleWidth: state.titleWidth, agentWaiting: state.agentWaiting)
    }

    /// Agents at work and music playing are both worth seeing at a glance. When both are going and
    /// the wings don't already show both, the track takes the left wing (the user's own media widget
    /// if they have one, else the album art) and agents take the right, replacing the rotating cycle
    /// or whatever else was there. A running timer keeps its wing; then nothing is moved.
    static func prioritize(left: WidgetKind, right: WidgetKind, config: DisplayConfig, state: RuntimeState) -> (WidgetKind, WidgetKind) {
        guard config.extras.agents, state.agentsActive, state.mediaPlaying else { return (left, right) }
        let showsMedia = left.usesMedia || right.usesMedia
        let showsAgents = left == .agents || right == .agents
        if showsMedia && showsAgents { return (left, right) }
        if state.timerRunning && config.extras.timer && (left == .timer || right == .timer) { return (left, right) }
        let media = [left, right].first(where: \.usesMedia) ?? .nowPlayingArt
        return (media, .agents)
    }

    /// When the other wing already shows the track (art widened to art + title by symmetric wings),
    /// the rotating widget skips media items so the title isn't shown twice.
    static func effectiveRotationItems(_ items: [WidgetKind], plan: WingPlan) -> [WidgetKind] {
        let titleWings: Set<WidgetKind> = [.nowPlayingArt, .nowPlayingTitle]
        let hasRotating = (plan.leftLive && plan.left == .rotating) || (plan.rightLive && plan.right == .rotating)
        let otherShowsTitle = (plan.leftLive && titleWings.contains(plan.left)) || (plan.rightLive && titleWings.contains(plan.right))
        guard plan.symmetric, hasRotating, otherShowsTitle else { return items }
        let filtered = items.filter { !$0.usesMedia }
        return filtered.isEmpty ? items : filtered
    }

    /// What the rotating widget cycles through: the configured items (minus a title the other wing
    /// shows), agents first while any are active, and nothing a fixed live wing already shows, so
    /// the two wings never repeat each other.
    static func rotationItems(configured: [WidgetKind], plan: WingPlan, agentsActive: Bool, agentsInRotation: Bool) -> [WidgetKind] {
        var items = effectiveRotationItems(configured, plan: plan)
        if agentsActive, agentsInRotation, !items.contains(.agents) { items.insert(.agents, at: 0) }
        var fixed = Set<WidgetKind>()
        if plan.leftLive, plan.left != .rotating { fixed.insert(plan.left) }
        if plan.rightLive, plan.right != .rotating { fixed.insert(plan.right) }
        let filtered = items.filter { !fixed.contains($0) }
        return filtered.isEmpty ? [.clock] : filtered
    }

    /// When both wings rotate through the same list, the right one starts half a cycle later so
    /// they never show the same item at once. 0 for the left wing, or when only one wing rotates.
    static func rotationOffset(rightWing: Bool, bothRotating: Bool, count: Int) -> Int {
        guard rightWing, bothRotating, count > 1 else { return 0 }
        return count / 2
    }

    /// Metrics that must be polled for the wings, even while collapsed.
    static func pinnedMetrics(_ plan: WingPlan, rotationItems: [WidgetKind] = []) -> Set<MetricKind> {
        var out = Set<MetricKind>()
        if plan.leftLive, let m = plan.left.metric { out.insert(m) }
        if plan.rightLive, let m = plan.right.metric { out.insert(m) }
        // A live rotating widget may cycle through stat items, so poll those too.
        if (plan.leftLive && plan.left == .rotating) || (plan.rightLive && plan.right == .rotating) {
            for item in rotationItems { if let m = item.metric { out.insert(m) } }
        }
        return out
    }
}
