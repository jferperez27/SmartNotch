import Foundation

/// Turns a Claude Code hook payload (JSON on stdin) into an agent status update. Pure.
///
/// UserPromptSubmit → a new task starts (running, title = prompt)
/// PreToolUse       → current step ("Editing X", "Running tests"…); TodoWrite gives real progress
/// Notification     → waiting for you (permission prompt, idle input)
/// Stop             → done
/// SessionEnd       → removed
enum AgentHookMapper {
    enum Action: Equatable {
        case write(AgentStatus)
        case remove(String)
        case ignore
    }

    static func map(_ payload: [String: Any], existing: AgentStatus?, now: Date = Date()) -> Action {
        guard let event = payload["hook_event_name"] as? String,
              let session = payload["session_id"] as? String, !session.isEmpty else { return .ignore }
        let project = (payload["cwd"] as? String).map { URL(fileURLWithPath: $0).lastPathComponent }
        var a = existing ?? AgentStatus(id: session, name: "Claude Code", project: project, startedAt: now, updatedAt: now)
        if let project { a.project = project }
        a.updatedAt = now

        switch event {
        case "UserPromptSubmit":
            a.state = .running
            a.title = summarize(payload["prompt"] as? String) ?? a.title
            a.detail = "Thinking…"
            a.startedAt = now
            a.steps = 0
            a.completed = nil; a.total = nil; a.progress = nil
        case "PreToolUse":
            // A tool call without a prompt we saw (e.g. hooks installed mid-session) still counts.
            if a.state != .running { a.state = .running; if existing == nil || existing?.state == .done { a.startedAt = now } }
            a.steps += 1
            let tool = payload["tool_name"] as? String ?? "Tool"
            let input = payload["tool_input"] as? [String: Any] ?? [:]
            if let todo = todoProgress(tool: tool, input: input) {
                a.completed = todo.completed
                a.total = todo.total
                a.detail = todo.current ?? a.detail
            } else {
                a.detail = describe(tool: tool, input: input)
            }
        case "Notification":
            guard existing != nil else { return .ignore }   // don't create entries just for idle pings
            a.state = .waiting
            a.detail = summarize(payload["message"] as? String, limit: 60) ?? "Waiting for you"
        case "Stop":
            guard existing != nil else { return .ignore }
            a.state = .done
            a.detail = "Finished"
            if let t = a.total, t > 0 { a.completed = t }
        case "SessionEnd":
            return .remove(session)
        default:
            return .ignore
        }
        return .write(a)
    }

    /// First line of a prompt, trimmed to fit the notch.
    static func summarize(_ text: String?, limit: Int = 80) -> String? {
        guard let line = text?.split(whereSeparator: \.isNewline).first(where: { !$0.trimmingCharacters(in: .whitespaces).isEmpty })
        else { return nil }
        let t = line.trimmingCharacters(in: .whitespaces)
        return t.count > limit ? String(t.prefix(limit - 1)) + "…" : t
    }

    static func describe(tool: String, input: [String: Any]) -> String {
        func file(_ key: String = "file_path") -> String? {
            (input[key] as? String).map { URL(fileURLWithPath: $0).lastPathComponent }
        }
        switch tool {
        case "Edit", "MultiEdit": return "Editing " + (file() ?? "a file")
        case "Write": return "Writing " + (file() ?? "a file")
        case "Read": return "Reading " + (file() ?? "a file")
        case "NotebookEdit": return "Editing " + (file("notebook_path") ?? "a notebook")
        case "Bash":
            if let d = input["description"] as? String, !d.isEmpty { return summarize(d, limit: 50) ?? "Running a command" }
            return "Running " + (program(input["command"] as? String) ?? "a command")
        case "Grep", "Glob": return "Searching the code"
        case "WebFetch", "WebSearch": return "Reading the web"
        case "Task", "Agent": return "Working with a subagent"
        case "TodoWrite": return "Updating the plan"
        default:
            if tool.hasPrefix("mcp__") { return "Using " + (tool.split(separator: "_").last.map(String.init) ?? "a tool") }
            return tool
        }
    }

