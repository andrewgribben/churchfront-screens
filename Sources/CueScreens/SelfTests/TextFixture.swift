// Development self-tests: compiled into debug builds only, never into a release.
#if DEBUG
import Foundation
import SQLite3
import AVFoundation
import ImageIO
import UniformTypeIdentifiers
import AppKit

/// A made-up Messages database for the Text Ask Claude checks: the same tables as the real one (their definitions
/// as `sqlite3 .schema` prints them on macOS 27), holding only invented people and words. Numbers are from the range
/// Ofcom keeps for drama (07700 900xxx); addresses are at example.org.
final class TextFixture {
    static let account = "screens@example.org"
    static let anna = "+447700900101", ben = "+447700900102", stranger = "+447700900199"

    static let schema = [
        "CREATE TABLE message (ROWID INTEGER PRIMARY KEY AUTOINCREMENT, guid TEXT UNIQUE NOT NULL, text TEXT, replace INTEGER DEFAULT 0, service_center TEXT, handle_id INTEGER DEFAULT 0, subject TEXT, country TEXT, attributedBody BLOB, version INTEGER DEFAULT 0, type INTEGER DEFAULT 0, service TEXT, account TEXT, account_guid TEXT, error INTEGER DEFAULT 0, date INTEGER, date_read INTEGER, date_delivered INTEGER, is_delivered INTEGER DEFAULT 0, is_finished INTEGER DEFAULT 0, is_emote INTEGER DEFAULT 0, is_from_me INTEGER DEFAULT 0, is_empty INTEGER DEFAULT 0, is_delayed INTEGER DEFAULT 0, is_auto_reply INTEGER DEFAULT 0, is_prepared INTEGER DEFAULT 0, is_read INTEGER DEFAULT 0, is_system_message INTEGER DEFAULT 0, is_sent INTEGER DEFAULT 0, has_dd_results INTEGER DEFAULT 0, is_service_message INTEGER DEFAULT 0, is_forward INTEGER DEFAULT 0, was_downgraded INTEGER DEFAULT 0, is_archive INTEGER DEFAULT 0, cache_has_attachments INTEGER DEFAULT 0, cache_roomnames TEXT, was_data_detected INTEGER DEFAULT 0, was_deduplicated INTEGER DEFAULT 0, is_audio_message INTEGER DEFAULT 0, is_played INTEGER DEFAULT 0, date_played INTEGER, item_type INTEGER DEFAULT 0, other_handle INTEGER DEFAULT 0, group_title TEXT, group_action_type INTEGER DEFAULT 0, share_status INTEGER DEFAULT 0, share_direction INTEGER DEFAULT 0, is_expirable INTEGER DEFAULT 0, expire_state INTEGER DEFAULT 0, message_action_type INTEGER DEFAULT 0, message_source INTEGER DEFAULT 0, associated_message_guid TEXT, associated_message_type INTEGER DEFAULT 0, balloon_bundle_id TEXT, payload_data BLOB, expressive_send_style_id TEXT, associated_message_range_location INTEGER DEFAULT 0, associated_message_range_length INTEGER DEFAULT 0, time_expressive_send_played INTEGER, message_summary_info BLOB, ck_sync_state INTEGER DEFAULT 0, ck_record_id TEXT, ck_record_change_tag TEXT, destination_caller_id TEXT, is_corrupt INTEGER DEFAULT 0, reply_to_guid TEXT, sort_id INTEGER, is_spam INTEGER DEFAULT 0, has_unseen_mention INTEGER DEFAULT 0, thread_originator_guid TEXT, thread_originator_part TEXT, syndication_ranges TEXT, synced_syndication_ranges TEXT, was_delivered_quietly INTEGER DEFAULT 0, did_notify_recipient INTEGER DEFAULT 0, date_retracted INTEGER DEFAULT 0, date_edited INTEGER DEFAULT 0, was_detonated INTEGER DEFAULT 0, part_count INTEGER, is_stewie INTEGER DEFAULT 0, is_kt_verified INTEGER DEFAULT 0, is_sos INTEGER DEFAULT 0, is_critical INTEGER DEFAULT 0, bia_reference_id TEXT DEFAULT NULL, fallback_hash TEXT DEFAULT NULL, associated_message_emoji TEXT DEFAULT NULL, is_pending_satellite_send INTEGER DEFAULT 0, needs_relay INTEGER DEFAULT 0, schedule_type INTEGER DEFAULT 0, schedule_state INTEGER DEFAULT 0, sent_or_received_off_grid INTEGER DEFAULT 0, date_recovered INTEGER DEFAULT 0, is_time_sensitive INTEGER DEFAULT 0, ck_chat_id TEXT, index_state INTEGER DEFAULT 0, filter_action INTEGER DEFAULT 0, filter_sub_action INTEGER DEFAULT 0, is_preview_sent INTEGER DEFAULT 0, is_preview_delivered INTEGER DEFAULT 0, date_preview_sent INTEGER, date_preview_delivered INTEGER, date_updated INTEGER, retry_count INTEGER)",
        "CREATE TABLE handle (ROWID INTEGER PRIMARY KEY AUTOINCREMENT UNIQUE, id TEXT NOT NULL, country TEXT, service TEXT NOT NULL, uncanonicalized_id TEXT, person_centric_id TEXT, UNIQUE (id, service) )",
        "CREATE TABLE chat (ROWID INTEGER PRIMARY KEY AUTOINCREMENT, guid TEXT UNIQUE NOT NULL, style INTEGER, state INTEGER, account_id TEXT, properties BLOB, chat_identifier TEXT, service_name TEXT, room_name TEXT, account_login TEXT, is_archived INTEGER DEFAULT 0, last_addressed_handle TEXT, display_name TEXT, group_id TEXT, is_filtered INTEGER DEFAULT 0, successful_query INTEGER, engram_id TEXT, server_change_token TEXT, ck_sync_state INTEGER DEFAULT 0, original_group_id TEXT, last_read_message_timestamp INTEGER DEFAULT 0, cloudkit_record_id TEXT, last_addressed_sim_id TEXT, is_blackholed INTEGER DEFAULT 0, syndication_date INTEGER DEFAULT 0, syndication_type INTEGER DEFAULT 0, is_recovered INTEGER DEFAULT 0, is_deleting_incoming_messages INTEGER DEFAULT 0, is_pending_review INTEGER DEFAULT 0)",
        "CREATE TABLE chat_message_join (chat_id INTEGER REFERENCES chat (ROWID) ON DELETE CASCADE, message_id INTEGER REFERENCES message (ROWID) ON DELETE CASCADE, message_date INTEGER DEFAULT 0, index_state INTEGER NOT NULL DEFAULT 0, filter_action INTEGER NOT NULL DEFAULT 0, filter_sub_action INTEGER NOT NULL DEFAULT 0, PRIMARY KEY (chat_id, message_id))",
        "CREATE TABLE chat_handle_join (chat_id INTEGER REFERENCES chat (ROWID) ON DELETE CASCADE, handle_id INTEGER REFERENCES handle (ROWID) ON DELETE CASCADE, UNIQUE(chat_id, handle_id))",
        "CREATE TABLE attachment (ROWID INTEGER PRIMARY KEY AUTOINCREMENT, guid TEXT UNIQUE NOT NULL, created_date INTEGER DEFAULT 0, start_date INTEGER DEFAULT 0, filename TEXT, uti TEXT, mime_type TEXT, transfer_state INTEGER DEFAULT 0, is_outgoing INTEGER DEFAULT 0, user_info BLOB, transfer_name TEXT, total_bytes INTEGER DEFAULT 0, is_sticker INTEGER DEFAULT 0, sticker_user_info BLOB, attribution_info BLOB, hide_attachment INTEGER DEFAULT 0, ck_sync_state INTEGER DEFAULT 0, ck_server_change_token_blob BLOB, ck_record_id TEXT, original_guid TEXT UNIQUE NOT NULL, is_commsafety_sensitive INTEGER DEFAULT 0, emoji_image_content_identifier TEXT DEFAULT NULL, emoji_image_short_description TEXT DEFAULT NULL, preview_generation_state INTEGER DEFAULT 0, preflight_info BLOB DEFAULT NULL, sensitivity_analysis INTEGER DEFAULT 0, fields_needing_sync INTEGER DEFAULT 0)",
        "CREATE TABLE message_attachment_join (message_id INTEGER REFERENCES message (ROWID) ON DELETE CASCADE, attachment_id INTEGER REFERENCES attachment (ROWID) ON DELETE CASCADE, UNIQUE(message_id, attachment_id))",
    ]

