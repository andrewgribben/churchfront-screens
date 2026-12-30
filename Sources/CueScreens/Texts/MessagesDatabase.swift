import Foundation
import SQLite3

/// One row of the Messages database, as much as Text Ask Claude needs to decide what to do with it.
struct IncomingText: Equatable {
    struct Attachment: Equatable {
        var path: String          // on this Mac, ~ expanded; empty while it is still arriving
        var name: String          // the name it was sent with
        var mime: String
        var arrived: Bool
    }
    var row: Int64
    var handle: String            // the sender, as Messages stores it
    var service: String           // iMessage, SMS, RCS
    var date: Date
    var text: String
    var fromMe: Bool
    /// A chat between two people. Nil when the row isn't joined to a chat yet.
    var direct: Bool?
    var chatGUID: String
    /// A tapback or sticker on another message, a group change, an edit, an unsent or system message.
    var notAMessage: Bool
    /// The address on this Mac the message was sent to, when the database says.
    var addressedTo: String
    var attachments: [Attachment] = []
}

/// Reads Apple's Messages database (~/Library/Messages/chat.db) and never writes to it: opened read-only, with
/// SQLite told to refuse writes on this connection. Built from the database's own table definitions (public through
/// `sqlite3 .schema`). The open-source imsg tool (github.com/steipete/imsg, MIT) was the pointer to where the words
/// live when the text column is empty; no code is taken from it.
final class MessagesDatabase {
    enum Failure: LocalizedError {
        case noAccess, missing, other(String)
        var errorDescription: String? {
            switch self {
            case .noAccess: "Full Disk Access is needed to read Messages."
            case .missing: "This Mac has no Messages database."
            case .other(let s): s
            }
        }
    }

    static var realPath: String { NSHomeDirectory() + "/Library/Messages/chat.db" }

    private var db: OpaquePointer?
    private var messageColumns = Set<String>()

