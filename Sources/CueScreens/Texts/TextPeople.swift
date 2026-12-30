import Foundation

/// A phone number or Apple ID email as Messages stores a sender: a number in international form (+447700900123),
/// an email in lower case. What the operator types (07700 900123, +44 7700 900123, Name@Church.org) and what the
/// message database holds are compared in this one form.
enum TextHandle {
    /// The country code a number typed without one belongs to, from this Mac's region (the UK when unknown).
    static var homeCode: String {
        let codes = ["GB": "44", "IE": "353", "US": "1", "CA": "1", "AU": "61", "NZ": "64", "ZA": "27"]
        return codes[Locale.current.region?.identifier ?? "GB"] ?? "44"
    }

    /// Nil when it is neither an email nor a phone number.
    static func normalise(_ raw: String, home: String = homeCode) -> String? {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        for prefix in ["mailto:", "tel:", "e:", "p:"] where s.lowercased().hasPrefix(prefix) { s = String(s.dropFirst(prefix.count)) }
        if s.contains("@") {
            let e = s.lowercased()
            let parts = e.split(separator: "@", omittingEmptySubsequences: false)
            guard parts.count == 2, !parts[0].isEmpty, parts[1].contains("."), !parts[1].hasPrefix("."), !parts[1].hasSuffix("."),
                  !e.contains(where: \.isWhitespace) else { return nil }
            return e
        }
        let plus = s.hasPrefix("+")
        guard s.allSatisfy({ $0.isNumber || " -().+".contains($0) }) else { return nil }
        var digits = s.filter { $0.isASCII && $0.isNumber }
        guard !digits.isEmpty else { return nil }
        if !plus {
            if digits.hasPrefix("00") { digits = String(digits.dropFirst(2)) }
            else if digits.hasPrefix("0") { digits = home + digits.dropFirst() }
            else if home == "1", digits.count == 10 { digits = home + digits }
            else if digits.hasPrefix(home), digits.count >= home.count + 9 {}
            else if digits.count == 10, home != "1" { digits = home + digits }     // 7700 900123, the leading 0 left off
            else { return nil }
        } else if digits.hasPrefix(home + "0") {
            digits = home + digits.dropFirst(home.count + 1)                         // +44 (0)7700 900123
        }
        guard (8...15).contains(digits.count) else { return nil }
        return "+" + digits
    }

    /// A number as people read it: +44 7700 900123. Emails as they are.
    static func display(_ handle: String) -> String {
        guard handle.hasPrefix("+44"), handle.count == 13 else { return handle }
        let d = Array(handle)
        return String(d[0..<3]) + " " + String(d[3..<7]) + " " + String(d[7...])
    }
}

/// Someone allowed to text Ask Claude.
struct TextPerson: Codable, Identifiable, Equatable {
    var id = UUID()
    var name: String
    /// Normalised (TextHandle).
    var handle: String
}

/// One exchange kept so a short answer to a question ("which time?" "the 10:30") makes sense: the words only.
struct TextExchange: Codable, Equatable {
    var at: Date
    var asked: String
    var reply: String
}

/// Text Ask Claude's settings and its place in the message database. Kept on this Mac only, in a file of its own
/// outside the library, so nothing Claude can reach (show.json, the tools, the connector) holds the approved list,
/// and a library that is copied or synced carries nobody's number.
struct TextSettings: Codable, Equatable {
    var enabled = false
    /// The address on this Mac's Messages that people text (an Apple ID email or a number), normalised.
    var account = ""
    var people: [TextPerson] = []
    /// Every message row up to this one has been dealt with. Nil until first switched on, when it is set to the
    /// newest row there is, so history from before is never read.
    var handledRow: Int64?
    /// Rows after `handledRow` already dealt with out of order (a blocked sender's, while a request ahead waits).
    var doneRows: [Int64] = []
    /// Rows of a request that had started when the app last stopped: never run a second time.
    var startedRows: [Int64] = []
    /// The last few exchanges with each sender, by handle.
    var history: [String: [TextExchange]] = [:]

    func person(for handle: String) -> TextPerson? {
        guard let h = TextHandle.normalise(handle) else { return nil }
        return people.first { $0.handle == h }
    }
}

/// Where Text Ask Claude keeps its files on this Mac. The installed app has one folder; a test copy has another per
/// library, so a test never reads or changes the installed app's list, place or log.
enum TextFiles {
    static var dir: URL {
        let env = ProcessInfo.processInfo.environment
        if let d = env["CUESCREENS_TEXT_DIR"], !d.isEmpty { return URL(fileURLWithPath: d) }
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        if !TestCopy.isTestCopy { return support.appendingPathComponent("CueScreens/Texts") }
        let lib = env["CUESCREENS_LIBRARY"] ?? "none"
        // The same folder every launch for the same library (Swift's own string hash changes each launch).
        let tag = String(lib.utf8.reduce(UInt64(5381)) { ($0 &* 33) &+ UInt64($1) }, radix: 36)
        return FileManager.default.temporaryDirectory.appendingPathComponent("CueScreens Test Texts/\(tag)")
    }

    /// Writes a file only this user can read: the list holds phone numbers and the log holds what people asked.
    static func write(_ data: Data, to name: String) {
        let fm = FileManager.default
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let url = dir.appendingPathComponent(name)
        try? data.write(to: url, options: .atomic)
        try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }

    static func read(_ name: String) -> Data? { try? Data(contentsOf: dir.appendingPathComponent(name)) }

    static let coder: (JSONEncoder, JSONDecoder) = {
        let e = JSONEncoder(), d = JSONDecoder()
        e.dateEncodingStrategy = .iso8601; d.dateDecodingStrategy = .iso8601
        e.outputFormatting = [.sortedKeys]
        return (e, d)
    }()

    static func load<T: Decodable>(_ type: T.Type, _ name: String) -> T? {
        read(name).flatMap { try? coder.1.decode(type, from: $0) }
    }

    static func save<T: Encodable>(_ value: T, _ name: String) {
        if let d = try? coder.0.encode(value) { write(d, to: name) }
    }
}
