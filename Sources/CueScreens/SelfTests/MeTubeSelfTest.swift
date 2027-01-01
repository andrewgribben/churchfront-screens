// Development self-tests: compiled into debug builds only, never into a release.
#if DEBUG
import Foundation

/// MeTube (video from a link), part of the bugfix suite. Nothing here goes online: the full download is
/// checked against a stand-in server by Tools/dev/metube_test.sh.
/// The YouTube tab's filtering, without drawing it.
@MainActor
enum YouTubePaneProbe {
    static func shown(_ typed: String) -> [YouTubeVideo] { YouTubePane(typedForTest: typed).videos }
}

extension BugfixSelfTest {
    static func meTube(_ check: (String, Bool) -> Void) async {
        // The tool is offered to Claude and the connector next to search_lyrics, and is routed to MeTube.
        let names = AssistantTools.listed.compactMap { $0["name"] as? String }
        check("metube.tool.listed", names.contains("metube") && names.contains("search_lyrics"))
        check("metube.tool.handled", DesignTools.handles("metube"))

        // The address as typed: https is assumed, anything that isn't a web address turns it off.
        check("metube.address.parse", MeTube.parse("metube.example.org")?.absoluteString == "https://metube.example.org/"
              && MeTube.parse("http://10.0.0.5:8081")?.absoluteString == "http://10.0.0.5:8081/"
              && MeTube.parse("") == nil && MeTube.parse("file:///etc") == nil)

        // A link that isn't a web link is refused before anything is sent, and a wrong playlist name before
        // any download.
        let notWeb = await AssistantTools.run("metube", ["action": "download", "url": "file:///etc/passwd"], confirm: { _ in true })
        check("metube.tool.notWebLink", notWeb.isError && notWeb.text.contains("web link"))
        let noPlaylist = await AssistantTools.run("metube", ["action": "download", "url": "https://video.example/1", "playlist": "No Such Service"], confirm: { _ in true })
        check("metube.tool.wrongPlaylist", noPlaylist.isError)

        // A downloaded file is ordinary video for the media layer, never a live source on the video input layer.
        let clip = MediaRef.from(url: Store.shared.mediaDir.appendingPathComponent("Downloaded Clip.mp4"))
        check("metube.file.isVideo", clip?.kind == .video)

        // The YouTube id in every common form of link, which is also what MeTube lists a download under.
        check("youtube.videoID", MeTube.videoID("https://www.youtube.com/watch?v=fHd0hCaZJ5U") == "fHd0hCaZJ5U"
              && MeTube.videoID("https://youtu.be/fHd0hCaZJ5U?t=4") == "fHd0hCaZJ5U"
              && MeTube.videoID("https://m.youtube.com/watch?feature=share&v=fHd0hCaZJ5U&list=PL1") == "fHd0hCaZJ5U"
              && MeTube.videoID("https://www.youtube.com/shorts/fHd0hCaZJ5U") == "fHd0hCaZJ5U"
              && MeTube.videoID("https://www.youtube.com/embed/fHd0hCaZJ5U") == "fHd0hCaZJ5U"
              && MeTube.videoID("https://vimeo.com/12345678901") == nil
              && MeTube.videoID("https://www.youtube.com/watch?v=short") == nil
              && MeTube.videoID("https://notyoutube.com/watch?v=fHd0hCaZJ5U") == nil)
        // MeTube's answer when yt-dlp's download archive already lists the video.
        check("youtube.archiveMessage", MeTube.isArchived("Already recorded in the download archive, so yt-dlp skipped it. To download it again, use a preset or override with \"download_archive\": null.")
              && !MeTube.isArchived("Video unavailable"))

        // Recording the same video again (another form of its link, a new file) keeps one entry and its id.
        let store = Store.shared
        let saved = store.show.youtube
        let dir = store.youTubeDir
        let a = MeTube.record(YouTubeVideo(videoID: "selfTest001", title: "First", link: "https://youtu.be/selfTest001",
                                           media: MediaRef(path: dir.appendingPathComponent("a.mp4").path, kind: .video, loop: false)))
        let b = MeTube.record(YouTubeVideo(videoID: "selfTest001", title: "Second", link: "https://www.youtube.com/watch?v=selfTest001",
                                           media: MediaRef(path: dir.appendingPathComponent("b.mp4").path, kind: .video, loop: false)))
        check("youtube.record.once", a.id == b.id && store.show.youtube.filter { $0.videoID == "selfTest001" }.count == 1
              && store.show.youtube.first { $0.id == a.id }?.title == "Second")
        // Kept in the show file, and an older show file without the list still loads.
        let encoded = try? JSONEncoder().encode(store.show)
        let decoded = encoded.flatMap { try? JSONDecoder().decode(ShowConfig.self, from: $0) }
        check("youtube.saved", decoded?.youtube.contains { $0.videoID == "selfTest001" && $0.media.loop == false } == true)
        check("youtube.oldShowLoads", (try? JSONDecoder().decode(ShowConfig.self, from: Data("{}".utf8)))?.youtube.isEmpty == true)
        // A file that is gone shows as missing; a link already here is found without asking MeTube.
        check("youtube.missingFile", store.show.youtube.first { $0.id == a.id }?.fileExists == false)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        FileManager.default.createFile(atPath: dir.appendingPathComponent("b.mp4").path, contents: Data("x".utf8))
        let found = try? await MeTube.fetch("https://youtu.be/selfTest001")
        check("youtube.foundNotFetched", found?.first?.id == a.id)
        // The tab's field narrows the grid: a link to that video, or words of its title.
        check("youtube.filter.link", YouTubePaneProbe.shown("https://www.youtube.com/watch?v=selfTest001").map(\.id) == [a.id])
        check("youtube.filter.words", YouTubePaneProbe.shown("second").map(\.id) == [a.id] && YouTubePaneProbe.shown("no such words").isEmpty)
        try? FileManager.default.removeItem(at: dir.appendingPathComponent("b.mp4"))
        store.editShow { $0.youtube = saved }

        // A finished download is placed from the system's temporary folder (often another disk) into the YouTube
        // folder under the server's name, fullwidth bars and all, replacing an older copy, with nothing left behind.
        let fm = FileManager.default
        let name = "Joy in a Troubled World \u{FF5C} 13 December 2026 \u{FF5C} Selftest - [selfTest002].mp4"
        let to = dir.appendingPathComponent(name)
        func download(_ text: String) -> URL {
            let u = fm.temporaryDirectory.appendingPathComponent("metube-selftest-\(UUID().uuidString).tmp")
            fm.createFile(atPath: u.path, contents: Data(text.utf8)); return u
        }
        let first = download("first"), second = download("second")
        let placed = (try? MeTube.place(first, at: to)) != nil
        let replaced = (try? MeTube.place(second, at: to)) != nil
        let leftovers = ((try? fm.contentsOfDirectory(atPath: dir.path)) ?? []).filter { $0.hasPrefix(".download-") }
        check("youtube.place.fullwidthName", placed && replaced && (try? String(contentsOf: to, encoding: .utf8)) == "second"
              && !fm.fileExists(atPath: first.path) && !fm.fileExists(atPath: second.path) && leftovers.isEmpty)
        check("youtube.place.isVideo", MediaRef.from(url: to)?.kind == .video)
        try? fm.removeItem(at: to)

        // When MeTube takes a link but nothing comes of it, the message says so in a full sentence with MeTube's
        // reason, never an empty one.
        let quiet = MeTube.notStarted(reply: ["status": "ok"], retried: true)
        let said = MeTube.notStarted(reply: ["status": "ok", "msg": "Already in queue: Joy"], retried: false)
        let gone = MeTube.removedMessage(["Joy"])
        check("youtube.notStarted.reason", quiet.contains("redownload") && quiet.hasSuffix(".") && !quiet.contains(". .")
              && said.contains("Already in queue: Joy") && gone.contains("Joy") && gone.hasSuffix(".") && MeTube.said(["msg": "  "]) == nil)
        // A download MeTube lists nowhere for a moment (it leaves the queue before it joins the done list) is still
        // followed; one that stays away longer than the grace period counts as removed, and is followed again if it
        // comes back after all.
        var followed = MeTube.Followed()
        let t0 = Date(timeIntervalSince1970: 1000)
        followed.note([["timestamp": 5, "title": "Joy"], ["timestamp": 6, "title": "Peace"]], fallback: "link", at: t0)
        check("youtube.followed.listed", !followed.between && followed.titles.count == 2)
        followed.note([["timestamp": 6, "title": "Peace"]], fallback: "link", at: t0.addingTimeInterval(2))
        check("youtube.followed.between", followed.between && followed.titles[5] == "Joy" && followed.removed.isEmpty)
        followed.note([["timestamp": 6]], fallback: "link", at: t0.addingTimeInterval(MeTube.goneAfter))
        check("youtube.followed.stillWaiting", followed.between && followed.removed.isEmpty && followed.titles[6] == "Peace")
        var back = followed
        back.note([["timestamp": 5], ["timestamp": 6]], fallback: "link", at: t0.addingTimeInterval(4))
        check("youtube.followed.back", !back.between && back.titles[5] == "Joy")
        followed.note([["timestamp": 6]], fallback: "link", at: t0.addingTimeInterval(2 + MeTube.goneAfter))
        check("youtube.followed.removed", !followed.between && followed.removed[5] == "Joy" && followed.titles[5] == nil)
        followed.note([["timestamp": 5], ["timestamp": 6]], fallback: "link", at: t0.addingTimeInterval(40))
        check("youtube.followed.returned", followed.removed.isEmpty && followed.titles[5] == "Joy")
        followed.note([], fallback: "link", ignoring: [5, 6], at: t0.addingTimeInterval(42))
        check("youtube.followed.ignoring", !followed.between && followed.titles.isEmpty)
        check("youtube.goneAfter", MeTube.goneAfter >= 20 && MeTube.goneAfter <= 60)
        // The rows that belong to a call: new since it began, or the same video still downloading under an older time.
        let listed: [(row: [String: Any], done: Bool)] = [
            (["id": "selfTest003", "timestamp": 5], false), (["id": "selfTest003", "timestamp": 6], true),
            (["id": "other000000", "timestamp": 7], false), (["id": "other000000", "timestamp": 9], true)]
        let mine = MeTube.ours(listed, before: [5, 6, 7], videoID: "selfTest003").compactMap { $0.row["timestamp"] as? Int }
        check("youtube.ours", mine == [5, 9])

        await meTubeAudio(check)
    }

