// Development self-tests: compiled into debug builds only, never into a release.
#if DEBUG
import AppKit

extension BugfixSelfTest {
    /// Only these checks: CUESCREENS_REMOVEDLIVETEST=<report.json> (Tools/dev/run_selftests.sh REMOVEDLIVE).
    @MainActor static func removedLiveRunIfAsked() {
        guard let out = ProcessInfo.processInfo.environment["CUESCREENS_REMOVEDLIVETEST"] else { return }
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 1_000_000_000)
            var r: [String: Any] = [:]
            func check(_ name: String, _ ok: Bool) { r[name] = ok }
            await removedLiveItem(check)
            r["failed"] = r.filter { ($0.value as? Bool) == false }.map(\.key).sorted()
            if let d = try? JSONSerialization.data(withJSONObject: r, options: [.prettyPrinted, .sortedKeys]) { try? d.write(to: URL(fileURLWithPath: out)) }
            NSApp.terminate(nil)
        }
    }

    /// A looping deck with auto-advance, taken live from a playlist, then removed from it or replaced by a copy
    /// (the sidebar, update_playlist and set_object all edit the show this way): what is on screen stays put,
    /// the loop stops cycling the media layer, and Clear media then stays clear. A deck still in its playlist
    /// after a reorder keeps looping. The connector's edit_playlist turns down removing a live announcements item.
    @MainActor static func removedLiveItem(_ check: (String, Bool) -> Void) async {
        let store = Store.shared, live = Live.shared
        let wasShow = store.show
        var made: [UUID] = []
        defer {
            live.perform(.clearAll, source: "test")
            made.forEach { store.delete($0) }
            store.editShow { $0 = wasShow }
        }
        func pause(_ s: Double) async { try? await Task.sleep(nanoseconds: UInt64(s * 1_000_000_000)) }
        func deck(_ name: String, _ kind: PresentationKind) -> Presentation {
            let slides = ["#ff0000", "#00ff00", "#0000ff"].map { c -> Slide in
                var s = Slide.text(c); s.media = MediaRef(path: c, kind: .color); s.autoAdvance = 0.5; return s
            }
            var p = Presentation(name: name, kind: kind, groups: [SlideGroup(name: "Loop", color: .white, slides: slides)])
            p.loops = true
            store.update(p); made.append(p.id)
            return p
        }
        let song = Presentation(name: "Removed live song", kind: .song, groups: [SlideGroup(name: "V", color: .white, slides: [.text("words")])])
        store.update(song); made.append(song.id)
        func setItems(_ pl: UUID, _ items: [PlaylistItem]) {
            store.editShow { s in if let i = s.playlists.firstIndex(where: { $0.id == pl }) { s.playlists[i].items = items } }
        }
        func items(_ pl: UUID) -> [PlaylistItem] { store.playlist(pl)?.items ?? [] }

        // 1. Announcements live from the playlist, replaced by a copy in the same place.
        let ann = deck("Removed live announcements", .announcement)
        var copy = ann; copy.id = UUID(); copy.name = "Removed live announcements copy"
        store.update(copy); made.append(copy.id)
        let pl = Playlist(name: "Removed live service", items: [.init(kind: .presentation(song.id)), .init(kind: .presentation(ann.id)), .init(kind: .presentation(song.id))])
        store.editShow { $0.playlists.append(pl) }
        live.perform(.triggerPlaylistItem(playlist: pl.id, item: 1, slide: 0), source: "test")
        await pause(0.2)
        check("removedLive.announcement.looping", live.announcement?.presentationID == ann.id && live.media != nil)
        var replaced = items(pl.id); replaced[1] = PlaylistItem(kind: .presentation(copy.id))
        setItems(pl.id, replaced)
        let shown = (live.announcement?.index, live.media?.path)
        var moves = 0
        for _ in 0..<7 {
            await pause(0.2)
            if live.announcement?.index != shown.0 || live.media?.path != shown.1 { moves += 1 }
        }
        check("removedLive.announcement.staysPut", moves == 0 && live.announcement?.presentationID == ann.id)
        check("removedLive.announcement.mediaStaysPut", live.media?.path == shown.1 && live.media != nil)
        live.perform(.clear(.media), source: "test")
        await pause(1.2)
        check("removedLive.announcement.clearMediaStays", live.media == nil)
        live.perform(.clearAll, source: "test")

        // 2. The same deck on the slide layer, its item removed outright (update_playlist and the sidebar have no
        // on-air refusal), then the playlist deleted: the slide stays, nothing advances.
        let slides = deck("Removed live slides", .other)
        let pl2 = Playlist(name: "Removed live service 2", items: [.init(kind: .presentation(song.id)), .init(kind: .presentation(slides.id))])
        store.editShow { $0.playlists.append(pl2) }
        live.perform(.triggerPlaylistItem(playlist: pl2.id, item: 1, slide: 0), source: "test")
        await pause(0.2)
        setItems(pl2.id, [items(pl2.id)[0]])
        let at = live.slide?.index
        var slideMoves = 0
        for _ in 0..<7 { await pause(0.2); if live.slide?.index != at { slideMoves += 1 } }
        check("removedLive.slide.staysPut", slideMoves == 0 && live.slide?.presentationID == slides.id && live.media != nil)

        // 3. A reorder keeps the item: the loop goes on.
        live.perform(.clearAll, source: "test")
        live.perform(.triggerPlaylistItem(playlist: pl.id, item: 1, slide: 0), source: "test")
        await pause(0.2)
        check("removedLive.copyLiveFromItsItem", live.announcement?.presentationID == copy.id)
        var moved = items(pl.id); moved.insert(moved.remove(at: 1), at: 0)
        setItems(pl.id, moved)
        var seen = Set<Int>()
        for _ in 0..<8 { await pause(0.2); if let i = live.announcement?.index { seen.insert(i) } }
        check("removedLive.reorder.keepsLooping", seen.count >= 2 && live.announcement?.itemIndex == 0)
        // 4. The connector's edit_playlist turns down removing the live announcements' item, as it does a live slide's.
        let before = items(pl.id)
        do {
            _ = try AssistantTools.editPlaylist(["playlist": pl.id.uuidString, "remove": "1"])
            check("removedLive.editPlaylist.refusesLiveAnnouncements", false)
        } catch {
            check("removedLive.editPlaylist.refusesLiveAnnouncements", items(pl.id) == before)
        }
        setItems(pl.id, before)
        store.editShow { $0.playlists.removeAll { $0.id == pl.id || $0.id == pl2.id } }
        let atDelete = live.announcement?.index
        var deleteMoves = 0
        for _ in 0..<7 { await pause(0.2); if live.announcement?.index != atDelete { deleteMoves += 1 } }
        check("removedLive.playlistDeleted.stops", deleteMoves == 0 && atDelete != nil)
    }
}
#endif
