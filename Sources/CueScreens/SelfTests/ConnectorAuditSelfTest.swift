// Development self-tests: compiled into debug builds only, never into a release.
#if DEBUG
import Foundation

extension BugfixSelfTest {
    /// The connector reaches what the app's newer screens do: the YouTube tab's videos (list, play, add, remove),
    /// a slide's Audience look and Advance at zero by name, Edit's Changes today (list and take back one), get_show's
    /// message styles, media collections and YouTube videos; and its descriptions name the window as it is now.
    @MainActor static func connectorAudit(_ check: (String, Bool) -> Void) async {
        let store = Store.shared
        let wasShow = store.show
        let hadPresentations = Set(store.presentations.map(\.id))
        let dir = store.youTubeDir
        let file = dir.appendingPathComponent("Connector audit selftest.mp4")
        defer {
            store.editShow { $0 = wasShow }
            for p in store.presentations where !hadPresentations.contains(p.id) { store.delete(p.id) }
            try? FileManager.default.removeItem(at: file)
        }
        func run(_ tool: String, _ input: [String: Any], yes: Bool = true) async -> AssistantTools.Outcome {
            await AssistantTools.run(tool, input, confirm: { _ in yes })
        }

        // The YouTube tab through metube: a numbered list, a video found by number, title, id or link.
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        FileManager.default.createFile(atPath: file.path, contents: Data("x".utf8))
        let here = YouTubeVideo(videoID: "auditTest01", title: "Advent Candle Audit", link: "https://youtu.be/auditTest01",
                                media: MediaRef(path: file.path, kind: .video, loop: false))
        let gone = YouTubeVideo(videoID: "auditTest02", title: "Missing Audit Clip", link: "https://youtu.be/auditTest02",
                                media: MediaRef(path: dir.appendingPathComponent("not here.mp4").path, kind: .video, loop: false))
        let service = Playlist(name: "Audit Service")
        store.editShow { s in s.youtube = [here, gone]; s.playlists.append(service) }
        let list = await run("metube", ["action": "list"])
        check("audit.metube.listNumbered", list.text.contains("1. Advent Candle Audit") && list.text.contains("2. Missing Audit Clip [auditTest02] (file missing)"))
        check("audit.metube.find", (try? MeTubeTools.video("1"))?.id == here.id && (try? MeTubeTools.video("advent candle audit"))?.id == here.id
              && (try? MeTubeTools.video("auditTest02"))?.id == gone.id && (try? MeTubeTools.video("https://www.youtube.com/watch?v=auditTest01"))?.id == here.id
              && (try? MeTubeTools.video("Audit")) == nil && (try? MeTubeTools.video("9")) == nil)
        let playGone = await run("metube", ["action": "play", "video": "2"])
        check("audit.metube.playMissing", playGone.isError && playGone.text.contains("missing"))
        let add = await run("metube", ["action": "add", "video": "Advent", "playlist": "Audit Service"])
        let items = store.playlist(service.id)?.items ?? []
        check("audit.metube.add", !add.isError && items.count == 1 && store.show.media.allSatisfy { $0.path != file.path })
        let kept = await run("metube", ["action": "remove", "video": "2"], yes: false)
        check("audit.metube.removeAsks", !kept.isError && store.show.youtube.contains { $0.id == gone.id })
        let removed = await run("metube", ["action": "remove", "video": "2"])
        check("audit.metube.remove", !removed.isError && !store.show.youtube.contains { $0.id == gone.id } && store.show.youtube.contains { $0.id == here.id })
        // The live command media <name> finds a YouTube tab video by title when the media bin has nothing by that name.
        check("audit.live.mediaYouTube", CommandParser.parse("media Advent Candle") == [.playMedia(here.media)])
        let media = (try? AssistantTools.showView(["section": "media"])) ?? [:]
        check("audit.getShow.media", (media["youtube"] as? [String])?.contains("Advent Candle Audit") == true && media["collections"] != nil)
        check("audit.getShow.messageStyles", (try? AssistantTools.showView([:]))?["message_styles"] != nil)

        // A slide's Audience look and Advance at zero, by name as the inspector's menus show them.
        let look = Look(name: "Audit Countdown Look")
        let countdown = TimerDef(name: "Audit Carols", kind: .countdown, duration: 600)
        store.editShow { s in s.looks.append(look); s.timers.append(countdown) }
        var p = Presentation(name: "Audit countdown", kind: .other)
        p.groups = [SlideGroup(name: "Countdown", color: SlideGroup.defaultColor(for: "Title"), slides: [.text("{timer:Audit Carols}"), .text("")])]
        store.update(p)
        let set = await run("edit_slides", ["presentation": p.id.uuidString, "edits": [
            ["slide": 1, "audience_look_id": "audit countdown look"], ["slide": 2, "advance_on_timer_id": "Audit Carols"]]])
        let slides = store.presentation(p.id)?.groups.first?.slides ?? []
        check("audit.slide.byName", !set.isError && slides.first?.audienceLookID == look.id && slides.last?.advanceOnTimerID == countdown.id)
        let wrong = await run("edit_slides", ["presentation": p.id.uuidString, "edits": [["slide": 1, "audience_look_id": "No Such Look"]]])
        check("audit.slide.wrongName", wrong.isError && wrong.text.contains("Audit Countdown Look"))
        // A look's id is not a countdown's: refused, and the slide keeps its countdown. "" clears.
        let notTimer = await run("edit_slides", ["presentation": p.id.uuidString, "edits": [["slide": 2, "advance_on_timer_id": look.id.uuidString]]])
        _ = await run("edit_slides", ["presentation": p.id.uuidString, "edits": [["slide": 1, "audience_look_id": ""]]])
        let cleared = store.presentation(p.id)?.groups.first?.slides ?? []
        check("audit.slide.clears", notTimer.isError && cleared.first?.audienceLookID == nil && cleared.last?.advanceOnTimerID == countdown.id)

        // Changes today: listed newest first, and one taken back by its number while a later change stays.
        _ = await run("set_object", ["kind": "timer", "object": ["name": "Audit Timer One", "kind": "countdown", "duration": 60]])
        _ = await run("set_object", ["kind": "prop", "object": ["name": "Audit Prop Two"]])
        let changes = await run("undo", ["list": true])
        let rows = (try? JSONSerialization.jsonObject(with: Data(changes.text.utf8)) as? [String: Any])?["changes"] as? [[String: Any]] ?? []
        check("audit.undo.list", rows.first?["who"] as? String == "AI" && rows.count >= 2 && rows.first?["n"] as? Int == 1)
        let back = await run("undo", ["change": 2])
        check("audit.undo.change", !back.isError && !store.show.timers.contains { $0.name == "Audit Timer One" }
              && store.show.props.contains { $0.name == "Audit Prop Two" })
        let again = await run("undo", ["change": 10_000])   // past the most the list keeps (200)
        check("audit.undo.noSuch", again.isError)

        // Descriptions and instructions name the window as it is now.
        func description(_ name: String) -> String {
            AssistantTools.definitions.first { $0["name"] as? String == name }?["description"] as? String ?? ""
        }
        check("audit.words.live", description("live").contains("message styles|canvases|transitions|brand|logo")
              && description("live").contains("slide editor's Done") && description("live").contains("YouTube tab video"))
        check("audit.words.slideActions", !description("slide_actions").contains("drag any of these") && description("slide_actions").contains("Macros drawer"))
        check("audit.words.metube", description("metube").contains("remove") && description("metube").contains("play"))
        check("audit.words.undo", description("undo").contains("Changes today"))
        check("audit.words.instructions", Connector.instructions.contains("Edit sets the show up") && Connector.instructions.contains("Message styles")
              && Connector.instructions.contains("Brand") && Connector.instructions.contains("Never go live"))
        let help = RemoteCommands.text.flatMap(\.entries).map(\.command)
        check("audit.words.remoteHelp", help.contains("edit [slides|design|macros|timers|messages|props]") && !help.contains("edit [slides|design|macros]"))
    }
}
#endif
