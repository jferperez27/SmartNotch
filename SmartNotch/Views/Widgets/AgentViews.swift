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
}

/// Progress ring: determinate when the agent reports progress, a spinning arc otherwise.
struct AgentRing: View {
    let agent: AgentStatus
    var size: CGFloat = 18
    var lineWidth: CGFloat = 2.5

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: !spins)) { ctx in
            let state = AgentLogic.displayState(agent, now: ctx.date)
            ZStack {
                Circle().stroke(.white.opacity(0.16), lineWidth: lineWidth)
                if let symbol = state.symbol {
                    Circle().fill(state.tint)
                    Image(systemName: symbol).font(.system(size: size * 0.48, weight: .heavy)).foregroundStyle(.black)
                } else if let f = AgentLogic.fraction(agent) {
                    Circle().trim(from: 0, to: max(0.02, f))
                        .stroke(state.tint, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                        .animation(.easeOut(duration: 0.4), value: f)
                } else {
                    Circle().trim(from: 0, to: 0.28)
                        .stroke(state.tint, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                        .rotationEffect(.degrees(ctx.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 1.1) / 1.1 * 360))
                }
            }
        }
        .frame(width: size, height: size)
    }

    private var spins: Bool { agent.state == .running && AgentLogic.fraction(agent) == nil }
}

/// Compact agent progress for a wing or the rotating slot.
struct AgentWing: View {
    @ObservedObject var store: AgentStore

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { ctx in
            let list = AgentLogic.visible(store.agents, now: ctx.date)
            if let top = list.first {
                let state = AgentLogic.displayState(top, now: ctx.date)
                HStack(spacing: 6) {
                    AgentRing(agent: top, size: 16, lineWidth: 2.2)
                    VStack(alignment: .leading, spacing: -1) {
                        Text(primary(top, state: state, now: ctx.date)).font(.notchDigits(11, .bold))
                            .foregroundStyle(state == .running ? .white : state.tint).lineLimit(1)
                        Text(secondary(list, top: top)).font(.notch(7.5, .bold)).tracking(0.4)
                            .foregroundStyle(.white.opacity(0.5)).lineLimit(1)
                    }
                }
            }
        }
    }

    private func primary(_ a: AgentStatus, state: AgentDisplayState, now: Date) -> String {
        if state == .running { return AgentLogic.progressText(a) ?? AgentLogic.elapsed(a, now: now) }
        return state.label
    }

    private func secondary(_ list: [AgentStatus], top: AgentStatus) -> String {
        let name = (top.project ?? top.name).uppercased()
        return list.count > 1 ? "\(name) +\(list.count - 1)" : name
    }
}

/// The Agents tab: up to three agents with their current step and progress.
struct AgentsTabView: View {
    @ObservedObject var store: AgentStore

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { ctx in
            let list = AgentLogic.visible(store.agents, now: ctx.date)
            if list.isEmpty {
                empty
            } else {
                VStack(spacing: 4) {
                    ForEach(list.prefix(3)) { a in row(a, now: ctx.date) }
                }
                .overlay(alignment: .bottomTrailing) {
                    if list.count > 3 {
                        Text("+\(list.count - 3)").font(.notch(9, .bold)).foregroundStyle(.white.opacity(0.5))
                            .padding(.horizontal, 6).padding(.vertical, 2)
                            .background(Capsule().fill(.white.opacity(0.1))).offset(y: 10)
                    }
                }
                .frame(maxHeight: .infinity, alignment: .top)
            }
        }
    }

    private func row(_ a: AgentStatus, now: Date) -> some View {
        let state = AgentLogic.displayState(a, now: now)
        return HStack(spacing: 10) {
            AgentRing(agent: a, size: 22, lineWidth: 2.6)
            VStack(alignment: .leading, spacing: 1) {
                Text(a.title ?? a.name).font(.notch(12, .semibold)).lineLimit(1)
                HStack(spacing: 4) {
                    Text([a.project, a.name == "Agent" ? nil : a.name].compactMap { $0 }.joined(separator: " · "))
                        .foregroundStyle(.white.opacity(0.4))
                    if let d = a.detail { Text("— " + d).foregroundStyle(state == .waiting ? state.tint : .white.opacity(0.6)) }
                }
                .font(.notch(9.5, .medium)).lineLimit(1)
            }
            Spacer(minLength: 6)
            VStack(alignment: .trailing, spacing: 1) {
                Text(AgentLogic.progressText(a) ?? state.label).font(.notchDigits(11, .bold)).foregroundStyle(state.tint)
                Text("\(AgentLogic.elapsed(a, now: now)) · \(a.steps) steps").font(.notchDigits(8.5)).foregroundStyle(.white.opacity(0.4))
            }
        }
        .padding(.horizontal, 10).padding(.vertical, 4)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(.white.opacity(state == .waiting ? 0.09 : 0.05)))
    }

    private var empty: some View {
        VStack(spacing: 5) {
            Image(systemName: "sparkles").font(.system(size: 20, weight: .semibold))
            Text("No agents running").font(.notch(12, .medium))
            Text("Run `smartnotch agent install-hooks` to show Claude Code here,\nor report from any script with `smartnotch agent update`.")
                .font(.notch(9.5)).foregroundStyle(.white.opacity(0.35)).multilineTextAlignment(.center)
        }
        .foregroundStyle(.white.opacity(0.5))
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
