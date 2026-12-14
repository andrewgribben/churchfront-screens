import Foundation

/// The Bible versions this library has: the built-in King James Version, and any downloaded or imported into
/// the library's Bibles folder, a file each in the app's own format (`Bible.File`), so an app update never
/// touches them and a library copied to another Mac takes them along.
///
/// Downloads come from github.com/arron-taylor/bible-versions, a public repository whose `versions/<language>/`
/// folder holds whole Bibles as JSON (`{"Genesis": {"1": {"1": "In the beginning…"}}}`: book, chapter, verse).
/// Its README says it publishes only public-domain text (at the time of writing the King James Version and the
/// World English Bible); the list is read from the repository each time, so a version it adds later shows up.
/// A version not known to be public domain is marked as needing the publisher's permission and is never
/// installed by the connector, only by the operator.
@MainActor
@Observable
final class BibleLibrary {
    static let shared = BibleLibrary()

    /// A version that can be downloaded.
    struct Available: Identifiable, Hashable {
        var abbreviation: String
        var name: String
        var language: String
        var url: URL
        var publicDomain: Bool
        var id: String { abbreviation }
    }

    /// A version in the library (or built in).
    struct Installed: Identifiable, Hashable {
        var abbreviation: String
        var name: String
        var builtIn: Bool
        var publicDomain: Bool
        var credit: String
        var source: String
        var url: URL? = nil              // its file; nil when built in
        var id: String { abbreviation }
    }

    private(set) var installed: [Installed] = []
    private(set) var available: [Available] = BibleLibrary.knownDownloads
    /// Versions downloading now, by abbreviation.
    private(set) var downloading: Set<String> = []
    private(set) var catalogNote: String?

    @ObservationIgnored private var cache: [String: Bible] = [:]
    @ObservationIgnored private let root: URL

    init(root: URL? = nil) {
        self.root = root ?? Store.shared.root
        refresh()
    }

    var folder: URL { root.appendingPathComponent("Bibles") }
    func file(_ abbreviation: String) -> URL { folder.appendingPathComponent(Self.safeName(abbreviation) + ".json") }

    // MARK: The repository

    static let repository = "arron-taylor/bible-versions"
    static let repositoryPage = "https://github.com/arron-taylor/bible-versions"
    private static let raw = "https://raw.githubusercontent.com/arron-taylor/bible-versions/main/"

    /// What the repository published when this was written, shown until (or if) the live list can't be read.
    static let knownDownloads: [Available] = [
        Available(abbreviation: "WEB", name: "World English Bible", language: "en",
                  url: URL(string: raw + "versions/en/WORLD%20ENGLISH%20BIBLE.json")!, publicDomain: true),
        Available(abbreviation: "KJV", name: "King James Bible", language: "en",
                  url: URL(string: raw + "versions/en/KING%20JAMES%20BIBLE.json")!, publicDomain: true),
    ]

    /// Versions in the public domain, which anyone may show and stream. Everything else needs the publisher's
    /// permission (many give churches leave to project a limited number of verses with the copyright line).
    nonisolated static let publicDomainVersions: Set<String> = ["KJV", "WEB", "ASV", "YLT", "DBY", "DBT", "WBT", "DRB", "CPDV", "BSB", "ERV", "JPS", "WEY"]

