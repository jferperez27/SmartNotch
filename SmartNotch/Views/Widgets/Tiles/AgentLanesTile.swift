import SwiftUI

/// A lane per agent: its character walks along the track as the work gets done, and stops where it
/// needs you.
struct AgentLanesTile: View {
    @ObservedObject var store: AgentStore

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { ctx in
            let list = AgentLogic.visible(store.agents, now: ctx.date).prefix(3)
            Group {
                if list.isEmpty {
                    VStack(alignment: .leading, spacing: 0) {
                        TileName(text: "Agents")
                        Spacer(minLength: 0)
                        HStack(spacing: 8) {
                            ForEach([AgentProvider.claude, .openai, .google, .cursor], id: \.self) { AgentMark(provider: $0, size: 20, tile: false).opacity(0.35) }
                        }
                        Spacer(minLength: 0)
                        Text("Nobody's working").font(.notch(13, .bold))
                        Text("Agents show up here when they start").font(.notch(10.5)).foregroundStyle(TileInk.quiet).lineLimit(1).minimumScaleFactor(0.8)
                    }
                } else {
                    VStack(spacing: list.count == 3 ? 3 : 12) {
                        ForEach(Array(list)) { a in AgentLane(agent: a, state: AgentLogic.displayState(a, now: ctx.date), now: ctx.date) }
                    }
                }
            }
            .padding(10)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        }
    }
}

private struct AgentLane: View {
    let agent: AgentStatus
    let state: AgentDisplayState
    let now: Date
    private static let walker: CGFloat = 19

    var body: some View {
        VStack(spacing: 1) {
            HStack(spacing: 5) {
                Text(agent.project ?? agent.name).font(.notch(11, .semibold)).layoutPriority(1)
                Spacer(minLength: 2)
                Text(note).font(.notchDigits(10, .medium)).foregroundStyle(state == .running ? TileInk.quiet : state.tint)
            }
            .lineLimit(1)
            GeometryReader { g in
                let at = state == .done ? 1 : AgentLogic.fraction(agent) ?? 0
                ZStack(alignment: .leading) {
                    Capsule().fill(TileInk.empty).frame(height: 4)
                    AgentProgressBar(agent: agent, state: state, height: 4)
                    AgentAvatar(agent: agent, size: Self.walker, lineWidth: 1.5)
                        .background(Circle().fill(.black))
                        .offset(x: (g.size.width - Self.walker) * at)
                        .animation(.easeOut(duration: 0.4), value: at)
                }
                .frame(maxHeight: .infinity)
            }
            .frame(height: Self.walker)
        }
        .help(agent.title ?? agent.name)
    }

    private var note: String {
        guard state == .running else { return state.label }
        return agent.detail ?? AgentLogic.progressText(agent) ?? AgentLogic.elapsed(agent, now: now)
    }
}
