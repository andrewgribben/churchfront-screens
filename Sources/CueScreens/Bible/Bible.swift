import Foundation

/// One Bible version's text. The King James Version is built in (public domain, bundled with the app);
/// others are downloaded or imported into the library's Bibles folder (`BibleLibrary`). Look up any
/// reference people actually type ("John 3:16", "jn 3:16-18", "1 Cor 13:4–7", "Psalm 23",
/// "Luke 10:38-42; Matthew 11:28-30") and turn it into slides, in one version or several side by side.
final class Bible: @unchecked Sendable {
    static let kjv = Bible(resource: "KJV")

    /// A book: its name in this version, its chapters of verses, its place among the 66 books (1 Genesis to 66
    /// Revelation) when known, and verses this version numbers as one passage: each `[chapter, first, last]`,
    /// the text on the first verse and the rest empty (The Message prints "16-18" over one paragraph).
    struct Book: Codable {
        var name: String
        var chapters: [[String]]
        var number: Int? = nil
        var spans: [[Int]]? = nil
    }

    /// The 66 books' usual English names, in order: the built-in KJV's names.
    static let canonicalNames = [
        "Genesis", "Exodus", "Leviticus", "Numbers", "Deuteronomy", "Joshua", "Judges", "Ruth", "1 Samuel", "2 Samuel",
        "1 Kings", "2 Kings", "1 Chronicles", "2 Chronicles", "Ezra", "Nehemiah", "Esther", "Job", "Psalms", "Proverbs",
        "Ecclesiastes", "Song of Solomon", "Isaiah", "Jeremiah", "Lamentations", "Ezekiel", "Daniel", "Hosea", "Joel", "Amos",
        "Obadiah", "Jonah", "Micah", "Nahum", "Habakkuk", "Zephaniah", "Haggai", "Zechariah", "Malachi",
        "Matthew", "Mark", "Luke", "John", "Acts", "Romans", "1 Corinthians", "2 Corinthians", "Galatians", "Ephesians",
        "Philippians", "Colossians", "1 Thessalonians", "2 Thessalonians", "1 Timothy", "2 Timothy", "Titus", "Philemon",
        "Hebrews", "James", "1 Peter", "2 Peter", "1 John", "2 John", "3 John", "Jude", "Revelation",
    ]

    /// Which of the 66 books a name means (1 to 66), in English: a name, a common short form or a unique start.
    static func canonicalNumber(_ name: String) -> Int? {
        resolve(name, in: canonicalNames).map { $0 + 1 }
    }

    /// The app's own Bible file: books in order, each a list of chapters, each a list of verses. A verse the
    /// version leaves out (Matthew 17:21 in most modern translations) is an empty string, so the numbers
    /// after it keep their places.
    struct File: Codable {
        var translation: String
        var abbreviation: String
        var publicDomain: Bool? = nil
        var source: String? = nil
        var credit: String? = nil        // the copyright line shown with its text; nil or empty is none
        var books: [Book]
    }

    let translation: String
    let abbreviation: String
    let publicDomain: Bool
    let source: String
    /// The copyright or attribution line shown under its text, empty when it needs none.
    let credit: String
    let books: [Book]
    /// Each book's place among the 66 (1 to 66), nil when it isn't one of them.
    let bookNumbers: [Int?]
    /// Verse ranges by book, then chapter: (first, last).
    private let spanIndex: [[Int: [(Int, Int)]]]

