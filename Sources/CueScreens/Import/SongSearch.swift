import Foundation

/// Song search: find a song's words on the web (or take words pasted from anywhere) and lay them out the
/// way the app lays out songs: sections as groups (Verse 1, Chorus, Bridge), two to four short lines a
/// slide, no commas or full stops at line ends, and an arrangement when a section is sung more than once.
///
/// The church projects the words under its own CCLI licence. Each source is a public service with a
/// documented API whose terms allow an app to fetch lyrics from it; the app names itself honestly in
/// every request and waits when a source says it is busy. More sources plug in as `LyricsSource`s.

/// One song a source found.
struct LyricsMatch: Identifiable, Hashable, Sendable {
    /// "<source key>:<the source's own id>", stable enough to fetch the words again.
    var id: String
    var source: String
    var title: String
    var artist: String
    var album: String = ""
    var seconds: Int? = nil
    /// The words, when the search already brought them.
    var words: String? = nil

    /// One line for a list: title, artist, album and where it came from.
    var line: String {
        var parts = [title]
        if !artist.isEmpty { parts.append(artist) }
        if !album.isEmpty && album.caseInsensitiveCompare(title) != .orderedSame { parts.append(album) }
        return parts.joined(separator: " · ") + " (\(source))"
    }
}

/// A place songs' words come from.
protocol LyricsSource: Sendable {
    /// The prefix of its matches' ids.
    var key: String { get }
    /// Its name, shown next to each match.
    var name: String { get }
    func search(title: String, artist: String) async throws -> [LyricsMatch]
    /// The words of one match, by the source's own id (without the key prefix).
    func words(id: String) async throws -> String
}

struct SongSearchError: LocalizedError {
    var message: String
    var errorDescription: String? { message }
}

enum SongSearch {
    /// The sources searched, in this order. Self-tests swap in a made-up source so nothing goes online.
    nonisolated(unsafe) static var sources: [any LyricsSource] = [LRCLIB()]

    /// How the app names itself to every source: name, version and home page.
    static var userAgent: String {
        let v = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "dev"
        return "Churchfront Screens/\(v) (https://churchfront.com/churchfront-screens/)"
    }

    /// Recent matches by id, so picking one (or the assistant naming one) never asks the source again.
    private static let recent = Recent()

