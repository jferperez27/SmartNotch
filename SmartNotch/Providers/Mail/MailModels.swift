import Foundation
import Combine

/// One email, as much as the notch needs of it.
struct MailItem: Identifiable, Equatable {
    let id: String
    let threadID: String
    var fromName: String
    var fromEmail: String
    var subject: String
    var snippet: String
    var date: Date
    var isUnread = true
    var isStarred = false
    var isImportant = false
    /// For replies: the message's own Message-ID, its References chain and Reply-To.
    var messageIDHeader: String? = nil
    var references: String? = nil
    var replyTo: String? = nil

    var sender: String { fromName.isEmpty ? fromEmail : fromName }
    var initials: String { MessageText.initials(sender) }
}

enum MailAccount: Equatable {
    /// No OAuth client configured yet.
    case needsSetup
    case signedOut
    case signingIn
    case signedIn(email: String)
    case failed(String)

    var email: String? { if case .signedIn(let e) = self { return e }; return nil }
}

enum MailAction: Equatable { case archive, markRead, star, unstar, trash }

/// Where mail comes from. Must not touch the network or the keychain until `start()`.
@MainActor
protocol MailProvider: AnyObject {
    var items: [MailItem] { get }
    var account: MailAccount { get }
    var updates: AnyPublisher<Void, Never> { get }
    func start()
    func stop()
    func refresh()
    func signIn()
    func signOut()
    func perform(_ action: MailAction, on item: MailItem) async throws
    func reply(_ text: String, to item: MailItem) async throws
    func open(_ item: MailItem)
}

/// Fictional inbox for demos, screenshots and tests.
@MainActor
final class MockMailProvider: MailProvider {
    private(set) var items: [MailItem] = []
    var account: MailAccount = .signedIn(email: "alex@example.com")
    private let subject = PassthroughSubject<Void, Never>()
    var updates: AnyPublisher<Void, Never> { subject.eraseToAnyPublisher() }
    private(set) var performed: [(MailAction, String)] = []
    private(set) var replies: [(String, String)] = []
    private var counter = 0

    init(seed: Bool = true) {
        guard seed else { return }
        let now = Date()
        items = [
            MailItem(id: "m1", threadID: "t1", fromName: "Priya Raman", fromEmail: "priya@northwind.example",
                     subject: "Q1 roadmap review: notes before Thursday",
                     snippet: "Hi Alex, I pulled together the open questions from last week. Could you take a look at section 3 before we meet? The sync budget is the main one.",
                     date: now.addingTimeInterval(-4 * 60), isImportant: true),
            MailItem(id: "m2", threadID: "t2", fromName: "Fieldnote Studio", fromEmail: "hello@fieldnote.example",
                     subject: "Your invoice #2041 is ready", snippet: "Thanks for your order. Your invoice for December is attached, payment is due in 14 days.",
                     date: now.addingTimeInterval(-47 * 60)),
            MailItem(id: "m3", threadID: "t3", fromName: "Jonas Weber", fromEmail: "jonas@example.com",
                     subject: "Photos from the weekend", snippet: "Finally sorted through them, here's the shared album. The one at the lake is my favorite.",
                     date: now.addingTimeInterval(-3 * 3600), isStarred: true),
        ]
    }

    func start() { subject.send() }
    func stop() {}
    func refresh() { subject.send() }
    func signIn() { account = .signedIn(email: "alex@example.com"); subject.send() }
    func signOut() { account = .signedOut; subject.send() }

    func perform(_ action: MailAction, on item: MailItem) async throws {
        performed.append((action, item.id))
        switch action {
        case .archive, .markRead, .trash: items.removeAll { $0.id == item.id }
        case .star: if let i = items.firstIndex(where: { $0.id == item.id }) { items[i].isStarred = true }
        case .unstar: if let i = items.firstIndex(where: { $0.id == item.id }) { items[i].isStarred = false }
        }
        subject.send()
    }

    func reply(_ text: String, to item: MailItem) async throws {
        replies.append((item.id, text))
        items.removeAll { $0.id == item.id }
        subject.send()
    }

    func open(_ item: MailItem) {}

    func receive(from name: String, subject s: String, snippet: String) {
        counter += 1
        items.insert(MailItem(id: "new\(counter)", threadID: "nt\(counter)", fromName: name,
                              fromEmail: "\(name.lowercased().filter(\.isLetter))@example.com",
                              subject: s, snippet: snippet, date: Date()), at: 0)
        subject.send()
    }
}
