import Foundation

/// Facts about the world that the wing rules depend on.
struct RuntimeState: Equatable {
    var mediaPlaying = false
    /// A track is loaded (playing or paused); ambient mode shows it even when paused.
    var hasTrack = false
    var timerRunning = false
    var eventImminent = false
    /// Some agent is running, waiting, or just finished.
    var agentsActive = false
    var activity: TransientActivity?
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

    var isLive: Bool { activity != nil || leftLive || rightLive }
    private var ownLeft: CGFloat { leftLive ? left.wingWidth : 0 }
    private var ownRight: CGFloat { rightLive ? right.wingWidth : 0 }
    private var balanced: Bool { symmetric && leftLive && rightLive }
    var leftWidth: CGFloat { activity?.wingWidths.left ?? (balanced ? max(ownLeft, ownRight) : ownLeft) }
    var rightWidth: CGFloat { activity?.wingWidths.right ?? (balanced ? max(ownLeft, ownRight) : ownRight) }
}

enum WingPlanner {
    static func plan(config: DisplayConfig, state: RuntimeState) -> WingPlan {
        var left = config.slots.leftWing, right = config.slots.rightWing
        // A running timer is a live activity in its own right: it claims the right wing if no wing shows it.
        if state.timerRunning, config.extras.timer, left != .timer, right != .timer { right = .timer }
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
                        symmetric: config.behavior.symmetricWings)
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
