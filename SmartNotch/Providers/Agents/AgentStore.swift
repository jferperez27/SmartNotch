import Foundation
import Combine

/// Watches the agents folder and publishes what's in it. Event-driven (a directory watcher);
/// a slow tick runs only while agents are on screen, to age out finished ones.
@MainActor
final class AgentStore: ObservableObject {
    @Published private(set) var agents: [AgentStatus] = []
    /// Anything worth showing right now.
    @Published private(set) var isActive = false

    /// The agent clicked in the Agents page's list (nil: the page picks). Forgotten when it closes.
    @Published var picked: String?

    /// An agent just started waiting for you, finished, or failed.
    var onTransition: ((AgentStatus) -> Void)?

    let directory: AgentDirectory
    var now: () -> Date = Date.init
    private(set) var isRunning = false
    private var source: DispatchSourceFileSystemObject?
    private var debounce: Task<Void, Never>?
    private var tick: Timer?
    /// Last seen state per agent; nil until the first load so existing files don't alert.
    private var known: [String: AgentStatus.State]?

    init(directory: AgentDirectory = .default) { self.directory = directory }

    var visible: [AgentStatus] { AgentLogic.visible(agents, now: now()) }

    func setEnabled(_ on: Bool) {
        guard on != isRunning else { return }
        isRunning = on
        if on {
            try? FileManager.default.createDirectory(at: directory.url, withIntermediateDirectories: true)
            directory.prune(now: now())
            known = nil
            reload()
            watch()
        } else {
            source?.cancel(); source = nil
            debounce?.cancel(); debounce = nil
            tick?.invalidate(); tick = nil
            agents = []; isActive = false; known = nil
        }
    }

    func reload() {
        let loaded = directory.all()
        if let known {
            for a in loaded where known[a.id] != a.state && a.state != .running {
                // Only real transitions (seen before in another state), not agents that appear already finished.
                if known[a.id] != nil { onTransition?(a) }
            }
        }
        known = Dictionary(loaded.map { ($0.id, $0.state) }, uniquingKeysWith: { $1 })
        agents = loaded
        refreshActivity()
    }

    private func refreshActivity() {
        let active = AgentLogic.isActive(agents, now: now())
        if active != isActive { isActive = active }
        if active, tick == nil {
            tick = Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.objectWillChange.send()   // elapsed times, stale state
                    self?.refreshActivity()
                }
            }
        } else if !active {
            tick?.invalidate(); tick = nil
        }
    }

    private func watch() {
        let fd = open(directory.url.path, O_EVTONLY)
        guard fd >= 0 else { return }
        let src = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd, eventMask: [.write, .delete, .rename, .extend], queue: .main)
        src.setEventHandler { [weak self] in
            MainActor.assumeIsolated { self?.scheduleReload() }
        }
        src.setCancelHandler { close(fd) }
        src.resume()
        source = src
    }

    /// Writes arrive in bursts (temp file + rename); settle briefly.
    private func scheduleReload() {
        debounce?.cancel()
        debounce = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 60_000_000)
            guard !Task.isCancelled else { return }
            self?.reload()
        }
    }
}
