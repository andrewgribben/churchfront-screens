import Foundation
import SQLite3

/// Bibles from ProPresenter's Bible files (.rvbible), which a church that licenses a version through ProPresenter
/// has on its Mac. Only read, never changed: the file is unpacked into a temporary folder and the copy is read.
///
/// An .rvbible is a zip archive in one of two forms:
/// - A Digital Bible Library text bundle: `metadata.xml` (the DBL metadata, documented at
///   https://docs.digitalbiblelibrary.org), `license.xml`, and a USX file per book (`release/USX_1/JHN.usx` or
///   `USX_1/JHN.usx`). USX is the Unified Scripture XML documented by the United Bible Societies at
///   https://ubsicap.github.io/usx/ (versions 2 and 3: chapter and verse milestones, paragraphs by style, notes).
///   An `rvmetadata.xml` beside them may give the name, abbreviation and licence ProPresenter shows.
/// - An SQLite database (`*.sqlite3`) beside `rvmetadata.xml`, with a book, chapter and verse table, the form
///   of public-domain versions such as the Ukrainian Bible. Its layout was given to us by the owner from their
///   own file; books are numbered 1 to 66 in the usual order.
enum RVBible {
    // MARK: Book codes

    /// The USX book codes of the 66 books, in the usual order (the same order as the built-in KJV's books).
    static let codes = [
        "GEN", "EXO", "LEV", "NUM", "DEU", "JOS", "JDG", "RUT", "1SA", "2SA", "1KI", "2KI", "1CH", "2CH", "EZR", "NEH",
        "EST", "JOB", "PSA", "PRO", "ECC", "SNG", "ISA", "JER", "LAM", "EZK", "DAN", "HOS", "JOL", "AMO", "OBA", "JON",
        "MIC", "NAM", "HAB", "ZEP", "HAG", "ZEC", "MAL",
        "MAT", "MRK", "LUK", "JHN", "ACT", "ROM", "1CO", "2CO", "GAL", "EPH", "PHP", "COL", "1TH", "2TH", "1TI", "2TI",
        "TIT", "PHM", "HEB", "JAS", "1PE", "2PE", "1JN", "2JN", "3JN", "JUD", "REV",
    ]

    // MARK: Metadata

    struct Info {
        var name: String
        var abbreviation: String
        var credit: String
        var publicDomain: Bool
    }

    /// The name, abbreviation and copyright line from the bundle's metadata files (either may be missing).
    /// The copyright line is the DBL metadata's copyright statement when it names a copyright, else the first
    /// paragraph of ProPresenter's licence text when that does, else the publisher's line we know for that
    /// abbreviation, else whatever statement there is; one too long for a slide is shortened. It is prefixed with
    /// the version's name when it doesn't say which version it is about.
    static func info(dbl: Data?, rv: Data?, fallbackName: String) -> Info {
        let d = dbl.flatMap { try? XMLDocument(data: $0, options: [.documentTidyXML]) }
        let r = rv.flatMap { try? XMLDocument(data: $0, options: [.documentTidyXML]) }
        func first(_ doc: XMLDocument?, _ paths: [String]) -> String? {
            for p in paths {
                if let n = (try? doc?.nodes(forXPath: p))?.first, let s = n.stringValue.map(clean), !s.isEmpty, s != "null" { return s }
            }
            return nil
        }
        let name = first(r, ["/RVBibleMetdata/name", "//name"]) ?? first(d, ["//identification/name", "//identification/nameLocal"]) ?? fallbackName
        let abbr = first(r, ["/RVBibleMetdata/displayAbbreviation", "/RVBibleMetdata/abbreviation"])
            ?? first(d, ["//identification/abbreviation", "//identification/abbreviationLocal"])
            ?? BibleLibrary.abbreviation(for: name)
        let licence = first(r, ["/RVBibleMetdata/license"]) ?? ""
        // The DBL copyright statement: its paragraphs joined.
        var statement = ""
        if let nodes = try? d?.nodes(forXPath: "//copyright"), let c = nodes.first {
            let paras = ((try? c.nodes(forXPath: ".//p")) ?? []).compactMap { $0.stringValue.map(clean) }.filter { !$0.isEmpty }
            statement = paras.isEmpty ? clean(c.stringValue ?? "") : paras.joined(separator: " ")
        }
        func namesCopyright(_ s: String) -> Bool { s.contains("©") || s.lowercased().contains("copyright") }
        let firstParagraph = clean(licence.components(separatedBy: "\n\n").first ?? "")
        var credit = namesCopyright(statement) ? statement
            : namesCopyright(firstParagraph) ? firstParagraph
            : BibleLibrary.credits[abbr.uppercased()] ?? statement
        // A statement too long for the foot of a slide: the publisher's own short line when we know it, else the
        // sentence that names the copyright.
        if credit.count > 220 {
            if let known = BibleLibrary.credits[abbr.uppercased()] {
                credit = known
            } else if let s = credit.components(separatedBy: ". ").first(where: namesCopyright) {
                credit = s.hasSuffix(".") ? s : s + "."
            }
        }
        let publicDomain = licence.lowercased().contains("public domain") || BibleLibrary.isPublicDomain(abbr)
        if publicDomain && !namesCopyright(credit) { credit = "" }
        if !credit.isEmpty, !credit.lowercased().contains(name.lowercased()), !credit.contains(abbr) {
            credit = name + ": " + credit
        }
        return Info(name: name, abbreviation: abbr, credit: credit, publicDomain: publicDomain)
    }

