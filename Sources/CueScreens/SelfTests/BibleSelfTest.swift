// Development self-tests: compiled into debug builds only, never into a release.
#if DEBUG
import AppKit
import Foundation
import SQLite3

/// Bible versions, part of the bugfix suite: references read in other versions, verses a version leaves out,
/// parallel slides that keep each version's words for the same verses together, the column layout and the
/// lower third's words, import and conversion from a saved sample (book → chapter → verse JSON made from the
/// built-in KJV), including a cut-off file, and ProPresenter Bibles from small made-up fixtures: a USX bundle
/// (milestones, ranges, headings, notes and introductions to leave out) and an SQLite Bible with Cyrillic names.
/// No real Bible text beyond the public-domain KJV, and nothing goes online.
extension BugfixSelfTest {
    /// CUESCREENS_BIBLETEST=<report.json>: these checks on their own, a quicker run than BUGFIX.
    @MainActor static func bibleRunIfAsked() {
        guard let out = ProcessInfo.processInfo.environment["CUESCREENS_BIBLETEST"] else { return }
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 1_000_000_000)
            var r: [String: Any] = [:]
            func check(_ name: String, _ ok: Bool) { r[name] = ok }
            await bibleVersions(check)
            r["failed"] = r.filter { ($0.value as? Bool) == false }.map(\.key).sorted()
            if let d = try? JSONSerialization.data(withJSONObject: r, options: [.prettyPrinted, .sortedKeys]) { try? d.write(to: URL(fileURLWithPath: out)) }
            NSApp.terminate(nil)
        }
    }

    /// A whole Bible in the repository's format, from the built-in KJV: "TST", with every verse marked so the
    /// two versions can be told apart, Matthew 17:21 and Luke 17:36 left out, and "Song of Songs" for
    /// "Song of Solomon".
    private static func sampleBible() -> Data {
        var top: [String: Any] = [:]
        for b in Bible.kjv.books {
            var chapters: [String: Any] = [:]
            for (c, ch) in b.chapters.enumerated() {
                var verses: [String: String] = [:]
                for (v, t) in ch.enumerated() {
                    if (b.name == "Matthew" && c == 16 && v == 20) || (b.name == "Luke" && c == 16 && v == 35) { continue }
                    verses[String(v + 1)] = "~" + t
                }
                chapters[String(c + 1)] = verses
            }
            top[b.name == "Song of Solomon" ? "Song of Songs" : b.name] = chapters
        }
        return (try? JSONSerialization.data(withJSONObject: top)) ?? Data()
    }

    @MainActor static func bibleVersions(_ check: (String, Bool) -> Void) async {
        let lib = BibleLibrary.shared, kjv = Bible.kjv
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("bible-selftest-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir); try? lib.remove("TST") }
        let lastUsed = lib.lastUsed
        defer { lib.lastUsed = lastUsed }

        // The column layout: a slot is a share of the theme's box, so the columns move with the theme.
        let box = Box(x: 100, y: 50, w: 1000, h: 400)
        let right = ThemeSlot(column: 1, columns: 2, top: 0.25, bottom: 0.75).box(in: box)
        check("bible.slot.box", right == Box(x: 620, y: 150, w: 480, h: 200))
        var e = SlideElement(text: "x"); e.slot = ThemeSlot(column: 1, columns: 2, scale: 0.5, vAlign: .top)
        let theme = Theme(name: "t", textBox: box)
        check("bible.slot.followsTheme", e.shownBox(theme) == ThemeSlot(column: 1, columns: 2).box(in: box)
              && e.textStyle(theme.text).size == theme.text.size * 0.5 && e.textStyle(theme.text).vAlign == .top)
        var placed = e; placed.box = Box(x: 1, y: 2, w: 3, h: 4)
        check("bible.slot.ownBoxWins", placed.shownBox(theme) == placed.box)
        // An older slide (no slot, no condensed words) still reads; new ones keep theirs.
        let old = #"{"label":"a","elements":[{"text":"hello"}]}"#.data(using: .utf8)!
        let oldSlide = try? JSONDecoder().decode(Slide.self, from: old)
        check("bible.slot.oldSlideReads", oldSlide?.elements.first?.slot == nil && oldSlide?.condensed == nil && oldSlide?.flattened.elements.first?.text == "hello")

        // Import and convert from the saved sample; a cut-off file and a file too small keep nothing.
        let sample = dir.appendingPathComponent("TEST VERSION.json")
        try? sampleBible().write(to: sample)
        let cut = dir.appendingPathComponent("CUT.json")
        try? sampleBible().prefix(200_000).write(to: cut)
        var cutFailed = false
        do { try await lib.importFile(cut, abbreviation: "CUT", name: "Cut") } catch { cutFailed = true }
        let small = dir.appendingPathComponent("SMALL.json")
        try? #"{"Genesis":{"1":{"1":"In the beginning"}}}"#.data(using: .utf8)!.write(to: small)
        var smallFailed = false
        do { try await lib.importFile(small, abbreviation: "SML", name: "Small") } catch { smallFailed = error.localizedDescription.contains("not a whole Bible") }
        let leftovers = ((try? FileManager.default.contentsOfDirectory(atPath: lib.folder.path)) ?? []).filter { $0.contains("CUT") || $0.contains("SML") || $0.hasSuffix(".part") }
        check("bible.download.partialKeepsNothing", cutFailed && smallFailed && leftovers.isEmpty && lib.bible("CUT") == nil)
        let got = try? await lib.importFile(sample, abbreviation: "TST", name: "Test Version")
        check("bible.download.installed", got?.abbreviation == "TST" && FileManager.default.fileExists(atPath: lib.folder.appendingPathComponent("TST.json").path)
              && lib.installed.contains { $0.abbreviation == "TST" && !$0.builtIn })
        check("bible.download.kjvBuiltIn", lib.installed.first?.abbreviation == "KJV" && lib.installed.first?.builtIn == true)
        guard let tst = lib.bible("tst") else { check("bible.download.reads", false); return }
        check("bible.download.reads", tst.books.count == 66 && tst.verseCount == kjv.verseCount - 2
              && tst.books.first?.name == "Genesis" && tst.books.last?.name == "Revelation")

        // References read the same way in another version, its own book names included.
        let jn = try? tst.passages("jn 3:16")
        check("bible.parse.otherVersion", jn?.first?.reference == "John 3:16" && jn?.first?.verses.first?.text.hasPrefix("~For God so loved") == true)
        check("bible.parse.bookNameDiffers", (try? tst.passages("Song 2:1"))?.first?.book == "Song of Songs"
              && (try? tst.passages("Song of Solomon 2:1"))?.first?.verses.count == 1)
        check("bible.parse.chapter", (try? tst.passages("Psalm 23"))?.first?.reference == "Psalm 23"
              && (try? tst.passages("Psalm 23"))?.first?.verses.count == 6)
        check("bible.parse.several", (try? tst.passages("1 Cor 13:4-7; Matthew 11:28-30"))?.map(\.reference) == ["1 Corinthians 13:4–7", "Matthew 11:28–30"])

        // A verse the version leaves out: alone it says so; in a range the others are there.
        var omitted = ""
        do { _ = try tst.passages("Matthew 17:21") } catch { omitted = error.localizedDescription }
        check("bible.omitted.alone", omitted.contains("isn't in the TST"))
        let range = try? tst.passages("Matthew 17:20-22")
        check("bible.omitted.inRange", range?.first?.verses.map(\.verse) == [20, 22] && range?.first?.numbered.count == 3
              && range?.first?.reference == "Matthew 17:20–22")
        // Side by side with a version that has it: the verse shows in that one only.
        let mk = (try? kjv.passages("Matthew 17:21"))?.first
        let mkSlides = mk.map { Bible.parallel($0, in: kjv, versions: [kjv, tst]) } ?? []
        check("bible.omitted.parallel", mkSlides.count == 1 && !mkSlides[0].texts[0].isEmpty && mkSlides[0].texts[1].isEmpty)
        let lk = (try? kjv.passages("Luke 17:35-37"))?.first
        let lkSlides = lk.map { Bible.parallel($0, in: kjv, versions: [kjv, tst], maxChars: 2000) } ?? []
        check("bible.omitted.parallelRange", lkSlides.count == 1 && lkSlides[0].texts[0].contains("Two men shall be in the field")
              && !lkSlides[0].texts[1].contains("Two men shall be in the field") && lkSlides[0].texts[1].hasPrefix("~"))

        // Parallel splitting: each slide has the same verses in every version, nothing lost or moved.
        if let p = (try? kjv.passages("John 3:16-21"))?.first {
            let slides = Bible.parallel(p, in: kjv, versions: [kjv, tst], maxChars: 220)
            let kjvAll = p.verses.map(\.text).joined(separator: " ")
            let tstAll = p.verses.map { tst.text(book: tst.bookIndex("John"), chapter: $0.chapter, verse: $0.verse) }.joined(separator: " ")
            check("bible.parallel.keepsEverything", slides.count > 1 && slides.map { $0.texts[0] }.joined(separator: " ") == kjvAll
                  && slides.map { $0.texts[1] }.joined(separator: " ") == tstAll)
            // The marker starts each TST verse, so a slide's verse count is the same in both columns (with room
            // enough that no verse is cut).
            let roomy = Bible.parallel(p, in: kjv, versions: [kjv, tst], maxChars: 420)
            check("bible.parallel.sameVerses", roomy.count > 1 && roomy.allSatisfy { s in
                s.texts[1].components(separatedBy: "~").count - 1 == kjvVerses(s.label)
            })
            check("bible.parallel.narrower", slides.allSatisfy { s in s.texts.allSatisfy { $0.count <= Bible.columnChars(220, columns: 2) } })
            let single = Bible.parallel(p, in: kjv, versions: [kjv])
            check("bible.parallel.singleUnchanged", single.map { $0.texts[0] } == kjv.slides(for: p).map(\.text) && single.count < slides.count)
        }
        // A verse too long for one column is cut into the same number of pieces in each version.
        if let p = (try? kjv.passages("Esther 8:9"))?.first {
            let slides = Bible.parallel(p, in: kjv, versions: [kjv, tst, kjv], maxChars: 220)
            let pieces = slides.map(\.texts)
            check("bible.parallel.longVerse", slides.count > 1 && pieces.allSatisfy { $0.count == 3 && $0.allSatisfy { !$0.isEmpty } }
                  && pieces.map { $0[0] }.joined(separator: " ") == p.verses[0].text
                  && slides.allSatisfy { $0.label == "Esther 8:9" })
        }

        // The presentation: a column per version, its abbreviation above, the reference with both below, the first
        // version alone on a lower third.
        guard let passages = try? kjv.passages("John 3:16") else { return }
        let pres = Bible.presentation(passages, versions: [kjv, tst])
        let slide = pres.groups.first?.slides.first
        let texts = slide?.elements.map(\.text) ?? []
        check("bible.slides.name", pres.name == "John 3:16 (KJV / TST)")
        check("bible.slides.columns", texts.contains("KJV") && texts.contains("TST") && texts.contains("John 3:16 (KJV / TST)")
              && slide?.elements.filter { $0.slot?.columns == 2 }.count == 4)
        check("bible.slides.lowerThird", slide?.flattened.elements.first?.text == kjv.books[42].chapters[2][15] + "\nJohn 3:16 KJV")
        // A screen whose look sets a theme keeps the columns when its box is tall enough, else the first version.
        let tall = Theme(name: "tall", textBox: Box(x: 177, y: 109, w: 1561, h: 801))
        let short = Theme(name: "short", textBox: Box(x: 160, y: 760, w: 1600, h: 250))
        check("bible.slides.themedLook", slide?.restyled(for: tall).elements.count == slide?.elements.count
              && slide?.restyled(for: short).elements.count == 1
              && Slide.text("words").restyled(for: tall).elements.count == 1)
        var edited = slide
        if let i = edited?.elements.firstIndex(where: { $0.name == "KJV" }) { edited?.elements[i].text = "Edited" }
        check("bible.slides.lowerThirdFollowsEdits", edited?.flattened.elements.first?.text == "Edited\nJohn 3:16 KJV")
        let roundTrip = (try? JSONEncoder().encode(pres)).flatMap { try? JSONDecoder().decode(Presentation.self, from: $0) }
        check("bible.slides.saves", roundTrip?.groups.first?.slides.first == slide)
        let one = Bible.presentation(passages, versions: [kjv]).groups.first?.slides.first
        check("bible.slides.singleAsBefore", one?.elements.count == 1 && one?.elements.first?.slot == nil && one?.condensed == nil
              && one?.elements.first?.text.hasSuffix("\nJohn 3:16 KJV") == true)
        // A copyright line: small at the foot of the slide, never on the lower third.
        try? lib.setCredit("TST", "Test Version © Nobody. Used by permission.")
        if let credited = lib.bible("TST") {
            let s1 = Bible.presentation(passages, versions: [credited]).groups.first?.slides.first
            let s2 = Bible.presentation(passages, versions: [kjv, credited]).groups.first?.slides.first
            check("bible.credit.shown", credited.credit.hasPrefix("Test Version ©")
                  && s1?.elements.contains { $0.name == "Copyright" && $0.text == credited.credit } == true
                  && s2?.elements.contains { $0.name == "Copyright" } == true
                  && s1?.flattened.elements.first?.text.contains("©") == false && s2?.flattened.elements.first?.text.contains("©") == false)
        }

        // The connector and text commands.
        let names = AssistantTools.listed.compactMap { $0["name"] as? String }
        check("bible.tool.listed", names.contains("bible"))
        let look = await AssistantTools.run("bible", ["action": "lookup", "reference": "Matthew 17:20-21", "versions": ["KJV", "TST"]], confirm: { _ in true })
        check("bible.tool.lookup", !look.isError && look.text.contains("(KJV)") && look.text.contains("(TST)") && look.text.contains("21 [not in the TST]"))
        let made = await AssistantTools.run("bible", ["action": "slides", "reference": "Psalm 23:1-3", "version": "KJV/TST"], confirm: { _ in true })
        let madeP = Store.shared.presentations.first { $0.name == "Psalm 23:1–3 (KJV / TST)" }
        check("bible.tool.slides", !made.isError && madeP != nil && madeP?.kind == .scripture)
        let missing = await AssistantTools.run("bible", ["action": "lookup", "reference": "John 1:1", "version": "XYZ"], confirm: { _ in true })
        check("bible.tool.notInstalled", missing.isError && missing.text.contains("isn't installed"))
        let kept = await AssistantTools.run("bible", ["action": "remove", "version": "TST"], confirm: { _ in false })
        let builtIn = await AssistantTools.run("bible", ["action": "remove", "version": "KJV"], confirm: { _ in true })
        check("bible.tool.removeAsks", kept.isError && lib.bible("TST") != nil && builtIn.isError)
        let cmd = CommandParser.parse("bible kjv/tst John 3:16")
        check("bible.command.versions", cmd.count == 1 && Store.shared.presentations.contains { $0.name == "John 3:16 (KJV / TST)" })
        if let made = madeP { Store.shared.delete(made.id) }

        check("bible.copyright.publicDomainList", !BibleLibrary.isPublicDomain("NIV") && !BibleLibrary.isPublicDomain("ESV") && BibleLibrary.isPublicDomain("web"))
        // No download source is left: the connector offers ProPresenter's Bibles instead.
        let desc = (BibleTools.definitions.first?["description"] as? String ?? "")
        let actions = (((BibleTools.definitions.first?["input_schema"] as? [String: Any])?["properties"] as? [String: Any])?["action"] as? [String: Any])?["enum"] as? [String] ?? []
        check("bible.noDownloadSource", !desc.lowercased().contains("github") && !desc.lowercased().contains("download")
              && actions.contains("propresenter") && actions.contains("import"))

        await proPresenterBibles(check, dir: dir, tst: tst)

        // Removing: the file goes, the built-in one stays.
        try? lib.remove("TST")
        check("bible.remove", lib.bible("TST") == nil && !FileManager.default.fileExists(atPath: lib.folder.appendingPathComponent("TST.json").path)
              && lib.bible("KJV") != nil)
    }

    // MARK: ProPresenter Bibles

    /// A made-up USX 3 book with end markers: an introduction, a title, headings, a footnote and a cross-reference
    /// (none of which may reach a verse), poetry across paragraphs, a range "16-18" and split verses "19-20a", "20b-21".
    static let usxJohn = """
        \u{FEFF}<?xml version="1.0" encoding="utf-8"?>
        <usx version="3.0">
          <book code="JHN" style="id">BOOKDESC</book>
          <para style="ide">UTF-8</para>
          <para style="toc1">TOCWORD</para>
          <para style="mt1">TITLEWORD</para>
          <para style="imt">INTROTITLE</para>
          <para style="is">INTROHEAD</para>
          <para style="ip">INTROPARA</para>
          <para style="io1">INTROOUTLINE <char style="ior">IORREF</char></para>
          <chapter number="1" style="c" sid="JHN 1" />
          <para style="s1">HEADINGWORD</para>
          <para style="p"><verse number="1" style="v" sid="JHN 1:1" />Alpha one words<note caller="+" style="f"><char style="fr">1:1 </char><char style="ft">FOOTNOTEWORD</char></note> go here.<verse eid="JHN 1:1" />
          <verse number="2" style="v" sid="JHN 1:2" />Beta two <char style="wj">red letter</char> words.<verse eid="JHN 1:2" /></para>
          <para style="q1"><verse number="3" style="v" sid="JHN 1:3" />Gamma line one<note caller="-" style="x"><char style="xt">XREFWORD</char></note></para>
          <para style="q2">gamma line two.<verse eid="JHN 1:3" /></para>
          <para style="s1">SECONDHEADING</para>
          <para style="p"><verse number="16-18" style="v" sid="JHN 1:16-18" />Delta range sixteen to eighteen.<verse eid="JHN 1:16-18" />
          <verse number="19-20a" style="v" sid="JHN 1:19-20a" />Epsilon nineteen and half twenty.<verse eid="JHN 1:19-20a" />
          <verse number="20b-21" style="v" sid="JHN 1:20b-21" />Zeta rest of twenty and twenty one.<verse eid="JHN 1:20b-21" /></para>
          <chapter eid="JHN 1" />
          <chapter number="2" style="c" sid="JHN 2" />
          <para style="p"><verse number="1" style="v" sid="JHN 2:1" />Eta chapter two.<verse eid="JHN 2:1" /></para>
          <chapter eid="JHN 2" />
        </usx>
        """

    /// A made-up USX 2 book without end markers (the older form): a psalm title and a heading between verses.
    static let usxPsalms = """
        <?xml version="1.0" encoding="UTF-8"?>
        <usx version="2.0">
        <book code="PSA" style="id"/>
        <para style="mt1">PSALMTITLE</para>
        <chapter number="1" style="c"/>
        <para style="d">SUPERSCRIPTION</para>
        <para style="q1"><verse number="1" style="v"/>Theta psalm one</para>
        <para style="q2">theta continues.</para>
        <para style="s1">MIDHEADING</para>
        <para style="q1"><verse number="2" style="v"/>Iota psalm two.</para>
        </usx>
        """

    static let dblMetadata = """
        <?xml version="1.0" encoding="utf-8"?>
        <DBLMetadata version="2.2.1" id="x" revision="1">
          <identification><name>Made Up Version</name><abbreviation>RVT</abbreviation></identification>
          <copyright><fullStatement><statementContent type="xhtml"><p>Words copyright © 2099 by Nobody.</p></statementContent></fullStatement></copyright>
        </DBLMetadata>
        """

    /// Zips a folder's contents into an .rvbible.
    static func zipFolder(_ folder: URL, to out: URL) {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/zip")
        p.arguments = ["-q", "-r", out.path, "."]
        p.currentDirectoryURL = folder
        try? p.run(); p.waitUntilExit()
    }

    /// A made-up SQLite Bible in ProPresenter's older form: Genesis and John (books 1 and 43), Cyrillic names.
    static func makeSQLite(_ url: URL) {
        var db: OpaquePointer?
        guard sqlite3_open(url.path, &db) == SQLITE_OK else { return }
        defer { sqlite3_close(db) }
        let sql = """
            CREATE TABLE ZBIBLE (Z_PK INTEGER PRIMARY KEY, ZBIBLE_NAME VARCHAR, ZBIBLE_ABBREVIATION VARCHAR);
            CREATE TABLE ZBOOK (ZBOOK_INDEX INTEGER, Z_PK INTEGER PRIMARY KEY, ZTOBIBLE INTEGER, ZBOOK_TESTIMENT VARCHAR, ZBOOK_NAME VARCHAR);
            CREATE TABLE ZCHAPTER (Z_PK INTEGER PRIMARY KEY, ZCHAPTER_NUMBER INTEGER, ZTOBOOK INTEGER);
            CREATE TABLE ZVERSE (Z_PK INTEGER PRIMARY KEY, ZVERSE_NUMBER INTEGER, ZTOCHAPTER INTEGER, ZVERSE_CONTENT VARCHAR);
            INSERT INTO ZBIBLE VALUES (1, 'Тестова Біблія', 'TUK');
            INSERT INTO ZBOOK VALUES (43, 7, 1, 'NT', 'Книга Тест');
            INSERT INTO ZBOOK VALUES (1, 3, 1, 'OT', 'Початок');
            INSERT INTO ZCHAPTER VALUES (20, 3, 7);
            INSERT INTO ZCHAPTER VALUES (21, 1, 3);
            INSERT INTO ZVERSE VALUES (100, 16, 20, 'Тестовий вірш шістнадцять.');
            INSERT INTO ZVERSE VALUES (101, 15, 20, 'Тестовий вірш п''ятнадцять.');
            INSERT INTO ZVERSE VALUES (102, 1, 21, 'Перший тестовий вірш.');
            """
        sqlite3_exec(db, sql, nil, nil, nil)
    }

    @MainActor static func proPresenterBibles(_ check: (String, Bool) -> Void, dir: URL, tst: Bible) async {
        let lib = BibleLibrary.shared, kjv = Bible.kjv, fm = FileManager.default
        defer { RVBible.folderOverride = nil; try? lib.remove("RVT"); try? lib.remove("TUK") }

        // The USX bundle, in ProPresenter's newer layout (release/USX_1) with an rvmetadata.xml.
        let src = dir.appendingPathComponent("usx-src"), usxDir = src.appendingPathComponent("release/USX_1")
        try? fm.createDirectory(at: usxDir, withIntermediateDirectories: true)
        try? usxJohn.data(using: .utf8)!.write(to: usxDir.appendingPathComponent("JHN.usx"))
        try? usxPsalms.data(using: .utf8)!.write(to: usxDir.appendingPathComponent("PSA.usx"))
        try? dblMetadata.data(using: .utf8)!.write(to: src.appendingPathComponent("metadata.xml"))
        try? "<license id=\"x\"></license>".data(using: .utf8)!.write(to: src.appendingPathComponent("license.xml"))
        let folderA = dir.appendingPathComponent("pp-user"), folderB = dir.appendingPathComponent("pp-mac")
        try? fm.createDirectory(at: folderA, withIntermediateDirectories: true)
        try? fm.createDirectory(at: folderB, withIntermediateDirectories: true)
        let rvt = folderA.appendingPathComponent("Made_Up_1.rvbible")
        zipFolder(src, to: rvt)

        guard let file = try? RVBible.read(rvt), let b = Optional(Bible(file: file)) else { check("bible.usx.reads", false); return }
        check("bible.usx.reads", file.abbreviation == "RVT" && file.translation == "Made Up Version" && b.books.map(\.name) == ["Psalms", "John"]
              && b.bookNumbers == [19, 43] && file.source?.contains("Made_Up_1.rvbible") == true)
        check("bible.usx.credit", b.credit == "Made Up Version: Words copyright © 2099 by Nobody.")
        let longDBL = dblMetadata.replacingOccurrences(of: "<p>Words copyright © 2099 by Nobody.</p>",
            with: "<p>NOTICE: Words copyright © 2099 by Nobody. " + String(repeating: "More terms follow here. ", count: 20) + "</p>")
        let longCredit = RVBible.info(dbl: longDBL.data(using: .utf8), rv: nil, fallbackName: "x").credit
        check("bible.usx.longCreditShortened", longCredit == "Made Up Version: NOTICE: Words copyright © 2099 by Nobody.")
        let all = b.books.flatMap { $0.chapters.flatMap { $0 } }.joined(separator: " ")
        check("bible.usx.leavesOut", ["BOOKDESC", "TOCWORD", "TITLEWORD", "INTRO", "IORREF", "HEADING", "FOOTNOTE", "XREF", "SECONDHEADING",
                                      "PSALMTITLE", "SUPERSCRIPTION", "MIDHEADING"].allSatisfy { !all.contains($0) })
        check("bible.usx.verses", b.text(book: 1, chapter: 1, verse: 1) == "Alpha one words go here."
              && b.text(book: 1, chapter: 1, verse: 2) == "Beta two red letter words."
              && b.text(book: 1, chapter: 1, verse: 3) == "Gamma line one gamma line two."
              && b.text(book: 1, chapter: 2, verse: 1) == "Eta chapter two.")
        check("bible.usx.noEndMarkers", b.text(book: 0, chapter: 1, verse: 1) == "Theta psalm one theta continues."
              && b.text(book: 0, chapter: 1, verse: 2) == "Iota psalm two.")
        // Ranges: any verse in "16-18" finds the passage, numbered as the version prints it.
        let mid = try? b.passages("John 1:17")
        check("bible.usx.range", mid?.first?.reference == "John 1:16–18" && mid?.first?.verses.map(\.text) == ["Delta range sixteen to eighteen."])
        let split = try? b.passages("Jn 1:20")
        check("bible.usx.splitVerse", split?.first?.verses.map(\.verse) == [19, 20] && split?.first?.reference == "John 1:19–21")
        let numbered = mid.map { Bible.parallel($0[0], in: b, versions: [b], verseNumbers: true) }
        check("bible.usx.rangeNumber", numbered?.first?.texts.first?.hasPrefix("16–18 Delta") == true)
        // Side by side with the KJV: the range shows once, beside the KJV's verses.
        if let k = (try? kjv.passages("John 1:16-18"))?.first {
            let s = Bible.parallel(k, in: kjv, versions: [kjv, b], maxChars: 2000)
            check("bible.usx.parallelRange", s.count == 1 && s[0].texts[1] == "Delta range sixteen to eighteen.")
        }
        // A book the version hasn't: said plainly, alone and side by side.
        var missing = ""
        do { _ = try b.passages("Genesis 1:1") } catch { missing = error.localizedDescription }
        check("bible.missingBook.message", missing == "Genesis is not in this translation (RVT).")
        var prefixMissing = ""
        do { _ = try b.passages("Jonah 1:1") } catch { prefixMissing = error.localizedDescription }
        check("bible.missingBook.noWrongBook", prefixMissing.contains("not in this translation"))
        if let g = (try? kjv.passages("Genesis 1:1"))?.first {
            let s = Bible.parallel(g, in: kjv, versions: [kjv, b])
            let pres = Bible.presentation([g], versions: [kjv, b])
            check("bible.missingBook.parallel", s.count == 1 && s[0].texts[1].isEmpty
                  && pres.groups.first?.slides.first?.elements.contains { $0.text == "(Not in this translation)" } == true)
        }

        // The SQLite form, with an rvmetadata.xml saying public domain.
        let sq = dir.appendingPathComponent("sqlite-src")
        try? fm.createDirectory(at: sq, withIntermediateDirectories: true)
        makeSQLite(sq.appendingPathComponent("Test.sqlite3"))
        try? """
            <?xml version="1.0" encoding="utf-8"?>
            <RVBibleMetdata><name>Test Cyrillic Bible</name><abbreviation>TUK</abbreviation><displayAbbreviation>TUK</displayAbbreviation><license>Public Domain</license></RVBibleMetdata>
            """.data(using: .utf8)!.write(to: sq.appendingPathComponent("rvmetadata.xml"))
        zipFolder(sq, to: folderB.appendingPathComponent("test-uk.rvbible"))
        if let f = try? RVBible.read(folderB.appendingPathComponent("test-uk.rvbible")) {
            let u = Bible(file: f)
            let jn = try? u.passages("John 3:16")
            check("bible.sqlite.reads", f.abbreviation == "TUK" && u.publicDomain && u.credit.isEmpty
                  && u.books.map(\.name) == ["Початок", "Книга Тест"] && u.bookNumbers == [1, 43]
                  && u.text(book: 1, chapter: 3, verse: 15) == "Тестовий вірш п'ятнадцять.")
            check("bible.sqlite.englishReference", jn?.first?.reference == "Книга Тест 3:16" && jn?.first?.verses.first?.text == "Тестовий вірш шістнадцять.")
            check("bible.sqlite.ownName", (try? u.passages("Початок 1:1"))?.first?.verses.count == 1
                  && (try? u.passages("Книга Тест 3:15-16"))?.first?.verses.count == 2 && (try? u.passages("книга 3:16"))?.first?.verses.count == 1)
            // Ukrainian names have digits, hyphens and apostrophes ("1-а Самуїлова", "До филип'ян").
            let named = Bible(file: Bible.File(translation: "t", abbreviation: "T", books: [
                Bible.Book(name: "1-а Самуїлова", chapters: [["a", "b"]], number: 9), Bible.Book(name: "До филип'ян", chapters: [["c"], ["d"]], number: 50)]))
            check("bible.parse.otherScripts", (try? named.passages("1-а Самуїлова 1:2"))?.first?.verses.first?.text == "b"
                  && (try? named.passages("До филип'ян 2:1"))?.first?.verses.first?.text == "d"
                  && (try? named.passages("Philippians 2:1"))?.first?.verses.first?.text == "d")
            let lower = (try? u.passages("Genesis 1:1")).map { Bible.presentation($0, versions: [u]) }?.groups.first?.slides.first
            check("bible.sqlite.lowerThird", lower?.flattened.elements.first?.text == "Перший тестовий вірш.\nПочаток 1 TUK")
        } else { check("bible.sqlite.reads", false) }

        // The list of ProPresenter's Bibles: both folders, one entry per file name, the newer copy.
        let older = folderB.appendingPathComponent("Made_Up_1.rvbible")
        try? fm.copyItem(at: rvt, to: older)
        try? fm.setAttributes([.modificationDate: Date(timeIntervalSinceNow: -86_400)], ofItemAtPath: older.path)
        RVBible.folderOverride = [folderA, folderB]
        let found = await lib.scanProPresenter()
        check("bible.propresenter.scan", found.map(\.abbreviation) == ["RVT", "TUK"] && found.first?.url.resolvingSymlinksInPath() == rvt.resolvingSymlinksInPath()
              && found.first?.name == "Made Up Version" && found.last?.publicDomain == true)

        // Importing: an older copy of the same abbreviation under another file name is replaced, and the
        // version the Bible panel last used keeps working.
        let stale = lib.folder.appendingPathComponent("aaa-old-rvt.json")
        try? JSONEncoder().encode(Bible.File(translation: "Old", abbreviation: "rvt", books: [Bible.Book(name: "John", chapters: [["old"]])])).write(to: stale)
        lib.refresh()
        lib.lastUsed = ["RVT", "KJV"]
        check("bible.propresenter.notImportedYet", found.first.map { lib.status($0).fromThisFile } == false && found.first.map { lib.status($0).have } == true)
        let (done, bad) = await lib.importProPresenter(found)
        check("bible.propresenter.import", done.map(\.abbreviation).sorted() == ["RVT", "TUK"] && bad.isEmpty
              && found.allSatisfy { lib.status($0).fromThisFile })
        check("bible.propresenter.replaces", !fm.fileExists(atPath: stale.path) && lib.installed.filter { $0.abbreviation.uppercased() == "RVT" }.count == 1
              && lib.bible("RVT")?.translation == "Made Up Version" && lib.defaultVersion.abbreviation == "RVT")
        check("bible.propresenter.originalsUntouched", fm.fileExists(atPath: rvt.path) && fm.fileExists(atPath: older.path))

        // The connector: list, import with the operator's say-so, lookups that name a missing book.
        let listed = await AssistantTools.run("bible", ["action": "propresenter"], confirm: { _ in true })
        check("bible.tool.propresenterList", !listed.isError && listed.text.contains("Made_Up_1.rvbible") && listed.text.contains("\"imported\":true"))
        try? lib.remove("TUK")
        let refused = await AssistantTools.run("bible", ["action": "import", "versions": ["tuk"]], confirm: { _ in false })
        check("bible.tool.importAsks", refused.isError && lib.bible("TUK") == nil)
        let imported = await AssistantTools.run("bible", ["action": "import", "version": "test-uk.rvbible"], confirm: { _ in true })
        check("bible.tool.import", !imported.isError && lib.bible("TUK") != nil)
        let oldName = await AssistantTools.run("bible", ["action": "install", "version": "nope"], confirm: { _ in true })
        check("bible.tool.installAlias", oldName.isError && oldName.text.contains("ProPresenter has no Bible NOPE") == false && oldName.text.contains("ProPresenter has no Bible nope"))
        let side = await AssistantTools.run("bible", ["action": "lookup", "reference": "Genesis 1:1", "versions": ["KJV", "RVT"]], confirm: { _ in true })
        check("bible.tool.missingBook", !side.isError && side.text.contains("Genesis is not in this translation (RVT)."))
        let alone = await AssistantTools.run("bible", ["action": "lookup", "reference": "Genesis 1:1", "version": "RVT"], confirm: { _ in true })
        check("bible.tool.missingBookAlone", alone.isError && alone.text.contains("not in this translation"))
        let range = await AssistantTools.run("bible", ["action": "lookup", "reference": "John 1:17", "versions": ["RVT", "KJV"]], confirm: { _ in true })
        check("bible.tool.range", !range.isError && range.text.contains("John 1:16–18 (RVT)\n16–18 Delta"))
        _ = tst
    }

    /// How many verses a label such as "John 3:16–18" covers, within one chapter.
    private static func kjvVerses(_ label: String) -> Int {
        guard let colon = label.lastIndex(of: ":") else { return 0 }
        let nums = label[label.index(after: colon)...].split(separator: "–").compactMap { Int($0) }
        return nums.count == 2 ? nums[1] - nums[0] + 1 : 1
    }
}
#endif
