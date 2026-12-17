import Foundation
import Combine

/// One message in a conversation.
struct ChatMessage: Identifiable, Equatable, Hashable {
    let id: Int64
    var text: String
    var date: Date
    var isFromMe: Bool
    /// Phone number or email of whoever sent it (nil when it's yours).
    var sender: String?
    var hasAttachment = false
    /// iMessage's optional subject line.
    var subject: String? = nil

    /// What a row shows for this message: its text, or what it carried.
    var preview: String {
        if !text.isEmpty { return text }
        return hasAttachment ? "Attachment" : "Message"
    }
}

enum ChatServiceKind: String, Equatable {
    case iMessage, sms, rcs

    init(raw: String?) {
        switch raw?.lowercased() {
        case "sms": self = .sms
        case "rcs": self = .rcs
        default: self = .iMessage
        }
    }
}

/// A conversation, newest message first.
struct ChatThread: Identifiable, Equatable {
    /// The chat's guid in chat.db (also its AppleScript `chat id`).
    let id: String
    /// Contact name, number, or a group's name / member list.
    var title: String
    /// Name the group was given, if any.
    var groupName: String?
    var isGroup: Bool
    var handles: [String]
    var service: ChatServiceKind
    var messages: [ChatMessage]
    var unread: Int
    /// Contact photo thumbnail for 1:1 chats.
    var avatar: Data?

    var last: ChatMessage? { messages.first }
    /// Initials for the avatar placeholder.
    var initials: String { MessageText.initials(title) }
}

enum MessagesAccess: Equatable {
    case unknown
    case granted
    /// chat.db is protected; the app needs Full Disk Access.
    case needsFullDiskAccess
}

enum MessageSendError: Error, Equatable, CustomStringConvertible {
    case empty
    case failed(String)
    var description: String {
        switch self {
        case .empty: return "Nothing to send"
        case .failed(let m): return m
        }
    }
}

/// Where conversations come from. Must do nothing (no disk, no prompts) until `start()`.
@MainActor
protocol MessagesProvider: AnyObject {
    var threads: [ChatThread] { get }
    var access: MessagesAccess { get }
    var updates: AnyPublisher<Void, Never> { get }
    func start()
    func stop()
    func refresh()
    func send(_ text: String, to thread: ChatThread) async throws
    func open(_ thread: ChatThread)
}

/// Text helpers shared by the provider, the views and the tests.
enum MessageText {
    static func initials(_ name: String) -> String {
        let words = name.split(whereSeparator: { $0 == " " || $0 == "," }).filter { $0.first?.isLetter == true }
        let letters = words.prefix(2).compactMap { $0.first.map(String.init) }
        if letters.isEmpty { return name.first.map { String($0) } ?? "?" }
        return letters.joined().uppercased()
    }

    /// "now", "6s ago" style is too twitchy for messages: "now", "4m", "2h", "Yesterday", "Mon", "12/3".
    static func relative(_ date: Date, now: Date, calendar: Calendar = .current) -> String {
        let s = now.timeIntervalSince(date)
        if s < 60 { return "now" }
        if s < 3600 { return "\(Int(s / 60))m" }
        if calendar.isDate(date, inSameDayAs: now) { return "\(Int(s / 3600))h" }
        if let y = calendar.date(byAdding: .day, value: -1, to: now), calendar.isDate(date, inSameDayAs: y) { return "Yesterday" }
        if s < 6 * 86400 {
            let f = DateFormatter(); f.calendar = calendar; f.dateFormat = "EEE"
            return f.string(from: date)
        }
        let f = DateFormatter(); f.calendar = calendar; f.dateFormat = "M/d"
        return f.string(from: date)
    }

