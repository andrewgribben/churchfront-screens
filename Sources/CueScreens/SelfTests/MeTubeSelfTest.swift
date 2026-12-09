// Development self-tests: compiled into debug builds only, never into a release.
#if DEBUG
import Foundation

/// MeTube (video from a link), part of the bugfix suite. Nothing here goes online: the full download is
/// checked against a stand-in server by Tools/dev/metube_test.sh.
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
    }
}
#endif
