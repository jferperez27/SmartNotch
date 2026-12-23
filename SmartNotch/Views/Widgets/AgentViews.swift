import SwiftUI

extension AgentDisplayState {
    var tint: Color {
        switch self {
        case .running: return .white
        case .waiting: return StatTone.warn
        case .done: return StatTone.good
        case .failed: return StatTone.bad
        case .stale: return .white.opacity(0.4)
        }
    }
    var label: String {
        switch self {
        case .running: return "Working"
        case .waiting: return "Needs you"
        case .done: return "Done"
        case .failed: return "Failed"
        case .stale: return "No updates"
        }
    }
    var symbol: String? {
        switch self {
        case .waiting: return "hand.raised.fill"
        case .done: return "checkmark"
        case .failed: return "exclamationmark"
        case .running, .stale: return nil
        }
    }
    /// The color for this state, using the provider's accent while it's working.
    func color(_ provider: AgentProvider) -> Color { self == .running ? provider.accent : tint }
}

/// The agent's mark inside a progress ring: determinate when the agent reports progress, a
/// sweeping arc otherwise. A small badge shows done / failed / needs you.
struct AgentAvatar: View {
    let agent: AgentStatus
    var size: CGFloat = 30
    var lineWidth: CGFloat = 2.4

    var body: some View {
        // The only thing here that changes with time is going stale.
        TimelineView(.explicit(staleDates)) { ctx in
            let state = AgentLogic.displayState(agent, now: ctx.date)
            let provider = agent.resolvedProvider
            ZStack {
                Circle().fill(provider.accent.opacity(0.14))
                Circle().stroke(.white.opacity(0.12), lineWidth: lineWidth)
                ring(state: state, provider: provider)
                if thinkingNow(state) {
                    LoopingView(motion: Self.bobbing(size)) { AgentMark(provider: provider, size: size * 0.52, tile: false) }
                } else {
                    AgentMark(provider: provider, size: size * 0.52, tile: false).opacity(state == .stale ? 0.5 : 1)
                }
            }
            .frame(width: size, height: size)
            .overlay(alignment: .bottomTrailing) {
                if let symbol = state.symbol {
                    ZStack {
                        Circle().fill(state.tint)
                        Image(systemName: symbol).font(.system(size: size * 0.2, weight: .heavy)).foregroundStyle(.black)
                    }
                    .frame(width: size * 0.42, height: size * 0.42)
                    .background(Circle().stroke(.black, lineWidth: 1.5))
                    .offset(x: size * 0.08, y: size * 0.08)
                }
            }
        }
        .frame(width: size, height: size)
    }

    @ViewBuilder private func ring(state: AgentDisplayState, provider: AgentProvider) -> some View {
        let style = StrokeStyle(lineWidth: lineWidth, lineCap: .round)
        switch state {
        case .done, .failed, .waiting:
            Circle().stroke(state.tint, style: style)
        case .stale:
            EmptyView()
        case .running:
            if let f = AgentLogic.fraction(agent) {
                Circle().trim(from: 0, to: max(0.02, f))
                    .stroke(AngularGradient(colors: [provider.accent, provider.accentEnd], center: .center), style: style)
                    .rotationEffect(.degrees(-90))
                    .animation(.easeOut(duration: 0.4), value: f)
            } else {
                LoopingView(motion: Self.spinning) {
                    Circle().trim(from: 0, to: 0.3)
                        .stroke(AngularGradient(colors: [provider.accent.opacity(0), provider.accentEnd], center: .center,
                                                startAngle: .degrees(0), endAngle: .degrees(108)), style: style)
                }
            }
        }
    }

    private static let spinning = LoopMotion.sampled(duration: 1.2) { .init(degrees: 360 * $0) }
    /// Two small hops per breath.
    private static func bobbing(_ size: CGFloat) -> LoopMotion {
        .sampled(duration: 3.93) { p in
            .init(y: -size * 0.05 * abs(sin(p * 4 * .pi)), scale: 1 + 0.05 * sin(p * 2 * .pi))
        }
    }

    private var staleDates: [Date] {
        let now = Date(), stale = agent.updatedAt.addingTimeInterval(AgentLogic.staleAfter + 1)
        return agent.state == .running && stale > now ? [now, stale] : [now]
    }
    private func thinkingNow(_ state: AgentDisplayState) -> Bool { state == .running && agent.thinking }
}

/// Three dots rising in turn, in the provider's accent: the agent is thinking.
struct ThinkingDots: View {
    let color: Color
    var dot: CGFloat = 4

    var body: some View {
        HStack(spacing: dot * 0.6) {
            ForEach(0..<3, id: \.self) { i in
                LoopingView(motion: Self.rising(i, dot)) { Circle().fill(color) }.frame(width: dot, height: dot)
            }
        }
        .frame(height: dot * 1.8, alignment: .bottom)
    }

    private static func rising(_ i: Int, _ dot: CGFloat) -> LoopMotion {
        .sampled(duration: 1.1) { p in
            let phase = max(0, sin(p * 2 * .pi - Double(i) * 0.9))
            return .init(y: -dot * 0.6 * phase, opacity: 0.35 + 0.65 * phase)
        }
    }
}

/// Thin bar in the provider's gradient; a gliding highlight when progress isn't known.
struct AgentProgressBar: View {
    let agent: AgentStatus
    let state: AgentDisplayState
    var height: CGFloat = 3

    var body: some View {
        let provider = agent.resolvedProvider
        if state != .running && shownFraction == nil { Color.clear.frame(height: height) } else {
        GeometryReader { g in
            ZStack(alignment: .leading) {
                Capsule().fill(.white.opacity(0.1))
                if let f = shownFraction {
                    Capsule().fill(state == .running ? provider.gradient : LinearGradient(colors: [state.tint], startPoint: .leading, endPoint: .trailing))
                        .frame(width: max(height, g.size.width * f))
                        .animation(.easeOut(duration: 0.4), value: f)
                } else if state == .running {
                    let w = g.size.width * 0.32
                    LoopingView(motion: LoopMotion(steps: [.init(x: -w), .init(x: g.size.width)], duration: 1.6), contentWidth: w) {
                        Capsule().fill(LinearGradient(colors: [provider.accent.opacity(0), provider.accentEnd, provider.accent.opacity(0)],
                                                      startPoint: .leading, endPoint: .trailing))
                    }
                    .clipShape(Capsule())
                }
            }
        }
        .frame(height: height)
        }
    }

    private var shownFraction: Double? {
        if state == .done { return 1 }
        return AgentLogic.fraction(agent)
    }
}

/// Compact agent progress for a wing or the rotating slot.
struct AgentWing: View {
    @ObservedObject var store: AgentStore
    var side: WingSide = .left

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { ctx in
            let list = AgentLogic.visible(store.agents, now: ctx.date)
            if let top = list.first {
                let state = AgentLogic.displayState(top, now: ctx.date)
                InstrumentRow(side: side, value: text(top, state: state, now: ctx.date), tone: state.tint,
                              label: list.count > 1 ? "+\(list.count - 1)" : nil) {
                    AgentSteps(agent: top, state: state)
                }
                .help(top.project ?? top.name)
            }
        }
    }

    private func text(_ a: AgentStatus, state: AgentDisplayState, now: Date) -> String {
        switch state {
        case .running, .stale: return AgentLogic.progressText(a) ?? AgentLogic.elapsed(a, now: now)
        case .waiting, .done, .failed: return state.label
        }
    }
}