    /// A group's title from its members' names: "Carmen, Lucas & 2 more".
    static func groupTitle(_ names: [String]) -> String {
        let first = names.map { $0.split(separator: " ").first.map(String.init) ?? $0 }
        switch first.count {
        case 0: return "Group"
        case 1, 2, 3: return ListFormatter.localizedString(byJoining: first)
        default: return "\(first.prefix(2).joined(separator: ", ")) & \(first.count - 2) more"
        }
    }
}

/// Fictional conversations for demos, screenshots and tests.
@MainActor
final class MockMessagesProvider: MessagesProvider {
    private(set) var threads: [ChatThread] = []
    var access: MessagesAccess = .granted
    private let subject = PassthroughSubject<Void, Never>()
    var updates: AnyPublisher<Void, Never> { subject.eraseToAnyPublisher() }
    private(set) var sent: [(String, String)] = []
    private(set) var isRunning = false
    private var nextID: Int64 = 100

    init(seed: Bool = true) {
        guard seed else { return }
        let now = Date()
        threads = [
            ChatThread(id: "any;-;carmen", title: "Carmen", groupName: nil, isGroup: false,
                       handles: ["+15550100"], service: .iMessage,
                       messages: [ChatMessage(id: 2, text: "Hi! Are you still coming tonight? I'll save you a seat.", date: now.addingTimeInterval(-6), isFromMe: false, sender: "+15550100", subject: "Dinner at Lucia's tonight 🍝"),
                                  ChatMessage(id: 1, text: "Table for 6 at 8", date: now.addingTimeInterval(-90), isFromMe: false, sender: "+15550100")],
                       unread: 2),
            ChatThread(id: "any;-;lucas", title: "Lucas", groupName: nil, isGroup: false, handles: ["lucas@example.com"], service: .iMessage,
                       messages: [ChatMessage(id: 3, text: "The review moved to 3 pm.", date: now.addingTimeInterval(-3 * 60), isFromMe: false, sender: "lucas@example.com")],
                       unread: 0),
            ChatThread(id: "any;+;climb", title: "Maya, Theo & Ines", groupName: "Saturday climb", isGroup: true,
                       handles: ["+15550111", "+15550122", "+15550133"], service: .iMessage,
                       messages: [ChatMessage(id: 4, text: "I can drive, 3 seats free", date: now.addingTimeInterval(-52 * 60), isFromMe: false, sender: "+15550122")],
                       unread: 0),
            ChatThread(id: "sms;-;dentist", title: "+1 (555) 014-2200", groupName: nil, isGroup: false, handles: ["+15550142200"], service: .sms,
                       messages: [ChatMessage(id: 5, text: "Reminder: cleaning Thu 10:30. Reply C to confirm.", date: now.addingTimeInterval(-5 * 3600), isFromMe: false, sender: "+15550142200")],
                       unread: 0),
        ]
    }

    func start() { isRunning = true; subject.send() }
    func stop() { isRunning = false }
    func refresh() { subject.send() }

    func send(_ text: String, to thread: ChatThread) async throws {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { throw MessageSendError.empty }
        sent.append((thread.id, t))
        nextID += 1
        if let i = threads.firstIndex(where: { $0.id == thread.id }) {
            threads[i].messages.insert(ChatMessage(id: nextID, text: t, date: Date(), isFromMe: true, sender: nil), at: 0)
            threads[i].unread = 0
            threads.sort { ($0.last?.date ?? .distantPast) > ($1.last?.date ?? .distantPast) }
        }
        subject.send()
    }

    func open(_ thread: ChatThread) {}

    /// Simulates an incoming message.
    func receive(_ text: String, in threadID: String) {
        nextID += 1
        guard let i = threads.firstIndex(where: { $0.id == threadID }) else { return }
        threads[i].messages.insert(ChatMessage(id: nextID, text: text, date: Date(), isFromMe: false, sender: threads[i].handles.first), at: 0)
        threads[i].unread += 1
        threads.sort { ($0.last?.date ?? .distantPast) > ($1.last?.date ?? .distantPast) }
        subject.send()
    }
}
