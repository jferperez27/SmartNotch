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
        XCTAssertEqual(c.slots.expandedTabs, [.nowPlaying, .stats, .agents, .messages, .mail, .shelf])
        XCTAssertEqual(c.version, DisplayConfig.currentVersion)
    }

    func testMigrationLeavesV2Alone() throws {
        let v2 = #"{"version":3,"slots":{"expandedTabs":["nowPlaying"]}}"#
        XCTAssertEqual(try ConfigMigrator.decode(Data(v2.utf8)).slots.expandedTabs, [.nowPlaying], "a later removal sticks")
    }

    func testDefaults() {
        let e = DisplayConfig().extras
        XCTAssertTrue(e.agents); XCTAssertTrue(e.agentAlerts); XCTAssertTrue(e.agentsInRotation)
        XCTAssertTrue(DisplayConfig.Slots.defaultTabs.contains(.agents))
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