    /// Searches every source, one after another (sources ask apps not to send requests at once). A source
    /// that fails is named in `problems`; the others' matches still come back. The same words found twice
    /// (one recording listed under two albums) come back once.
    static func search(title: String, artist: String = "") async -> (matches: [LyricsMatch], problems: [String]) {
        let t = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let a = artist.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return ([], ["Type the song's title."]) }
        var all: [LyricsMatch] = []
        var problems: [String] = []
        for s in sources {
            do { all += try await s.search(title: t, artist: a) }
            catch { problems.append("\(s.name): \(error.localizedDescription)") }
        }
        let want = loose(t), wantArtist = loose(a)
        func score(_ m: LyricsMatch) -> Int {
            let lt = loose(m.title)
            var s = lt == want ? 4 : (lt.hasPrefix(want) || want.hasPrefix(lt) ? 2 : (lt.contains(want) ? 1 : 0))
            let la = loose(m.artist)
            if !wantArtist.isEmpty && la.contains(wantArtist) { s += 3 }
            // One search box: the artist typed after (or before) the title.
            if wantArtist.isEmpty && la.count >= 3 && want.contains(la) { s += 3 }
            return s
        }
        var seen = Set<String>()
        var out: [LyricsMatch] = []
        for m in all.enumerated().sorted(by: { (score($0.element), -$0.offset) > (score($1.element), -$1.offset) }).map(\.element) {
            let fingerprint = m.words.map { String(loose($0).prefix(400)) } ?? m.id
            guard seen.insert(fingerprint).inserted else { continue }
            out.append(m)
            if out.count == 15 { break }
        }
        out.forEach(recent.put)
        return (out, problems)
    }

    /// What the New Song sheet says after a search: how many matches, that nothing was found, or that the
    /// search failed (with the source's reason). `problem` marks a failure, shown as a warning.
    static func note(title: String, found: Int, problems: [String]) -> (text: String, problem: Bool) {
        let why = problems.joined(separator: " ")
        if found == 0 && !problems.isEmpty {
            return ("The search didn't work. \(why) Check the internet connection and try again, or paste the lyrics.", true)
        }
        if found == 0 {
            return ("Nothing found for \u{201C}\(title)\u{201D}. Check the spelling, try fewer words or add the artist, or paste the lyrics.", false)
        }
        let count = found == 1 ? "1 match." : "\(found) matches."
        return (problems.isEmpty ? "\(count) Pick one to load its words." : "\(count) Pick one to load its words. \(why)", !problems.isEmpty)
    }

    /// The words of a match: the copy the search brought, else asked of its source.
    static func words(for id: String) async throws -> String {
        if let w = recent.get(id)?.words, !w.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return w }
        let parts = id.split(separator: ":", maxSplits: 1).map(String.init)
        guard parts.count == 2, let s = sources.first(where: { $0.key == parts[0] }) else {
            throw SongSearchError(message: "\(id) isn't a song search match. Search first and use a match's id.")
        }
        let w = try await s.words(id: parts[1])
        guard !w.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw SongSearchError(message: "\(s.name) has no words for that song.")
        }
        return w
    }

    /// A match seen in a recent search, by id.
    static func match(_ id: String) -> LyricsMatch? { recent.get(id) }

    /// Songs already in the library with this title, so the operator reuses one instead of making a
    /// duplicate. Brackets ("(Live)") and punctuation don't count.
    /// `within` also takes songs whose whole name appears in a longer search ("be thou my vision michael card").
    @MainActor
    static func inLibrary(_ title: String, within: Bool = false) -> [Presentation] {
        let want = ChordCharts.loose(title)
        guard !want.isEmpty else { return [] }
        return Store.shared.presentations.filter { p in
            guard p.kind == .song else { return false }
            let n = ChordCharts.loose(p.name)
            return n == want || (within && n.count >= 6 && want.contains(n))
        }
    }

    static func loose(_ s: String) -> String { s.lowercased().filter { $0.isLetter || $0.isNumber } }

    /// A small thread-safe store of recent matches.
    private final class Recent: @unchecked Sendable {
        private let lock = NSLock()
        private var byID: [String: LyricsMatch] = [:]
        func put(_ m: LyricsMatch) {
            lock.lock(); defer { lock.unlock() }
            if byID.count > 500 { byID.removeAll() }
            byID[m.id] = m
        }
        func get(_ id: String) -> LyricsMatch? { lock.lock(); defer { lock.unlock() }; return byID[id] }
    }
}

// MARK: - LRCLIB

/// LRCLIB (lrclib.net), a free and open lyrics database. Its public API needs no key; it asks clients to
/// name themselves in User-Agent (app, version, home page), to send requests one at a time with a short
/// gap, and to wait as long as Retry-After says on a 429 or 503 before asking again.
/// API reference: https://lrclib.net/docs (plain text: https://lrclib.net/docs.txt).
struct LRCLIB: LyricsSource {
    let key = "lrclib"
    let name = "LRCLIB"
    static let base = "https://lrclib.net"

    func search(title: String, artist: String) async throws -> [LyricsMatch] {
        var c = URLComponents(string: Self.base + "/api/search")!
        // With no artist, `q` matches the words against title, artist and album at once, so one search box
        // takes "be thou my vision" or "be thou my vision michael card" alike.
        c.queryItems = artist.isEmpty ? [URLQueryItem(name: "q", value: title)]
            : [URLQueryItem(name: "track_name", value: title), URLQueryItem(name: "artist_name", value: artist)]
        return try Self.parse(try await Self.get(c.url!), key: key, name: name)
    }

    func words(id: String) async throws -> String {
        guard !id.isEmpty, id.allSatisfy(\.isNumber) else { throw SongSearchError(message: "\(id) isn't an LRCLIB id.") }
        let found = try Self.parse(try await Self.get(URL(string: Self.base + "/api/get/" + id)!), key: key, name: name)
        return found.first?.words ?? ""
    }

