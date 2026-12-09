// Development self-tests: compiled into debug builds only, never into a release.
#if DEBUG
import Foundation
import Security
import AppKit
import SwiftUI

/// Song search and lyric shaping, part of the bugfix suite. Every lyric here is made up for the test, and
/// the web source is swapped for a stand-in, so nothing goes online.
extension BugfixSelfTest {
    /// A made-up source answering from fixed words.
    private struct StandIn: LyricsSource {
        let key = "standin"
        let name = "Stand-in"
        var songs: [LyricsMatch]
        func search(title: String, artist: String) async throws -> [LyricsMatch] {
            // Like LRCLIB's `q`: the words may name the title, the artist, or both.
            let q = SongSearch.loose(title)
            return songs.filter { s in
                let t = SongSearch.loose(s.title), a = SongSearch.loose(s.artist)
                return t.contains(q) || q.contains(t) || (!a.isEmpty && q.contains(a))
            }
        }
        func words(id: String) async throws -> String { songs.first { $0.id == "\(key):\(id)" }?.words ?? "" }
    }

    // Made-up words: two verses, a chorus sung four times (the last with one word changed), a bridge.
    static let madeUpVerse1 = "Morning light is on the hill,\nEvery shadow standing still.\nLanterns burning in the hall,\nWe will answer when you call."
    static let madeUpVerse2 = "Rivers running to the sea,\nAll the branches of the tree.\nEvery valley, every stone,\nSinging that we're not alone."
    static let madeUpChorus = "Sing it out, the day is new,\nEvery heart is turning true,\nSing it out, the night is through,\nEvery song is rising too."
    static let madeUpChorusVariant = "Sing it out, the day is new,\nEvery heart is turning true,\nSing it out, the dark is through,\nEvery song is rising too."
    static let madeUpBridge = "Higher and higher we go,\nHigher and higher we go,\nOver the mountains and over the snow,\nHigher and higher we go,\nHigher and higher, so high we can see,\nHigher and higher we go."

