import SwiftUI
import AppKit

/// The Agents page: every agent in a list on the left, and beside it what the selected one is
/// doing. It opens on whichever needs you. With one agent there's nothing to pick, so no list.
struct AgentsTabView: View {
    @ObservedObject var store: AgentStore

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { ctx in
            let list = AgentLogic.listed(store.agents, now: ctx.date)
            if let agent = AgentLogic.selected(store.picked, in: list) {
                HStack(alignment: .top, spacing: list.count > 1 ? 22 : 16) {
                    if list.count > 1 {
                        AgentList(agents: list, selected: agent.id, now: ctx.date) { id in
                            withAnimation(.easeOut(duration: 0.15)) { store.picked = id }
                        }
                        .frame(width: 220)
                    } else {
                        AgentMark(provider: agent.resolvedProvider, size: 36, tile: false).padding(.top, 3)
                    }
                    AgentDetail(agent: agent, now: ctx.date)
                        .id(agent.id)
                        .transition(.opacity)
                        .padding(.top, 2)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                }
            } else {
                NoAgentsView()
            }
        }
        .onAppear { AgentIconStore.reset() }   // picks up icons dropped into AgentIcons/
        .onDisappear { store.picked = nil }
    }
}

private struct AgentList: View {
    let agents: [AgentStatus]
    let selected: String
    let now: Date
    let pick: (String) -> Void

    /// Five rows fill the page. With more, slightly shorter ones leave the sixth half in view, so
    /// it's plain that the list scrolls.
    private var rowHeight: CGFloat { agents.count > 5 ? 31 : 34 }

    var body: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(spacing: 2) {
                ForEach(agents) { a in
                    let on = a.id == selected
                    Button { pick(a.id) } label: { row(a, on: on) }
                        .buttonStyle(PressScaleStyle())
                        .help(a.title ?? a.name)
                        .accessibilityAddTraits(on ? .isSelected : [])
                }
            }
        }
        .scrollBounceBehavior(.basedOnSize)
    }

    private func row(_ a: AgentStatus, on: Bool) -> some View {
        let state = AgentLogic.displayState(a, now: now)
        let ink: Color = on ? .black : .white
        return HStack(spacing: 8) {
            AgentMark(provider: a.resolvedProvider, size: 16, tile: false, ink: ink)
            VStack(alignment: .leading, spacing: 0) {
                Text(a.project ?? a.name).font(.notch(11, .bold))
                if let title = a.title { Text(title).font(.notch(9.5)).opacity(0.72) }
            }
            Spacer(minLength: 4)
            Text(state == .running ? AgentLogic.progressText(a) ?? AgentLogic.elapsed(a, now: now) : state.label)
                .font(.notchDigits(10, .bold)).fixedSize()
                .foregroundStyle(on || state == .running ? ink : state.tint)
        }
        .lineLimit(1)
        .foregroundStyle(ink)
        .padding(.horizontal, 9)
        .frame(height: rowHeight)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(.white.opacity(on ? 1 : 0)))
        .contentShape(Rectangle())
    }
}

/// One agent: what it's doing or asking, how far along it is, and what it did and thought last.
private struct AgentDetail: View {
    let agent: AgentStatus
    let now: Date

    var body: some View {
        let state = AgentLogic.displayState(agent, now: now)
        let story = AgentStory(agent, now: now)
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(story.headline).font(.notchDigits(21, .bold))
                    .foregroundStyle(state == .running || state == .stale ? .white : state.tint)
                    .lineLimit(state == .waiting || state == .failed ? 2 : 1).minimumScaleFactor(0.8)
                    .fixedSize(horizontal: false, vertical: true)
                if state == .running && agent.thinking { ThinkingDots(color: .white, dot: 4) }
            }
            HStack(spacing: 10) {
                Text(story.task).foregroundStyle(.white.opacity(0.8))
                Spacer(minLength: 0)
                Text(story.who).foregroundStyle(.white.opacity(0.6)).fixedSize()
            }
            .font(.notchDigits(11.5)).lineLimit(1).padding(.top, 3)

            if state == .running {
                AgentTrack(agent: agent).padding(.top, 12)
            } else if let app = agent.app {
                OpenAppButton(bundleID: app).padding(.top, 11)
            }