    init(path: String) throws {
        guard FileManager.default.fileExists(atPath: path) || path == Self.realPath else { throw Failure.missing }
        // macOS refuses the file itself when the app hasn't been given Full Disk Access.
        let fd = open(path, O_RDONLY)
        guard fd >= 0 else {
            let e = errno
            if e == EPERM || e == EACCES { throw Failure.noAccess }
            if e == ENOENT { throw Failure.missing }
            throw Failure.other(String(cString: strerror(e)))
        }
        close(fd)
        // Read-only: no create, no write. A database in WAL mode (Messages') is still read with its newest rows.
        var code = connect(path, flags: SQLITE_OPEN_READONLY | SQLITE_OPEN_NOMUTEX)
        // A read-only connection can't make the shared-memory file a WAL database needs when no writer has it open
        // (Messages not running). With no write-ahead log waiting either, the file is whole by itself: read it as it stands.
        if code == SQLITE_CANTOPEN || (code & 0xFF) == SQLITE_READONLY {
            let waiting = ((try? FileManager.default.attributesOfItem(atPath: path + "-wal")[.size] as? Int) ?? 0) ?? 0
            if waiting == 0, let quoted = path.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) {
                code = connect("file:" + quoted + "?mode=ro&immutable=1", flags: SQLITE_OPEN_READONLY | SQLITE_OPEN_NOMUTEX | SQLITE_OPEN_URI)
            }
        }
        guard code == SQLITE_OK else {
            sqlite3_close(db); db = nil
            if code == SQLITE_AUTH || code == SQLITE_PERM { throw Failure.noAccess }
            throw Failure.other(code == SQLITE_NOTADB ? "That isn't a Messages database." : "The Messages database couldn't be read (SQLite \(code)).")
        }
        guard messageColumns.contains("ROWID") || messageColumns.contains("guid") else {
            sqlite3_close(db); db = nil
            throw Failure.other("That isn't a Messages database.")
        }
    }

    /// Opens and makes the first read (where SQLite first touches the file), returning SQLite's code for it.
    private func connect(_ name: String, flags: Int32) -> Int32 {
        sqlite3_close(db); db = nil
        messageColumns = []
        let code = sqlite3_open_v2(name, &db, flags, nil)
        guard code == SQLITE_OK, db != nil else { return code == SQLITE_OK ? SQLITE_CANTOPEN : code }
        sqlite3_extended_result_codes(db, 1)
        sqlite3_busy_timeout(db, 1500)
        sqlite3_exec(db, "PRAGMA query_only = ON", nil, nil, nil)
        var st: OpaquePointer?
        let read = sqlite3_prepare_v2(db, "PRAGMA table_info(message)", -1, &st, nil)
        defer { sqlite3_finalize(st) }
        guard read == SQLITE_OK else { return read }
        while sqlite3_step(st) == SQLITE_ROW { if let c = sqlite3_column_text(st, 1) { messageColumns.insert(String(cString: c)) } }
        return SQLITE_OK
    }

    deinit { sqlite3_close(db) }

    /// SQLite's own word that this connection can't write.
    var readOnly: Bool { sqlite3_db_readonly(db, "main") == 1 }

    /// The newest row there is: where a first switch-on starts, so nothing older is ever read.
    func newestRow() throws -> Int64 {
        var st: OpaquePointer?
        guard sqlite3_prepare_v2(db, "SELECT IFNULL(MAX(ROWID), 0) FROM message", -1, &st, nil) == SQLITE_OK else { throw Failure.other(message) }
        defer { sqlite3_finalize(st) }
        return sqlite3_step(st) == SQLITE_ROW ? sqlite3_column_int64(st, 0) : 0
    }

    private var message: String { db.map { String(cString: sqlite3_errmsg($0)) } ?? "" }

    /// Rows after `row`, oldest first.
    func messages(after row: Int64, limit: Int = 200) throws -> [IncomingText] {
        // Columns newer macOS versions added are read only where they exist.
        func col(_ name: String, _ fallback: String = "0") -> String { messageColumns.contains(name) ? "m.\(name)" : fallback }
        let sql = """
            SELECT m.ROWID, m.text, m.attributedBody, m.date, m.is_from_me, IFNULL(m.service, ''), IFNULL(h.id, ''),
                   \(col("associated_message_type")), \(col("item_type")), \(col("date_edited")), \(col("date_retracted")),
                   \(col("is_system_message")), \(col("is_service_message")), \(col("destination_caller_id", "''")), IFNULL(m.account, ''),
                   c.style, IFNULL(c.guid, ''), IFNULL(c.account_login, ''),
                   (SELECT COUNT(*) FROM chat_handle_join j WHERE j.chat_id = c.ROWID),
                   \(col("is_empty")), \(col("is_auto_reply"))
            FROM message m
            LEFT JOIN handle h ON h.ROWID = m.handle_id
            LEFT JOIN chat_message_join cm ON cm.message_id = m.ROWID
            LEFT JOIN chat c ON c.ROWID = cm.chat_id
            WHERE m.ROWID > ? GROUP BY m.ROWID ORDER BY m.ROWID LIMIT ?
            """
        var st: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &st, nil) == SQLITE_OK else { throw Failure.other(message) }
        defer { sqlite3_finalize(st) }
        sqlite3_bind_int64(st, 1, row)
        sqlite3_bind_int(st, 2, Int32(limit))
        func str(_ i: Int32) -> String { sqlite3_column_text(st, i).map { String(cString: $0) } ?? "" }
        var out: [IncomingText] = []
        while sqlite3_step(st) == SQLITE_ROW {
            let id = sqlite3_column_int64(st, 0)
            var text = str(1)
            if text.isEmpty, let bytes = sqlite3_column_blob(st, 2) {
                text = Self.words(inAttributedBody: Data(bytes: bytes, count: Int(sqlite3_column_bytes(st, 2)))) ?? ""
            }
            // An attachment's place in the words is one object-replacement character.
            text = text.replacingOccurrences(of: "\u{FFFC}", with: "").trimmingCharacters(in: .whitespacesAndNewlines)
            let hasChat = sqlite3_column_type(st, 15) != SQLITE_NULL
            let style = sqlite3_column_int(st, 15), members = sqlite3_column_int(st, 18)
            let to = str(13).isEmpty ? (str(14).isEmpty ? str(17) : str(14)) : str(13)
            let odd = sqlite3_column_int(st, 7) != 0 || sqlite3_column_int(st, 8) != 0 || sqlite3_column_int64(st, 9) != 0
                || sqlite3_column_int64(st, 10) != 0 || sqlite3_column_int(st, 11) != 0 || sqlite3_column_int(st, 12) != 0
                || sqlite3_column_int(st, 20) != 0
            out.append(IncomingText(row: id, handle: str(6), service: str(5), date: Self.date(sqlite3_column_int64(st, 3)), text: text,
                                    fromMe: sqlite3_column_int(st, 4) != 0,
                                    // Style 45 is a chat between two people (43 is a group); a group never has one member.
                                    direct: hasChat ? (style == 45 && members <= 1) : nil,
                                    chatGUID: str(16), notAMessage: odd, addressedTo: to))
        }
        for i in out.indices { out[i].attachments = attachments(of: out[i].row) }
        return out
    }

    private func attachments(of row: Int64) -> [IncomingText.Attachment] {
        let sql = """
            SELECT IFNULL(a.filename, ''), IFNULL(a.transfer_name, ''), IFNULL(a.mime_type, ''), IFNULL(a.transfer_state, 0), IFNULL(a.is_sticker, 0)
            FROM message_attachment_join j JOIN attachment a ON a.ROWID = j.attachment_id
            WHERE j.message_id = ? ORDER BY a.ROWID
            """
        var st: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &st, nil) == SQLITE_OK else { return [] }
        defer { sqlite3_finalize(st) }
        sqlite3_bind_int64(st, 1, row)
        var out: [IncomingText.Attachment] = []
        while sqlite3_step(st) == SQLITE_ROW {
            func str(_ i: Int32) -> String { sqlite3_column_text(st, i).map { String(cString: $0) } ?? "" }
            if sqlite3_column_int(st, 4) != 0 { continue }
            let path = (str(0) as NSString).expandingTildeInPath
            let there = !path.isEmpty && FileManager.default.fileExists(atPath: path)
            out.append(.init(path: path, name: str(1).isEmpty ? (path as NSString).lastPathComponent : str(1), mime: str(2), arrived: there))
        }
        return out
    }

    /// Messages keeps time as nanoseconds since 2001 (seconds, in databases from long ago).
    static func date(_ v: Int64) -> Date {
        Date(timeIntervalSinceReferenceDate: v > 100_000_000_000 ? Double(v) / 1_000_000_000 : Double(v))
    }

    /// The words of a message whose text column is empty: they are in attributedBody, an archived attributed string
    /// in Apple's typedstream format. Only the plain string is read, by finding it in the bytes: nothing in the blob
    /// is unarchived into objects, so a crafted message can't make the app build anything. The string follows its
    /// class name (NSString or NSMutableString) and a "+" marker, as a length (one byte; 0x81 then two bytes; 0x82
    /// then four, little-endian) and that many bytes of UTF-8.
    static func words(inAttributedBody data: Data) -> String? {
        let bytes = [UInt8](data)
        func find(_ needle: [UInt8], from: Int) -> Int? {
            guard bytes.count >= needle.count, from <= bytes.count - needle.count else { return nil }
            for i in from...(bytes.count - needle.count) where bytes[i] == needle[0] {
                if Array(bytes[i..<(i + needle.count)]) == needle { return i }
            }
            return nil
        }
        guard let name = find(Array("NSString".utf8), from: 0) else { return nil }
        var i = name + 8
        // The marker comes within a few bytes of the class name (its version and the object's tags sit between).
        let limit = min(bytes.count, i + 12)
        while i < limit, bytes[i] != 0x2B { i += 1 }
        guard i < limit else { return nil }
        i += 1
        guard i < bytes.count else { return nil }
        var length = 0
        switch bytes[i] {
        case 0x81:
            guard i + 2 < bytes.count else { return nil }
            length = Int(bytes[i + 1]) | Int(bytes[i + 2]) << 8; i += 3
        case 0x82:
            guard i + 4 < bytes.count else { return nil }
            length = Int(bytes[i + 1]) | Int(bytes[i + 2]) << 8 | Int(bytes[i + 3]) << 16 | Int(bytes[i + 4]) << 24; i += 5
        default:
            length = Int(bytes[i]); i += 1
        }
        guard length >= 0, i + length <= bytes.count else { return nil }
        return String(bytes: bytes[i..<(i + length)], encoding: .utf8)
    }
}
