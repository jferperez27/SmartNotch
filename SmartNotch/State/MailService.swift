import Foundation
import Combine

/// Wraps a `MailProvider`: publishes the unread list and the account, runs triage actions
/// optimistically, and reports each newly arrived message once.
@MainActor
final class MailService: ObservableObject {
    @Published private(set) var items: [MailItem] = []
    @Published private(set) var account: MailAccount = .signedOut
    @Published var lastError: String?
    /// Message the tab should select next (set when new mail is announced).
    @Published var focusID: String?
    /// Ids being acted on, so their rows can show progress.
    @Published private(set) var busy: Set<String> = []

    private(set) var provider: MailProvider
    private var cancellable: AnyCancellable?
    private(set) var isRunning = false
    /// Ids seen so far; nil until the first list arrives (which never alerts).
    private var seen: Set<String>?

    var onArrival: ((MailItem) -> Void)?

    init(provider: MailProvider) { self.provider = provider }

    func setEnabled(_ on: Bool) {
        guard on != isRunning else { return }
        isRunning = on
        if on {
            cancellable = provider.updates.sink { [weak self] in self?.pull() }
            provider.start()
        } else {
            provider.stop()
            cancellable = nil
            items = []; seen = nil
        }
    }

    func use(_ newProvider: MailProvider) {
        let was = isRunning
        setEnabled(false)
        provider = newProvider
        setEnabled(was)
    }

    func refresh() { if isRunning { provider.refresh() } }
    func signIn() { provider.signIn() }
    func signOut() { provider.signOut(); seen = nil }

    private func pull() {
        account = provider.account
        let new = provider.items
        if account.email == nil { seen = nil }
        for item in Self.arrivals(new, seen: seen) { onArrival?(item) }
        if account.email != nil { seen = (seen ?? []).union(new.map(\.id)) }
        items = new
    }

    /// Items not seen before, oldest first; nothing on the first list.
    static func arrivals(_ items: [MailItem], seen: Set<String>?) -> [MailItem] {
        guard let seen else { return [] }
        return items.filter { !seen.contains($0.id) }.sorted { $0.date < $1.date }
    }

    func perform(_ action: MailAction, on item: MailItem) async {
        busy.insert(item.id)
        defer { busy.remove(item.id) }
        do { try await provider.perform(action, on: item); lastError = nil }
        catch { lastError = String(describing: error) }
    }

    func reply(_ text: String, to item: MailItem) async -> Bool {
        let body = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !body.isEmpty else { return false }
        busy.insert(item.id)
        defer { busy.remove(item.id) }
        do { try await provider.reply(body, to: item); lastError = nil; return true }
        catch { lastError = String(describing: error); return false }
    }

    func open(_ item: MailItem) { provider.open(item) }
}
