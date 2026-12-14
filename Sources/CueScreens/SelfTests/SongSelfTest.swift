// Development self-tests: compiled into debug builds only, never into a release.
#if DEBUG
import Foundation
import AppKit
import SwiftUI

/// Pasted song words laid out as a song, part of the bugfix suite. Every lyric here is made up for the test.
extension BugfixSelfTest {
    // Made-up words: two verses, a chorus sung four times (the last with one word changed), a bridge.
    static let madeUpVerse1 = "Morning light is on the hill,\nEvery shadow standing still.\nLanterns burning in the hall,\nWe will answer when you call."
    static let madeUpVerse2 = "Rivers running to the sea,\nAll the branches of the tree.\nEvery valley, every stone,\nSinging that we're not alone."
    static let madeUpChorus = "Sing it out, the day is new,\nEvery heart is turning true,\nSing it out, the night is through,\nEvery song is rising too."
    static let madeUpChorusVariant = "Sing it out, the day is new,\nEvery heart is turning true,\nSing it out, the dark is through,\nEvery song is rising too."
    static let madeUpBridge = "Higher and higher we go,\nHigher and higher we go,\nOver the mountains and over the snow,\nHigher and higher we go,\nHigher and higher, so high we can see,\nHigher and higher we go."

    static func songPaste(_ check: (String, Bool) -> Void) async {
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

        // A SongSelect lyrics file gives its title and CCLI number.
        let select = "Made Up Morning\n\nVerse 1\n\(madeUpVerse1)\n\nCCLI Song # 1234567\nA. Writer | B. Writer\n© 2020 Made Up Music\nFor use solely with the SongSelect® Terms of Use."
        let ss = SongShaper.shape(select)
        check("song.songSelect", ss.title == "Made Up Morning" && ss.ccli.songNumber == "1234567" && ss.ccli.author == "A. Writer | B. Writer"
              && !ss.text.contains("CCLI"))
        // The plain text importer still reads the same footer.
        let plain = TextImport.plain(select, title: "file")
        check("song.plainImport.footer", plain.name == "Made Up Morning" && plain.ccli.songNumber == "1234567" && plain.ccli.copyrightYear == "2020")

        // The assistant's tools: pasted words become a laid-out song.
        let before = store.presentations.count
        let made = await AssistantTools.run("create_presentation", ["name": "Made Up Morning", "kind": "song", "lyrics": raw], confirm: { _ in true })
        let mine = store.presentations.first { $0.name == "Made Up Morning" }
        check("song.tool.create", !made.isError && store.presentations.count == before + 1 && mine?.groups.count == 4
              && mine?.kind == .song && mine?.arrangements.count == 1)
        // A SongSelect lyrics file with no name given takes the file's title and CCLI details.
        let fromFile = await AssistantTools.run("create_presentation", ["name": "", "kind": "song", "lyrics": select, "duplicate": true], confirm: { _ in true })
        check("song.tool.fileTitle", !fromFile.isError && store.presentations.contains { $0.name == "Made Up Morning" && $0.ccli.songNumber == "1234567" })
        store.presentations.filter { $0.name == "Made Up Morning" && $0.ccli.songNumber == "1234567" }.forEach { store.delete($0.id) }
        // Asked again, the library's copy comes back instead of a second one.
        let again = await AssistantTools.run("create_presentation", ["name": "Made Up Morning", "kind": "song", "lyrics": raw], confirm: { _ in true })
        check("song.tool.reuse", again.text.contains("already_in_library") && again.text.contains(mine?.id.uuidString ?? "none")
              && store.presentations.count == before + 1)
        check("song.inLibrary.loose", SongShaper.inLibrary("made up morning!").first?.id == mine?.id
              && SongShaper.inLibrary("Made Up Morning (Live)").first?.id == mine?.id)
        let dup = await AssistantTools.run("create_presentation", ["name": "Made Up Morning", "kind": "song", "lyrics": raw, "duplicate": true], confirm: { _ in true })
        check("song.tool.duplicate", !dup.isError && store.presentations.count == before + 2)
        // Pasted words, with two lines a slide.
        let pasted = await AssistantTools.run("create_presentation", ["name": "Made Up Evening", "kind": "song", "lyrics": labelled, "lines_per_slide": 2], confirm: { _ in true })
        let evening = store.presentations.first { $0.name == "Made Up Evening" }
        check("song.tool.paste", !pasted.isError && evening?.groups.map(\.name) == ["Verse 1", "Chorus", "Verse 2"]
              && evening?.groups.first?.slides.count == 2)
        let neither = await AssistantTools.run("create_presentation", ["name": "Nothing", "kind": "song"], confirm: { _ in true })
        check("song.tool.needsWords", neither.isError)
        for p in store.presentations where p.name.hasPrefix("Made Up") { store.delete(p.id) }

        // The add-song sheet draws off screen with made-up words (song-sheet.png in the library, to look at).
        let host = NSHostingView(rootView: NewSongSheet(name: "Made Up Morning", text: raw).preferredColorScheme(.dark))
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

        // Every add control and the File menu lead to the same sheet, for pasting or for typing the song in.
        // (Bringing the window forward is left out here so the test never takes the screen.)
        let ui = UIState.shared
        let was = (ui.showLyricPaste, ui.newSongTypeIn)
        ui.showLyricPaste = false; NewItems.askForSong(typeIn: false)
        check("song.add.paste", ui.showLyricPaste && !ui.newSongTypeIn)
        NewItems.askForSong(typeIn: true)
        check("song.add.openSheetKept", ui.showLyricPaste && !ui.newSongTypeIn)
        ui.showLyricPaste = false; NewItems.askForSong(typeIn: true)
        check("song.add.typeIn", ui.showLyricPaste && ui.newSongTypeIn)
        (ui.showLyricPaste, ui.newSongTypeIn) = was
        win.contentView = nil
    }
}
#endif
