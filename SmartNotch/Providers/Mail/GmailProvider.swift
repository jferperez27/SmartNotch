import AppKit
import Combine

/// Unread inbox mail through the Gmail API. Polls a small list of ids every minute while running
/// and fetches headers only for messages it hasn't seen, so a quiet inbox costs one tiny request.
@MainActor
final class GmailProvider: MailProvider {
    private(set) var items: [MailItem] = []
    private(set) var account: MailAccount = .signedOut
    private let subject = PassthroughSubject<Void, Never>()
    var updates: AnyPublisher<Void, Never> { subject.eraseToAnyPublisher() }

    let auth = GoogleAuth()
    /// Gmail search for what the notch shows.
    var query = "in:inbox is:unread category:primary"
    var pollInterval: TimeInterval = 60
    private var cache: [String: MailItem] = [:]
    private var poll: Timer?
    private var fetching = false
    private static let api = "https://gmail.googleapis.com/gmail/v1/users/me"

    func configure(clientID: String, onlyPrimary: Bool) {
        let secret = Keychain.read(Keychain.clientSecret) ?? ""
        let new = clientID.isEmpty ? nil : GoogleAuth.Client(id: clientID, secret: secret)
        let q = onlyPrimary ? "in:inbox is:unread category:primary" : "in:inbox is:unread"
        guard new != auth.client || q != query else { return }
        let clientChanged = new?.id != auth.client?.id
        auth.client = new
        query = q
        cache = [:]
        guard poll != nil else { return }
        if clientChanged { resolveAccount() } else { refresh() }
    }

