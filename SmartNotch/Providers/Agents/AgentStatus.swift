import Foundation

/// Who makes the agent, for its mark and accent color. Written as `provider` in the agent file;
/// several spellings are accepted (`codex` → openai, `gemini`/`antigravity` → google), and when it's
/// missing it's guessed from the agent's name or id.
enum AgentProvider: String, Codable, CaseIterable, Equatable {
    case claude, openai, google, cursor, other

    /// Parses a provider name loosely ("Claude Code", "codex", "Antigravity"). Nil if unknown.
    init?(alias: String) {
        let k = alias.lowercased().trimmingCharacters(in: .whitespaces)
        guard !k.isEmpty else { return nil }
        if let exact = AgentProvider(rawValue: k) { self = exact; return }
        guard let found = Self.match(k) else { return nil }
        self = found
    }

    /// Best guess from free text (an agent's name or id); `.other` when nothing matches.
    static func guess(name: String?, id: String?) -> AgentProvider {
        for text in [name, id].compactMap({ $0?.lowercased() }) {
            if let p = match(text) { return p }
        }
        return .other
    }

    private static let keywords: [(AgentProvider, [String])] = [
        (.claude, ["claude", "anthropic"]),
        (.openai, ["codex", "openai", "chatgpt", "gpt-", "gpt "]),
        (.google, ["gemini", "antigravity", "google", "jules"]),
        (.cursor, ["cursor"]),
    ]

    private static func match(_ text: String) -> AgentProvider? {
        let padded = text + " "
        return keywords.first { _, words in words.contains { padded.contains($0) } }?.0
    }

    /// Short name for alerts ("Claude finished").
    var displayName: String {
        switch self {
        case .claude: return "Claude"
        case .openai: return "Codex"
        case .google: return "Google"
        case .cursor: return "Cursor"
        case .other: return "Agent"
        }
    }
}

/// One agent's progress, as written to `~/Library/Application Support/SmartNotch/Agents/<id>.json`.
/// Any tool can report by writing this file (or via `smartnotch agent …`); Claude Code reports
/// through hooks (`smartnotch agent hook`). Unknown keys are ignored, missing ones defaulted.
struct AgentStatus: Codable, Equatable, Identifiable {
    enum State: String, Codable, CaseIterable {
        case running, waiting, done, failed
    }

    var id: String
    var name: String = "Agent"
    /// Who makes it (nil: guess from the name/id, see `resolvedProvider`).
    var provider: AgentProvider?
    /// What it's working on (for Claude Code: the latest prompt).
    var title: String?
    /// Usually the working directory's name.
    var project: String?
    var state: State = .running
    /// The current step, e.g. "Editing AppContext.swift".
    var detail: String?
    /// Explicit 0…1 progress, if the agent knows it.
    var progress: Double?
    /// Or progress as finished/total items (for Claude Code: its todo list).
    var completed: Int?
    var total: Int?
    /// Tool calls / steps taken in the current task.
    var steps: Int = 0
    /// Between steps, working out what to do next (Claude Code: after a prompt or a tool call).
    var thinking: Bool = false
    /// The agent's latest reasoning or narration, one short paragraph (Claude Code: read from the
    /// session transcript).
    var thought: String?
    /// Earlier steps of the current task, oldest first (the current one is `detail`).
    var history: [String] = []
    /// Bundle id of the app it runs in (Terminal, an editor, Claude…), for the Open button.
    var app: String?
    var startedAt: Date = Date()
    var updatedAt: Date = Date()

    enum CodingKeys: String, CodingKey {
        case id, name, provider, title, project, detail, progress, completed, total, steps, history, thinking, thought, app, startedAt, updatedAt
        case state = "status"
    }

    /// How many earlier steps are kept.
    static let historyLimit = 4

    /// The provider to show: the explicit one, else a guess from the name or id.
    var resolvedProvider: AgentProvider { provider ?? AgentProvider.guess(name: name, id: id) }

    /// Sets the current step, moving the previous one into `history` (skipping repeats and
    /// placeholders like "Thinking…").
    mutating func record(step: String) {
        guard step != detail else { return }
        if let d = detail, !d.isEmpty, !Self.placeholders.contains(d), history.last != d {
            history.append(d)
            if history.count > Self.historyLimit { history.removeFirst(history.count - Self.historyLimit) }
        }
        detail = step
    }

