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
    }
}
#endif
