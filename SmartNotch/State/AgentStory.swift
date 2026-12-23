import Foundation

/// What the Agents page says about one agent, in words. Pure, unit-tested.
struct AgentStory: Equatable {
    /// What it's doing now, what it's asking you, or how it ended.
    var headline: String
    /// The task it was given.
    var task: String
    /// Who's doing it and for how long: "Claude Code, 11 min in".
    var who: String
    /// Finished steps, oldest first, in the past tense.
    var steps: [String]

    static let stepLimit = 3

    init(_ a: AgentStatus, now: Date) {
        let state = AgentLogic.displayState(a, now: now)
        let time = Self.duration(a, now: now)
        switch state {
        case .running:
            headline = a.detail.flatMap { $0.isEmpty || $0 == "Thinking…" ? nil : $0 } ?? "Thinking"
        case .waiting:
            headline = a.detail.flatMap { $0.isEmpty ? nil : $0 } ?? "Waiting for you"
        case .done:
            headline = "Finished in \(time)"
        case .failed:
            headline = a.detail.flatMap { $0.isEmpty || $0 == "Failed" ? nil : $0 } ?? "Failed after \(time)"
        case .stale:
            headline = "No updates for \(Self.duration(now.timeIntervalSince(a.updatedAt)))"
        }
        let name = a.name == "Agent" ? a.resolvedProvider.displayName : a.name
        task = a.title ?? a.project ?? name
        switch state {
        case .running, .waiting: who = "\(name), \(time) in"
        case .done, .failed, .stale: who = a.steps > 0 ? "\(name), \(a.steps) \(a.steps == 1 ? "step" : "steps")" : name
        }
        steps = a.history.suffix(Self.stepLimit).map(Self.past)
    }

    /// "Editing X" → "Edited X", for the steps SmartNotch words itself. Others stay as they came.
    static func past(_ step: String) -> String {
        let parts = step.split(separator: " ", maxSplits: 1)
        guard parts.count == 2, let verb = verbs[String(parts[0])] else { return step }
        return "\(verb) \(parts[1])"
    }

    private static let verbs = ["Reading": "Read", "Editing": "Edited", "Writing": "Wrote", "Searching": "Searched", "Running": "Ran",
                                "Working": "Worked", "Using": "Used", "Updating": "Updated", "Compiling": "Compiled"]

    /// How long the task has taken; stops counting when it finishes.
    static func duration(_ a: AgentStatus, now: Date) -> String {
        duration((a.state == .done || a.state == .failed ? a.updatedAt : now).timeIntervalSince(a.startedAt))
    }

    static func duration(_ seconds: TimeInterval) -> String {
        let s = Int(max(0, seconds))
        if s < 60 { return "\(s) sec" }
        if s < 3600 { return "\(s / 60) min" }
        let m = (s % 3600) / 60
        return m == 0 ? "\(s / 3600) hr" : "\(s / 3600) hr \(m) min"
    }
}