    func start() {
        guard poll == nil else { return }
        let t = Timer(timeInterval: pollInterval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
        t.tolerance = 10
        RunLoop.main.add(t, forMode: .common)
        poll = t
        resolveAccount()
    }

    func stop() {
        poll?.invalidate(); poll = nil
        auth.cancelSignIn()
        items = []; cache = [:]
    }

    private func resolveAccount() {
        if auth.client == nil { set(.needsSetup); items = []; return }
        if !auth.hasRefreshToken { set(.signedOut); items = []; return }
        Task { await loadProfile() }
    }

    private func loadProfile() async {
        do {
            let json = try await get("\(Self.api)/profile")
            set(.signedIn(email: json["emailAddress"] as? String ?? "Gmail"))
            refresh()
        } catch { handle(error) }
    }

    private func set(_ a: MailAccount) { account = a; subject.send() }

    func signIn() {
        guard auth.client != nil else { set(.needsSetup); return }
        set(.signingIn)
        Task {
            do {
                try await auth.signIn()
                await loadProfile()
                NSApp.activate(ignoringOtherApps: false)
            } catch let e as GoogleAuth.AuthError where e == .cancelled {
                set(.signedOut)
            } catch { set(.failed(String(describing: error))) }
        }
    }

    func signOut() {
        auth.signOut()
        items = []; cache = [:]
        set(.signedOut)
    }

    // MARK: Polling

    func refresh() {
        guard poll != nil, account.email != nil, !fetching else { return }
        fetching = true
        Task {
            defer { fetching = false }
            do {
                var c = URLComponents(string: "\(Self.api)/messages")!
                c.queryItems = [.init(name: "q", value: query), .init(name: "maxResults", value: "15")]
                let list = try await get(c.url!.absoluteString)
                let ids = (list["messages"] as? [[String: Any]] ?? []).compactMap { $0["id"] as? String }
                for id in ids where cache[id] == nil {
                    if let item = try await fetchMeta(id) { cache[id] = item }
                }
                cache = cache.filter { ids.contains($0.key) }
                items = ids.compactMap { cache[$0] }
                subject.send()
            } catch { handle(error) }
        }
    }

    private func fetchMeta(_ id: String) async throws -> MailItem? {
        var c = URLComponents(string: "\(Self.api)/messages/\(id)")!
        c.queryItems = [.init(name: "format", value: "metadata")]
            + ["From", "Subject", "Message-ID", "References", "Reply-To"].map { .init(name: "metadataHeaders", value: $0) }
        return GmailParse.item(from: try await get(c.url!.absoluteString))
    }

    private func handle(_ error: Error) {
        if let e = error as? GoogleAuth.AuthError {
            switch e {
            case .signedOut: items = []; set(.signedOut)
            case .notConfigured: set(.needsSetup)
            default: set(.failed(e.description))
            }
        }
        // Network hiccups keep the last list; the next poll tries again.
    }

    // MARK: Actions

    func perform(_ action: MailAction, on item: MailItem) async throws {
        switch action {
        case .archive: try await modify(thread: item.threadID, remove: ["INBOX", "UNREAD"])
        case .markRead: try await modify(thread: item.threadID, remove: ["UNREAD"])
        case .star: _ = try await send("POST", "\(Self.api)/messages/\(item.id)/modify", ["addLabelIds": ["STARRED"]])
        case .unstar: _ = try await send("POST", "\(Self.api)/messages/\(item.id)/modify", ["removeLabelIds": ["STARRED"]])
        case .trash: _ = try await send("POST", "\(Self.api)/threads/\(item.threadID)/trash", [:])
        }
        switch action {
        case .archive, .markRead, .trash:
            items.removeAll { $0.threadID == item.threadID }
            cache = cache.filter { $0.value.threadID != item.threadID }
        case .star, .unstar:
            if let i = items.firstIndex(where: { $0.id == item.id }) { items[i].isStarred = action == .star; cache[item.id] = items[i] }
        }
        subject.send()
    }

    private func modify(thread: String, remove: [String]) async throws {
        _ = try await send("POST", "\(Self.api)/threads/\(thread)/modify", ["removeLabelIds": remove])
    }

    func reply(_ text: String, to item: MailItem) async throws {
        let raw = GmailParse.replyMessage(to: item, body: text)
        _ = try await send("POST", "\(Self.api)/messages/send", ["raw": PKCE.base64url(Data(raw.utf8)), "threadId": item.threadID])
        try await perform(.markRead, on: item)
    }

    func open(_ item: MailItem) {
        let user = account.email?.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? "0"
        if let url = URL(string: "https://mail.google.com/mail/?authuser=\(user)#all/\(item.threadID)") {
            NSWorkspace.shared.open(url)
        }
    }

    // MARK: HTTP

    private func get(_ url: String) async throws -> [String: Any] { try await send("GET", url, nil) }

    private func send(_ method: String, _ url: String, _ body: [String: Any]?, retried: Bool = false) async throws -> [String: Any] {
        var r = URLRequest(url: URL(string: url)!)
        r.httpMethod = method
        r.setValue("Bearer \(try await auth.token(forceRefresh: retried))", forHTTPHeaderField: "Authorization")
        if let body {
            r.setValue("application/json", forHTTPHeaderField: "Content-Type")
            r.httpBody = try JSONSerialization.data(withJSONObject: body)
        }
        let (data, response) = try await URLSession.shared.data(for: r)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        if status == 401, !retried { return try await send(method, url, body, retried: true) }
        let json = (try? JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:]
        guard (200..<300).contains(status) else {
            let msg = ((json["error"] as? [String: Any])?["message"] as? String) ?? "Gmail error \(status)"
            throw GoogleAuth.AuthError.failed(msg)
        }
        return json
    }
}

/// Pure parsing and message building, kept apart so it can be tested without the network.
enum GmailParse {
    static func item(from json: [String: Any]) -> MailItem? {
        guard let id = json["id"] as? String, let thread = json["threadId"] as? String else { return nil }
        let headers = ((json["payload"] as? [String: Any])?["headers"] as? [[String: Any]]) ?? []
        func header(_ name: String) -> String? {
            headers.first { ($0["name"] as? String)?.caseInsensitiveCompare(name) == .orderedSame }?["value"] as? String
        }
        let (name, email) = address(decodeWords(header("From") ?? ""))
        let labels = json["labelIds"] as? [String] ?? []
        let ms = Double(json["internalDate"] as? String ?? "") ?? Date().timeIntervalSince1970 * 1000
        return MailItem(id: id, threadID: thread, fromName: name, fromEmail: email,
                        subject: decodeWords(header("Subject") ?? "").nilIfEmpty ?? "(no subject)",
                        snippet: entities(json["snippet"] as? String ?? ""),
                        date: Date(timeIntervalSince1970: ms / 1000),
                        isUnread: labels.contains("UNREAD"), isStarred: labels.contains("STARRED"),
                        isImportant: labels.contains("IMPORTANT"),
                        messageIDHeader: header("Message-ID"), references: header("References"), replyTo: header("Reply-To"))
    }

    /// `"Priya Raman" <priya@x.com>` → ("Priya Raman", "priya@x.com"); a bare address → ("", address).
    static func address(_ s: String) -> (name: String, email: String) {
        let t = s.trimmingCharacters(in: .whitespaces)
        guard let lt = t.lastIndex(of: "<"), let gt = t.lastIndex(of: ">"), lt < gt else { return ("", t) }
        let email = String(t[t.index(after: lt)..<gt])
        let name = t[..<lt].trimmingCharacters(in: .whitespaces).trimmingCharacters(in: CharacterSet(charactersIn: "\""))
        return (name, email)
    }