    /// Whitespace collapsed, soft hyphens and byte-order marks taken out.
    static func clean(_ s: String) -> String {
        s.replacingOccurrences(of: "\u{00AD}", with: "").replacingOccurrences(of: "\u{FEFF}", with: "")
            .components(separatedBy: .whitespacesAndNewlines).filter { !$0.isEmpty }.joined(separator: " ")
    }

    // MARK: Reading a file

    struct Problem: LocalizedError { var message: String; var errorDescription: String? { message } }

    /// The name and abbreviation of an .rvbible without reading its text: for the list of ProPresenter's Bibles.
    static func peek(_ url: URL) throws -> Info {
        let dbl = try? entry(url, "metadata.xml"), rv = try? entry(url, "rvmetadata.xml")
        guard dbl != nil || rv != nil else { throw Problem(message: "\(url.lastPathComponent) has no Bible metadata in it.") }
        return info(dbl: dbl, rv: rv, fallbackName: url.deletingPathExtension().lastPathComponent)
    }

    /// One file from the archive, read without unpacking the rest; nil (an error) when it isn't there.
    private static func entry(_ url: URL, _ name: String) throws -> Data {
        let (out, status) = run("/usr/bin/unzip", ["-p", url.path, name])
        guard status == 0, !out.isEmpty else { throw Problem(message: "No \(name)") }
        return out
    }