    private static let placeholders: Set<String> = ["Thinking…", "Finished", "Failed", "Waiting for you"]

    init(id: String, name: String = "Agent", provider: AgentProvider? = nil, title: String? = nil, project: String? = nil, state: State = .running,
         detail: String? = nil, progress: Double? = nil, completed: Int? = nil, total: Int? = nil, steps: Int = 0,
         history: [String] = [], thinking: Bool = false, thought: String? = nil, app: String? = nil,
         startedAt: Date = Date(), updatedAt: Date = Date()) {
        self.thinking = thinking; self.thought = thought; self.app = app
        self.id = id; self.name = name; self.provider = provider; self.history = history; self.title = title; self.project = project; self.state = state
        self.detail = detail; self.progress = progress; self.completed = completed; self.total = total
        self.steps = steps; self.startedAt = startedAt; self.updatedAt = updatedAt
    }

    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? "Agent"
        // Lenient: any spelling we recognize, else guessed later (never fails the whole file).
        provider = (try? c.decodeIfPresent(String.self, forKey: .provider)).flatMap { $0 }.flatMap(AgentProvider.init(alias:))
        title = try c.decodeIfPresent(String.self, forKey: .title)
        project = try c.decodeIfPresent(String.self, forKey: .project)
        state = (try? c.decodeIfPresent(State.self, forKey: .state)) ?? .running
        detail = try c.decodeIfPresent(String.self, forKey: .detail)
        progress = try c.decodeIfPresent(Double.self, forKey: .progress)
        completed = try c.decodeIfPresent(Int.self, forKey: .completed)
        total = try c.decodeIfPresent(Int.self, forKey: .total)
        steps = try c.decodeIfPresent(Int.self, forKey: .steps) ?? 0
        history = (try? c.decodeIfPresent([String].self, forKey: .history)) ?? []
        thinking = (try? c.decodeIfPresent(Bool.self, forKey: .thinking)) ?? false
        thought = try? c.decodeIfPresent(String.self, forKey: .thought)
        app = try? c.decodeIfPresent(String.self, forKey: .app)
        startedAt = try c.decodeIfPresent(Date.self, forKey: .startedAt) ?? Date()
        updatedAt = try c.decodeIfPresent(Date.self, forKey: .updatedAt) ?? startedAt
    }
}

/// How an agent is shown right now (adds "stale" for running agents that stopped reporting).
enum AgentDisplayState: Equatable {
    case running, waiting, done, failed, stale
}

/// Pure rules for showing agents, unit-tested.
enum AgentLogic {
    /// Finished agents stay on screen this long, then disappear.
    static let finishedLinger: TimeInterval = 10 * 60
    /// A running agent with no update for this long is shown as stale.
    static let staleAfter: TimeInterval = 20 * 60
    /// Stale agents are hidden after this long without updates.
    static let hideAfter: TimeInterval = 6 * 3600

    static func fraction(_ a: AgentStatus) -> Double? {
        if let p = a.progress { return min(1, max(0, p)) }
        if let t = a.total, t > 0, let c = a.completed { return min(1, max(0, Double(c) / Double(t))) }
        return nil
    }

    static func displayState(_ a: AgentStatus, now: Date) -> AgentDisplayState {
        switch a.state {
        case .waiting: return .waiting
        case .done: return .done
        case .failed: return .failed
        case .running: return now.timeIntervalSince(a.updatedAt) > staleAfter ? .stale : .running
        }
    }

    static func isVisible(_ a: AgentStatus, now: Date) -> Bool {
        let age = now.timeIntervalSince(a.updatedAt)
        switch a.state {
        case .done, .failed: return age < finishedLinger
        case .running, .waiting: return age < hideAfter
        }
    }

    private static func rank(_ a: AgentStatus, now: Date) -> Int {
        switch displayState(a, now: now) {
        case .waiting: return 0
        case .running: return 1
        case .failed: return 2
        case .stale: return 3
        case .done: return 4
        }
    }

    /// Needs-you first, then working, then finished; newest first within each group.
    static func visible(_ agents: [AgentStatus], now: Date) -> [AgentStatus] {
        agents.filter { isVisible($0, now: now) }.sorted {
            let (a, b) = (rank($0, now: now), rank($1, now: now))
            return a != b ? a < b : $0.updatedAt > $1.updatedAt
        }
    }