    /// Matches from a search answer (an array) or a single record. Instrumentals and records without words
    /// are left out. Synced lyrics stand in when there are no plain ones; the shaper drops their times.
    static func parse(_ data: Data, key: String = "lrclib", name: String = "LRCLIB") throws -> [LyricsMatch] {
        let obj = try JSONSerialization.jsonObject(with: data)
        let records = (obj as? [[String: Any]]) ?? ((obj as? [String: Any]).map { [$0] } ?? [])
        return records.compactMap { r in
            guard r["instrumental"] as? Bool != true else { return nil }
            let plain = (r["plainLyrics"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let synced = (r["syncedLyrics"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let words = plain.isEmpty ? synced : plain
            guard !words.isEmpty, let id = (r["id"] as? NSNumber)?.int64Value else { return nil }
            return LyricsMatch(id: "\(key):\(id)", source: name,
                               title: r["trackName"] as? String ?? r["name"] as? String ?? "",
                               artist: r["artistName"] as? String ?? "",
                               album: r["albumName"] as? String ?? "",
                               seconds: (r["duration"] as? NSNumber).map { Int($0.doubleValue.rounded()) },
                               words: words)
        }
    }

    private static let gate = Gate()

    /// One GET, after any wait LRCLIB asked for and a short gap since the last request.
    static func get(_ url: URL) async throws -> Data {
        let wait = gate.waitBeforeNext()
        if let busy = wait.busyFor {
            throw SongSearchError(message: "LRCLIB asked apps to wait. Try again in \(Int(busy.rounded(.up))) seconds.")
        }
        if wait.gap > 0 { try await Task.sleep(nanoseconds: UInt64(wait.gap * 1_000_000_000)) }
        var req = URLRequest(url: url)
        req.timeoutInterval = 15
        req.setValue(SongSearch.userAgent, forHTTPHeaderField: "User-Agent")
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        let (data, resp) = try await URLSession.shared.data(for: req)
        let http = resp as? HTTPURLResponse
        let code = http?.statusCode ?? 0
        if code == 429 || code == 503 {
            let after = Double(http?.value(forHTTPHeaderField: "Retry-After") ?? "") ?? 60
            // A little random extra, as LRCLIB asks, so throttled clients don't all come back at once.
            gate.busy(for: after * (1 + Double.random(in: 0...0.3)))
            throw SongSearchError(message: "LRCLIB is busy. Try again in \(Int(after)) seconds.")
        }
        if code == 404 { return Data("[]".utf8) }
        guard (200..<300).contains(code) else { throw SongSearchError(message: "LRCLIB answered \(code).") }
        return data
    }

    /// Remembers when LRCLIB may next be asked.
    private final class Gate: @unchecked Sendable {
        private let lock = NSLock()
        private var notBefore = Date.distantPast
        private var last = Date.distantPast
        func waitBeforeNext() -> (busyFor: Double?, gap: Double) {
            lock.lock(); defer { lock.unlock() }
            let now = Date()
            if now < notBefore { return (notBefore.timeIntervalSince(now), 0) }
            let gap = max(0, 0.3 - now.timeIntervalSince(last))
            last = now.addingTimeInterval(gap)
            return (nil, gap)
        }
        func busy(for seconds: Double) { lock.lock(); notBefore = Date().addingTimeInterval(seconds); lock.unlock() }
    }
}

// MARK: - Shaping

/// Turns a song's words, labelled or not, into lyrics text the way `LyricParser` reads it: "[Name]" before
/// each section, a blank line between slides, and a bare "[Chorus]" wherever a section is sung again.
/// `song(_:)` then makes the presentation with LyricParser and an arrangement from those headers.
///
/// Words with no section names get them from their shape. The approach follows FreeShow's automatic
/// sections for plain text (src/frontend/converters/txtAutoSections.ts in github.com/ChurchApps/FreeShow,
/// GPL-3.0), written afresh here: stanzas that are nearly the same count as one section; the section sung
/// most is the chorus; a stanza shaped like the first verse is a verse; one just before the chorus that
/// isn't verse-shaped is the pre-chorus; after a chorus, a short stanza that repeats itself is a tag and
/// anything else that isn't verse-shaped is the bridge.
enum SongShaper {
    struct Shaped {
        /// Labelled lyrics, as LyricParser reads them.
        var text: String
        /// A title found in the words (a SongSelect file's first line), else empty.
        var title: String = ""
        /// CCLI details found in the words (a SongSelect file's footer).
        var ccli = CCLIInfo()
        /// True when the words came with their own section names.
        var labelled = false
        /// The most lines a slide got.
        var linesPerSlide = 4
    }

    /// Lines per slide when the operator leaves it to the app: two when the lines are long, else four.
    static func autoLines(_ words: String) -> Int {
        let lines = words.components(separatedBy: .newlines).map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty && LyricParser.sectionName($0) == nil }
        guard !lines.isEmpty else { return 4 }
        return lines.map(\.count).reduce(0, +) / lines.count > 34 ? 2 : 4
    }

    /// `maxLines` 0 picks for the words (`autoLines`); a stanza longer than it is split into slides as even
    /// as can be (six lines at four a slide are two slides of three).
    static func shape(_ raw: String, maxLines: Int = 0) -> Shaped {
        var lines = raw.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
            .components(separatedBy: "\n")
        var out = Shaped(text: "")
        out.ccli = TextImport.songSelectFooter(&lines, title: &out.title)

        // Timed lyrics (LRC): drop the tag lines and the times.
        lines = lines.compactMap { l in
            let t = l.trimmingCharacters(in: .whitespaces)
            if t.range(of: #"^\[(ar|ti|al|au|by|length|offset|re|ve|#):.*\]$"#, options: [.regularExpression, .caseInsensitive]) != nil { return nil }
            return t.replacingOccurrences(of: #"^(\[\d{1,3}:\d{2}(?:[.:]\d{1,3})?\]\s*)+"#, with: "", options: .regularExpression)
        }

        // Blocks: a header and its stanzas. Without headers each stanza is a block of its own.
        struct Block { var name: String?; var stanzas: [[String]] = []; var times = 1 }
        var blocks: [Block] = []
        var cur: Block? = nil
        var stanza: [String] = []
        func endStanza() {
            guard !stanza.isEmpty else { return }
            if cur == nil { cur = Block(name: nil) }
            cur!.stanzas.append(stanza)
            stanza = []
        }
        func endBlock() { endStanza(); if let c = cur { blocks.append(c) }; cur = nil }
        for l in lines {
            if let h = header(l) {
                endBlock()
                cur = Block(name: h.name, times: h.times)
                continue
            }
            let t = tidy(l)
            if t.isEmpty {
                endStanza()
                if cur?.name == nil { endBlock() }
            } else {
                stanza.append(t)
            }
        }
        endBlock()
        let max = maxLines > 0 ? maxLines : autoLines(blocks.flatMap { $0.stanzas.flatMap { $0 } }.joined(separator: "\n"))
        out.linesPerSlide = max

        // Names for blocks that have none.
        out.labelled = blocks.contains { $0.name != nil }
        if !out.labelled {
            let names = detect(blocks.map { $0.stanzas.flatMap { $0 } })
            for i in blocks.indices { blocks[i].name = names[i] }
        } else {
            var used = Set(blocks.compactMap(\.name))
            var verse = 1
            for i in blocks.indices where blocks[i].name == nil {
                let mine = blocks[i].stanzas.flatMap { $0 }
                if let twin = blocks.first(where: { $0.name != nil && !$0.stanzas.isEmpty && alike($0.stanzas.flatMap { $0 }, mine) }) {
                    blocks[i].name = twin.name
                } else {
                    while used.contains("Verse \(verse)") { verse += 1 }
                    blocks[i].name = "Verse \(verse)"
                    used.insert("Verse \(verse)")
                }
            }
        }

        // One name, one set of words: a name written over different words ("Verse" three times) is numbered.
        var contents: [String: [[String]]] = [:]   // name -> its distinct words, in order
        var which: [Int: Int] = [:]                // block -> index into its name's contents
        for (i, b) in blocks.enumerated() {
            let n = b.name!
            let words = b.stanzas.flatMap { $0 }
            if words.isEmpty { which[i] = Swift.max(0, (contents[n]?.count ?? 1) - 1); continue }
            if let k = contents[n, default: []].firstIndex(where: { alike($0, words) }) { which[i] = k }
            else { contents[n, default: []].append(words); which[i] = contents[n]!.count - 1 }
        }
        // "Verse" over three sets of words becomes Verse 1, 2 and 3; a numbered name over two ("Verse 2"
        // twice) keeps it for the first and takes the next free number for the other.
        var taken = Set(blocks.compactMap(\.name))
        var rename: [String: [String]] = [:]
        for n in contents.keys.sorted() where contents[n]!.count > 1 {
            let numbered = n.last?.isNumber == true
            let base = numbered ? String(n.reversed().drop(while: \.isNumber).reversed()).trimmingCharacters(in: .whitespaces) : n
            if !numbered { taken.remove(n) }
            var k = 1
            rename[n] = contents[n]!.indices.map { idx in
                if idx == 0 && numbered { return n }
                while taken.contains("\(base) \(k)") { k += 1 }
                taken.insert("\(base) \(k)")
                return "\(base) \(k)"
            }
        }
        for i in blocks.indices {
            if let r = rename[blocks[i].name!] { blocks[i].name = r[min(which[i] ?? 0, r.count - 1)] }
        }

        // The text: each section's words once, then only its header where it's sung again.
        var text: [String] = []
        var written = Set<String>()
        for b in blocks {
            let n = b.name!
            for _ in 0..<Swift.max(1, b.times) {
                text.append("[\(n)]")
                if !b.stanzas.isEmpty && !written.contains(n) {
                    written.insert(n)
                    let slides = b.stanzas.flatMap { split($0, max: max) }
                    text.append(slides.map { $0.joined(separator: "\n") }.joined(separator: "\n\n"))
                }
                text.append("")
            }
        }
        // A header sung before its words appear (a "Repeat chorus" with no chorus written) has nothing to show.
        out.text = text.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        return out
    }

    /// Labelled lyrics to a song: groups from LyricParser, and an arrangement in the order the headers come
    /// when a section is sung more than once (or out of the written order).
    static func song(_ text: String, name: String, ccli: CCLIInfo = CCLIInfo()) -> Presentation {
        var p = Presentation(name: name.isEmpty ? "Untitled Song" : name, kind: .song, groups: LyricParser.parse(text))
        p.ccli = ccli
        p.themeID = nil   // follows its type's theme
        let order = text.components(separatedBy: "\n").compactMap { LyricParser.sectionName($0) }
        let ids = order.compactMap { n in p.groups.first(where: { $0.name == n })?.id }
        // Only when every group is placed, so nothing written goes missing from the show.
        if Set(ids) == Set(p.groups.map(\.id)), ids != p.groups.map(\.id) {
            let a = Arrangement(name: "Default", groupIDs: ids)
            p.arrangements = [a]
            p.arrangementID = a.id
        }
        return p
    }

    /// The section names in play order, for a preview: "Verse 1, Chorus, Verse 2, Chorus".
    static func order(_ p: Presentation) -> [String] {
        let groups = Dictionary(p.groups.map { ($0.id, $0.name) }, uniquingKeysWith: { a, _ in a })
        if let a = p.arrangements.first(where: { $0.id == p.arrangementID }) { return a.groupIDs.compactMap { groups[$0] } }
        return p.groups.map(\.name)
    }

    // MARK: Pieces

    /// A section header line, with how many times it's sung: "Chorus", "[Verse 2]", "Chorus x2",
    /// "(Repeat Chorus)", "Bridge:". Nil for a line of words.
    static func header(_ line: String) -> (name: String, times: Int)? {
        var t = line.trimmingCharacters(in: .whitespaces)
        guard !t.isEmpty, t.count <= 40 else { return nil }
        var times = 1
        let marks = #"\s*[\(\[]?\s*(?:[x×]\s*(\d+)|(\d+)\s*[x×])\s*[\)\]]?\s*$"#
        func stripTimes() {
            guard let r = t.range(of: marks, options: [.regularExpression, .caseInsensitive]) else { return }
            let n = Int(t[r].filter(\.isNumber)) ?? 1
            let rest = String(t[..<r.lowerBound])
            // Only when what's left still reads as a header ("Chorus x2", not "x2" alone).
            guard !rest.trimmingCharacters(in: .whitespaces).isEmpty else { return }
            t = rest; times = Swift.max(1, n)
        }
        let bracketed = (t.hasPrefix("[") && t.hasSuffix("]")) || (t.hasPrefix("(") && t.hasSuffix(")"))
        if bracketed { t = String(t.dropFirst().dropLast()).trimmingCharacters(in: .whitespaces) }
        stripTimes()
        if t.hasSuffix(":") { t.removeLast() }
        // "Repeat chorus", "Chorus (repeat)", "Chorus again"
        t = t.replacingOccurrences(of: #"(?i)^\s*repeat\s+(the\s+)?|\s*\(?\s*(repeat|again)\s*\)?\s*$"#, with: "", options: .regularExpression)
            .trimmingCharacters(in: .whitespaces)
        stripTimes()
        guard !t.isEmpty else { return nil }
        if let n = LyricParser.sectionName(t) { return (n, times) }
        // A square-bracketed line is a header whatever it says, as in LyricParser ("[Spontaneous]").
        if line.trimmingCharacters(in: .whitespaces).hasPrefix("[") && bracketed && !t.contains("[") { return (t, times) }
        return nil
    }

    /// A line of words, tidied for a slide: repeat marks ("(x2)") and spare spaces off, and no comma, full
    /// stop, semicolon, colon or dash at the end. Question and exclamation marks stay.
    static func tidy(_ line: String) -> String {
        var t = line.replacingOccurrences(of: "\t", with: " ").trimmingCharacters(in: .whitespaces)
        t = t.replacingOccurrences(of: #"\s*[\(\[]\s*(?:[x×]\s*\d+|\d+\s*[x×])\s*[\)\]]\s*$"#, with: "", options: [.regularExpression, .caseInsensitive])
        while t.contains("  ") { t = t.replacingOccurrences(of: "  ", with: " ") }
        let ends = Set(".,;:-–—…_*")
        while let last = t.last, ends.contains(last) { t.removeLast(); t = t.trimmingCharacters(in: .whitespaces) }
        return t
    }

    /// A stanza in slides of at most `max` lines, as even as can be.
    static func split(_ lines: [String], max: Int) -> [[String]] {
        guard max > 0, lines.count > max else { return lines.isEmpty ? [] : [lines] }
        let n = (lines.count + max - 1) / max
        let base = lines.count / n, extra = lines.count % n
        var out: [[String]] = []
        var i = 0
        for k in 0..<n {
            let size = base + (k < extra ? 1 : 0)
            out.append(Array(lines[i..<i + size]))
            i += size
        }
        return out
    }

    // MARK: Finding sections

    static func words(_ lines: [String]) -> [String] {
        lines.joined(separator: " ").lowercased()
            .split(whereSeparator: { !($0.isLetter || $0.isNumber || $0 == "'") }).map(String.init)
    }

    /// How alike two stanzas' words are, 0 to 1 (shared words over all words, counting repeats).
    static func similarity(_ a: [String], _ b: [String]) -> Double {
        let wa = words(a), wb = words(b)
        guard !wa.isEmpty || !wb.isEmpty else { return 1 }
        var counts: [String: Int] = [:]
        wa.forEach { counts[$0, default: 0] += 1 }
        var shared = 0
        for w in wb where counts[w, default: 0] > 0 { counts[w]! -= 1; shared += 1 }
        return Double(2 * shared) / Double(wa.count + wb.count)
    }

    /// The same section: nearly the same words, or most of one's lines in the other (a chorus written
    /// once short and once long).
    static func alike(_ a: [String], _ b: [String]) -> Bool {
        if similarity(a, b) >= 0.7 { return true }
        let la = a.map { SongSearch.loose($0) }.filter { !$0.isEmpty }, lb = b.map { SongSearch.loose($0) }.filter { !$0.isEmpty }
        guard !la.isEmpty, !lb.isEmpty else { return false }
        let sa = Set(la), sb = Set(lb)
        let inB = Double(la.filter(sb.contains).count) / Double(la.count)
        let inA = Double(lb.filter(sa.contains).count) / Double(lb.count)
        return Swift.max(inA, inB) >= 0.75 && Swift.min(la.count, lb.count) >= 2
    }

    /// Half or more of its lines are repeats of its other lines.
    static func repeatsItself(_ s: [String]) -> Bool {
        let l = s.map { SongSearch.loose($0) }.filter { !$0.isEmpty }
        return l.count >= 2 && Set(l).count <= (l.count + 1) / 2
    }

    /// Mostly one or two words over and over ("Hallelujah, hallelujah ...").
    static func chant(_ s: [String]) -> Bool {
        let w = words(s)
        guard w.count >= 6 else { return false }
        var counts: [String: Int] = [:]
        w.forEach { counts[$0, default: 0] += 1 }
        return counts.values.sorted(by: >).prefix(2).reduce(0, +) * 2 >= w.count
    }

    /// Names for stanzas written without any (see the type's comment).
    static func detect(_ stanzas: [[String]]) -> [String] {
        let n = stanzas.count
        guard n > 0 else { return [] }
        // Stanzas that are the same section share a cluster.
        var cluster = [Int](repeating: 0, count: n)
        var firsts: [Int] = []   // cluster -> its first stanza
        for i in 0..<n {
            if let c = firsts.firstIndex(where: { alike(stanzas[$0], stanzas[i]) }) { cluster[i] = c }
            else { cluster[i] = firsts.count; firsts.append(i) }
        }
        let size = (0..<firsts.count).map { c in cluster.filter { $0 == c }.count }

        // The chorus: the section sung most, short or repeating within itself scoring a little more, the
        // opening stanza a little less (songs mostly start on a verse). With nothing sung twice, a chant.
        var chorus: Int? = nil
        var best = Int.min
        for c in firsts.indices where size[c] > 1 {
            let s = stanzas[firsts[c]]
            var score = size[c] * 3
            if s.count <= 4 || repeatsItself(s) || chant(s) { score += 2 }
            if firsts[c] == 0 { score -= 4 }
            if score > best { best = score; chorus = c }
        }
        if chorus == nil, let i = (1..<Swift.max(1, n)).first(where: { chant(stanzas[$0]) }) { chorus = cluster[i] }

        // The first verse's shape: its line count and words per line.
        let v0 = stanzas[(0..<n).first(where: { cluster[$0] != chorus }) ?? 0]
        func perLine(_ s: [String]) -> Double { Double(words(s).count) / Double(Swift.max(1, s.count)) }
        func verseShaped(_ s: [String]) -> Bool { s.count == v0.count && abs(perLine(s) - perLine(v0)) <= 3 }

        var names = [String?](repeating: nil, count: firsts.count)
        var verse = 0, bridges = 0, preChorus = false
        var out: [String] = []
        for i in 0..<n {
            let c = cluster[i]
            if let name = names[c] { out.append(name); continue }
            let s = stanzas[i]
            let name: String
            let members = (0..<n).filter { cluster[$0] == c }
            let beforeChorus = chorus != nil && members.allSatisfy { $0 + 1 < n && cluster[$0 + 1] == chorus }
            let afterChorus = chorus != nil && (0..<i).contains { cluster[$0] == chorus }
            // Nothing else after it: the song ends on it.
            let last = !(i + 1..<n).contains { cluster[$0] != c }
            if c == chorus {
                name = "Chorus"
            } else if i > 0 && !afterChorus && beforeChorus && !preChorus && !verseShaped(s) {
                name = "Pre-Chorus"; preChorus = true
            } else if i == 0 || !afterChorus || verseShaped(s) {
                verse += 1; name = "Verse \(verse)"
            } else if last && s.count <= 6 && (repeatsItself(s) || chant(s)) {
                name = "Tag"
            } else {
                bridges += 1; name = bridges == 1 ? "Bridge" : "Bridge \(bridges)"
            }
            names[c] = name
            out.append(name)
        }
        return out
    }
}
