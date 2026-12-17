import Foundation
import Combine

/// Wraps a `MessagesProvider`: publishes conversations, sends replies, and reports each newly
/// arrived incoming message once (so the notch can announce it).
@MainActor
final class MessagesService: ObservableObject {
    @Published private(set) var threads: [ChatThread] = []
    @Published private(set) var access: MessagesAccess = .unknown
    @Published private(set) var sending: String?
    @Published var lastError: String?
    /// Conversation the tab should select next (set when a new message is announced).
    @Published var focusID: String?

    private(set) var provider: MessagesProvider
    private var cancellable: AnyCancellable?
    private(set) var isRunning = false
    /// Highest incoming message id already seen; nil until the first read (which never alerts).
    private var newestSeen: Int64?

    /// A new incoming message arrived (thread, message).
    var onIncoming: ((ChatThread, ChatMessage) -> Void)?

    var unreadTotal: Int { threads.reduce(0) { $0 + $1.unread } }

    init(provider: MessagesProvider) { self.provider = provider }

    func setEnabled(_ on: Bool) {
        guard on != isRunning else { return }
        isRunning = on
        if on {
            cancellable = provider.updates.sink { [weak self] in self?.pull() }
            provider.start()
        } else {
            provider.stop()
            cancellable = nil
            threads = []; access = .unknown; newestSeen = nil
        }
    }

    func use(_ newProvider: MessagesProvider) {
        let was = isRunning
        setEnabled(false)
        provider = newProvider
        setEnabled(was)
    }

    func refresh() { if isRunning { provider.refresh() } }

    private func pull() {
        let new = provider.threads
        access = provider.access
        for (thread, msg) in Self.arrivals(in: new, after: newestSeen) { onIncoming?(thread, msg) }
        newestSeen = Self.newestIncoming(new) ?? newestSeen
        threads = new
    }

    /// Incoming messages newer than `seen`, oldest first. Nothing on the first read.
    static func arrivals(in threads: [ChatThread], after seen: Int64?) -> [(ChatThread, ChatMessage)] {
        guard let seen else { return [] }
        return threads.flatMap { t in t.messages.filter { !$0.isFromMe && $0.id > seen }.map { (t, $0) } }
            .sorted { $0.1.id < $1.1.id }
    }

    static func newestIncoming(_ threads: [ChatThread]) -> Int64? {
        threads.flatMap(\.messages).filter { !$0.isFromMe }.map(\.id).max()
    }

    func send(_ text: String, to thread: ChatThread) async -> Bool {
        sending = thread.id
        defer { sending = nil }
        do {
            try await provider.send(text, to: thread)
            lastError = nil
            return true
        } catch {
            lastError = (error as? MessageSendError)?.description ?? error.localizedDescription
            return false
        }
    }

    func open(_ thread: ChatThread) { provider.open(thread) }
}
