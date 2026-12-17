import Foundation
import SQLite3

/// Read-only access to Messages' own database (~/Library/Messages/chat.db).
/// macOS protects that folder, so reading it needs Full Disk Access. Nothing is ever written.
struct ChatDatabase {
    static var defaultURL: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Messages/chat.db")
    }

    enum ReadError: Error, Equatable { case noAccess, failed(String) }

    /// A conversation as stored, before contact names are resolved.
    struct RawChat: Equatable {
        var rowID: Int64
        var guid: String
        var displayName: String?
        var isGroup: Bool
        var service: String?
        var handles: [String]
        var messages: [ChatMessage]
        var unread: Int
    }

    let url: URL

    init(url: URL = ChatDatabase.defaultURL) { self.url = url }

    /// Whether the file can be opened and read (i.e. Full Disk Access is granted).
    func isReadable() -> Bool {
        (try? withConnection { db in try Self.scalar(db, "SELECT 1 FROM message LIMIT 1") }) != nil
    }

    /// The `chats` most recently active conversations with their last `perChat` messages.
    func recentChats(limit chats: Int = 12, perChat: Int = 6, unreadWindow: TimeInterval = 14 * 86400,
                     now: Date = Date()) throws -> [RawChat] {
        try withConnection { db in
            // Most recent conversations first.
            var order: [Int64] = []
            try Self.query(db, """
                SELECT chat_id FROM chat_message_join GROUP BY chat_id ORDER BY MAX(message_date) DESC LIMIT ?
                """, bind: [.int(Int64(chats))]) { row in order.append(row.int(0)) }
            guard !order.isEmpty else { return [] }
            let ids = order.map(String.init).joined(separator: ",")

            var byID: [Int64: RawChat] = [:]
            try Self.query(db, "SELECT ROWID, guid, display_name, style, service_name FROM chat WHERE ROWID IN (\(ids))") { row in
                let id = row.int(0)
                byID[id] = RawChat(rowID: id, guid: row.text(1) ?? "", displayName: row.text(2).flatMap { $0.isEmpty ? nil : $0 },
                                   isGroup: row.int(3) == 43, service: row.text(4), handles: [], messages: [], unread: 0)
            }
            try Self.query(db, """
                SELECT chj.chat_id, h.id FROM chat_handle_join chj JOIN handle h ON h.ROWID = chj.handle_id
                WHERE chj.chat_id IN (\(ids)) ORDER BY chj.handle_id
                """) { row in
                if let h = row.text(1) { byID[row.int(0)]?.handles.append(h) }
            }

            // Last few real messages per chat (no tapbacks, no "named the conversation" rows),
            // bounded to the month before each chat's latest message so huge chats stay cheap.
            try Self.query(db, """
                WITH latest AS (
                    SELECT chat_id, MAX(message_date) AS last FROM chat_message_join WHERE chat_id IN (\(ids)) GROUP BY chat_id
                ), ranked AS (
                    SELECT cmj.chat_id AS chat_id, m.ROWID AS mid, m.text AS text, m.attributedBody AS body, m.date AS date,
                           m.is_from_me AS mine, m.cache_has_attachments AS att, h.id AS handle, m.subject AS subject,
                           ROW_NUMBER() OVER (PARTITION BY cmj.chat_id ORDER BY cmj.message_date DESC) AS rn
                    FROM chat_message_join cmj
                    JOIN latest l ON l.chat_id = cmj.chat_id
                    JOIN message m ON m.ROWID = cmj.message_id
                    LEFT JOIN handle h ON h.ROWID = m.handle_id
                    WHERE m.associated_message_type = 0 AND m.item_type = 0
                      AND cmj.message_date >= l.last - ?
                )
                SELECT chat_id, mid, text, body, date, mine, att, handle, subject FROM ranked WHERE rn <= ? ORDER BY chat_id, rn
                """, bind: [.int(Self.appleInterval(30 * 86400)), .int(Int64(perChat))]) { row in
                let text = row.text(2).flatMap { $0.isEmpty ? nil : $0 } ?? row.blob(3).flatMap(Self.text(fromAttributedBody:)) ?? ""
                let msg = ChatMessage(id: row.int(1), text: Self.clean(text), date: Self.date(fromApple: row.int(4)),
                                      isFromMe: row.int(5) != 0, sender: row.int(5) != 0 ? nil : row.text(7),
                                      hasAttachment: row.int(6) != 0,
                                      subject: row.text(8).flatMap { $0.isEmpty ? nil : $0 })
                byID[row.int(0)]?.messages.append(msg)
            }

            let since = Self.appleTimestamp(now.addingTimeInterval(-unreadWindow))
            try Self.query(db, """
                SELECT cmj.chat_id, COUNT(*) FROM message m JOIN chat_message_join cmj ON cmj.message_id = m.ROWID
                WHERE cmj.chat_id IN (\(ids)) AND m.is_read = 0 AND m.is_from_me = 0 AND m.item_type = 0
                  AND m.associated_message_type = 0 AND cmj.message_date > ?
                GROUP BY cmj.chat_id
                """, bind: [.int(since)]) { row in byID[row.int(0)]?.unread = Int(row.int(1)) }

            return order.compactMap { byID[$0] }.filter { !$0.messages.isEmpty }
        }
    }

    // MARK: Decoding

    /// Messages stores dates as time since 2001 — nanoseconds on current macOS, seconds on old databases.
    static func date(fromApple raw: Int64) -> Date {
        let seconds = abs(raw) > 100_000_000_000 ? Double(raw) / 1e9 : Double(raw)
        return Date(timeIntervalSinceReferenceDate: seconds)
    }

    static func appleTimestamp(_ date: Date) -> Int64 { Int64(date.timeIntervalSinceReferenceDate * 1e9) }
    static func appleInterval(_ seconds: TimeInterval) -> Int64 { Int64(seconds * 1e9) }

    /// Newer macOS leaves `text` empty and keeps the body in `attributedBody`, an NSAttributedString
    /// in the old "typedstream" archive format. The plain string sits right after the `NSString`
    /// class name: a `+` marker, a length (one byte, or 0x81 + UInt16 / 0x82 + UInt32, little-endian),
    /// then UTF-8 bytes. Parsing it by hand avoids NSUnarchiver, which raises on unexpected input.
    static func text(fromAttributedBody data: Data) -> String? {
        let bytes = [UInt8](data)
        let marker = Array("NSString".utf8)
        guard let start = bytes.firstRange(of: marker)?.upperBound else { return nil }
        var i = start
        let limit = min(bytes.count, start + 16)
        while i < limit, bytes[i] != 0x2B { i += 1 }
        guard i < limit else { return nil }
        i += 1
        guard i < bytes.count else { return nil }
        var length = 0
        switch bytes[i] {
        case 0x81:
            guard i + 2 < bytes.count else { return nil }
            length = Int(bytes[i + 1]) | Int(bytes[i + 2]) << 8
            i += 3
        case 0x82:
            guard i + 4 < bytes.count else { return nil }
            length = Int(bytes[i + 1]) | Int(bytes[i + 2]) << 8 | Int(bytes[i + 3]) << 16 | Int(bytes[i + 4]) << 24
            i += 5
        default:
            length = Int(bytes[i])
            i += 1
        }
        guard length > 0, i + length <= bytes.count else { return nil }
        return String(bytes: bytes[i ..< i + length], encoding: .utf8)
    }

    /// Drops the object-replacement characters attachments leave behind and collapses whitespace.
    static func clean(_ s: String) -> String {
        s.replacingOccurrences(of: "\u{FFFC}", with: "")
            .components(separatedBy: .newlines).map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }.joined(separator: " ")
    }

    // MARK: SQLite

    enum Value { case int(Int64), text(String) }

    struct Row {
        let stmt: OpaquePointer
        func int(_ i: Int32) -> Int64 { sqlite3_column_int64(stmt, i) }
        func text(_ i: Int32) -> String? {
            guard sqlite3_column_type(stmt, i) != SQLITE_NULL, let c = sqlite3_column_text(stmt, i) else { return nil }
            return String(cString: c)
        }
        func blob(_ i: Int32) -> Data? {
            guard sqlite3_column_type(stmt, i) != SQLITE_NULL, let p = sqlite3_column_blob(stmt, i) else { return nil }
            return Data(bytes: p, count: Int(sqlite3_column_bytes(stmt, i)))
        }
    }

    /// Opens a fresh read-only connection per read so we never hold Messages' database open.
    private func withConnection<T>(_ body: (OpaquePointer) throws -> T) throws -> T {
        guard FileManager.default.isReadableFile(atPath: url.path) else { throw ReadError.noAccess }
        var db: OpaquePointer?
        let rc = sqlite3_open_v2(url.path, &db, SQLITE_OPEN_READONLY | SQLITE_OPEN_NOMUTEX, nil)
        defer { sqlite3_close_v2(db) }
        guard rc == SQLITE_OK, let db else {
            throw rc == SQLITE_AUTH || rc == SQLITE_PERM || rc == SQLITE_CANTOPEN ? ReadError.noAccess : ReadError.failed("open \(rc)")
        }
        sqlite3_busy_timeout(db, 500)
        return try body(db)
    }

    private static func scalar(_ db: OpaquePointer, _ sql: String) throws -> Int64 {
        var out: Int64 = 0
        try query(db, sql) { out = $0.int(0) }
        return out
    }

    private static func query(_ db: OpaquePointer, _ sql: String, bind: [Value] = [], each: (Row) -> Void) throws {
        var stmt: OpaquePointer?
        let rc = sqlite3_prepare_v2(db, sql, -1, &stmt, nil)
        defer { sqlite3_finalize(stmt) }
        guard rc == SQLITE_OK, let stmt else {
            let msg = String(cString: sqlite3_errmsg(db))
            throw rc == SQLITE_AUTH || msg.contains("authorization") ? ReadError.noAccess : ReadError.failed(msg)
        }
        for (n, v) in bind.enumerated() {
            switch v {
            case .int(let i): sqlite3_bind_int64(stmt, Int32(n + 1), i)
            case .text(let s): sqlite3_bind_text(stmt, Int32(n + 1), s, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self))
            }
        }
        while true {
            let step = sqlite3_step(stmt)
            if step == SQLITE_ROW { each(Row(stmt: stmt)); continue }
            if step == SQLITE_DONE { break }
            throw ReadError.failed(String(cString: sqlite3_errmsg(db)))
        }
    }
}
