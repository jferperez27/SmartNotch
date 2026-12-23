import XCTest
@testable import SmartNotch

final class AgentLogicTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 2_000_000)
    private func agent(_ id: String, _ state: AgentStatus.State, age: TimeInterval = 0, completed: Int? = nil, total: Int? = nil, progress: Double? = nil) -> AgentStatus {
        AgentStatus(id: id, state: state, progress: progress, completed: completed, total: total,
                    startedAt: now.addingTimeInterval(-age - 60), updatedAt: now.addingTimeInterval(-age))
    }

    func testFractionPrefersExplicitProgressThenTodos() {
        XCTAssertEqual(AgentLogic.fraction(agent("a", .running, progress: 0.4)), 0.4)
        XCTAssertEqual(AgentLogic.fraction(agent("a", .running, completed: 3, total: 4)), 0.75)
        XCTAssertNil(AgentLogic.fraction(agent("a", .running)), "no progress info ⇒ indeterminate")
        XCTAssertEqual(AgentLogic.fraction(agent("a", .running, progress: 7)), 1, "clamped")
        XCTAssertNil(AgentLogic.fraction(agent("a", .running, completed: 1, total: 0)))
    }

    func testProgressText() {
        XCTAssertEqual(AgentLogic.progressText(agent("a", .running, completed: 3, total: 7)), "3/7")
        XCTAssertEqual(AgentLogic.progressText(agent("a", .running, progress: 0.625)), "63%")
        XCTAssertNil(AgentLogic.progressText(agent("a", .running)))
    }

    func testStaleAndVisibility() {
        XCTAssertEqual(AgentLogic.displayState(agent("a", .running, age: 60), now: now), .running)
        XCTAssertEqual(AgentLogic.displayState(agent("a", .running, age: 25 * 60), now: now), .stale)
        XCTAssertTrue(AgentLogic.isVisible(agent("a", .done, age: 5 * 60), now: now))
        XCTAssertFalse(AgentLogic.isVisible(agent("a", .done, age: 11 * 60), now: now), "finished agents age out")
        XCTAssertFalse(AgentLogic.isVisible(agent("a", .running, age: 7 * 3600), now: now), "long-dead runs are hidden")
    }

    func testOrderingPutsNeedsYouFirst() {
        let list = [agent("done", .done), agent("run", .running), agent("wait", .waiting), agent("fail", .failed)]
        XCTAssertEqual(AgentLogic.visible(list, now: now).map(\.id), ["wait", "run", "fail", "done"])
        XCTAssertEqual(AgentLogic.summary(list, now: now), .init(running: 1, waiting: 1, finished: 2))
    }

    func testElapsedFreezesWhenFinished() {
        let a = AgentStatus(id: "a", state: .done, startedAt: now.addingTimeInterval(-600), updatedAt: now.addingTimeInterval(-300))
        XCTAssertEqual(AgentLogic.elapsed(a, now: now), "5m")
        let r = AgentStatus(id: "b", state: .running, startedAt: now.addingTimeInterval(-3725), updatedAt: now)
        XCTAssertEqual(AgentLogic.elapsed(r, now: now), "1h 2m")
    }

    func testDecodesMinimalAndUnknownFields() throws {
        let d = JSONDecoder(); d.dateDecodingStrategy = .iso8601
        let a = try d.decode(AgentStatus.self, from: Data(#"{"id":"x","status":"waiting","extra":1}"#.utf8))
        XCTAssertEqual(a.state, .waiting)
        XCTAssertEqual(a.name, "Agent")
        let bad = try d.decode(AgentStatus.self, from: Data(#"{"id":"y","status":"bogus"}"#.utf8))
        XCTAssertEqual(bad.state, .running, "unknown status falls back to running")
    }
}

final class AgentHookMapperTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 3_000_000)
    private func payload(_ event: String, _ extra: [String: Any] = [:]) -> [String: Any] {
        ["hook_event_name": event, "session_id": "s1", "cwd": "/Users/me/code/smartnotch"].merging(extra) { $1 }
    }
    private func written(_ action: AgentHookMapper.Action) -> AgentStatus? {
        if case .write(let a) = action { return a }; return nil
    }

    func testPromptStartsATask() throws {
        let a = try XCTUnwrap(written(AgentHookMapper.map(payload("UserPromptSubmit", ["prompt": "Fix the login redirect bug\nmore details"]), existing: nil, now: now)))
        XCTAssertEqual(a.state, .running)
        XCTAssertEqual(a.title, "Fix the login redirect bug")
        XCTAssertEqual(a.project, "smartnotch")
        XCTAssertEqual(a.name, "Claude Code")
        XCTAssertEqual(a.steps, 0)
    }

    func testToolCallsBecomeSteps() throws {
        var a = try XCTUnwrap(written(AgentHookMapper.map(payload("UserPromptSubmit", ["prompt": "x"]), existing: nil, now: now)))
        a = try XCTUnwrap(written(AgentHookMapper.map(payload("PreToolUse", ["tool_name": "Edit", "tool_input": ["file_path": "/a/b/AppContext.swift"]]), existing: a, now: now)))
        XCTAssertEqual(a.detail, "Editing AppContext.swift")
        a = try XCTUnwrap(written(AgentHookMapper.map(payload("PreToolUse", ["tool_name": "Bash", "tool_input": ["command": "xcodebuild test", "description": "Run the tests"]]), existing: a, now: now)))
        XCTAssertEqual(a.detail, "Run the tests")
        XCTAssertEqual(a.steps, 2)
    }

    func testTodoListGivesRealProgress() throws {
        let todos: [[String: Any]] = [
            ["content": "Write model", "status": "completed", "activeForm": "Writing model"],
            ["content": "Wire UI", "status": "in_progress", "activeForm": "Wiring the UI"],
            ["content": "Test", "status": "pending", "activeForm": "Testing"],
        ]
        let a = try XCTUnwrap(written(AgentHookMapper.map(payload("PreToolUse", ["tool_name": "TodoWrite", "tool_input": ["todos": todos]]), existing: nil, now: now)))
        XCTAssertEqual(a.completed, 1); XCTAssertEqual(a.total, 3)
        XCTAssertEqual(a.detail, "Wiring the UI")
        XCTAssertEqual(AgentLogic.progressText(a), "1/3")
    }

    func testNotificationMeansWaitingAndStopMeansDone() throws {
        let start = try XCTUnwrap(written(AgentHookMapper.map(payload("UserPromptSubmit", ["prompt": "x"]), existing: nil, now: now)))
        let waiting = try XCTUnwrap(written(AgentHookMapper.map(payload("Notification", ["message": "Claude needs your permission to use Bash"]), existing: start, now: now)))
        XCTAssertEqual(waiting.state, .waiting)
        var withTodos = waiting; withTodos.completed = 2; withTodos.total = 5
        let done = try XCTUnwrap(written(AgentHookMapper.map(payload("Stop"), existing: withTodos, now: now)))
        XCTAssertEqual(done.state, .done)
        XCTAssertEqual(done.completed, 5, "finished ⇒ full progress")
    }

    func testNoEntryCreatedForStrayEvents() {
        XCTAssertEqual(AgentHookMapper.map(payload("Notification", ["message": "idle"]), existing: nil, now: now), .ignore)
        XCTAssertEqual(AgentHookMapper.map(payload("Stop"), existing: nil, now: now), .ignore)
        XCTAssertEqual(AgentHookMapper.map(payload("SessionEnd"), existing: nil, now: now), .remove("s1"))
        XCTAssertEqual(AgentHookMapper.map(["hook_event_name": "Stop"], existing: nil, now: now), .ignore, "no session id")
        XCTAssertEqual(AgentHookMapper.map(payload("PostToolUse"), existing: nil, now: now), .ignore)
    }

    func testDescribeTools() {
        XCTAssertEqual(AgentHookMapper.describe(tool: "Read", input: ["file_path": "/x/README.md"]), "Reading README.md")
        XCTAssertEqual(AgentHookMapper.describe(tool: "Grep", input: [:]), "Searching the code")
        XCTAssertEqual(AgentHookMapper.describe(tool: "Bash", input: ["command": "git status"]), "Running git")
        XCTAssertEqual(AgentHookMapper.describe(tool: "mcp__github__create_pr", input: [:]), "Using pr")
        XCTAssertEqual(AgentHookMapper.describe(tool: "Bash", input: ["command": "P='{\"a\":1}' echo hi"]), "Running echo", "env assignments skipped")
        XCTAssertEqual(AgentHookMapper.describe(tool: "Bash", input: ["command": "/usr/bin/xcodebuild -scheme X test"]), "Running xcodebuild")
        XCTAssertEqual(AgentHookMapper.program(String(repeating: "x", count: 40))?.count, 24)
        XCTAssertNil(AgentHookMapper.program("A=1 B=2"))
        XCTAssertEqual(AgentHookMapper.summarize(String(repeating: "a", count: 100), limit: 10)?.count, 10)
    }
}

final class AgentCLITests: XCTestCase {
    private var dir: AgentDirectory!
    override func setUpWithError() throws {
        dir = AgentDirectory(url: FileManager.default.temporaryDirectory.appendingPathComponent("sn-agents-\(UUID().uuidString)"))
    }
    override func tearDown() { try? FileManager.default.removeItem(at: dir.url) }

    func testUpdateDoneRemoveRoundTrip() {
        XCTAssertEqual(AgentCLI.run(["update", "--id", "build", "--name", "Build", "--title", "Release", "--progress", "0.25"], directory: dir), 0)
        XCTAssertEqual(dir.read("build")?.progress, 0.25)
        XCTAssertEqual(dir.read("build")?.name, "Build")
        XCTAssertEqual(AgentCLI.run(["update", "--id", "build", "--completed", "2", "--total", "4"], directory: dir), 0)
        XCTAssertEqual(dir.read("build")?.title, "Release", "updates merge into the existing entry")
        XCTAssertEqual(AgentCLI.run(["done", "--id", "build"], directory: dir), 0)
        XCTAssertEqual(dir.read("build")?.state, .done)
        XCTAssertEqual(AgentCLI.run(["remove", "--id", "build"], directory: dir), 0)
        XCTAssertNil(dir.read("build"))
    }

    func testMissingIdIsAnError() {
        XCTAssertEqual(AgentCLI.run(["update", "--title", "x"], directory: dir), 1)
        XCTAssertEqual(AgentCLI.run([], directory: dir), 1)
    }

    func testIdsAreSanitizedForFileNames() {
        XCTAssertEqual(AgentDirectory.safeFileName("../../etc/passwd"), ".._.._etc_passwd")
        XCTAssertEqual(AgentDirectory.safeFileName(""), "agent")
        XCTAssertEqual(dir.fileURL("a/b").deletingLastPathComponent().standardizedFileURL.path, dir.url.standardizedFileURL.path, "never escapes the agents folder")
    }

    func testPruneDropsOldFinishedOnly() throws {
        let old = Date().addingTimeInterval(-2 * 86_400)
        try dir.write(AgentStatus(id: "old", state: .done, startedAt: old, updatedAt: old))
        try dir.write(AgentStatus(id: "oldrun", state: .running, startedAt: old, updatedAt: old))
        dir.prune()
        XCTAssertNil(dir.read("old"))
        XCTAssertNotNil(dir.read("oldrun"))
    }
}

final class ClaudeHooksInstallerTests: XCTestCase {
    func testInstallAddsAllEventsAndKeepsOtherSettings() {
        let existing: [String: Any] = ["model": "opus", "hooks": ["Stop": [["hooks": [["type": "command", "command": "say done"]]]]]]
        let out = ClaudeHooksInstaller.apply(to: existing, install: true, command: "smartnotch agent hook")
        XCTAssertEqual(out["model"] as? String, "opus")
        let hooks = out["hooks"] as! [String: Any]
        for e in ClaudeHooksInstaller.events { XCTAssertNotNil(hooks[e], e) }
        let stop = hooks["Stop"] as! [[String: Any]]
        XCTAssertEqual(stop.count, 2, "the user's own Stop hook is kept")
        let pre = (hooks["PreToolUse"] as! [[String: Any]]).first!
        XCTAssertEqual(pre["matcher"] as? String, "*")
    }

    func testInstallIsIdempotentAndUninstallRestores() {
        let existing: [String: Any] = ["hooks": ["Stop": [["hooks": [["type": "command", "command": "say done"]]]]]]
        let once = ClaudeHooksInstaller.apply(to: existing, install: true, command: "smartnotch agent hook")
        let twice = ClaudeHooksInstaller.apply(to: once, install: true, command: "smartnotch agent hook")
        XCTAssertEqual(((twice["hooks"] as! [String: Any])["Stop"] as! [[String: Any]]).count, 2)
        let removed = ClaudeHooksInstaller.apply(to: twice, install: false, command: "smartnotch agent hook")
        let hooks = removed["hooks"] as! [String: Any]
        XCTAssertEqual(Set(hooks.keys), ["Stop"])
        XCTAssertEqual((hooks["Stop"] as! [[String: Any]]).count, 1)
        let empty = ClaudeHooksInstaller.apply(to: [:], install: false, command: "x agent hook")
        XCTAssertNil(empty["hooks"])
    }
}

final class AgentConfigTests: XCTestCase {
    func testMigrationAddsAgentsTabAfterStats() throws {
        let v1 = #"{"version":1,"slots":{"expandedTabs":["nowPlaying","stats","shelf"]}}"#
        let c = try ConfigMigrator.decode(Data(v1.utf8))
        XCTAssertEqual(c.workspace.pages.map(\.id), ["nowPlaying", "stats", "agents", "messages", "mail", "shelf"])
        XCTAssertEqual(c.version, DisplayConfig.currentVersion)
    }

    func testMigrationLeavesV2Alone() throws {
        let v2 = #"{"version":3,"slots":{"expandedTabs":["nowPlaying"]}}"#
        XCTAssertEqual(try ConfigMigrator.decode(Data(v2.utf8)).workspace.pages.map(\.id), ["nowPlaying"], "a later removal sticks")
    }

    func testDefaults() {
        let e = DisplayConfig().extras
        XCTAssertTrue(e.agents); XCTAssertTrue(e.agentAlerts); XCTAssertTrue(e.agentsInRotation)
        XCTAssertTrue(Workspace.default.contains(.agents))
    }

    @MainActor func testAgentsWingLiveOnlyWhenActive() {
        var c = DisplayConfig(); c.slots.rightWing = .agents
        XCTAssertFalse(WingPlanner.plan(config: c, state: RuntimeState()).rightLive)
        XCTAssertTrue(WingPlanner.plan(config: c, state: RuntimeState(agentsActive: true)).rightLive,
                      "exempt from 'only while playing', like the timer")
        c.extras.agents = false
        XCTAssertFalse(WingPlanner.plan(config: c, state: RuntimeState(agentsActive: true)).rightLive)
    }
}

@MainActor
final class AgentStoreTests: XCTestCase {
    private var dir: AgentDirectory!
    override func setUpWithError() throws {
        dir = AgentDirectory(url: FileManager.default.temporaryDirectory.appendingPathComponent("sn-store-\(UUID().uuidString)"))
    }
    override func tearDown() { try? FileManager.default.removeItem(at: dir.url) }

    func testTransitionsAlertButInitialStateDoesNot() throws {
        try dir.write(AgentStatus(id: "a", state: .done))          // already finished at launch: no alert
        let store = AgentStore(directory: dir)
        var events: [AgentStatus.State] = []
        store.onTransition = { events.append($0.state) }
        store.setEnabled(true)
        XCTAssertTrue(events.isEmpty)

        try dir.write(AgentStatus(id: "b", state: .running)); store.reload()
        try dir.write(AgentStatus(id: "b", state: .waiting)); store.reload()
        try dir.write(AgentStatus(id: "b", state: .running)); store.reload()
        try dir.write(AgentStatus(id: "b", state: .done)); store.reload()
        store.reload()                                              // no change: no repeat alert
        XCTAssertEqual(events, [.waiting, .done])
        XCTAssertTrue(store.isActive)
    }

    func testWatcherPicksUpNewFiles() async throws {
        let store = AgentStore(directory: dir)
        store.setEnabled(true)
        XCTAssertFalse(store.isActive)
        try dir.write(AgentStatus(id: "w", state: .running, detail: "Thinking…"))
        for _ in 0..<40 where !store.isActive { try await Task.sleep(nanoseconds: 50_000_000) }
        XCTAssertTrue(store.isActive, "the directory watcher reloads without polling")
        store.setEnabled(false)
        XCTAssertTrue(store.agents.isEmpty)
    }
}

final class AgentProviderTests: XCTestCase {
    private func decode(_ json: String) throws -> AgentStatus {
        let d = JSONDecoder(); d.dateDecodingStrategy = .iso8601
        return try d.decode(AgentStatus.self, from: Data(json.utf8))
    }

    func testDecodesProviderAndAliases() throws {
        XCTAssertEqual(try decode(#"{"id":"a","provider":"claude"}"#).provider, .claude)
        XCTAssertEqual(try decode(#"{"id":"a","provider":"Codex"}"#).provider, .openai)
        XCTAssertEqual(try decode(#"{"id":"a","provider":"antigravity"}"#).provider, .google)
        XCTAssertEqual(try decode(#"{"id":"a","provider":"gemini"}"#).provider, .google)
        XCTAssertEqual(try decode(#"{"id":"a","provider":"cursor"}"#).provider, .cursor)
    }

    func testOldFilesAndOddValuesStillDecode() throws {
        let old = try decode(#"{"id":"x","name":"Claude Code","status":"running","detail":"Reading a"}"#)
        XCTAssertNil(old.provider)
        XCTAssertEqual(old.resolvedProvider, .claude, "guessed from the name")
        XCTAssertEqual(old.history, [])
        XCTAssertFalse(old.thinking)
        XCTAssertNil(old.thought)
        let odd = try decode(#"{"id":"y","provider":"mystery-ai","history":7,"thinking":"yes"}"#)
        XCTAssertNil(odd.provider, "unknown provider ⇒ guessed instead, never a decode failure")
        XCTAssertEqual(odd.resolvedProvider, .other)
        XCTAssertEqual(try decode(#"{"id":"z","provider":42}"#).resolvedProvider, .other)
    }

    func testRoundTripKeepsNewFields() throws {
        let dir = AgentDirectory(url: FileManager.default.temporaryDirectory.appendingPathComponent("sn-agents-\(UUID().uuidString)"))
        defer { try? FileManager.default.removeItem(at: dir.url) }
        try dir.write(AgentStatus(id: "r", provider: .openai, history: ["a", "b"], thinking: true, thought: "hmm"))
        let back = try XCTUnwrap(dir.read("r"))
        XCTAssertEqual(back.provider, .openai); XCTAssertEqual(back.history, ["a", "b"])
        XCTAssertTrue(back.thinking); XCTAssertEqual(back.thought, "hmm")
    }

    func testGuessFromNameOrId() {
        XCTAssertEqual(AgentProvider.guess(name: "Claude Code", id: nil), .claude)
        XCTAssertEqual(AgentProvider.guess(name: "Agent", id: "codex-1234"), .openai)
        XCTAssertEqual(AgentProvider.guess(name: "OpenAI Codex", id: nil), .openai)
        XCTAssertEqual(AgentProvider.guess(name: "ChatGPT agent", id: nil), .openai)
        XCTAssertEqual(AgentProvider.guess(name: "Antigravity", id: nil), .google)
        XCTAssertEqual(AgentProvider.guess(name: "Gemini CLI", id: nil), .google)
        XCTAssertEqual(AgentProvider.guess(name: "Cursor Agent", id: nil), .cursor)
        XCTAssertEqual(AgentProvider.guess(name: "Build", id: "nightly"), .other)
        XCTAssertEqual(AgentProvider.guess(name: nil, id: nil), .other)
        XCTAssertEqual(AgentStatus(id: "claude-x", name: "Build").resolvedProvider, .claude, "falls back to the id")
        XCTAssertEqual(AgentStatus(id: "claude-x", name: "Codex").resolvedProvider, .openai, "name wins over id")
        XCTAssertEqual(AgentStatus(id: "x", name: "Claude Code", provider: .cursor).resolvedProvider, .cursor, "explicit wins")
        XCTAssertNil(AgentProvider(alias: "  "))
    }

    func testStepHistory() {
        var a = AgentStatus(id: "h", detail: "Thinking…")
        a.record(step: "Reading a")
        XCTAssertEqual(a.history, [], "placeholders aren't history")
        a.record(step: "Reading a")
        a.record(step: "Editing b")
        XCTAssertEqual(a.history, ["Reading a"])
        for i in 0..<10 { a.record(step: "Step \(i)") }
        XCTAssertEqual(a.history.count, AgentStatus.historyLimit)
        XCTAssertEqual(a.history.last, "Step 8")
        XCTAssertEqual(a.detail, "Step 9")
    }
}

final class AgentThinkingTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 3_000_000)
    private func payload(_ event: String, _ extra: [String: Any] = [:]) -> [String: Any] {
        ["hook_event_name": event, "session_id": "s1", "cwd": "/Users/me/code/app"].merging(extra) { $1 }
    }
    private func written(_ action: AgentHookMapper.Action) -> AgentStatus? {
        if case .write(let a) = action { return a }; return nil
    }

    func testHooksMarkClaudeAndTrackThinking() throws {
        var a = try XCTUnwrap(written(AgentHookMapper.map(payload("UserPromptSubmit", ["prompt": "x"]), existing: nil, now: now)))
        XCTAssertEqual(a.provider, .claude)
        XCTAssertTrue(a.thinking, "a prompt starts with thinking")
        a = try XCTUnwrap(written(AgentHookMapper.map(payload("PreToolUse", ["tool_name": "Read", "tool_input": ["file_path": "/a/X.swift"]]),
                                                     existing: a, thought: "Let me look at X first.", now: now)))
        XCTAssertFalse(a.thinking)
        XCTAssertEqual(a.thought, "Let me look at X first.")
        a = try XCTUnwrap(written(AgentHookMapper.map(payload("PostToolUse"), existing: a, now: now)))
        XCTAssertTrue(a.thinking, "back to thinking after a tool")
        XCTAssertEqual(a.thought, "Let me look at X first.", "nil thought keeps the old one")
        a = try XCTUnwrap(written(AgentHookMapper.map(payload("PreToolUse", ["tool_name": "Edit", "tool_input": ["file_path": "/a/Y.swift"]]), existing: a, now: now)))
        XCTAssertEqual(a.history, ["Reading X.swift"])
        a = try XCTUnwrap(written(AgentHookMapper.map(payload("Stop"), existing: a, thought: "Done: Y now uses X.", now: now)))
        XCTAssertFalse(a.thinking)
        XCTAssertEqual(a.thought, "Done: Y now uses X.")
        XCTAssertEqual(a.history, ["Reading X.swift", "Editing Y.swift"])
        XCTAssertEqual(AgentHookMapper.map(payload("PostToolUse"), existing: nil, now: now), .ignore)
    }

    func testLatestThoughtFromTranscript() {
        let lines = [
            #"{"type":"user","message":{"content":"hi"}}"#,
            #"{"type":"assistant","message":{"content":[{"type":"text","text":"Old note"}]}}"#,
            ###"{"type":"assistant","message":{"content":[{"type":"thinking","thinking":"## Plan\nThe **cache** misses on `reload`,\n  so I'll check   the key."},{"type":"tool_use","name":"Read"}]}}"###,
            #"{"type":"assistant","message":{"content":[{"type":"thinking","thinking":""}]}}"#,
            #"{"type":"user","message":{"content":[{"type":"tool_result"}]}}"#,
            "not json",
        ].joined(separator: "\n")
        XCTAssertEqual(AgentHookMapper.latestThought(jsonl: lines), "Plan The cache misses on reload, so I'll check the key.",
                       "newest non-empty block, flattened; empty (redacted) thinking skipped")
        XCTAssertEqual(AgentHookMapper.latestThought(jsonl: lines, limit: 10), "Plan The…")
        XCTAssertNil(AgentHookMapper.latestThought(jsonl: #"{"type":"user"}"#))
        XCTAssertEqual(AgentHookMapper.flatten("C# is fine"), "C# is fine")
    }

    func testTranscriptTailSkipsPartialLine() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("sn-transcript-\(UUID().uuidString).jsonl")
        defer { try? FileManager.default.removeItem(at: url) }
        let filler = String(repeating: #"{"type":"assistant","message":{"content":[{"type":"text","text":"early"}]}}"# + "\n", count: 50)
        try (filler + #"{"type":"assistant","message":{"content":[{"type":"text","text":"latest ✓"}]}}"# + "\n").write(to: url, atomically: true, encoding: .utf8)
        XCTAssertEqual(AgentHookMapper.latestThought(transcriptAt: url.path, tailBytes: 300), "latest ✓")
        XCTAssertNil(AgentHookMapper.latestThought(transcriptAt: "/nonexistent/x.jsonl"))
    }
}

final class AgentCLIProviderTests: XCTestCase {
    private var dir: AgentDirectory!
    override func setUpWithError() throws {
        dir = AgentDirectory(url: FileManager.default.temporaryDirectory.appendingPathComponent("sn-agents-\(UUID().uuidString)"))
    }
    override func tearDown() { try? FileManager.default.removeItem(at: dir.url) }

    func testProviderFlag() {
        XCTAssertEqual(AgentCLI.run(["update", "--id", "j", "--provider", "codex", "--title", "T"], directory: dir), 0)
        XCTAssertEqual(dir.read("j")?.provider, .openai)
        XCTAssertEqual(AgentCLI.run(["update", "--id", "j", "--provider", "Antigravity"], directory: dir), 0)
        XCTAssertEqual(dir.read("j")?.provider, .google)
        XCTAssertEqual(AgentCLI.run(["update", "--id", "j", "--provider", "nope"], directory: dir), 1, "unknown provider is an error")
        XCTAssertEqual(dir.read("j")?.provider, .google, "and changes nothing")
        XCTAssertEqual(AgentCLI.run(["update", "--id", "k", "--name", "Gemini CLI"], directory: dir), 0)
        XCTAssertNil(dir.read("k")?.provider)
        XCTAssertEqual(dir.read("k")?.resolvedProvider, .google, "no flag ⇒ guessed")
    }

    func testThinkingThoughtAndHistoryFlags() {
        XCTAssertEqual(AgentCLI.run(["update", "--id", "t", "--detail", "Fetching", "--thinking", "true", "--thought", "Which mirror is fastest?"], directory: dir), 0)
        var a = dir.read("t")
        XCTAssertEqual(a?.thinking, true); XCTAssertEqual(a?.thought, "Which mirror is fastest?")
        XCTAssertEqual(AgentCLI.run(["update", "--id", "t", "--detail", "Unpacking"], directory: dir), 0)
        a = dir.read("t")
        XCTAssertEqual(a?.thinking, false, "a new step ends thinking")
        XCTAssertEqual(a?.history, ["Fetching"])
        XCTAssertEqual(AgentCLI.run(["done", "--id", "t"], directory: dir), 0)
        XCTAssertEqual(dir.read("t")?.history, ["Fetching", "Unpacking"])
    }
}

final class AgentsPageTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 4_000_000)
    private func agent(_ id: String, _ state: AgentStatus.State = .running, started: TimeInterval = 660, updated: TimeInterval = 0) -> AgentStatus {
        AgentStatus(id: id, name: "Claude Code", title: "Add a view", project: "app", state: state,
                    startedAt: now.addingTimeInterval(-started), updatedAt: now.addingTimeInterval(-updated))
    }

    func testListKeepsItsOrderAsAgentsReport() {
        var a = agent("a", started: 100, updated: 50), b = agent("b", started: 200, updated: 5)
        XCTAssertEqual(AgentLogic.listed([a, b], now: now).map(\.id), ["a", "b"])
        a.updatedAt = now.addingTimeInterval(-90); b.updatedAt = now
        XCTAssertEqual(AgentLogic.listed([b, a], now: now).map(\.id), ["a", "b"], "a new step doesn't move a row")
        XCTAssertEqual(AgentLogic.listed([a, b, agent("w", .waiting, started: 900)], now: now).first?.id, "w", "needs you still comes first")
    }

    func testSelectionFollowsTheFirstUntilYouPick() {
        let list = [agent("w", .waiting), agent("a")]
        XCTAssertEqual(AgentLogic.selected(nil, in: list)?.id, "w")
        XCTAssertEqual(AgentLogic.selected("a", in: list)?.id, "a")
        XCTAssertEqual(AgentLogic.selected("gone", in: list)?.id, "w", "a finished agent that aged out")
        XCTAssertNil(AgentLogic.selected("a", in: []))
    }

    func testStoryPerState() {
        var a = agent("a")
        a.detail = "Editing View.swift"
        XCTAssertEqual(AgentStory(a, now: now).headline, "Editing View.swift")
        XCTAssertEqual(AgentStory(a, now: now).who, "Claude Code, 11 min in")
        a.detail = "Thinking…"
        XCTAssertEqual(AgentStory(a, now: now).headline, "Thinking")
        a = agent("a", .waiting); a.detail = "Allow running the tests?"
        XCTAssertEqual(AgentStory(a, now: now).headline, "Allow running the tests?")
        a = agent("a", .done, updated: 60); a.detail = "Finished"; a.steps = 1
        XCTAssertEqual(AgentStory(a, now: now).headline, "Finished in 10 min")
        XCTAssertEqual(AgentStory(a, now: now).who, "Claude Code, 1 step")
        a = agent("a", .failed); a.detail = "Failed"
        XCTAssertEqual(AgentStory(a, now: now).headline, "Failed after 11 min")
        XCTAssertEqual(AgentStory(agent("a", started: 9000, updated: 1500), now: now).headline, "No updates for 25 min")
    }

    func testFinishedStepsReadInThePast() {
        XCTAssertEqual(AgentStory.past("Reading A.swift"), "Read A.swift")
        XCTAssertEqual(AgentStory.past("Searching the code"), "Searched the code")
        XCTAssertEqual(AgentStory.past("Run the tests"), "Run the tests", "an agent's own words are left alone")
        var a = agent("a"); a.history = ["1", "2", "3", "4"]
        XCTAssertEqual(AgentStory(a, now: now).steps, ["2", "3", "4"])
    }

    func testDurations() {
        XCTAssertEqual(AgentStory.duration(43), "43 sec")
        XCTAssertEqual(AgentStory.duration(3600), "1 hr")
        XCTAssertEqual(AgentStory.duration(3725), "1 hr 2 min")
    }

    func testReportingRemembersTheAppItRunsIn() throws {
        let dir = AgentDirectory(url: FileManager.default.temporaryDirectory.appendingPathComponent("sn-agents-\(UUID().uuidString)"))
        defer { try? FileManager.default.removeItem(at: dir.url) }
        _ = AgentCLI.run(["update", "--id", "x"], directory: dir, environment: ["__CFBundleIdentifier": "com.apple.Terminal"])
        XCTAssertEqual(dir.read("x")?.app, "com.apple.Terminal")
        _ = AgentCLI.run(["done", "--id", "x"], directory: dir, environment: [:])
        XCTAssertEqual(dir.read("x")?.app, "com.apple.Terminal", "kept when a later report doesn't know")
    }

    func testKnowsWhetherHooksAreInstalled() {
        XCTAssertFalse(ClaudeHooksInstaller.isInstalled(in: [:]))
        var settings = ClaudeHooksInstaller.apply(to: [:], install: true, command: "'/x/smartnotch' agent hook")
        XCTAssertTrue(ClaudeHooksInstaller.isInstalled(in: settings))
        var hooks = settings["hooks"] as! [String: Any]
        hooks.removeValue(forKey: "PostToolUse"); settings["hooks"] = hooks
        XCTAssertFalse(ClaudeHooksInstaller.isInstalled(in: settings), "an older install is missing a hook")
    }

    func testOnlyTheFullPageIsTaller() {
        XCTAssertEqual(WidgetCatalog.height(.agents, size: .full), .extraTall)
        XCTAssertEqual(WidgetCatalog.height(.agents, size: .large), .regular)
    }
}