            HStack(alignment: .top, spacing: 20) {
                if !story.steps.isEmpty {
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(Array(story.steps.enumerated()), id: \.offset) { _, step in
                            HStack(spacing: 6) {
                                Image(systemName: "checkmark").font(.system(size: 7.5, weight: .bold)).accessibilityHidden(true)
                                Text(step).lineLimit(1)
                            }
                        }
                    }
                    .foregroundStyle(.white.opacity(0.62))
                    .frame(width: 168, alignment: .leading)
                }
                if let thought = agent.thought {
                    Text(thought).foregroundStyle(.white.opacity(0.8)).lineSpacing(1.5).lineLimit(4)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .font(.notch(11))
            .padding(.top, 13)
            Spacer(minLength: 0)
        }
    }
}

/// How far along it is: a segment per to-do, a bar for a percentage, or a passing glint when the
/// agent hasn't said.
private struct AgentTrack: View {
    let agent: AgentStatus
    private static let empty = Color.white.opacity(0.2)

    var body: some View {
        Group {
            if let total = agent.total, let done = agent.completed, agent.progress == nil, (2...16).contains(total) {
                HStack(spacing: 3) {
                    ForEach(0..<total, id: \.self) { Capsule().fill($0 < done ? .white : Self.empty) }
                }
            } else {
                GeometryReader { g in
                    ZStack(alignment: .leading) {
                        Capsule().fill(Self.empty)
                        if let f = AgentLogic.fraction(agent) {
                            Capsule().fill(.white).frame(width: max(5, g.size.width * f)).animation(.easeOut(duration: 0.4), value: f)
                        } else {
                            let w = g.size.width * 0.3
                            LoopingView(motion: LoopMotion(steps: [.init(x: -w), .init(x: g.size.width)], duration: 1.8), contentWidth: w) {
                                Capsule().fill(LinearGradient(colors: [.white.opacity(0), .white.opacity(0.8), .white.opacity(0)],
                                                              startPoint: .leading, endPoint: .trailing))
                            }
                            .clipShape(Capsule())
                        }
                    }
                }
            }
        }
        .frame(height: 5)
        .accessibilityElement()
        .accessibilityLabel("Progress")
        .accessibilityValue(AgentLogic.progressText(agent) ?? "Working")
    }
}

private struct PillLabel: View {
    let text: String
    var body: some View {
        Text(text).font(.notch(11, .bold)).foregroundStyle(.black).lineLimit(1)
            .padding(.horizontal, 14).frame(height: 28)
            .background(Capsule().fill(.white))
    }
}

/// "Open Terminal": brings forward the app the agent runs in. Nothing if it isn't installed.
private struct OpenAppButton: View {
    let bundleID: String

    var body: some View {
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) {
            Button { NSWorkspace.shared.openApplication(at: url, configuration: .init()) } label: {
                PillLabel(text: "Open \(url.deletingPathExtension().lastPathComponent)")
            }
            .buttonStyle(PressScaleStyle())
        }
    }
}

/// Nothing running: offers to connect Claude Code, or says what will show up once it is.
private struct NoAgentsView: View {
    private enum Hooks { case missing, installed, justInstalled, failed }
    @State private var hooks: Hooks

    init() { _hooks = State(initialValue: ClaudeHooksInstaller.isInstalled() ? .installed : .missing) }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 12) {
                ForEach([AgentProvider.claude, .openai, .google, .cursor], id: \.self) { AgentMark(provider: $0, size: 20, tile: false) }
            }
            .accessibilityHidden(true)
            Text(hooks == .justInstalled ? "Claude Code is connected" : "No agents running").font(.notch(21, .bold)).padding(.top, 13)
            Text(LocalizedStringKey(explanation)).font(.notch(11.5)).foregroundStyle(.white.opacity(0.8))
                .fixedSize(horizontal: false, vertical: true).frame(maxWidth: 440, alignment: .leading).padding(.top, 4)
            if hooks == .missing {
                Button { hooks = ClaudeHooksInstaller.run(install: true, command: nil) == 0 ? .justInstalled : .failed } label: {
                    PillLabel(text: "Connect Claude Code")
                }
                .buttonStyle(PressScaleStyle())
                .help("Adds SmartNotch's hooks to ~/.claude/settings.json and keeps a backup")
                .padding(.top, 13)
            }
        }
        .padding(.bottom, 12)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
    }

    private var explanation: String {
        switch hooks {
        case .missing: return "Connect Claude Code once and every session shows up here. Other tools can report with `smartnotch agent update`."
        case .installed: return "Claude Code sessions show up here when you give them a task. Other tools can report with `smartnotch agent update`."
        case .justInstalled: return "Start a new Claude Code session and it shows up here."
        case .failed: return "SmartNotch couldn't change ~/.claude/settings.json. Check that the file is valid JSON, then open this page again."
        }
    }
}