    /// RFC 2047 encoded words ("=?UTF-8?B?…?=" / "=?UTF-8?Q?…?=") → text.
    static func decodeWords(_ s: String) -> String {
        guard s.contains("=?") else { return s }
        let pattern = #"=\?([^?]+)\?([bBqQ])\?([^?]*)\?="#
        guard let re = try? NSRegularExpression(pattern: pattern) else { return s }
        var out = ""
        var last = s.startIndex
        var previousWasWord = false
        for m in re.matches(in: s, range: NSRange(s.startIndex..., in: s)) {
            guard let r = Range(m.range, in: s), let cs = Range(m.range(at: 1), in: s),
                  let enc = Range(m.range(at: 2), in: s), let txt = Range(m.range(at: 3), in: s) else { continue }
            let between = String(s[last..<r.lowerBound])
            // Whitespace between two adjacent encoded words is dropped.
            if !(previousWasWord && between.trimmingCharacters(in: .whitespaces).isEmpty) { out += between }
            let charset = String(s[cs]).lowercased()
            let encoding: String.Encoding = charset.contains("8859-1") || charset.contains("latin1") ? .isoLatin1
                : charset.contains("1252") ? .windowsCP1252 : .utf8
            var data: Data?
            if s[enc].lowercased() == "b" {
                data = Data(base64Encoded: String(s[txt]).padding(toLength: ((s[txt].count + 3) / 4) * 4, withPad: "=", startingAt: 0))
            } else {
                data = quotedPrintable(String(s[txt]).replacingOccurrences(of: "_", with: " "))
            }
            out += data.flatMap { String(data: $0, encoding: encoding) } ?? String(s[r])
            last = r.upperBound
            previousWasWord = true
        }
        out += s[last...]
        return out
    }

    static func quotedPrintable(_ s: String) -> Data {
        var bytes: [UInt8] = []
        var i = s.utf8.makeIterator()
        while let c = i.next() {
            if c == UInt8(ascii: "="), let h = i.next(), let l = i.next(), let v = UInt8(String(bytes: [h, l], encoding: .ascii) ?? "", radix: 16) {
                bytes.append(v)
            } else { bytes.append(c) }
        }
        return Data(bytes)
    }

    /// Gmail snippets come HTML-escaped.
    static func entities(_ s: String) -> String {
        var t = s
        for (k, v) in ["&#39;": "'", "&quot;": "\"", "&lt;": "<", "&gt;": ">", "&nbsp;": " ", "&amp;": "&"] {
            t = t.replacingOccurrences(of: k, with: v)
        }
        return t
    }

    /// A plain-text reply that Gmail threads under the original.
    static func replyMessage(to item: MailItem, body: String) -> String {
        let sender = item.fromName.isEmpty ? item.fromEmail : "\(displayName(item.fromName)) <\(item.fromEmail)>"
        let to = headerSafe(item.replyTo?.nilIfEmpty ?? sender)
        let original = headerSafe(item.subject)
        let subject = original.lowercased().hasPrefix("re:") ? original : "Re: \(original)"
        var lines = ["To: \(to)", "Subject: \(encodeWord(subject))"]
        if let mid = item.messageIDHeader {
            lines.append("In-Reply-To: \(headerSafe(mid))")
            lines.append("References: \(headerSafe([item.references, mid].compactMap { $0 }.joined(separator: " ")))")
        }
        lines += ["MIME-Version: 1.0", "Content-Type: text/plain; charset=\"UTF-8\"", "Content-Transfer-Encoding: base64", ""]
        return lines.joined(separator: "\r\n") + "\r\n" + Data(body.utf8).base64EncodedString(options: [.lineLength76Characters, .endLineWithCarriageReturn, .endLineWithLineFeed])
    }

    /// One line, no control characters. The sender chose these values, and an encoded subject can decode
    /// to a line break: copied into the reply as is, it could add headers of its own (a hidden Bcc).
    static func headerSafe(_ s: String) -> String {
        s.components(separatedBy: .controlCharacters.union(.newlines)).filter { !$0.isEmpty }.joined(separator: " ")
    }

    /// A name in front of an address. Quoted when plain ASCII, so "Raman, Priya" isn't read as two people.
    static func displayName(_ name: String) -> String {
        let n = headerSafe(name)
        guard n.allSatisfy(\.isASCII) else { return encodeWord(n) }
        return "\"" + n.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\""
    }

    /// Header text that isn't plain ASCII goes out as one encoded word.
    static func encodeWord(_ s: String) -> String {
        s.allSatisfy { $0.isASCII } ? s : "=?UTF-8?B?\(Data(s.utf8).base64EncodedString())?="
    }
}

extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}