    @discardableResult
    private static func run(_ tool: String, _ args: [String]) -> (Data, Int32) {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: tool)
        p.arguments = args
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = FileHandle.nullDevice
        do { try p.run() } catch { return (Data(), -1) }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return (data, p.terminationStatus)
    }

    /// The whole Bible in an .rvbible, in the app's format. The archive is unpacked into a temporary folder,
    /// removed afterwards; the original is only read.
    static func read(_ url: URL) throws -> Bible.File {
        let fm = FileManager.default
        let tmp = fm.temporaryDirectory.appendingPathComponent("rvbible-\(UUID().uuidString)")
        try fm.createDirectory(at: tmp, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tmp) }
        // Only the files a Bible needs. unzip refuses paths that would leave the folder.
        let (_, status) = run("/usr/bin/unzip", ["-qq", "-o", url.path, "*.xml", "*.usx", "*.sqlite3", "*.sqlite", "-d", tmp.path])
        guard status == 0 || status == 11 else {   // 11: some patterns matched nothing
            throw Problem(message: "\(url.lastPathComponent) couldn't be opened as a ProPresenter Bible (it isn't a readable archive).")
        }
        var files: [URL] = []
        if let e = fm.enumerator(at: tmp, includingPropertiesForKeys: nil) { for case let f as URL in e { files.append(f) } }
        func named(_ n: String) -> Data? { files.first { $0.lastPathComponent.lowercased() == n }.flatMap { try? Data(contentsOf: $0) } }
        let meta = info(dbl: named("metadata.xml"), rv: named("rvmetadata.xml"), fallbackName: url.deletingPathExtension().lastPathComponent)
        var books: [Bible.Book]
        if let db = files.first(where: { ["sqlite3", "sqlite"].contains($0.pathExtension.lowercased()) }) {
            books = try readSQLite(db)
        } else {
            let usx = files.filter { $0.pathExtension.lowercased() == "usx" }
            guard !usx.isEmpty else { throw Problem(message: "\(url.lastPathComponent) has no Bible text the app can read.") }
            books = []
            for f in usx {
                guard let data = try? Data(contentsOf: f), let b = USXReader.book(data) else { continue }
                books.append(b)
            }
            books.sort { ($0.number ?? 999) < ($1.number ?? 999) }
        }
        books = books.filter { b in b.chapters.contains { $0.contains { !$0.isEmpty } } }
        guard !books.isEmpty else { throw Problem(message: "\(url.lastPathComponent) has no verses the app can read.") }
        return Bible.File(translation: meta.name, abbreviation: meta.abbreviation, publicDomain: meta.publicDomain,
                          source: "ProPresenter (\(url.lastPathComponent))", credit: meta.credit, books: books)
    }

    // MARK: SQLite

    /// The books of an SQLite Bible: books numbered 1 to 66 in the usual order (ZBOOK_INDEX), each with its
    /// own name, chapters, and verses by number. Opened read-only from the temporary copy.
    static func readSQLite(_ url: URL) throws -> [Bible.Book] {
        var db: OpaquePointer?
        guard sqlite3_open_v2(url.path, &db, SQLITE_OPEN_READONLY, nil) == SQLITE_OK, let db else {
            sqlite3_close(db)
            throw Problem(message: "The Bible's database couldn't be opened.")
        }
        defer { sqlite3_close(db) }
        let sql = """
            SELECT b.ZBOOK_INDEX, b.ZBOOK_NAME, c.ZCHAPTER_NUMBER, v.ZVERSE_NUMBER, v.ZVERSE_CONTENT
            FROM ZVERSE v JOIN ZCHAPTER c ON v.ZTOCHAPTER = c.Z_PK JOIN ZBOOK b ON c.ZTOBOOK = b.Z_PK
            ORDER BY b.ZBOOK_INDEX, c.ZCHAPTER_NUMBER, v.ZVERSE_NUMBER
            """
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else {
            throw Problem(message: "The Bible's database doesn't have the book, chapter and verse tables the app reads.")
        }
        defer { sqlite3_finalize(stmt) }
        func text(_ i: Int32) -> String { sqlite3_column_text(stmt, i).map { String(cString: $0) } ?? "" }
        var byNumber: [Int: (name: String, chapters: [Int: [Int: String]])] = [:]
        while sqlite3_step(stmt) == SQLITE_ROW {
            let n = Int(sqlite3_column_int(stmt, 0)), c = Int(sqlite3_column_int(stmt, 2)), v = Int(sqlite3_column_int(stmt, 3))
            guard (1...codes.count).contains(n), c >= 1, v >= 1 else { continue }
            if byNumber[n] == nil { byNumber[n] = (clean(text(1)), [:]) }
            byNumber[n]?.chapters[c, default: [:]][v] = clean(text(4))
        }
        return byNumber.keys.sorted().map { n in
            let b = byNumber[n]!
            let lastCh = b.chapters.keys.max() ?? 0
            let chapters = (0..<lastCh).map { i -> [String] in
                let vs = b.chapters[i + 1] ?? [:]
                let count = vs.keys.max() ?? 0
                return (0..<count).map { vs[$0 + 1] ?? "" }
            }
            return Bible.Book(name: b.name.isEmpty ? Bible.canonicalNames[n - 1] : b.name, chapters: chapters, number: n)
        }
    }

    // MARK: ProPresenter's folders

    /// Folders to list instead of ProPresenter's, for the self-tests.
    nonisolated(unsafe) static var folderOverride: [URL]?

    /// Where ProPresenter keeps its Bibles: the user's and the Mac's. CUESCREENS_RVBIBLES=<folder>[:<folder>]
    /// points a test copy at other folders.
    static var folders: [URL] {
        if let o = folderOverride { return o }
        if let env = ProcessInfo.processInfo.environment["CUESCREENS_RVBIBLES"], !env.isEmpty {
            return env.split(separator: ":").map { URL(fileURLWithPath: String($0)) }
        }
        let tail = "Library/Application Support/RenewedVision/RVBibles/v2"
        return [FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(tail), URL(fileURLWithPath: "/" + tail)]
    }

    struct Found: Identifiable, Hashable {
        var url: URL
        var name: String
        var abbreviation: String
        var publicDomain: Bool
        var modified: Date
        var id: String { url.lastPathComponent }
    }

    /// The .rvbible files in ProPresenter's folders, one per file name (the newer copy when both folders have
    /// it), sorted by name. A file whose metadata can't be read is left out.
    static func scan(_ folders: [URL] = RVBible.folders) -> [Found] {
        let fm = FileManager.default
        var best: [String: (URL, Date)] = [:]
        for folder in folders {
            let files = (try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
            for f in files where f.pathExtension.lowercased() == "rvbible" {
                let date = (try? f.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
                let key = f.lastPathComponent.lowercased()
                if let had = best[key], had.1 >= date { continue }
                best[key] = (f, date)
            }
        }
        return best.values.compactMap { url, date in
            guard let i = try? peek(url) else { return nil }
            return Found(url: url, name: i.name, abbreviation: i.abbreviation, publicDomain: i.publicDomain, modified: date)
        }
        .sorted { ($0.name.lowercased(), $0.abbreviation) < ($1.name.lowercased(), $1.abbreviation) }
    }
}

/// One book of USX (2 or 3) as the app's book: verse text gathered from verse milestones (with or without end
/// markers), across poetry and prose paragraphs and table cells. Introductions, titles, headings, notes
/// (footnotes and cross-references), alternate verse numbers and inline references are left out. A verse
/// numbered as a range ("16-18", "16b-18a") keeps its text on the first verse and records the range, so a
/// reference to any verse in it finds the whole passage.
final class USXReader: NSObject, XMLParserDelegate {
    /// Paragraph styles whose words aren't scripture text: identification, titles, introductions, headings,
    /// speaker and acrostic headings, chapter labels and liturgical notes.
    static let skipParas: Set<String> = ["ide", "h", "h1", "h2", "h3", "toc1", "toc2", "toc3", "toca1", "toca2", "toca3", "rem", "sts",
                                         "restore", "cl", "cd", "cp", "sp", "qa", "lit", "r", "mr", "sr", "d0"]
    static let skipParaPrefixes = ["mt", "ms", "s", "i", "sd"]
    /// Character styles with no scripture text: alternate and published verse and chapter numbers, inline
    /// quotation references, outline references, figures.
    static let skipChars: Set<String> = ["va", "vp", "ca", "rq", "ior", "iqt", "fig", "cat"]
    /// Whole elements left out: notes and everything in them, sidebars and figures.
    static let skipElements: Set<String> = ["note", "sidebar", "figure", "fig"]

    private var code = ""
    private var chapter: Int?
    private var verse: Int?
    private var chapters: [Int: [Int: String]] = [:]
    private var spans: [[Int]] = []
    /// For each open element, whether it began a skipped part.
    private var stack: [Bool] = []
    private var skipping = 0

    static func book(_ data: Data) -> Bible.Book? {
        let r = USXReader()
        let p = XMLParser(data: data)
        p.delegate = r
        guard p.parse() || !r.chapters.isEmpty, let n = RVBible.codes.firstIndex(of: r.code) else { return nil }
        let lastCh = r.chapters.keys.max() ?? 0
        var spanEnds: [Int: Int] = [:]   // chapter → last verse number any range reaches
        for s in r.spans { spanEnds[s[0]] = max(spanEnds[s[0]] ?? 0, s[2]) }
        let list = (0..<lastCh).map { i -> [String] in
            let vs = r.chapters[i + 1] ?? [:]
            let count = max(vs.keys.max() ?? 0, spanEnds[i + 1] ?? 0)
            return (0..<count).map { RVBible.clean(vs[$0 + 1] ?? "") }
        }
        return Bible.Book(name: Bible.canonicalNames[n], chapters: list, number: n + 1, spans: r.spans.isEmpty ? nil : r.spans)
    }

    /// "16" → (16, 16); "16-18", "16b-18a", "16,17" → (16, 18).
    static func verseRange(_ s: String) -> (Int, Int)? {
        let parts = s.split(whereSeparator: { $0 == "-" || $0 == "," || $0 == "–" })
        func lead(_ p: Substring) -> Int? { Int(p.trimmingCharacters(in: .whitespaces).prefix { $0.isNumber }) }
        guard let a = parts.first.flatMap(lead) else { return nil }
        let z = parts.last.flatMap(lead) ?? a
        return (a, max(a, z))
    }

    func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?, attributes a: [String: String] = [:]) {
        let style = a["style"] ?? ""
        var skip = false
        switch name {
        case "book":
            code = (a["code"] ?? "").uppercased()
            skip = true   // its text is a description, not scripture
        case "chapter":
            if let n = a["number"].flatMap({ Int($0.prefix { $0.isNumber }) }) { chapter = n }
            verse = nil
        case "verse":
            if let n = a["number"], let (from, to) = Self.verseRange(n) {
                verse = from
                if to > from, let c = chapter { spans.append([c, from, to]) }
                if let c = chapter, let v = verse, let t = chapters[c]?[v], !t.isEmpty { chapters[c]?[v] = t + " " }
            } else if a["eid"] != nil {
                verse = nil
            }
        case "para":
            skip = Self.skipParas.contains(style) || Self.skipParaPrefixes.contains { style.hasPrefix($0) && style != "sig" && style != "sls" }
            add(" ")
        case "char":
            skip = Self.skipChars.contains(style)
        case "optbreak", "cell":
            add(" ")
        default:
            skip = Self.skipElements.contains(name)
        }
        stack.append(skip)
        if skip { skipping += 1 }
    }

    func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
        if name == "para" || name == "cell" { add(" ") }
        if let skip = stack.popLast(), skip { skipping -= 1 }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) { add(string) }

    private func add(_ s: String) {
        guard skipping == 0, let c = chapter, let v = verse else { return }
        chapters[c, default: [:]][v, default: ""] += s
    }
}