    init(file f: File) {
        translation = f.translation
        abbreviation = f.abbreviation
        publicDomain = f.publicDomain ?? false
        source = f.source ?? ""
        credit = (f.credit ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        // Some sources set a space before punctuation ("the LORD , all").
        let rx = try? NSRegularExpression(pattern: #"\s+([,;:.?!])"#)
        books = f.books.map { b in
            Book(name: b.name, chapters: b.chapters.map { ch in ch.map { v in
                let t = v.trimmingCharacters(in: .whitespacesAndNewlines)
                return rx.map { $0.stringByReplacingMatches(in: t, range: NSRange(t.startIndex..., in: t), withTemplate: "$1") } ?? t
            } }, number: b.number, spans: b.spans)
        }
        // A book without a number: by its name, or by its place when the version has all 66.
        bookNumbers = books.enumerated().map { i, b in
            b.number ?? Self.canonicalNumber(b.name) ?? (f.books.count == Self.canonicalNames.count ? i + 1 : nil)
        }
        spanIndex = books.map { b in
            var byChapter: [Int: [(Int, Int)]] = [:]
            for s in b.spans ?? [] where s.count == 3 && s[2] > s[1] { byChapter[s[0], default: []].append((s[1], s[2])) }
            return byChapter
        }
    }

    /// A Bible file in the app's format, or nil when the data isn't one.
    convenience init?(data: Data) {
        guard let f = try? JSONDecoder().decode(File.self, from: data), !f.books.isEmpty else { return nil }
        self.init(file: f)
    }

    convenience init(resource: String) {
        var url = Bundle.main.url(forResource: resource, withExtension: "json", subdirectory: "Bibles")
        #if DEBUG
        if url == nil {
            // A development build runs from .build, next to the project's Resources. Debug only, so a release
            // binary doesn't carry the path of the folder it was built in.
            let here = URL(fileURLWithPath: #filePath)
            url = here.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
                .deletingLastPathComponent().appendingPathComponent("Resources/Bibles/\(resource).json")
        }
        #endif
        if let url, let data = try? Data(contentsOf: url), let f = try? JSONDecoder().decode(File.self, from: data) {
            self.init(file: f)
        } else {
            self.init(file: File(translation: "King James Version", abbreviation: "KJV", publicDomain: true, books: []))
        }
    }

    /// Verses with text, the measure of how complete a file is.
    var verseCount: Int { books.reduce(0) { $0 + $1.chapters.reduce(0) { $0 + $1.filter { !$0.isEmpty }.count } } }

    // MARK: References

    struct Verse: Hashable { var book: Int; var chapter: Int; var verse: Int; var text: String }

    struct Passage {
        var reference: String           // as it should print: "1 Corinthians 13:4–7"
        var book: String                // the book's name in this version
        /// Every verse number the reference covers, in order; a verse this version leaves out has empty text.
        var numbered: [Verse]
        /// The verses with text.
        var verses: [Verse] { numbered.filter { !$0.text.isEmpty } }
    }

    struct Problem: LocalizedError { var message: String; var errorDescription: String? { message } }

    /// Common short forms, beyond any unique start of a book's name.
    private static let aliases: [String: String] = [
        "gen": "Genesis", "ex": "Exodus", "exo": "Exodus", "lev": "Leviticus", "num": "Numbers", "deut": "Deuteronomy", "dt": "Deuteronomy",
        "josh": "Joshua", "judg": "Judges", "jdg": "Judges", "ps": "Psalms", "psa": "Psalms", "psalm": "Psalms", "pss": "Psalms",
        "prov": "Proverbs", "prv": "Proverbs", "eccl": "Ecclesiastes", "ecc": "Ecclesiastes", "qoh": "Ecclesiastes",
        "song": "Song of Solomon", "sos": "Song of Solomon", "songofsongs": "Song of Solomon", "songofsolomon": "Song of Solomon", "canticles": "Song of Solomon",
        "isa": "Isaiah", "jer": "Jeremiah", "lam": "Lamentations", "ezek": "Ezekiel", "eze": "Ezekiel", "dan": "Daniel",
        "hos": "Hosea", "obad": "Obadiah", "jon": "Jonah", "mic": "Micah", "nah": "Nahum", "hab": "Habakkuk", "zeph": "Zephaniah",
        "hag": "Haggai", "zech": "Zechariah", "mal": "Malachi", "mt": "Matthew", "matt": "Matthew", "mk": "Mark", "mrk": "Mark",
        "lk": "Luke", "jn": "John", "jhn": "John", "rom": "Romans", "gal": "Galatians", "eph": "Ephesians", "phil": "Philippians",
        "php": "Philippians", "col": "Colossians", "tit": "Titus", "philem": "Philemon", "phm": "Philemon", "heb": "Hebrews",
        "jas": "James", "jude": "Jude", "rev": "Revelation", "revelations": "Revelation", "apoc": "Revelation",
        "1sam": "1 Samuel", "2sam": "2 Samuel", "1kgs": "1 Kings", "2kgs": "2 Kings", "1chr": "1 Chronicles", "2chr": "2 Chronicles",
        "1cor": "1 Corinthians", "2cor": "2 Corinthians", "1thess": "1 Thessalonians", "2thess": "2 Thessalonians",
        "1tim": "1 Timothy", "2tim": "2 Timothy", "1pet": "1 Peter", "2pet": "2 Peter", "1jn": "1 John", "2jn": "2 John", "3jn": "3 John",
    ]

    private static func key(_ s: String) -> String {
        var t = s.lowercased()
        for (roman, n) in [("iii ", "3"), ("ii ", "2"), ("i ", "1"), ("first ", "1"), ("second ", "2"), ("third ", "3")] where t.hasPrefix(roman) {
            t = n + t.dropFirst(roman.count)
        }
        return t.filter { $0.isLetter || $0.isNumber }
    }

    func bookIndex(_ name: String) -> Int? { Self.resolve(name, in: books.map(\.name)) }

    /// A book among `names` by its name, a common short form, or a unique start of its name.
    private static func resolve(_ name: String, in names: [String]) -> Int? {
        let k = Self.key(name)
        guard !k.isEmpty else { return nil }
        if let i = names.firstIndex(where: { Self.key($0) == k }) { return i }
        if let a = Self.aliases[k], let i = names.firstIndex(where: { Self.key($0) == Self.key(a) }) { return i }
        // "Song of Songs" and "Song of Solomon" are the same book under either name.
        if let a = Self.aliases[k], a == "Song of Solomon", let i = names.firstIndex(where: { Self.key($0).hasPrefix("songof") }) { return i }
        let starts = names.indices.filter { Self.key(names[$0]).hasPrefix(k) }
        return starts.count == 1 ? starts[0] : (starts.first { names[$0] == "Psalms" && k.hasPrefix("ps") })
    }

    /// The book a reader means, in this version: an English name finds the same book here under any name (a
    /// Ukrainian Bible's own names, "Song of Songs"), and the version's own names work too. A book this version
    /// doesn't have is said to be not in this translation.
    func findBook(_ name: String) throws -> Int {
        if let n = Self.canonicalNumber(name) {
            if let i = bookNumbers.firstIndex(of: n) { return i }
            // Only books with no number left to match: go by this version's own names.
            if let i = bookIndex(name), bookNumbers[i] == nil { return i }
            throw Problem(message: "\(Self.canonicalNames[n - 1]) is not in this translation (\(abbreviation)).")
        }
        if let i = bookIndex(name) { return i }
        throw Problem(message: "There's no book called \(name).")
    }

    /// The verses around `from…to` in a chapter that this version prints together: widened to the whole of any
    /// range ("16-18") a verse falls in.
    func widened(book: Int, chapter: Int, from: Int, to: Int) -> (Int, Int) {
        guard spanIndex.indices.contains(book), let spans = spanIndex[book][chapter] else { return (from, to) }
        var a = from, z = to
        for (s, e) in spans where s <= z && e >= a { a = min(a, s); z = max(z, e) }
        return (a, z)
    }

    /// The first verses of the passages holding `verse` in this version: itself, and the start of any range
    /// it falls in ("1-4a" and "4b-6" both hold verse 4).
    func holders(book: Int, chapter: Int, verse: Int) -> [Int] {
        var out: [Int] = []
        if spanIndex.indices.contains(book), let spans = spanIndex[book][chapter] {
            out = spans.filter { $0.0 <= verse && $0.1 >= verse }.map(\.0)
        }
        if !text(book: book, chapter: chapter, verse: verse).isEmpty { out.append(verse) }
        return Array(Set(out)).sorted()
    }

    /// "16" or "16–18": how this version numbers the passage that starts at `verse`.
    func verseLabel(book: Int, chapter: Int, verse: Int) -> String {
        guard spanIndex.indices.contains(book), let e = spanIndex[book][chapter]?.filter({ $0.0 == verse }).map(\.1).max() else { return "\(verse)" }
        return "\(verse)–\(e)"
    }

    /// The book in this version that is `name` in another: by name, or by its place when both have the same
    /// books under different names.
    func matchingBook(_ name: String, index: Int, of count: Int, number: Int? = nil) -> Int? {
        if let n = number ?? Self.canonicalNumber(name), let i = bookNumbers.firstIndex(of: n) { return i }
        if number != nil || Self.canonicalNumber(name) != nil, !bookNumbers.contains(where: { $0 == nil }) { return nil }
        return bookIndex(name) ?? (books.count == count && books.indices.contains(index) ? index : nil)
    }

    /// The book in this version that is book `index` of `primary`.
    func matchingBook(of primary: Bible, index: Int) -> Int? {
        if primary === self { return index }
        guard primary.books.indices.contains(index) else { return nil }
        return matchingBook(primary.books[index].name, index: index, of: primary.books.count, number: primary.bookNumbers[index])
    }

    /// The text of one verse, empty when this version leaves it out or hasn't that book.
    func text(book: Int?, chapter: Int, verse: Int) -> String {
        guard let book, books.indices.contains(book), books[book].chapters.indices.contains(chapter - 1) else { return "" }
        let ch = books[book].chapters[chapter - 1]
        return ch.indices.contains(verse - 1) ? ch[verse - 1] : ""
    }

    /// One or more passages, separated by semicolons. "11:28-30" after a
    /// passage keeps its book; "28-30" keeps its book and chapter.
    func passages(_ text: String) throws -> [Passage] {
        guard !books.isEmpty else { throw Problem(message: "The \(abbreviation) text isn't in this build of the app.") }
        let cleaned = text.replacingOccurrences(of: "–", with: "-").replacingOccurrences(of: "—", with: "-")
        var out: [Passage] = []
        var lastBook: Int?
        var lastChapter: Int?
        for part in cleaned.split(separator: ";").map({ $0.trimmingCharacters(in: .whitespaces) }) where !part.isEmpty {
            // Split "1 Corinthians 13:4-7" into the book words and the numbers.
            // Book names in any script: letters, spaces, dots, apostrophes and hyphens ("1-а Самуїлова", "До филип'ян").
            let pattern = #"^\s*((?:[1-3][\s-]*)?\p{L}[\p{L}\p{M} .'’-]*?)?\s*(\d+)(?::(\d+))?(?:\s*-\s*(\d+)(?::(\d+))?)?\s*(?:[,]\s*(.*))?$"#
            guard let rx = try? NSRegularExpression(pattern: pattern),
                  let m = rx.firstMatch(in: part, range: NSRange(part.startIndex..., in: part)) else {
                throw Problem(message: "I couldn't read \"\(part)\" as a reference. Try \"John 3:16\" or \"Psalm 23\".")
            }
            func g(_ i: Int) -> String? {
                guard let r = Range(m.range(at: i), in: part) else { return nil }
                let s = part[r].trimmingCharacters(in: .whitespaces)
                return s.isEmpty ? nil : s
            }
            var book = lastBook
            if let name = g(1) { book = try findBook(name) }
            guard let b = book else { throw Problem(message: "\"\(part)\" needs a book name.") }
            let n1 = Int(g(2) ?? "") ?? 1
            var chapter: Int, from: Int?, toChapter: Int?, to: Int?
            if let v = g(3).flatMap(Int.init) {
                chapter = n1; from = v
                if let a = g(4).flatMap(Int.init) {
                    if let b2 = g(5).flatMap(Int.init) { toChapter = a; to = b2 } else { to = a }
                }
            } else if g(1) == nil, let c = lastChapter {
                // "28-30" after "Matthew 11:25": verses in the same chapter.
                chapter = c; from = n1; to = g(4).flatMap(Int.init)
            } else if books[b].chapters.count == 1 {
                // A one-chapter book (Jude, Obadiah, Philemon): "Jude 3" is verse 3.
                chapter = 1; from = n1; to = g(4).flatMap(Int.init)
            } else {
                chapter = n1; from = nil
                if let a = g(4).flatMap(Int.init) { toChapter = a }
            }
            let bk = books[b]
            guard bk.chapters.indices.contains(chapter - 1) else {
                throw Problem(message: "\(bk.name) has \(bk.chapters.count) chapter\(bk.chapters.count == 1 ? "" : "s").")
            }
            var verses: [Verse] = []
            let lastCh = min(toChapter ?? chapter, bk.chapters.count)
            for c in chapter...max(chapter, lastCh) {
                let ch = bk.chapters[c - 1]
                var start = c == chapter ? (from ?? 1) : 1
                // "John 3:16" is one verse; "John 3" (or 3-4) is whole chapters.
                var end = c == lastCh ? min(to ?? (from != nil && toChapter == nil ? start : ch.count), ch.count) : ch.count
                guard start >= 1, start <= ch.count else {
                    throw Problem(message: "\(bk.name) \(c) has \(ch.count) verses.")
                }
                // A verse this version prints within a range ("16-18") brings the whole range.
                (start, end) = widened(book: b, chapter: c, from: start, to: max(start, end))
                end = min(end, ch.count)
                for v in start...max(start, end) { verses.append(Verse(book: b, chapter: c, verse: v, text: ch[v - 1])) }
            }
            let passage = Passage(reference: reference(bk.name, verses), book: bk.name, numbered: verses)
            if passage.verses.isEmpty {
                throw Problem(message: "\(passage.reference) isn't in the \(abbreviation): like many modern translations it leaves "
                              + (verses.count == 1 ? "that verse" : "those verses") + " out.")
            }
            out.append(passage)
            lastBook = b
            lastChapter = verses.last?.chapter
        }
        guard !out.isEmpty else { throw Problem(message: "Give a reference, like John 3:16.") }
        return out
    }

    /// "John 3:16", "John 3:16–18", "Psalm 23", "Psalm 23:1–24:2".
    func reference(_ book: String, _ verses: [Verse]) -> String {
        guard let a = verses.first, let z = verses.last else { return book }
        let name = book == "Psalms" && a.chapter == z.chapter ? "Psalm" : book
        if a.chapter == z.chapter {
            let count = books.indices.contains(a.book) && books[a.book].chapters.indices.contains(a.chapter - 1)
                ? books[a.book].chapters[a.chapter - 1].count : -1
            if a.verse == 1 && z.verse == count { return "\(name) \(a.chapter)" }
            return a.verse == z.verse ? "\(name) \(a.chapter):\(a.verse)" : "\(name) \(a.chapter):\(a.verse)–\(z.verse)"
        }
        return "\(name) \(a.chapter):\(a.verse)–\(z.chapter):\(z.verse)"
    }

    // MARK: Slides

    /// Verses gathered onto slides: whole verses, a slide filling to about
    /// `maxChars`; a verse too long for one slide is split at a sentence or
    /// clause. Each slide's label is the reference it covers.
    func slides(for p: Passage, maxChars: Int = 220, verseNumbers: Bool = false) -> [(text: String, label: String)] {
        Bible.parallel(p, in: self, versions: [self], maxChars: maxChars, verseNumbers: verseNumbers).map { ($0.texts[0], $0.label) }
    }

    /// One screenful of a reading in one or more versions: the same verses in each.
    struct ParallelSlide {
        var label: String               // the verses it covers, "John 3:16–17"
        var texts: [String]             // a version each, in the order given; empty when that version has none of them
    }

    /// About how many characters a column holds when `columns` versions share the slide that holds
    /// `maxChars` of one: narrower columns hold fewer, and the words get a little smaller.
    static func columnChars(_ maxChars: Int, columns: Int) -> Int {
        columns <= 1 ? maxChars : max(40, Int(Double(maxChars) * 1.4 / Double(columns)))
    }

    /// A passage (read in `primary`) split into slides for `versions` side by side. Every slide holds the
    /// same whole verses in each version, filling to about `columnChars` in the longest; a verse too long for
    /// one slide is cut at a sentence or clause into the same number of pieces in every version, so each
    /// version's words for those verses stay together. A verse only some versions have is shown in those.
    static func parallel(_ p: Passage, in primary: Bible, versions: [Bible], maxChars: Int = 220, verseNumbers: Bool = false) -> [ParallelSlide] {
        let budget = columnChars(maxChars, columns: versions.count)
        let first = p.numbered.first?.book ?? 0
        let books = versions.map { $0.matchingBook(of: primary, index: first) }
        // Each verse number the passage covers, its text in every version, dropping any none has. A version that
        // prints several verses as one passage gives it once, with the first verse it holds.
        var given: [Set<Int>] = Array(repeating: [], count: versions.count)
        var units: [(verse: Verse, texts: [String])] = []
        for v in p.numbered {
            let texts = versions.indices.map { i -> String in
                let ver = versions[i]
                guard let b = books[i] else { return "" }
                if ver === primary {
                    return v.text.isEmpty ? "" : (verseNumbers ? "\(ver.verseLabel(book: b, chapter: v.chapter, verse: v.verse)) \(v.text)" : v.text)
                }
                let starts = ver.holders(book: b, chapter: v.chapter, verse: v.verse).filter { !given[i].contains(v.chapter * 1000 + $0) }
                given[i].formUnion(starts.map { v.chapter * 1000 + $0 })
                return starts.compactMap { s -> String? in
                    let t = ver.text(book: b, chapter: v.chapter, verse: s)
                    return t.isEmpty ? nil : (verseNumbers ? "\(ver.verseLabel(book: b, chapter: v.chapter, verse: s)) \(t)" : t)
                }.joined(separator: " ")
            }
            if texts.contains(where: { !$0.isEmpty }) { units.append((v, texts)) }
        }
        func label(_ vs: [Verse]) -> String { primary.reference(p.book, vs) }
        var out: [ParallelSlide] = []
        var cur: [[String]] = Array(repeating: [], count: versions.count), curVerses: [Verse] = []
        func joined(_ i: Int) -> String { cur[i].joined(separator: " ") }
        func flush() {
            guard !curVerses.isEmpty else { return }
            out.append(ParallelSlide(label: label(curVerses), texts: versions.indices.map(joined)))
            cur = Array(repeating: [], count: versions.count); curVerses = []
        }
        for u in units {
            let longest = u.texts.map(\.count).max() ?? 0
            if longest > budget {
                flush()
                // As many pieces as the longest version needs, the same count in each.
                let pieces = u.texts.map { split($0, budget).count }.max() ?? 1
                let parts = u.texts.map { split($0, into: pieces) }
                for k in 0..<pieces {
                    out.append(ParallelSlide(label: label([u.verse]), texts: parts.map { k < $0.count ? $0[k] : "" }))
                }
                continue
            }
            let after = versions.indices.map { i in (cur[i] + (u.texts[i].isEmpty ? [] : [u.texts[i]])).joined(separator: " ").count }.max() ?? 0
            if !curVerses.isEmpty, after > budget { flush() }
            for i in versions.indices where !u.texts[i].isEmpty { cur[i].append(u.texts[i]) }
            curVerses.append(u.verse)
        }
        flush()
        return out
    }

    /// Pieces of at most `max` characters, each ending at a sentence, clause or word where it can.
    static func split(_ s: String, _ max: Int) -> [String] {
        var parts: [String] = []
        var rest = Substring(s)
        while rest.count > max {
            let window = rest.prefix(max)
            let cut = window.lastIndex(where: { ".;:?!".contains($0) }) ?? window.lastIndex(of: ",") ?? window.lastIndex(of: " ") ?? window.endIndex
            let end = cut == window.endIndex ? cut : rest.index(after: cut)
            parts.append(rest[..<end].trimmingCharacters(in: .whitespaces))
            rest = rest[end...]
        }
        let tail = rest.trimmingCharacters(in: .whitespaces)
        if !tail.isEmpty { parts.append(tail) }
        return parts
    }

    /// `s` in exactly `count` pieces of about equal length (fewer only when it has fewer words), each cut at
    /// the sentence, clause or word end nearest its share.
    static func split(_ s: String, into count: Int) -> [String] {
        guard count > 1, !s.isEmpty else { return s.isEmpty ? [] : [s] }
        var parts: [String] = []
        var rest = Substring(s)
        for k in 0..<(count - 1) {
            let left = count - k
            let target = rest.count / left
            guard target > 0 else { break }
            // The best break within a fifth of the target either way: sentence, then clause, then word.
            let lo = rest.index(rest.startIndex, offsetBy: max(1, target - target / 5))
            let hi = rest.index(rest.startIndex, offsetBy: min(rest.count - 1, target + target / 5))
            let near = rest[lo...hi]
            let mid = rest.index(rest.startIndex, offsetBy: target)
            func closest(_ match: (Character) -> Bool) -> Substring.Index? {
                near.indices.filter { match(near[$0]) }.min { abs(rest.distance(from: mid, to: $0)) < abs(rest.distance(from: mid, to: $1)) }
            }
            guard let cut = closest({ ".;:?!".contains($0) }) ?? closest({ $0 == "," }) ?? closest({ $0 == " " })
                    ?? rest[mid...].firstIndex(of: " ") else { break }
            let end = rest.index(after: cut)
            let piece = rest[..<end].trimmingCharacters(in: .whitespaces)
            if !piece.isEmpty { parts.append(piece) }
            rest = rest[end...]
        }
        let tail = rest.trimmingCharacters(in: .whitespaces)
        if !tail.isEmpty { parts.append(tail) }
        return parts
    }

    // MARK: Presentations

    /// "KJV" or "KJV / WEB", the versions as the reference line names them.
    static func names(_ versions: [Bible]) -> String { versions.map(\.abbreviation).joined(separator: " / ") }

    /// A scripture presentation: a group per passage, a slide per screenful,
    /// the reference on each slide's label and, for the stage, the whole
    /// passage in the first slide's notes.
    @MainActor
    func presentation(_ passages: [Passage], name: String? = nil, maxChars: Int = 220, verseNumbers: Bool = false) -> Presentation {
        Bible.presentation(passages, versions: [self], name: name, maxChars: maxChars, verseNumbers: verseNumbers)
    }

    /// A scripture presentation in one version or several side by side. `passages` are read in the first
    /// version. One version: the words and the reference in the theme's text box, as always. Several: a
    /// column each in the theme's text box, its abbreviation above, and the reference with every version's
    /// abbreviation below ("John 3:16 (NIV / ESV)"). A lower third, and a screen with its own theme, shows
    /// the first version only (`Slide.condensed`): side by side won't fit a bar. A version with a copyright
    /// line has it in small type at the foot of the slide.
    @MainActor
    static func presentation(_ passages: [Passage], versions: [Bible], name: String? = nil, maxChars: Int = 220, verseNumbers: Bool = false) -> Presentation {
        let versions = versions.isEmpty ? [Bible.kjv] : versions
        let primary = versions[0], n = versions.count
        let tag = names(versions)
        var p = Presentation(name: name ?? passages.map(\.reference).joined(separator: "; ") + " (\(tag))", kind: .scripture)
        let credits = versions.map(\.credit).filter { !$0.isEmpty }
        let creditLine = credits.joined(separator: "  ")
        // The body's size, the same in every column of a slide: as big as the longest column allows.
        let theme = Store.shared.theme(for: Presentation(name: "", kind: .scripture))
        let bodyTop = n > 1 ? 0.11 : 0.0, bodyBottom = n > 1 ? 0.86 : (credits.isEmpty ? 1.0 : 0.91)
        for passage in passages {
            var g = SlideGroup(name: passage.reference, color: SlideGroup.defaultColor(for: "Scripture"))
            for (i, s) in parallel(passage, in: primary, versions: versions, maxChars: maxChars, verseNumbers: verseNumbers).enumerated() {
                var slide: Slide
                if n == 1 {
                    let words = s.texts[0] + "\n" + s.label + " " + primary.abbreviation
                    slide = Slide.text(words, label: s.label)
                    if !credits.isEmpty {
                        let body = slide.elements[0].id
                        slide.elements[0].slot = ThemeSlot(top: 0, bottom: bodyBottom)
                        slide.elements.append(creditElement(creditLine))
                        slide.condensed = CondensedWords(element: body)
                    }
                } else {
                    slide = Slide(label: s.label)
                    let slot = ThemeSlot(column: 0, columns: n, top: bodyTop, bottom: bodyBottom)
                    let fit = fitScale(s.texts, box: slot.box(in: theme.textBox), style: theme.text)
                    var bodies: [UUID] = []
                    for (c, v) in versions.enumerated() {
                        var head = SlideElement(text: v.abbreviation)
                        head.slot = ThemeSlot(column: c, columns: n, top: 0, bottom: 0.09, scale: 0.42, vAlign: .bottom, weight: 800)
                        head.name = "\(v.abbreviation) heading"
                        var body = SlideElement(text: s.texts[c].isEmpty ? "(Not in this translation)" : s.texts[c])
                        body.slot = ThemeSlot(column: c, columns: n, top: bodyTop, bottom: bodyBottom, scale: fit, vAlign: .top)
                        body.name = v.abbreviation
                        bodies.append(body.id)
                        slide.elements += [head, body]
                    }
                    var ref = SlideElement(text: "\(s.label) (\(tag))")
                    ref.slot = ThemeSlot(top: 0.88, bottom: credits.isEmpty ? 1 : 0.95, scale: 0.5, vAlign: .middle)
                    ref.name = "Reference"
                    slide.elements.append(ref)
                    if !credits.isEmpty { slide.elements.append(creditElement(creditLine)) }
                    slide.condensed = CondensedWords(element: bodies[0], line: s.label + " " + primary.abbreviation)
                }
                if i == 0 {
                    slide.notes = versions.count == 1
                        ? passage.verses.map { "\($0.verse) \($0.text)" }.joined(separator: " ")
                        : passage.verses.map { "\($0.verse) \($0.text)" }.joined(separator: " ") + " (\(primary.abbreviation))"
                }
                g.slides.append(slide)
            }
            p.groups.append(g)
        }
        p.themeID = nil   // follows the Scripture theme
        return p
    }

    private static func creditElement(_ line: String) -> SlideElement {
        var e = SlideElement(text: line)
        e.slot = ThemeSlot(top: 0.95, bottom: 1, scale: 0.26, vAlign: .bottom, weight: 400)
        e.name = "Copyright"
        return e
    }

    /// The size, as a share of the theme's, at which the longest of `texts` fits `box`: a rough measure
    /// (average letter widths), so the columns of one slide match; each box still shrinks to fit if needed.
    static func fitScale(_ texts: [String], box: Box, style: TextStyle) -> Double {
        let longest = texts.map(\.count).max() ?? 0
        guard longest > 0, style.size > 0 else { return 1 }
        var scale = 1.0
        while scale > 0.4 {
            let size = style.size * scale
            let perLine = max(1, Int(box.w / (size * 0.5)))
            let lines = Int((Double(longest) / Double(perLine)).rounded(.up)) + 1
            if Double(lines) * (size * 1.22 + style.lineSpacing) <= box.h { break }
            scale -= 0.05
        }
        return (scale * 100).rounded() / 100
    }
}