    /// The same groups for the Agents page's list, but in the order tasks started: rows you click
    /// mustn't trade places every time an agent takes a step.
    static func listed(_ agents: [AgentStatus], now: Date) -> [AgentStatus] {
        agents.filter { isVisible($0, now: now) }.sorted {
            let (a, b) = (rank($0, now: now), rank($1, now: now))
            if a != b { return a < b }
            return $0.startedAt != $1.startedAt ? $0.startedAt > $1.startedAt : $0.id < $1.id
        }
    }

    /// The agent the page shows: the one you clicked while it's still listed, else the first.
    static func selected(_ picked: String?, in list: [AgentStatus]) -> AgentStatus? {
        list.first { $0.id == picked } ?? list.first
    }

    struct Summary: Equatable { var running = 0, waiting = 0, finished = 0 }

    static func summary(_ agents: [AgentStatus], now: Date) -> Summary {
        var s = Summary()
        for a in visible(agents, now: now) {
            switch displayState(a, now: now) {
            case .running: s.running += 1
            case .waiting: s.waiting += 1
            case .done, .failed: s.finished += 1
            case .stale: break
            }
        }
        return s
    }

    /// Whether the agent widget has anything worth showing.
    static func isActive(_ agents: [AgentStatus], now: Date) -> Bool { !visible(agents, now: now).isEmpty }

    /// "3/7", "40%", or nil for indeterminate.
    static func progressText(_ a: AgentStatus) -> String? {
        if let t = a.total, t > 0, let c = a.completed { return "\(min(c, t))/\(t)" }
        if let f = fraction(a) { return "\(Int((f * 100).rounded()))%" }
        return nil
    }

    static func elapsed(_ a: AgentStatus, now: Date) -> String {
        let end = (a.state == .done || a.state == .failed) ? a.updatedAt : now
        let s = Int(max(0, end.timeIntervalSince(a.startedAt)))
        if s < 60 { return "\(s)s" }
        if s < 3600 { return "\(s / 60)m" }
        return "\(s / 3600)h \((s % 3600) / 60)m"
    }
}

/// Reads and writes agent files. Shared by the app and the `agent` command-line mode.
struct AgentDirectory {
    let url: URL

    static var `default`: AgentDirectory {
        AgentDirectory(url: FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("SmartNotch/Agents", isDirectory: true))
    }

    static func safeFileName(_ id: String) -> String {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_."))
        let cleaned = String(id.unicodeScalars.map { allowed.contains($0) ? Character($0) : "_" }).prefix(120)
        return cleaned.isEmpty ? "agent" : String(cleaned)
    }

    func fileURL(_ id: String) -> URL { url.appendingPathComponent(Self.safeFileName(id) + ".json") }

    private static let encoder: JSONEncoder = {
        let e = JSONEncoder(); e.dateEncodingStrategy = .iso8601; e.outputFormatting = [.sortedKeys]; return e
    }()
    private static let decoder: JSONDecoder = {
        let d = JSONDecoder(); d.dateDecodingStrategy = .iso8601; return d
    }()

    func read(_ id: String) -> AgentStatus? {
        guard let data = try? Data(contentsOf: fileURL(id)) else { return nil }
        return try? Self.decoder.decode(AgentStatus.self, from: data)
    }

    func write(_ a: AgentStatus) throws {
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        try Self.encoder.encode(a).write(to: fileURL(a.id), options: .atomic)
    }

    func remove(_ id: String) { try? FileManager.default.removeItem(at: fileURL(id)) }

    func all() -> [AgentStatus] {
        let files = (try? FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: nil)) ?? []
        return files.filter { $0.pathExtension == "json" }.compactMap { f in
            (try? Data(contentsOf: f)).flatMap { try? Self.decoder.decode(AgentStatus.self, from: $0) }
        }
    }

    /// Deletes finished agents older than a day so the folder doesn't grow forever.
    func prune(now: Date = Date()) {
        for a in all() where (a.state == .done || a.state == .failed) && now.timeIntervalSince(a.updatedAt) > 86_400 {
            remove(a.id)
        }
    }
}