    /// The program a shell command runs: skips `VAR=value` prefixes, drops the path, caps length.
    static func program(_ command: String?) -> String? {
        guard let token = command?.split(whereSeparator: \.isWhitespace).first(where: { !$0.contains("=") }) else { return nil }
        let name = URL(fileURLWithPath: String(token)).lastPathComponent
        guard !name.isEmpty else { return nil }
        return name.count > 24 ? String(name.prefix(23)) + "…" : name
    }

    struct TodoProgress: Equatable { var completed: Int; var total: Int; var current: String? }

    /// Claude Code's todo list (`TodoWrite`): finished/total, and the item in progress.
    static func todoProgress(tool: String, input: [String: Any]) -> TodoProgress? {
        guard tool == "TodoWrite", let todos = input["todos"] as? [[String: Any]], !todos.isEmpty else { return nil }
        let done = todos.filter { ($0["status"] as? String) == "completed" }.count
        let current = todos.first { ($0["status"] as? String) == "in_progress" }
            .flatMap { ($0["activeForm"] as? String) ?? ($0["content"] as? String) }
        return TodoProgress(completed: done, total: todos.count, current: current.flatMap { summarize($0, limit: 60) })
    }
}

/// `SmartNotch agent …` — runs instead of the app when the binary gets the `agent` argument.
/// Never fails loudly from a hook: Claude Code must not be slowed or broken by the notch.
enum AgentCLI {
    static let usage = """
    usage: smartnotch agent <command> [options]

      update --id ID [--name N] [--title T] [--project P] [--status running|waiting|done|failed]
             [--detail D] [--progress 0..1] [--completed N --total N]
      done   --id ID [--detail D]          mark finished
      fail   --id ID [--detail D]          mark failed
      remove --id ID                       stop showing it
      clear                                remove every agent
      list                                 print current agents
      hook                                 read a Claude Code hook payload from stdin
      install-hooks | uninstall-hooks      add/remove SmartNotch hooks in ~/.claude/settings.json
    """

    static func run(_ args: [String], directory: AgentDirectory = .default, now: Date = Date()) -> Int32 {
        guard let command = args.first else { print(usage); return 1 }
        let opts = options(Array(args.dropFirst()))
        switch command {
        case "hook":
            let data = FileHandle.standardInput.readDataToEndOfFile()
            guard let payload = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return 0 }
            let existing = (payload["session_id"] as? String).flatMap(directory.read)
            switch AgentHookMapper.map(payload, existing: existing, now: now) {
            case .write(let a): try? directory.write(a)
            case .remove(let id): directory.remove(id)
            case .ignore: break
            }
            return 0
        case "update", "done", "fail":
            guard let id = opts["id"] else { print("--id is required"); return 1 }
            var a = directory.read(id) ?? AgentStatus(id: id, startedAt: now, updatedAt: now)
            if let v = opts["name"] { a.name = v }
            if let v = opts["title"] { a.title = v }
            if let v = opts["project"] { a.project = v }
            if let v = opts["detail"] { a.detail = v }
            if let v = opts["progress"].flatMap(Double.init) { a.progress = v }
            if let v = opts["completed"].flatMap(Int.init) { a.completed = v }
            if let v = opts["total"].flatMap(Int.init) { a.total = v }
            if let v = opts["status"].flatMap(AgentStatus.State.init) {
                if v == .running, a.state != .running { a.startedAt = now }
                a.state = v
            }
            if command == "done" { a.state = .done; a.detail = opts["detail"] ?? "Finished" }
            if command == "fail" { a.state = .failed; a.detail = opts["detail"] ?? "Failed" }
            a.updatedAt = now
            do { try directory.write(a) } catch { print("could not write: \(error.localizedDescription)"); return 1 }
            return 0
        case "remove":
            guard let id = opts["id"] else { print("--id is required"); return 1 }
            directory.remove(id); return 0
        case "clear":
            directory.all().forEach { directory.remove($0.id) }; return 0
        case "list":
            for a in AgentLogic.visible(directory.all(), now: now) {
                let p = AgentLogic.progressText(a).map { " \($0)" } ?? ""
                print("\(a.state.rawValue.padding(toLength: 8, withPad: " ", startingAt: 0)) \(a.name) · \(a.project ?? "-") · \(a.title ?? "")\(p) — \(a.detail ?? "")")
            }
            return 0
        case "install-hooks", "uninstall-hooks":
            return ClaudeHooksInstaller.run(install: command == "install-hooks", command: opts["command"])
        default:
            print(usage); return 1
        }
    }

    /// --key value pairs.
    static func options(_ args: [String]) -> [String: String] {
        var out: [String: String] = [:]
        var i = 0
        while i < args.count {
            if args[i].hasPrefix("--") {
                let key = String(args[i].dropFirst(2))
                if i + 1 < args.count, !args[i + 1].hasPrefix("--") { out[key] = args[i + 1]; i += 2; continue }
                out[key] = "true"
            }
            i += 1
        }
        return out
    }
}

