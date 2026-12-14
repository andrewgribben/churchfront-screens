// Development self-tests: compiled into debug builds only, never into a release.
#if DEBUG
import Foundation

/// The slide area's Item and Service views, part of the bugfix suite: Item is the default, it shows the
/// selected playlist spot (or the open song's first spot), it follows Next into the next item (a song in the
/// service twice included), and the command words and the connector's open tool reach it.
extension BugfixSelfTest {
    @MainActor static func slideView(_ check: (String, Bool) -> Void) async {
        let store = Store.shared, ui = UIState.shared, live = Live.shared
        let originalShow = store.show, wasScope = ui.slideScope, wasPlaylist = ui.playlistID
        let wasPresentation = ui.presentationID, wasItem = ui.itemIndex, wasEditing = ui.editing
        defer {
            ui.slideScope = wasScope; ui.editing = wasEditing
            ui.presentationID = wasPresentation; ui.playlistID = wasPlaylist; ui.itemIndex = wasItem
            store.editShow { $0 = originalShow }
        }

        // Item is the view a new Mac starts on.
        let key = "slideScope", stored = UserDefaults.standard.object(forKey: key)
        UserDefaults.standard.removeObject(forKey: key)
        check("slideView.defaultItem", UIState().slideScope == .item)
        UserDefaults.standard.set(stored, forKey: key)
        check("slideView.names", UIState.SlideScope.named("whole service") == .service && UIState.SlideScope.named("Item") == .item
              && UIState.SlideScope.named("sideways") == nil)

        // A header, song A, song B, song A again.
        func group(_ name: String) -> SlideGroup { SlideGroup(name: name, color: SlideGroup.defaultColor(for: name), slides: [Slide.text("\(name) 1"), Slide.text("\(name) 2")]) }
        let a = Presentation(name: "Slide View A", kind: .song, groups: [group("Verse")])
        let b = Presentation(name: "Slide View B", kind: .song, groups: [group("Chorus")])
        store.update(a); store.update(b)
        let pl = Playlist(name: "Slide View Service", items: [PlaylistItem(kind: .header("Worship")), PlaylistItem(kind: .presentation(a.id)),
                                                              PlaylistItem(kind: .presentation(b.id)), PlaylistItem(kind: .presentation(a.id))])
        store.editShow { $0.playlists.append(pl) }

        // The spot shown: the selected one when it holds the open song, else the song's first spot.
        let area = SlideArea()
        ui.editing = false; ui.playlistID = pl.id
        ui.presentationID = nil; ui.itemIndex = nil
        check("slideView.nothingOpenShowsService", area.shownItem(pl) == nil)
        ui.presentationID = a.id; ui.itemIndex = 3
        check("slideView.selectedSpot", area.shownItem(pl) == 3)
        ui.itemIndex = nil
        check("slideView.firstSpot", area.shownItem(pl) == 1)

        // Next off the end of A goes into B, and the view goes with it.
        ui.presentationID = a.id; ui.itemIndex = 1
        live.perform(.triggerPlaylistItem(playlist: pl.id, item: 1, slide: 1))
        live.perform(.next)
        check("slideView.followsNextItem", live.slide?.itemIndex == 2 && ui.presentationID == b.id && ui.itemIndex == 2)
        // Into A's second spot: the same song again, but another item.
        live.perform(.triggerPlaylistItem(playlist: pl.id, item: 1, slide: 1))
        check("slideView.backToFirstSpot", ui.presentationID == a.id && ui.itemIndex == 1)
        live.perform(.triggerPlaylistItem(playlist: pl.id, item: 3, slide: 0))
        check("slideView.followsSameSongTwice", ui.presentationID == a.id && ui.itemIndex == 3)
        // Looking at another item while one is live: the view stays put.
        ui.presentationID = b.id; ui.itemIndex = 2
        live.perform(.next)
        check("slideView.staysWhenBrowsing", ui.presentationID == b.id && ui.itemIndex == 2)
        live.perform(.clearAll)

        // The command words. They apply on the next main-queue turn.
        _ = CommandParser.parse("slides service")
        try? await Task.sleep(nanoseconds: 200_000_000)
        check("slideView.command.service", ui.slideScope == .service)
        _ = CommandParser.parse("slides toggle")
        try? await Task.sleep(nanoseconds: 200_000_000)
        check("slideView.command.toggle", ui.slideScope == .item)
        check("slideView.command.unknown", CommandParser.parse("slides sideways").isEmpty && !CommandParser.parse("slides item").isEmpty)
        try? await Task.sleep(nanoseconds: 200_000_000)

        // The connector's open tool picks an item and the view.
        let opened = await AssistantTools.run("open", ["playlist": pl.name, "item": 3, "view": "service"]) { _ in true }
        check("slideView.open", !opened.isError && ui.playlistID == pl.id && ui.presentationID == b.id && ui.itemIndex == 2 && ui.slideScope == .service)
        let header = await AssistantTools.run("open", ["playlist": pl.name, "item": 1]) { _ in true }
        check("slideView.open.headerRefused", header.isError)
        check("slideView.now", (ConnectorTools.now()["playlist"] as? [String: Any])?["slide_view"] as? String == "service")
    }
}
#endif