    static func songSearch(_ check: (String, Bool) -> Void) async {
        let store = Store.shared
        let raw = [madeUpVerse1, madeUpChorus, madeUpVerse2, madeUpChorus, madeUpBridge, madeUpChorus, madeUpChorusVariant]
            .joined(separator: "\n\n")

        // Unlabelled words get sections from their shape.
        let shaped = SongShaper.shape(raw)
        let song = SongShaper.song(shaped.text, name: "Made Up Morning")
        check("song.detect.groups", song.groups.map(\.name) == ["Verse 1", "Chorus", "Verse 2", "Bridge"])
        check("song.detect.order", SongShaper.order(song) == ["Verse 1", "Chorus", "Verse 2", "Chorus", "Bridge", "Chorus", "Chorus"])
        check("song.detect.arrangement", song.arrangements.count == 1 && song.arrangementID == song.arrangements.first?.id)
        let allLines = song.groups.flatMap { $0.slides.flatMap { $0.plainText.components(separatedBy: "\n") } }
        check("song.noEndPunctuation", !allLines.contains { [",", ".", ";", ":"].contains($0.last.map(String.init) ?? "") })
        check("song.questionMarksStay", SongShaper.tidy("Who is like you?") == "Who is like you?")
        check("song.slides.atMostFour", song.groups.allSatisfy { $0.slides.allSatisfy { $0.plainText.components(separatedBy: "\n").count <= 4 } })
        // The six-line bridge goes three and three, not four and two.
        check("song.split.even", song.groups.first { $0.name == "Bridge" }?.slides.map { $0.plainText.components(separatedBy: "\n").count } == [3, 3])
        let two = SongShaper.song(SongShaper.shape(raw, maxLines: 2).text, name: "x")
        check("song.linesPerSlide.two", two.groups.first { $0.name == "Chorus" }?.slides.count == 2
              && two.groups.allSatisfy { $0.slides.allSatisfy { $0.plainText.components(separatedBy: "\n").count <= 2 } })
        // Shaping its own output again changes nothing.
        check("song.shape.stable", SongShaper.shape(shaped.text).text == shaped.text)

        // A hymn: verses and no chorus.
        let hymn = SongShaper.song(SongShaper.shape([madeUpVerse1, madeUpVerse2, "Quiet now the evening falls,\nPeace is written on the walls.\nGather all the weary in,\nLet the gentle rest begin."].joined(separator: "\n\n")).text, name: "h")
        check("song.hymn.verses", hymn.groups.map(\.name) == ["Verse 1", "Verse 2", "Verse 3"] && hymn.arrangements.isEmpty)

        // Labelled words keep their names; repeats and "x2" become the arrangement; bare "Verse" is numbered.
        let labelled = "Verse\n\(madeUpVerse1)\n\nChorus x2\n\(madeUpChorus)\n\nVerse\n\(madeUpVerse2)\n\n(Repeat Chorus)"
        let ls = SongShaper.shape(labelled)
        let lp = SongShaper.song(ls.text, name: "l")
        check("song.labelled.kept", ls.labelled && lp.groups.map(\.name) == ["Verse 1", "Chorus", "Verse 2"])
        check("song.labelled.order", SongShaper.order(lp) == ["Verse 1", "Chorus", "Chorus", "Verse 2", "Chorus"])
        check("song.header.times", SongShaper.header("Chorus x2")?.name == "Chorus" && SongShaper.header("Chorus x2")?.times == 2)
        check("song.header.repeat", SongShaper.header("(Repeat Chorus)")?.name == "Chorus" && SongShaper.header("Pre-chorus:")?.name == "Pre-Chorus")
        check("song.header.wordsAreNot", SongShaper.header("Every heart is turning true") == nil && SongShaper.header("x2") == nil)
        check("song.tidy.repeatMark", SongShaper.tidy("Higher and higher we go, (x2)") == "Higher and higher we go")

        // Timed (LRC) words lose their times; a SongSelect file gives its title and CCLI number.
        let lrc = "[ti:Made Up]\n[00:01.00] Morning light is on the hill\n[00:04.50] Every shadow standing still"
        check("song.lrc.times", SongShaper.shape(lrc).text == "[Verse 1]\nMorning light is on the hill\nEvery shadow standing still")
        let select = "Made Up Morning\n\nVerse 1\n\(madeUpVerse1)\n\nCCLI Song # 1234567\nA. Writer | B. Writer\n© 2020 Made Up Music\nFor use solely with the SongSelect® Terms of Use."
        let ss = SongShaper.shape(select)
        check("song.songSelect", ss.title == "Made Up Morning" && ss.ccli.songNumber == "1234567" && ss.ccli.author == "A. Writer | B. Writer"
              && !ss.text.contains("CCLI"))
        // The plain text importer still reads the same footer.
        let plain = TextImport.plain(select, title: "file")
        check("song.plainImport.footer", plain.name == "Made Up Morning" && plain.ccli.songNumber == "1234567" && plain.ccli.copyrightYear == "2020")

        // LRCLIB's answer (a made-up record shaped like its documented one); instrumentals are left out.
        let fixture = """
            [{"id": 42, "trackName": "Made Up Morning", "artistName": "Test Band", "albumName": "Tests", "duration": 201.4,
              "instrumental": false, "plainLyrics": "Morning light is on the hill\\nEvery shadow standing still", "syncedLyrics": null},
             {"id": 43, "trackName": "Made Up Morning (Instrumental)", "artistName": "Test Band", "albumName": "Tests",
              "duration": 199, "instrumental": true, "plainLyrics": null, "syncedLyrics": null}]
            """
        let parsed = (try? LRCLIB.parse(Data(fixture.utf8))) ?? []
        check("song.lrclib.parse", parsed.count == 1 && parsed.first?.id == "lrclib:42" && parsed.first?.artist == "Test Band"
              && parsed.first?.seconds == 201 && parsed.first?.words?.hasPrefix("Morning light") == true)
        check("song.userAgent.names", SongSearch.userAgent.hasPrefix("Churchfront Screens/") && SongSearch.userAgent.contains("https://"))

        // Search through the stand-in: the same words under two albums come back once, the exact title first.
        let saved = SongSearch.sources
        defer { SongSearch.sources = saved }
        SongSearch.sources = [StandIn(songs: [
            LyricsMatch(id: "standin:1", source: "Stand-in", title: "Made Up Morning Medley", artist: "Other Band", words: madeUpVerse2),
            LyricsMatch(id: "standin:2", source: "Stand-in", title: "Made Up Morning", artist: "Test Band", album: "One", words: raw),
            LyricsMatch(id: "standin:3", source: "Stand-in", title: "Made Up Morning", artist: "Test Band", album: "Two", words: raw),
        ])]
        let found = await SongSearch.search(title: "Made Up Morning", artist: "Test Band")
        check("song.search.ranked", found.matches.first?.id == "standin:2")
        check("song.search.deduped", found.matches.map(\.id) == ["standin:2", "standin:1"] && found.problems.isEmpty)

        // What the sheet says: a count, nothing found, or why the search failed.
        let failing = SongSearch.note(title: "be thou", found: 0, problems: ["LRCLIB: The Internet connection appears to be offline."])
        check("song.note.failed", failing.problem && failing.text.contains("didn't work") && failing.text.contains("offline"))
        let none = SongSearch.note(title: "be thou", found: 0, problems: [])
        check("song.note.nothing", !none.problem && none.text.contains("Nothing found") && none.text.contains("be thou"))
        check("song.note.found", SongSearch.note(title: "x", found: 3, problems: []).text.hasPrefix("3 matches."))
        // One search box: the artist after the title ranks that artist first; a library song named inside a
        // longer search is still found.
        let both = await SongSearch.search(title: "made up morning test band")
        check("song.search.oneBox", both.matches.first?.artist == "Test Band")
        // A lowercase title finds the same song.
        let lower = await SongSearch.search(title: "made up morning")
        check("song.search.lowercase", lower.matches.contains { $0.id == "standin:2" })

        // The assistant's tools: search shows sections and a first line, never the whole lyric.
        let searched = await AssistantTools.run("search_lyrics", ["title": "Made Up Morning", "artist": "Test Band"], confirm: { _ in true })
        check("song.tool.search", !searched.isError && searched.text.contains("standin:2") && searched.text.contains("Bridge")
              && searched.text.contains("Morning light is on the hill") && !searched.text.contains("Lanterns burning"))
        let before = store.presentations.count
        let made = await AssistantTools.run("create_presentation", ["name": "", "kind": "song", "lyrics_match": "standin:2"], confirm: { _ in true })
        let mine = store.presentations.first { $0.name == "Made Up Morning" }
        check("song.tool.create", !made.isError && store.presentations.count == before + 1 && mine?.groups.count == 4
              && mine?.ccli.author == "Test Band" && mine?.arrangements.count == 1)
        // Asked again, the library's copy comes back instead of a second one.
        let again = await AssistantTools.run("create_presentation", ["name": "Made Up Morning", "kind": "song", "lyrics_match": "standin:3"], confirm: { _ in true })
        check("song.tool.reuse", again.text.contains("already_in_library") && again.text.contains(mine?.id.uuidString ?? "none")
              && store.presentations.count == before + 1)
        check("song.inLibrary.within", SongSearch.inLibrary("made up morning test band", within: true).first?.id == mine?.id
              && SongSearch.inLibrary("made up morning test band").isEmpty)
        check("song.inLibrary.loose", SongSearch.inLibrary("made up morning!").first?.id == mine?.id
              && SongSearch.inLibrary("Made Up Morning (Live)").first?.id == mine?.id)
        let dup = await AssistantTools.run("create_presentation", ["name": "Made Up Morning", "kind": "song", "lyrics_match": "standin:3", "duplicate": true], confirm: { _ in true })
        check("song.tool.duplicate", !dup.isError && store.presentations.count == before + 2)
        // Pasted words, with two lines a slide.
        let pasted = await AssistantTools.run("create_presentation", ["name": "Made Up Evening", "kind": "song", "lyrics": labelled, "lines_per_slide": 2], confirm: { _ in true })
        let evening = store.presentations.first { $0.name == "Made Up Evening" }
        check("song.tool.paste", !pasted.isError && evening?.groups.map(\.name) == ["Verse 1", "Chorus", "Verse 2"]
              && evening?.groups.first?.slides.count == 2)
        let neither = await AssistantTools.run("create_presentation", ["name": "Nothing", "kind": "song"], confirm: { _ in true })
        check("song.tool.needsWords", neither.isError)
        check("song.tool.listed", AssistantTools.definitions.contains { $0["name"] as? String == "search_lyrics" })
        for p in store.presentations where p.name.hasPrefix("Made Up") { store.delete(p.id) }

        // The add-song sheet draws off screen with made-up words (song-sheet.png in the library, to look at).
        let host = NSHostingView(rootView: NewSongSheet(startOnWords: true, name: "Made Up Morning", text: raw).preferredColorScheme(.dark))
        let win = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 900, height: 860), styleMask: [.borderless], backing: .buffered, defer: true)
        win.isReleasedWhenClosed = false
        win.contentView = host
        host.layoutSubtreeIfNeeded()
        try? await Task.sleep(nanoseconds: 300_000_000)
        var drew = false
        if let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) {
            host.cacheDisplay(in: host.bounds, to: rep)
            try? rep.representation(using: .png, properties: [:])?.write(to: store.root.appendingPathComponent("song-sheet.png"))
            drew = rep.pixelsWide > 0
        }
        check("song.sheet.draws", drew)

        // Every add control and the File menu lead to the same sheet: search first, or the words for pasting.
        // (Bringing the window forward is left out here so the test never takes the screen.)
        let ui = UIState.shared
        let was = (ui.showLyricPaste, ui.newSongOnWords)
        ui.showLyricPaste = false; NewItems.askForSong(onWords: false)
        check("song.add.searchFirst", ui.showLyricPaste && !ui.newSongOnWords)
        NewItems.askForSong(onWords: true)
        check("song.add.openSheetKept", ui.showLyricPaste && !ui.newSongOnWords)
        ui.showLyricPaste = false; NewItems.askForSong(onWords: true)
        check("song.add.paste", ui.showLyricPaste && ui.newSongOnWords)
        (ui.showLyricPaste, ui.newSongOnWords) = was
        win.contentView = nil

        // A test copy keeps keys in memory, away from the operator's login keychain.
        Keychain.set("selftest-probe", "probe")
        let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: "com.churchfront.cuescreens",
                                kSecAttrAccount as String: "selftest-probe"]
        check("keychain.testCopyInMemory", Keychain.get("selftest-probe") == "probe" && SecItemCopyMatching(q as CFDictionary, nil) == errSecItemNotFound)
        Keychain.set("selftest-probe", "")
    }
}
#endif
