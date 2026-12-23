import AppKit
import Combine

/// Real conversations: reads chat.db (needs Full Disk Access), names people through Contacts,
/// and sends replies through Messages.app with AppleScript (needs Automation permission).
/// While running it only checks the database's modification time every couple of seconds and
/// re-reads when Messages has written something.
@MainActor
final class ChatDBMessagesProvider: MessagesProvider {
    private(set) var threads: [ChatThread] = []
    private(set) var access: MessagesAccess = .unknown
    private let subject = PassthroughSubject<Void, Never>()
    var updates: AnyPublisher<Void, Never> { subject.eraseToAnyPublisher() }

    private let database: ChatDatabase
    private let contacts = ContactResolver()
    private var poll: Timer?
    private var lastStamp: [Date?] = []
    private var lastTry = Date.distantPast
    static let retryInterval: TimeInterval = 10
    private var reading = false
    private var pending = false

    init(database: ChatDatabase = ChatDatabase()) { self.database = database }

    func start() {
        guard poll == nil else { return }
        Task { [weak self] in
            await self?.contacts.load()
            self?.refresh()
        }
        refresh()
        let t = Timer(timeInterval: 2, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.checkForChanges() }
        }
        t.tolerance = 0.5
        RunLoop.main.add(t, forMode: .common)
        poll = t
    }

    func stop() {
        poll?.invalidate(); poll = nil
        lastStamp = []
        threads = []
    }

    /// Messages writes to the WAL file first, so its timestamp moves with every new message.
    private func checkForChanges() {
        let base = database.url.path
        let stamps = [base, base + "-wal"].map {
            (try? FileManager.default.attributesOfItem(atPath: $0))?[.modificationDate] as? Date
        }
        // Without access there's nothing to see changing, so just try again now and then.
        let retry = access != .granted && Date().timeIntervalSince(lastTry) >= Self.retryInterval
        if stamps != lastStamp || retry {
            lastStamp = stamps
            lastTry = Date()
            refresh()
        }
    }

    func refresh() {
        guard !reading else { pending = true; return }
        reading = true
        let db = database
        Task.detached(priority: .utility) { [weak self] in
            let result = Result { try db.recentChats() }
            await self?.apply(result)
        }
    }

    private func apply(_ result: Result<[ChatDatabase.RawChat], Error>) {
        reading = false
        switch result {
        case .success(let raw):
            access = .granted
            threads = raw.map(resolve)
        case .failure(let e as ChatDatabase.ReadError) where e == .noAccess:
            access = .needsFullDiskAccess
            threads = []
        case .failure:
            break   // transient (database busy); keep what we had and try on the next change
        }
        subject.send()
        if pending { pending = false; refresh() }
    }

    private func resolve(_ c: ChatDatabase.RawChat) -> ChatThread {
        let matches = c.handles.map { contacts.lookup($0) }
        let names = zip(c.handles, matches).map { $1?.name ?? Self.formatHandle($0) }
        let title: String
        if let d = c.displayName { title = d }
        else if c.isGroup { title = MessageText.groupTitle(names) }
        else { title = names.first ?? Self.formatHandle(c.guid.components(separatedBy: ";").last ?? "") }
        return ChatThread(id: c.guid, title: title, groupName: c.isGroup ? c.displayName : nil, isGroup: c.isGroup,
                          handles: c.handles, service: ChatServiceKind(raw: c.service), messages: c.messages,
                          unread: c.unread, avatar: c.isGroup ? nil : matches.first??.image)
    }

    /// "+15550142200" → "+1 (555) 014-2200"; anything else is shown as is.
    nonisolated static func formatHandle(_ h: String) -> String {
        guard !h.contains("@") else { return h }
        let d = h.filter(\.isNumber)
        if d.count == 11, d.hasPrefix("1") {
            let a = Array(d)
            return "+1 (\(String(a[1...3]))) \(String(a[4...6]))-\(String(a[7...10]))"
        }
        if d.count == 10 {
            let a = Array(d)
            return "(\(String(a[0...2]))) \(String(a[3...5]))-\(String(a[6...9]))"
        }
        return h
    }

    // MARK: Sending

    func send(_ text: String, to thread: ChatThread) async throws {
        let body = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !body.isEmpty else { throw MessageSendError.empty }
        // Text and ids go in as arguments, never spliced into the script, so nothing needs escaping.
        let byChat = await Shell.run("/usr/bin/osascript", ["-e", Self.sendToChatScript, body, thread.id])
        if byChat.status == 0 { refreshSoon(); return }
        // Older chat ids don't always resolve; a 1:1 chat can still be reached through its handle.
        if !thread.isGroup, let handle = thread.handles.first {
            let service = thread.service == .iMessage ? "iMessage" : "SMS"
            let direct = await Shell.run("/usr/bin/osascript", ["-e", Self.sendToHandleScript, body, handle, service])
            if direct.status == 0 { refreshSoon(); return }
        }
        throw MessageSendError.failed("Messages didn't send it. Check that SmartNotch may control Messages in System Settings → Privacy & Security → Automation.")
    }

    private func refreshSoon() {
        Task { [weak self] in
            try? await Task.sleep(nanoseconds: 600_000_000)
            self?.refresh()
        }
    }

    static let sendToChatScript = """
    on run argv
        tell application "Messages" to send (item 1 of argv) to chat id (item 2 of argv)
    end run
    """

    static let sendToHandleScript = """
    on run argv
        tell application "Messages"
            if (item 3 of argv) is "SMS" then
                set svc to 1st account whose service type = SMS
            else
                set svc to 1st account whose service type = iMessage
            end if
            send (item 1 of argv) to participant (item 2 of argv) of svc
        end tell
    end run
    """

    func open(_ thread: ChatThread) {
        if !thread.isGroup, let h = thread.handles.first,
           let url = URL(string: (thread.service == .iMessage ? "imessage:" : "sms:") + h.replacingOccurrences(of: " ", with: "")) {
            NSWorkspace.shared.open(url)
        } else if let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.MobileSMS") {
            NSWorkspace.shared.openApplication(at: app, configuration: .init())
        }
    }
}