    /// Copyright lines for versions a church might import from its own files, as each publisher asks to be
    /// credited (from the publishers' published permission pages). The operator can change it after import.
    nonisolated static let credits: [String: String] = [
        "NIV": "Holy Bible, New International Version® NIV® © 1973, 1978, 1984, 2011 by Biblica, Inc.™ Used by permission. All rights reserved worldwide.",
        "ESV": "ESV® Bible © 2001 by Crossway, a publishing ministry of Good News Publishers. Used by permission. All rights reserved.",
        "NLT": "Holy Bible, New Living Translation © 1996, 2004, 2015 by Tyndale House Foundation. Used by permission. All rights reserved.",
        "NKJV": "New King James Version® © 1982 by Thomas Nelson. Used by permission. All rights reserved.",
        "NASB": "New American Standard Bible® © 1960, 1971, 1977, 1995, 2020 by The Lockman Foundation. Used by permission. All rights reserved.",
        "CSB": "Christian Standard Bible® © 2017 by Holman Bible Publishers. Used by permission.",
        "AMP": "Amplified® Bible © 2015 by The Lockman Foundation. Used by permission.",
        "MSG": "The Message © 1993, 2002, 2018 by Eugene H. Peterson. Used by permission of NavPress.",
        "NRSV": "New Revised Standard Version Bible © 1989 National Council of the Churches of Christ in the USA. Used by permission.",
        "NET": "NET Bible® © 1996–2017 by Biblical Studies Press, L.L.C. Used by permission. All rights reserved.",
    ]

    nonisolated static func isPublicDomain(_ abbreviation: String) -> Bool { publicDomainVersions.contains(abbreviation.uppercased()) }