/// Adds/removes SmartNotch's hooks in Claude Code's user settings, keeping a backup and leaving
/// every other setting and hook untouched.
enum ClaudeHooksInstaller {
    static let events = ["UserPromptSubmit", "PreToolUse", "Notification", "Stop", "SessionEnd"]
    static let marker = "agent hook"

    static var settingsURL: URL { FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".claude/settings.json") }

    /// The command Claude Code should run: the `smartnotch` launcher if installed, else this binary.
    static func defaultCommand() -> String {
        let launcher = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".local/bin/smartnotch").path
        if FileManager.default.isExecutableFile(atPath: launcher) { return "'\(launcher)' agent hook" }
        return "'\(Bundle.main.executablePath ?? "SmartNotch")' agent hook"
    }

    static func run(install: Bool, command: String?) -> Int32 {
        let url = settingsURL
        var settings: [String: Any] = [:]
        if let data = try? Data(contentsOf: url) {
            guard let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
                print("~/.claude/settings.json isn't valid JSON; not touching it."); return 1
            }
            settings = obj
            try? data.write(to: url.appendingPathExtension("smartnotch-backup"))
        }
        settings = apply(to: settings, install: install, command: command ?? defaultCommand())
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            let data = try JSONSerialization.data(withJSONObject: settings, options: [.prettyPrinted, .sortedKeys])
            try data.write(to: url, options: .atomic)
        } catch {
            print("could not write settings: \(error.localizedDescription)"); return 1
        }
        print(install ? "Installed SmartNotch hooks for Claude Code. Start a new Claude Code session to see agents in the notch."
                      : "Removed SmartNotch hooks from Claude Code.")
        return 0
    }

    /// Pure: returns settings with SmartNotch's hooks added (idempotent) or removed.
    static func apply(to settings: [String: Any], install: Bool, command: String) -> [String: Any] {
        var settings = settings
        var hooks = settings["hooks"] as? [String: Any] ?? [:]
        for event in events {
            var groups = hooks[event] as? [[String: Any]] ?? []
            // Drop any previous SmartNotch entry, keep everyone else's.
            groups = groups.compactMap { group in
                var g = group
                let inner = (g["hooks"] as? [[String: Any]] ?? []).filter { !(($0["command"] as? String) ?? "").contains(marker) }
                if inner.isEmpty { return nil }
                g["hooks"] = inner
                return g
            }
            if install {
                var group: [String: Any] = ["hooks": [["type": "command", "command": command, "timeout": 5]]]
                if event == "PreToolUse" { group["matcher"] = "*" }
                groups.append(group)
            }
            if groups.isEmpty { hooks.removeValue(forKey: event) } else { hooks[event] = groups }
        }
        if hooks.isEmpty { settings.removeValue(forKey: "hooks") } else { settings["hooks"] = hooks }
        return settings
    }
}