    /// Audio only: a YouTube playlist into a music playlist, without going online.
    static func meTubeAudio(_ check: (String, Bool) -> Void) async {
        let tool = MeTubeTools.definitions.first { $0["name"] as? String == "metube" }
        let props = (tool?["input_schema"] as? [String: Any])?["properties"] as? [String: Any]
        check("metube.audio.toolOption", props?["audio_only"] != nil)

        // The playlist in a link: a playlist page, or a video played from one; never a generated mix or another site.
        check("metube.audio.playlistID", MeTube.playlistID("https://www.youtube.com/playlist?list=PLabc123") == "PLabc123"
              && MeTube.playlistID("https://www.youtube.com/watch?v=fHd0hCaZJ5U&list=PLabc123&index=2") == "PLabc123"
              && MeTube.playlistID("https://music.youtube.com/playlist?list=OLAK5uy_x") == "OLAK5uy_x"
              && MeTube.playlistID("https://www.youtube.com/watch?v=fHd0hCaZJ5U&list=RDfHd0hCaZJ5U") == nil
              && MeTube.playlistID("https://www.youtube.com/watch?v=fHd0hCaZJ5U") == nil
              && MeTube.playlistID("https://example.com/playlist?list=PLabc123") == nil)
        // A playlist title as a folder: no slashes, colons or leading dots; nothing left is the single video playlist.
        check("metube.audio.folderName", MeTube.folderName("Carols: Old/New") == "Carols- Old-New"
              && MeTube.folderName("..hidden") == "hidden" && MeTube.folderName("  ") == MeTube.singleAudioPlaylist
              && MeTube.folderName(String(repeating: "a", count: 300)).count == 100)

        // Into a new music playlist made like the starter ones; the same track twice is added once, and a playlist
        // already holding a video skips it on the next run.
        let store = Store.shared
        let saved = store.show.audioPlaylists
        let fm = FileManager.default
        let dir = MeTube.musicDir("Selftest Carols")
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        let file = dir.appendingPathComponent("Track - [selfTestA01].m4a")
        fm.createFile(atPath: file.path, contents: Data("x".utf8))
        let ref = MediaRef.from(url: file)!
        let pid = MeTube.addTrack(ref, videoID: "selfTestA01", toPlaylist: "Selftest Carols", list: "PLselftest")
        MeTube.addTrack(ref, videoID: "selfTestA01", toPlaylist: "Selftest Carols", list: "PLselftest")
        let pl = store.show.audioPlaylists.first { $0.id == pid }
        check("metube.audio.newPlaylist", pl?.shuffle == true && pl?.loop == true && pl?.crossfade == 3 && pl?.tracks.count == 1
              && pl?.tracks.first?.kind == .audio && pl?.tracks.first?.loop == false && pl?.youtubeList == "PLselftest"
              && dir.path.hasSuffix("Media/Music/Selftest Carols"))
        // Found again by its YouTube playlist after the operator renames it.
        store.editShow { s in if let i = s.audioPlaylists.firstIndex(where: { $0.id == pid }) { s.audioPlaylists[i].name = "Renamed" } }
        check("metube.audio.foundByList", MeTube.audioPlaylist(named: "Selftest Carols", list: "PLselftest")?.id == pid)
        let entries = [MeTube.AudioEntry(link: "https://youtu.be/selfTestA01", videoID: "selfTestA01", title: "A"),
                       MeTube.AudioEntry(link: "https://youtu.be/selfTestB02", videoID: "selfTestB02", title: "B"),
                       MeTube.AudioEntry(link: "https://youtu.be/selfTestB02", videoID: "selfTestB02", title: "B")]
        let split = MeTube.newEntries(entries, in: store.show.audioPlaylists.first { $0.id == pid })
        check("metube.audio.onlyNew", split.already == 1 && split.new.map(\.videoID) == ["selfTestB02"])
        // A track whose file is gone is downloaded again.
        try? fm.removeItem(at: file)
        check("metube.audio.missingAgain", MeTube.newEntries(entries, in: store.show.audioPlaylists.first { $0.id == pid }).new.count == 2)

        // Saved with the show; a playlist that didn't come from YouTube saves without the new fields, and older ones load.
        let enc = try? JSONEncoder().encode(store.show)
        let back = enc.flatMap { try? JSONDecoder().decode(ShowConfig.self, from: $0) }
        check("metube.audio.saved", back?.audioPlaylists.first { $0.id == pid }?.youtubeTracks["selfTestA01"] == file.path)
        let plain = (try? JSONEncoder().encode(AudioPlaylist(name: "Plain"))).map { String(decoding: $0, as: UTF8.self) } ?? ""
        let old = try? JSONDecoder().decode(AudioPlaylist.self, from: Data(#"{"name":"Old","shuffle":true}"#.utf8))
        check("metube.audio.plainSaves", !plain.contains("youtube") && plain.contains("crossfade")
              && old?.youtubeTracks.isEmpty == true && old?.youtubeList == nil && old?.shuffle == true)

        // A track is named by its title; another video with the same title gets its id added, the same video keeps its name.
        fm.createFile(atPath: file.path, contents: Data("x".utf8))
        let named = MeTube.trackFile(title: "Silent: Night", ext: "m4a", videoID: "selfTestC03", in: dir, playlist: nil)
        fm.createFile(atPath: named.path, contents: Data("x".utf8))
        let other = MeTube.trackFile(title: "Silent: Night", ext: "m4a", videoID: "selfTestD04", in: dir, playlist: nil)
        let same = MeTube.trackFile(title: "Track - [selfTestA01]", ext: "m4a", videoID: "selfTestA01", in: dir,
                                    playlist: store.show.audioPlaylists.first { $0.id == pid })
        check("metube.audio.trackFile", named.lastPathComponent == "Silent- Night.m4a"
              && other.lastPathComponent == "Silent- Night [selfTestD04].m4a" && same == file)

        try? fm.removeItem(at: dir)
        store.editShow { $0.audioPlaylists = saved }
        // Not a link, refused before anything is sent.
        let notWeb = await AssistantTools.run("metube", ["action": "download", "url": "file:///etc/passwd", "audio_only": true], confirm: { _ in true })
        check("metube.audio.notWebLink", notWeb.isError && notWeb.text.contains("web link"))
    }
}
#endif