    let path: String
    private var db: OpaquePointer?

    init(path: String) {
        self.path = path
        try? FileManager.default.removeItem(atPath: path)
        sqlite3_open(path, &db)
        sqlite3_exec(db, "PRAGMA journal_mode = WAL", nil, nil, nil)        // as Messages keeps its own
        for s in Self.schema { sqlite3_exec(db, s, nil, nil, nil) }
    }

    deinit { sqlite3_close(db) }

    /// As when Messages isn't running: no connection left and no write-ahead files, the database still in WAL mode.
    func close() {
        sqlite3_exec(db, "PRAGMA wal_checkpoint(TRUNCATE)", nil, nil, nil)
        sqlite3_close(db); db = nil
        for end in ["-wal", "-shm"] { try? FileManager.default.removeItem(atPath: path + end) }
    }

    private func run(_ sql: String, _ values: [Any?]) -> Int64 {
        var st: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &st, nil) == SQLITE_OK else { return 0 }
        defer { sqlite3_finalize(st) }
        let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        for (i, v) in values.enumerated() {
            let n = Int32(i + 1)
            switch v {
            case let s as String: sqlite3_bind_text(st, n, s, -1, transient)
            case let x as Int: sqlite3_bind_int64(st, n, Int64(x))
            case let x as Int64: sqlite3_bind_int64(st, n, x)
            case let d as Data: _ = d.withUnsafeBytes { sqlite3_bind_blob(st, n, $0.baseAddress, Int32(d.count), transient) }
            default: sqlite3_bind_null(st, n)
            }
        }
        sqlite3_step(st)
        return sqlite3_last_insert_rowid(db)
    }

    private func one(_ sql: String, _ values: [Any?]) -> Int64? {
        var st: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &st, nil) == SQLITE_OK else { return nil }
        defer { sqlite3_finalize(st) }
        let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        for (i, v) in values.enumerated() { if let s = v as? String { sqlite3_bind_text(st, Int32(i + 1), s, -1, transient) } }
        return sqlite3_step(st) == SQLITE_ROW ? sqlite3_column_int64(st, 0) : nil
    }

    /// One message, as Messages would store it. `inBody` puts the words in attributedBody and leaves text empty.
    @discardableResult
    func add(_ text: String, from handle: String, to: String? = TextFixture.account, service: String = "iMessage", fromMe: Bool = false,
             group: Bool = false, tapback: Bool = false, edited: Bool = false, inBody: Bool = false, age: TimeInterval = 30,
             attachments: [String] = [], joined: Bool = true) -> Int64 {
        let h = one("SELECT ROWID FROM handle WHERE id = ? AND service = ?", [handle, service]) ?? run("INSERT INTO handle (id, service) VALUES (?, ?)", [handle, service])
        let guid = (group ? "iMessage;+;chat" : "iMessage;-;") + handle
        let chat = one("SELECT ROWID FROM chat WHERE guid = ?", [guid]) ?? {
            let c = run("INSERT INTO chat (guid, style, chat_identifier, service_name, account_login) VALUES (?, ?, ?, ?, ?)",
                        [guid, group ? 43 : 45, handle, service, "E:" + Self.account])
            _ = run("INSERT INTO chat_handle_join (chat_id, handle_id) VALUES (?, ?)", [c, h])
            if group {
                let other = run("INSERT OR IGNORE INTO handle (id, service) VALUES (?, ?)", ["+447700900150", service])
                _ = run("INSERT OR IGNORE INTO chat_handle_join (chat_id, handle_id) VALUES (?, ?)", [c, other])
            }
            return c
        }()
        let stamp = Int64((Date().timeIntervalSinceReferenceDate - age) * 1_000_000_000)
        let m = run("""
            INSERT INTO message (guid, text, attributedBody, handle_id, service, account, date, is_from_me, cache_has_attachments,
                                 associated_message_type, date_edited, destination_caller_id)
            VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
            """, [UUID().uuidString, inBody ? nil : text, inBody ? Self.body(text) : nil, h, service, "E:" + Self.account, stamp, fromMe ? 1 : 0,
                  attachments.isEmpty ? 0 : 1, tapback ? 2000 : 0, edited ? stamp : 0, to])
        if joined { _ = run("INSERT INTO chat_message_join (chat_id, message_id, message_date) VALUES (?, ?, ?)", [chat, m, stamp]) }
        for a in attachments {
            let id = UUID().uuidString
            let mime = a.hasSuffix(".pdf") ? "application/pdf" : "image/" + (a as NSString).pathExtension.lowercased()
            let att = run("INSERT INTO attachment (guid, original_guid, filename, mime_type, transfer_state, transfer_name) VALUES (?, ?, ?, ?, 5, ?)",
                          [id, id, a, mime, (a as NSString).lastPathComponent])
            _ = run("INSERT INTO message_attachment_join (message_id, attachment_id) VALUES (?, ?)", [m, att])
        }
        return m
    }

    /// The words as Messages archives them when the text column is empty: an attributed string in typedstream form,
    /// made by the system's own archiver.
    static func body(_ text: String) -> Data {
        NSArchiver.archivedData(withRootObject: NSAttributedString(string: text))
    }

    // MARK: Files

    /// A small picture with something in it, as a PNG, JPEG or HEIC (an iPhone's photo format).
    static func picture(_ url: URL, type: UTType, width: Int = 320, height: Int = 200) -> Bool {
        let space = CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
        ctx.setFillColor(CGColor(red: 0.2, green: 0.5, blue: 0.8, alpha: 1)); ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        ctx.setFillColor(CGColor(red: 1, green: 0.8, blue: 0.2, alpha: 1)); ctx.fillEllipse(in: CGRect(x: 40, y: 40, width: 120, height: 120))
        guard let image = ctx.makeImage(), let dest = CGImageDestinationCreateWithURL(url as CFURL, type.identifier as CFString, 1, nil) else { return false }
        CGImageDestinationAddImage(dest, image, nil)
        return CGImageDestinationFinalize(dest)
    }

    /// A one-page PDF with a line of words.
    static func pdf(_ url: URL, words: String) -> Bool {
        var box = CGRect(x: 0, y: 0, width: 300, height: 200)
        guard let ctx = CGContext(url as CFURL, mediaBox: &box, nil) else { return false }
        ctx.beginPDFPage(nil)
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: words, attributes: [.font: NSFont.systemFont(ofSize: 14)]))
        ctx.textPosition = CGPoint(x: 20, y: 100)
        CTLineDraw(line, ctx)
        ctx.endPDFPage()
        ctx.closePDF()
        return FileManager.default.fileExists(atPath: url.path)
    }

    /// A real two-second video file, so a "download" has a length to read: a 32 by 32 grey ProRes clip made for
    /// these tests and kept here as bytes, because writing one inside a long test run can wait on the system's
    /// video writer for ever.
    static func video(_ url: URL) -> Bool {
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        guard let d = Data(base64Encoded: clip) else { return false }
        return (try? d.write(to: url)) != nil
    }

    private static let clip =
        "AAAAFGZ0eXBxdCAgAAAAAHF0ICAAAAAId2lkZQAAA0htZGF0AAAA0GljcGYAlAAAYXBsMAAgACCAAAICBjAAAwQHCQsNDj8/BwcLDA4/Pz8JCw0OPz8/PwsLDQ4/Pz8/Cw0OPz8/Pz8N" +
        "Dj8/Pz8/Pw0/Pz8/Pz8/Pz8/Pz8/Pz8EBwkLDQ4/PwcHCwwOPz8/CQsNDj8/Pz8LCw0OPz8/PwsNDj8/Pz8/DQ4/Pz8/Pz8NPz8/Pz8/Pz8/Pz8/Pz8/QAAAACYAAjAADQANMAgAAwAC" +
        "F5j8gjCCMDAIAAMAAheY/IIwgjAAAAAAAAAAAAAAAAAAAAAAANBpY3BmAJQAAGFwbDAAIAAggAACAgYwAAMEBwkLDQ4/PwcHCwwOPz8/CQsNDj8/Pz8LCw0OPz8/PwsNDj8/Pz8/DQ4/" +
        "Pz8/Pz8NPz8/Pz8/Pz8/Pz8/Pz8/BAcJCw0OPz8HBwsMDj8/PwkLDQ4/Pz8/CwsNDj8/Pz8LDQ4/Pz8/Pw0OPz8/Pz8/DT8/Pz8/Pz8/Pz8/Pz8/P0AAAAAmAAIwAA0ADTAIAAMAAheY" +
        "/IIwgjAwCAADAAIXmPyCMIIwAAAAAAAAAAAAAAAAAAAAAADQaWNwZgCUAABhcGwwACAAIIAAAgIGMAADBAcJCw0OPz8HBwsMDj8/PwkLDQ4/Pz8/CwsNDj8/Pz8LDQ4/Pz8/Pw0OPz8/" +
        "Pz8/DT8/Pz8/Pz8/Pz8/Pz8/PwQHCQsNDj8/BwcLDA4/Pz8JCw0OPz8/PwsLDQ4/Pz8/Cw0OPz8/Pz8NDj8/Pz8/Pw0/Pz8/Pz8/Pz8/Pz8/Pz9AAAAAJgACMAANAA0wCAADAAIXmPyC" +
        "MIIwMAgAAwACF5j8gjCCMAAAAAAAAAAAAAAAAAAAAAAA0GljcGYAlAAAYXBsMAAgACCAAAICBjAAAwQHCQsNDj8/BwcLDA4/Pz8JCw0OPz8/PwsLDQ4/Pz8/Cw0OPz8/Pz8NDj8/Pz8/" +
        "Pw0/Pz8/Pz8/Pz8/Pz8/Pz8EBwkLDQ4/PwcHCwwOPz8/CQsNDj8/Pz8LCw0OPz8/PwsNDj8/Pz8/DQ4/Pz8/Pz8NPz8/Pz8/Pz8/Pz8/Pz8/QAAAACYAAjAADQANMAgAAwACF5j8gjCC" +
        "MDAIAAMAAheY/IIwgjAAAAAAAAAAAAAAAAAAAAAAAu1tb292AAAAbG12aGQAAAAA51rhyeda4ckAAAJYAAAEsAABAAABAAAAAAAAAAAAAAAAAQAAAAAAAAAAAAAAAAAAAAEAAAAAAAAA" +
        "AAAAAAAAAEAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAACAAACeXRyYWsAAABcdGtoZAAAAA/nWuHJ51rhyQAAAAEAAAAAAAAEsAAAAAAAAAAAAAAAAAAAAAAAAQAAAAAAAAAA" +
        "AAAAAAAAAAEAAAAAAAAAAAAAAAAAAEAAAAAAIAAAACAAAAAAAER0YXB0AAAAFGNsZWYAAAAAACAAAAAgAAAAAAAUcHJvZgAAAAAAIAAAACAAAAAAABRlbm9mAAAAAAAgAAAAIAAAAAAA" +
        "JGVkdHMAAAAcZWxzdAAAAAAAAAABAAAEsAAAAAAAAQAAAAABrW1kaWEAAAAgbWRoZAAAAADnWuHJ51rhyQAAAlgAAASwVcQAAAAAADFoZGxyAAAAAG1obHJ2aWRlYXBwbAAAAAAAAAAA" +
        "EENvcmUgTWVkaWEgVmlkZW8AAAFUbWluZgAAABR2bWhkAAAAAQBAgACAAIAAAAAAOGhkbHIAAAAAZGhscmFsaXNhcHBsAAAAAAAAAAAXQ29yZSBNZWRpYSBEYXRhIEhhbmRsZXIAAAAk" +
        "ZGluZgAAABxkcmVmAAAAAAAAAAEAAAAMYWxpcwAAAAEAAADcc3RibAAAAHRzdHNkAAAAAAAAAAEAAABkYXBjbwAAAAAAAAABAAAAAAAAAAAAAAAAAAAD/wAgACAASAAAAEgAAAAAAAAA" +
        "ARZBcHBsZSBQcm9SZXMgNDIyIFByb3h5AAAAAAAAAAAAABj//wAAAApmaWVsAQAAAAAAAAAAGHN0dHMAAAAAAAAAAQAAAAQAAAEsAAAAHHN0c2MAAAAAAAAAAQAAAAEAAAACAAAAAQAA" +
        "ABRzdHN6AAAAAAAAANAAAAAEAAAAGHN0Y28AAAAAAAAAAgAAACQAAAHE"
}
#endif