    /// Reads the repository's list of versions: its file tree and its map of version names to abbreviations.
    /// Two requests, both to GitHub's documented, public API and file host, naming this app.
    func refreshCatalog() async {
        do {
            let tree = try await Self.fetch(URL(string: "https://api.github.com/repos/\(Self.repository)/git/trees/main?recursive=1")!)
            let names = (try? await Self.fetch(URL(string: Self.raw + "locale_version_map.json")!))
                .flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: [String: String]] } ?? [:]
            let list = try Self.catalog(tree: tree, names: names)
            if !list.isEmpty { available = list }
            catalogNote = nil
        } catch {
            catalogNote = "Couldn't read the list of versions (\(error.localizedDescription)). Showing the versions known to be there."
        }
    }

    /// The downloadable versions in a GitHub tree listing: each `versions/<language>/<NAME>.json`.
    static func catalog(tree: Data, names: [String: [String: String]]) throws -> [Available] {
        guard let obj = try JSONSerialization.jsonObject(with: tree) as? [String: Any], let items = obj["tree"] as? [[String: Any]] else {
            throw Bible.Problem(message: "The repository's file list wasn't readable.")
        }
        var out: [Available] = []
        for item in items {
            guard item["type"] as? String == "blob", let path = item["path"] as? String else { continue }
            let parts = path.split(separator: "/").map(String.init)
            guard parts.count == 3, parts[0] == "versions", parts[2].lowercased().hasSuffix(".json") else { continue }
            let lang = parts[1], upper = String(parts[2].dropLast(5))
            let abbr = names[lang]?[upper] ?? Self.abbreviation(for: upper)
            guard let enc = path.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed), let url = URL(string: raw + enc) else { continue }
            out.append(Available(abbreviation: abbr, name: Self.titled(upper), language: lang, url: url, publicDomain: isPublicDomain(abbr)))
        }
        return out.sorted { ($0.language == "en" ? "" : $0.language, $0.name) < ($1.language == "en" ? "" : $1.language, $1.name) }
    }

    /// "WORLD ENGLISH BIBLE" as "World English Bible".
    static func titled(_ s: String) -> String {
        s.split(separator: " ").map { w in
            let lower = w.lowercased()
            return ["of", "the", "and", "in"].contains(lower) ? lower : lower.prefix(1).uppercased() + lower.dropFirst()
        }.joined(separator: " ").replacingOccurrences(of: "^the", with: "The", options: .regularExpression)
    }

    /// The initials of a name the repository's map doesn't list ("KING JAMES BIBLE" without it is "KJB").
    static func abbreviation(for name: String) -> String {
        let known = ["KING JAMES BIBLE": "KJV", "WORLD ENGLISH BIBLE": "WEB", "AMERICAN STANDARD VERSION": "ASV", "YOUNG'S LITERAL TRANSLATION": "YLT"]
        if let k = known[name.uppercased()] { return k }
        return String(name.split(separator: " ").compactMap(\.first).filter(\.isLetter)).uppercased()
    }

    private static func fetch(_ url: URL) async throws -> Data {
        if url.isFileURL { return try Data(contentsOf: url) }
        var req = URLRequest(url: url, timeoutInterval: 120)
        req.setValue(SongSearch.userAgent, forHTTPHeaderField: "User-Agent")
        if url.host == "api.github.com" { req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept") }
        let (data, resp) = try await URLSession.shared.data(for: req)
        if let http = resp as? HTTPURLResponse, http.statusCode != 200 {
            throw Bible.Problem(message: http.statusCode == 403 || http.statusCode == 429
                                ? "GitHub is limiting requests just now; try again in a few minutes."
                                : "The download failed (HTTP \(http.statusCode)).")
        }
        return data
    }

    // MARK: Installed versions

    /// Re-reads the Bibles folder. A file that doesn't read as a Bible is left alone and not listed.
    func refresh() {
        var list = [Installed(abbreviation: Bible.kjv.abbreviation, name: Bible.kjv.translation, builtIn: true,
                              publicDomain: true, credit: "", source: "Built in")]
        let fm = FileManager.default
        let files = (try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        for url in files.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) where url.pathExtension == "json" {
            guard let data = try? Data(contentsOf: url), let head = try? JSONDecoder().decode(Header.self, from: data) else { continue }
            guard !list.contains(where: { $0.abbreviation.caseInsensitiveCompare(head.abbreviation) == .orderedSame }) else { continue }
            list.append(Installed(abbreviation: head.abbreviation, name: head.translation, builtIn: false,
                                  publicDomain: head.publicDomain ?? false, credit: head.credit ?? "", source: head.source ?? "", url: url))
        }
        installed = list
        cache = cache.filter { k, _ in list.contains { $0.abbreviation == k } }
    }

    private struct Header: Decodable { var translation: String; var abbreviation: String; var publicDomain: Bool?; var credit: String?; var source: String? }

    /// A version by abbreviation (any case), loaded once; nil when it isn't installed.
    func bible(_ abbreviation: String) -> Bible? {
        let a = abbreviation.trimmingCharacters(in: .whitespaces)
        if a.caseInsensitiveCompare(Bible.kjv.abbreviation) == .orderedSame { return Bible.kjv }
        guard let entry = installed.first(where: { $0.abbreviation.caseInsensitiveCompare(a) == .orderedSame }) else { return nil }
        if let b = cache[entry.abbreviation] { return b }
        guard let url = entry.url, let data = try? Data(contentsOf: url), let b = Bible(data: data) else { return nil }
        cache[entry.abbreviation] = b
        return b
    }

    /// The versions named, in order, or the reason one can't be used. Empty picks the default.
    func versions(_ names: [String]) throws -> [Bible] {
        let wanted = names.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        if wanted.isEmpty { return [defaultVersion] }
        var out: [Bible] = []
        for n in wanted {
            guard let b = bible(n) else {
                let can = available.contains { $0.abbreviation.caseInsensitiveCompare(n) == .orderedSame }
                throw Bible.Problem(message: "The \(n.uppercased()) isn't installed." + (can ? " Install it first (it can be downloaded)." : " Installed: \(installed.map(\.abbreviation).joined(separator: ", ")).")
                )
            }
            if !out.contains(where: { $0 === b }) { out.append(b) }
        }
        guard out.count <= Self.maxParallel else { throw Bible.Problem(message: "Up to \(Self.maxParallel) versions fit side by side.") }
        return out
    }

    static let maxParallel = 4
    static let defaultKey = "bibleVersions"

    /// The versions the Bible panel last used, first of them the default for the connector and text commands.
    var lastUsed: [String] {
        get { (UserDefaults.standard.string(forKey: Self.defaultKey) ?? "KJV").split(separator: ",").map(String.init) }
        set { UserDefaults.standard.set(newValue.joined(separator: ","), forKey: Self.defaultKey) }
    }
    var defaultVersion: Bible { lastUsed.lazy.compactMap { self.bible($0) }.first ?? Bible.kjv }

    // MARK: Download, import, remove

    /// Downloads a version and keeps it in the Bibles folder. The text goes to a temporary file first and is
    /// checked as a whole Bible before it takes its place, so a failed or cut-off download leaves nothing behind.
    @discardableResult
    func install(_ v: Available) async throws -> Installed {
        if v.abbreviation.caseInsensitiveCompare(Bible.kjv.abbreviation) == .orderedSame {
            throw Bible.Problem(message: "The KJV is built in already.")
        }
        guard !downloading.contains(v.abbreviation) else { throw Bible.Problem(message: "The \(v.abbreviation) is downloading already.") }
        downloading.insert(v.abbreviation)
        defer { downloading.remove(v.abbreviation) }
        let data = try await Self.fetch(v.url)
        let source = v.url.isFileURL ? v.url.lastPathComponent : "github.com/\(Self.repository) (\(v.url.lastPathComponent.removingPercentEncoding ?? v.url.lastPathComponent))"
        let f = try Self.convert(data, abbreviation: v.abbreviation, name: v.name, source: source, publicDomain: v.publicDomain)
        return try save(f)
    }

    /// Imports a Bible from a file the church has: the app's own format, or book → chapter → verse JSON.
    @discardableResult
    func importFile(_ url: URL, abbreviation: String? = nil, name: String? = nil) throws -> Installed {
        let data = try Data(contentsOf: url)
        let base = url.deletingPathExtension().lastPathComponent
        let abbr = abbreviation ?? (base.count <= 6 ? base.uppercased() : Self.abbreviation(for: base))
        var f = try Self.convert(data, abbreviation: abbr, name: name ?? Self.titled(base), source: url.lastPathComponent,
                                 publicDomain: Self.isPublicDomain(abbr))
        if let abbreviation { f.abbreviation = abbreviation }
        if let name { f.translation = name }
        return try save(f)
    }

    /// Changes the copyright line shown with a version's text.
    func setCredit(_ abbreviation: String, _ credit: String) throws {
        guard let entry = installed.first(where: { $0.abbreviation == abbreviation }), !entry.builtIn else {
            throw Bible.Problem(message: "Only a downloaded or imported version's credit can be changed.")
        }
        guard let url = entry.url else { return }
        var f = try JSONDecoder().decode(Bible.File.self, from: Data(contentsOf: url))
        f.credit = credit.trimmingCharacters(in: .whitespacesAndNewlines)
        _ = try save(f)
    }

    /// Takes a version out of the library. The built-in KJV stays.
    func remove(_ abbreviation: String) throws {
        guard let entry = installed.first(where: { $0.abbreviation.caseInsensitiveCompare(abbreviation) == .orderedSame }) else {
            throw Bible.Problem(message: "The \(abbreviation) isn't installed.")
        }
        guard !entry.builtIn else { throw Bible.Problem(message: "The \(entry.abbreviation) is built in and can't be removed.") }
        if let url = entry.url { try FileManager.default.removeItem(at: url) }
        cache[entry.abbreviation] = nil
        lastUsed = lastUsed.filter { $0.caseInsensitiveCompare(entry.abbreviation) != .orderedSame }
        refresh()
    }

    private func save(_ f: Bible.File) throws -> Installed {
        guard !Store.readOnly else { throw Bible.Problem(message: "The library is open without saving, so nothing can be added to it.") }
        let fm = FileManager.default
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        let dest = file(f.abbreviation)
        let part = folder.appendingPathComponent(".\(Self.safeName(f.abbreviation)).json.part")
        defer { try? fm.removeItem(at: part) }
        let enc = JSONEncoder()
        enc.outputFormatting = [.withoutEscapingSlashes]
        try enc.encode(f).write(to: part)
        if fm.fileExists(atPath: dest.path) { _ = try fm.replaceItemAt(dest, withItemAt: part) } else { try fm.moveItem(at: part, to: dest) }
        cache[f.abbreviation] = nil
        refresh()
        guard let entry = installed.first(where: { $0.abbreviation == f.abbreviation }) else {
            throw Bible.Problem(message: "The \(f.abbreviation) was saved but couldn't be read back.")
        }
        return entry
    }

    /// Text from a download or a file as a Bible in the app's format, checked to be a whole Bible (or at least
    /// a whole testament): a cut-off download or the wrong file is refused rather than kept half there.
    /// Takes the app's own format, or the repository's book → chapter → verse objects (verse numbers as keys;
    /// a number it skips is a verse that version leaves out, kept as an empty verse so the rest keep their places).
    nonisolated static func convert(_ data: Data, abbreviation: String, name: String, source: String, publicDomain: Bool) throws -> Bible.File {
        var file: Bible.File
        if var f = try? JSONDecoder().decode(Bible.File.self, from: data) {
            f.source = f.source ?? source
            file = f
        } else {
            let obj: Any
            do { obj = try JSONSerialization.jsonObject(with: data) } catch {
                throw Bible.Problem(message: "That isn't a Bible file: it isn't JSON, or the download was cut off.")
            }
            // One version, or several under their names ({"NIV": {"Genesis": …}}): take the one asked for.
            guard var top = obj as? [String: Any] else { throw Bible.Problem(message: "That isn't a Bible file the app can read.") }
            if top["Genesis"] == nil && top["Matthew"] == nil, let inner = (top[abbreviation] ?? (top.count == 1 ? top.values.first : nil)) as? [String: Any] {
                top = inner
            }
            let order = Bible.kjv.books.map(\.name)
            func rank(_ name: String) -> Int { Bible.kjv.bookIndex(name) ?? (order.count + 1) }
            // Keep the file's order where it has one; JSON objects don't promise one, so use the usual book order.
            let names = top.keys.sorted { (rank($0), $0) < (rank($1), $1) }
            var books: [Bible.Book] = []
            for n in names {
                guard let chapters = top[n] as? [String: Any] else { continue }
                let chNums = chapters.keys.compactMap(Int.init).sorted()
                guard let lastCh = chNums.last, lastCh >= 1 else { continue }
                var list: [[String]] = []
                for c in 1...lastCh {
                    let verses = chapters[String(c)] as? [String: Any] ?? [:]
                    let vNums = verses.keys.compactMap(Int.init)
                    let count = vNums.max() ?? 0
                    list.append(count == 0 ? [] : (1...count).map { (verses[String($0)] as? String) ?? "" })
                }
                books.append(Bible.Book(name: n, chapters: list))
            }
            file = Bible.File(translation: name, abbreviation: abbreviation, publicDomain: publicDomain, source: source, books: books)
        }
        file.abbreviation = file.abbreviation.trimmingCharacters(in: .whitespaces)
        guard !safeName(file.abbreviation).isEmpty else {
            throw Bible.Problem(message: "A Bible version needs a short name, like WEB.")
        }
        if file.publicDomain == nil { file.publicDomain = publicDomain }
        if (file.credit ?? "").isEmpty, file.publicDomain != true { file.credit = credits[file.abbreviation.uppercased()] }
        let verses = file.books.reduce(0) { $0 + $1.chapters.reduce(0) { $0 + $1.filter { !$0.isEmpty }.count } }
        let hasNT = file.books.contains { $0.name == "Matthew" || $0.name == "John" }, hasOT = file.books.contains { $0.name == "Genesis" }
        // About 31,000 verses in a whole Bible and 7,900 in the New Testament.
        guard (hasNT || hasOT), verses >= (hasNT && hasOT ? 25_000 : 7_000) else {
            throw Bible.Problem(message: "That file holds \(verses) verses in \(file.books.count) books, not a whole Bible: "
                                + "the download may have been cut off. Nothing was kept.")
        }
        return file
    }

    /// The abbreviation as a file name: letters, digits and hyphens.
    nonisolated static func safeName(_ abbreviation: String) -> String {
        String(abbreviation.uppercased().filter { $0.isLetter || $0.isNumber || $0 == "-" }.prefix(16))
    }
}
