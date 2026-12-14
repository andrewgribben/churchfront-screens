// Development self-tests: compiled into debug builds only, never into a release.
#if DEBUG
import AppKit
import Foundation

/// Bible versions, part of the bugfix suite: references read in other versions, verses a version leaves out,
/// parallel slides that keep each version's words for the same verses together, the column layout and the
/// lower third's words, and download and conversion from a saved sample (a file on disk in the repository's
/// book → chapter → verse format, made from the built-in KJV), including a cut-off download. Nothing goes online.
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

        // Download and convert from the saved sample; a cut-off download and a file too small keep nothing.
        let sample = dir.appendingPathComponent("TEST VERSION.json")
        try? sampleBible().write(to: sample)
        let cut = dir.appendingPathComponent("CUT.json")
        try? sampleBible().prefix(200_000).write(to: cut)
        var cutFailed = false
        do { try await lib.install(.init(abbreviation: "CUT", name: "Cut", language: "en", url: cut, publicDomain: true)) } catch { cutFailed = true }
        let small = dir.appendingPathComponent("SMALL.json")
        try? #"{"Genesis":{"1":{"1":"In the beginning"}}}"#.data(using: .utf8)!.write(to: small)
        var smallFailed = false
        do { try await lib.install(.init(abbreviation: "SML", name: "Small", language: "en", url: small, publicDomain: true)) } catch { smallFailed = error.localizedDescription.contains("not a whole Bible") }
        let leftovers = ((try? FileManager.default.contentsOfDirectory(atPath: lib.folder.path)) ?? []).filter { $0.contains("CUT") || $0.contains("SML") || $0.hasSuffix(".part") }
        check("bible.download.partialKeepsNothing", cutFailed && smallFailed && leftovers.isEmpty && lib.bible("CUT") == nil)
        let got = try? await lib.install(.init(abbreviation: "TST", name: "Test Version", language: "en", url: sample, publicDomain: true))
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

        // The repository's file list, from a saved sample of GitHub's tree listing.
        let tree = #"{"tree":[{"path":"versions/en/WORLD ENGLISH BIBLE.json","type":"blob"},{"path":"versions/en/KING JAMES BIBLE.json","type":"blob"},{"path":"versions/en","type":"tree"},{"path":"apocrypha-versions/KJV.json","type":"blob"},{"path":"src/x.py","type":"blob"}]}"#
        let cat = (try? BibleLibrary.catalog(tree: tree.data(using: .utf8)!, names: ["en": ["WORLD ENGLISH BIBLE": "WEB"]])) ?? []
        check("bible.catalog.parse", cat.map(\.abbreviation) == ["KJV", "WEB"] && cat.allSatisfy(\.publicDomain)
              && cat.last?.url.absoluteString.hasSuffix("versions/en/WORLD%20ENGLISH%20BIBLE.json") == true && cat.last?.name == "World English Bible")
        check("bible.catalog.copyright", !BibleLibrary.isPublicDomain("NIV") && !BibleLibrary.isPublicDomain("ESV") && BibleLibrary.isPublicDomain("web"))

        // Removing: the file goes, the built-in one stays.
        try? lib.remove("TST")
        check("bible.remove", lib.bible("TST") == nil && !FileManager.default.fileExists(atPath: lib.folder.appendingPathComponent("TST.json").path)
              && lib.bible("KJV") != nil)
    }

    /// How many verses a label such as "John 3:16–18" covers, within one chapter.
    private static func kjvVerses(_ label: String) -> Int {
        guard let colon = label.lastIndex(of: ":") else { return 0 }
        let nums = label[label.index(after: colon)...].split(separator: "–").compactMap { Int($0) }
        return nums.count == 2 ? nums[1] - nums[0] + 1 : 1
    }
}
#endif
