import Foundation

/// The Bible versions this library has: the built-in King James Version, and any imported into the library's
/// Bibles folder, a file each in the app's own format (`Bible.File`), so an app update never touches them and a
/// library copied to another Mac takes them along.
///
/// Versions come from the church's own files: ProPresenter's Bible files (.rvbible, `RVBible`) for the versions
/// the church licenses through ProPresenter, listed from ProPresenter's folders by Import from ProPresenter, or a
/// Bible file chosen by hand (an .rvbible, or JSON in the app's format or book → chapter → verse).
@MainActor
@Observable
final class BibleLibrary {
    static let shared = BibleLibrary()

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
    /// ProPresenter's Bibles on this Mac, as last listed (`scanProPresenter`).
    private(set) var proPresenter: [RVBible.Found] = []
    /// Versions importing now, by file name.
    private(set) var importing: Set<String> = []

    @ObservationIgnored private var cache: [String: Bible] = [:]
    @ObservationIgnored private let root: URL

    init(root: URL? = nil) {
        self.root = root ?? Store.shared.root
        refresh()
    }

    var folder: URL { root.appendingPathComponent("Bibles") }
    func file(_ abbreviation: String) -> URL { folder.appendingPathComponent(Self.safeName(abbreviation) + ".json") }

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
        "TPT": "Scripture quotations marked TPT are from The Passion Translation®. Copyright © 2017 by BroadStreet Publishing® Group, LLC. Used by permission. All rights reserved.",
        "NET": "NET Bible® © 1996–2017 by Biblical Studies Press, L.L.C. Used by permission. All rights reserved.",
    ]

    nonisolated static func isPublicDomain(_ abbreviation: String) -> Bool { publicDomainVersions.contains(abbreviation.uppercased()) }

    /// "WORLD ENGLISH BIBLE" as "World English Bible".
    nonisolated static func titled(_ s: String) -> String {
        s.split(separator: " ").map { w in
            let lower = w.lowercased()
            return ["of", "the", "and", "in"].contains(lower) ? lower : lower.prefix(1).uppercased() + lower.dropFirst()
        }.joined(separator: " ").replacingOccurrences(of: "^the", with: "The", options: .regularExpression)
    }

    /// The initials of a name, for a file that gives no abbreviation ("KING JAMES BIBLE" is the KJV, others their initials).
    nonisolated static func abbreviation(for name: String) -> String {
        let known = ["KING JAMES BIBLE": "KJV", "WORLD ENGLISH BIBLE": "WEB", "AMERICAN STANDARD VERSION": "ASV", "YOUNG'S LITERAL TRANSLATION": "YLT"]
        if let k = known[name.uppercased()] { return k }
        return String(name.split(separator: " ").compactMap(\.first).filter(\.isLetter)).uppercased()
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
                let pp = proPresenter.contains { $0.abbreviation.caseInsensitiveCompare(n) == .orderedSame }
                throw Bible.Problem(message: "The \(n.uppercased()) isn't installed." + (pp ? " Import it from ProPresenter first." : " Installed: \(installed.map(\.abbreviation).joined(separator: ", ")).")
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

    // MARK: Import, remove

    /// Lists ProPresenter's Bibles on this Mac again.
    @discardableResult
    func scanProPresenter() async -> [RVBible.Found] {
        proPresenter = await Task.detached(priority: .userInitiated) { RVBible.scan() }.value
        return proPresenter
    }

    /// Whether a ProPresenter Bible is in this library already: built in, or imported from that file.
    func status(_ f: RVBible.Found) -> (have: Bool, builtIn: Bool, fromThisFile: Bool) {
        guard let v = installed.first(where: { $0.abbreviation.caseInsensitiveCompare(f.abbreviation) == .orderedSame }) else { return (false, false, false) }
        return (true, v.builtIn, v.source.contains(f.url.lastPathComponent))
    }

    /// Imports ProPresenter Bibles, reading each file in place (never changing it). A version with the
    /// abbreviation of one already here replaces it, so the versions the Bible panel and saved settings name
    /// keep working. Returns what was imported and why any wasn't.
    func importProPresenter(_ picks: [RVBible.Found]) async -> (done: [Installed], failed: [String]) {
        var done: [Installed] = [], failed: [String] = []
        for f in picks {
            if f.abbreviation.caseInsensitiveCompare(Bible.kjv.abbreviation) == .orderedSame {
                failed.append("\(f.abbreviation): built in already"); continue
            }
            do { done.append(try await importRVBible(f.url)) } catch { failed.append("\(f.abbreviation): \(error.localizedDescription)") }
        }
        return (done, failed)
    }

    /// Reads an .rvbible away from the main thread and keeps it in the Bibles folder.
    @discardableResult
    func importRVBible(_ url: URL) async throws -> Installed {
        let key = url.lastPathComponent
        guard !importing.contains(key) else { throw Bible.Problem(message: "\(key) is importing already.") }
        importing.insert(key)
        defer { importing.remove(key) }
        let f = try await Task.detached(priority: .userInitiated) { try RVBible.read(url) }.value
        if f.abbreviation.caseInsensitiveCompare(Bible.kjv.abbreviation) == .orderedSame {
            throw Bible.Problem(message: "The KJV is built in already.")
        }
        guard !Self.safeName(f.abbreviation).isEmpty else { throw Bible.Problem(message: "That Bible has no abbreviation the app can use.") }
        return try save(f)
    }

    /// Imports a Bible from a file the church has: a ProPresenter Bible (.rvbible), the app's own format, or
    /// book → chapter → verse JSON.
    @discardableResult
    func importFile(_ url: URL, abbreviation: String? = nil, name: String? = nil) async throws -> Installed {
        if url.pathExtension.lowercased() == "rvbible" { return try await importRVBible(url) }
        let data = try Data(contentsOf: url)
        let base = url.deletingPathExtension().lastPathComponent
        let abbr = abbreviation ?? (base.count <= 6 ? base.uppercased() : Self.abbreviation(for: base))
        var f = try Self.convert(data, abbreviation: abbr, name: name ?? Self.titled(base), source: url.lastPathComponent,
                                 publicDomain: Self.isPublicDomain(abbr))
        if let abbreviation { f.abbreviation = abbreviation }
        if let name { f.translation = name }
        if f.abbreviation.caseInsensitiveCompare(Bible.kjv.abbreviation) == .orderedSame {
            throw Bible.Problem(message: "The KJV is built in already.")
        }
        return try save(f)
    }

    /// Changes the copyright line shown with a version's text.
    func setCredit(_ abbreviation: String, _ credit: String) throws {
        guard let entry = installed.first(where: { $0.abbreviation == abbreviation }), !entry.builtIn else {
            throw Bible.Problem(message: "Only an imported version's credit can be changed.")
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
        // An older copy of the same version under another file name ("niv.json") goes, so only the new one is read.
        for old in installed where !old.builtIn && old.abbreviation.caseInsensitiveCompare(f.abbreviation) == .orderedSame {
            if let u = old.url, u.standardizedFileURL != dest.standardizedFileURL { try? fm.removeItem(at: u) }
            cache[old.abbreviation] = nil
        }
        cache[f.abbreviation] = nil
        refresh()
        guard let entry = installed.first(where: { $0.abbreviation == f.abbreviation }) else {
            throw Bible.Problem(message: "The \(f.abbreviation) was saved but couldn't be read back.")
        }
        return entry
    }

    /// Text from a JSON file as a Bible in the app's format, checked to be a whole Bible (or at least
    /// a whole testament): a cut-off copy or the wrong file is refused rather than kept half there.
    /// Takes the app's own format, or book → chapter → verse objects (verse numbers as keys;
    /// a number it skips is a verse that version leaves out, kept as an empty verse so the rest keep their places).
    nonisolated static func convert(_ data: Data, abbreviation: String, name: String, source: String, publicDomain: Bool) throws -> Bible.File {
        var file: Bible.File
        if var f = try? JSONDecoder().decode(Bible.File.self, from: data) {
            f.source = f.source ?? source
            file = f
        } else {
            let obj: Any
            do { obj = try JSONSerialization.jsonObject(with: data) } catch {
                throw Bible.Problem(message: "That isn't a Bible file: it isn't JSON, or the file was cut off.")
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
                                + "the file may have been cut off. Nothing was kept.")
        }
        return file
    }

    /// The abbreviation as a file name: letters, digits and hyphens.
    nonisolated static func safeName(_ abbreviation: String) -> String {
        String(abbreviation.uppercased().filter { $0.isLetter || $0.isNumber || $0 == "-" }.prefix(16))
    }
}
