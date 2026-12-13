// Development self-tests: compiled into debug builds only, never into a release.
#if DEBUG
import AppKit
import CoreTransferable
import Foundation

/// Media dragged into the service (from the media bin or Finder) and the drag data behind it,
/// part of the bugfix suite.
extension BugfixSelfTest {
    @MainActor static func mediaSlides(_ check: (String, Bool) -> Void) async {
        let store = Store.shared
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("media-slides-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let video = dir.appendingPathComponent("Walk In.mov"), picture = dir.appendingPathComponent("Welcome Card.png")
        for u in [video, picture] { try? Data([0]).write(to: u) }

        // The crash: a media bin tile's drag offers a file URL, and a URL drop target asking for it
        // trapped in CoreTransferable. It now gets the file; a command with no file is turned down.
        let tile = SlideCommand(title: "Walk In.mov", media: MediaRef(path: video.path, kind: .video))
        let url = await load(URL.self, from: tile)
        check("mediaSlide.drag.exportsFileURL", url?.path == video.path)
        let action = SlideCommand(title: "Clear all", actions: [.clearAll])
        check("mediaSlide.drag.actionHasNoURL", await load(URL.self, from: action) == nil)
        check("mediaSlide.drag.actionHasNoText", await load(String.self, from: action) == nil)

        // What the service list reads from each kind of drag.
        if case .command(let c)? = await load(PlaylistDrop.self, from: tile) { check("mediaSlide.drop.fromBin", c.media?.path == video.path) }
        else { check("mediaSlide.drop.fromBin", false) }
        let finder = NSItemProvider(contentsOf: picture)
        if let finder, case .command(let c)? = await load(PlaylistDrop.self, provider: finder) {
            check("mediaSlide.drop.fromFinder", c.media?.path == picture.path && c.media?.kind == .image)
        } else { check("mediaSlide.drop.fromFinder", false) }
        let song = Presentation(name: "Media Slides Song", kind: .song, groups: [SlideGroup(name: "V", color: .white, slides: [.text("la")])])
        store.update(song)
        if case .presentation(let id)? = await load(PlaylistDrop.self, from: song.id.uuidString) { check("mediaSlide.drop.fromLibrary", id == song.id) }
        else { check("mediaSlide.drop.fromLibrary", false) }

        // A video and a picture dropped between two songs go in there, as one-slide presentations.
        let other = Presentation(name: "Media Slides Close", kind: .song, groups: [SlideGroup(name: "V", color: .white, slides: [.text("amen")])])
        store.update(other)
        let pl = Playlist(name: "Media Slides", items: [PlaylistItem(kind: .presentation(song.id)), PlaylistItem(kind: .presentation(other.id))])
        let lights = Macro(name: "Lights: Video")
        store.editShow { $0.playlists.append(pl); $0.macros.append(lights); $0.media.removeAll { $0.path == video.path || $0.path == picture.path } }
        var binVideo = MediaRef(path: video.path, kind: .video)
        binVideo.adjust = MediaAdjust(); binVideo.adjust?.end = .loop
        let ok = store.drop([.command(SlideCommand(title: "Walk In.mov", media: binVideo)),
                             .command(SlideCommand(file: picture)!),
                             .command(action)], into: pl.id, at: 1)
        let items = store.playlist(pl.id)?.items ?? []
        check("mediaSlide.insert.atDropPlace", ok && items.count == 4 && items.first?.kind == .presentation(song.id) && items.last?.kind == .presentation(other.id))
        check("mediaSlide.insert.noBareMedia", !items.contains { if case .media = $0.kind { return true }; return false })
        func made(_ i: Int) -> Presentation? {
            guard items.indices.contains(i), case .presentation(let id) = items[i].kind else { return nil }
            return store.presentation(id)
        }
        let v = made(1), p = made(2)
        let vs = v?.groups.flatMap(\.slides) ?? [], ps = p?.groups.flatMap(\.slides) ?? []
        check("mediaSlide.video.presentation", v?.name == "Walk In" && v?.kind == .other && vs.count == 1)
        check("mediaSlide.video.transparentTheme", v?.themeID == Defaults.lyricsThemeID && store.theme(for: v!).background.a == 0)
        check("mediaSlide.video.emptyText", vs.first?.plainText.isEmpty == true)
        check("mediaSlide.video.media", vs.first?.media?.path == video.path && vs.first?.media?.kind == .video)
        check("mediaSlide.video.stopsOnLastFrame", vs.first?.media?.loop == false && vs.first?.media?.endBehavior == .hold)
        check("mediaSlide.video.lights", vs.first?.actions == [.macro(lights.id)])
        check("mediaSlide.image.presentation", p?.name == "Welcome Card" && p?.kind == .other && p?.themeID == Defaults.lyricsThemeID && ps.count == 1)
        check("mediaSlide.image.fit", ps.first?.media?.path == picture.path && ps.first?.media?.adjust?.scaling == .fit)
        check("mediaSlide.image.noLights", ps.first?.actions.isEmpty == true)
        check("mediaSlide.binGetsFiles", store.show.media.contains { $0.path == video.path } && store.show.media.contains { $0.path == picture.path })

        // A library presentation dropped on a row goes there too; nothing at all is a no.
        check("mediaSlide.insert.presentation", store.drop([.presentation(other.id)], into: pl.id, at: 0) && store.playlist(pl.id)?.items.first?.kind == .presentation(other.id))
        check("mediaSlide.insert.actionOnly", !store.drop([.command(action)], into: pl.id, at: nil))

        // No "Lights: Video" macro: the video slide has no actions.
        store.editShow { $0.macros.removeAll { $0.id == lights.id } }
        check("mediaSlide.video.noMacro", store.mediaSlide(MediaRef(path: video.path, kind: .video))?.groups.first?.slides.first?.actions.isEmpty == true)
        check("mediaSlide.audio.refused", store.mediaSlide(MediaRef(path: dir.appendingPathComponent("a.mp3").path, kind: .audio)) == nil)

        // The connector's playlist tools follow the same rule: create_playlist, update_playlist and edit_playlist
        // put a picture or video in as a one-slide presentation, never a bare media item.
        func kinds(_ id: UUID) -> [PlaylistItemKind] { store.playlist(id)?.items.map(\.kind) ?? [] }
        func isMediaSlide(_ k: PlaylistItemKind?, _ path: String, video: Bool) -> Bool {
            guard case .presentation(let id)? = k, let p = store.presentation(id), p.kind == .other else { return false }
            let ss = p.groups.flatMap(\.slides)
            guard ss.count == 1, let m = ss[0].media, m.path == path else { return false }
            return video ? (m.endBehavior == .hold && ss[0].actions == [.macro(lights.id)]) : m.adjust?.scaling == .fit
        }
        store.editShow { $0.macros.append(lights) }
        _ = await AssistantTools.run("create_playlist", ["name": "Media Slides Tools", "items": [["presentation": song.name], ["media": video.path]]], confirm: { _ in true })
        let tpl = store.show.playlists.first { $0.name == "Media Slides Tools" }
        let tid = tpl?.id ?? UUID()
        check("mediaSlide.tool.create", kinds(tid).count == 2 && isMediaSlide(kinds(tid).last, video.path, video: true))
        let firstVideo = kinds(tid).last
        _ = await AssistantTools.run("update_playlist", ["playlist": "Media Slides Tools", "items": [["media": video.path], ["presentation": song.name], ["media": picture.path]]], confirm: { _ in true })
        let after = kinds(tid)
        check("mediaSlide.tool.update", after.count == 3 && after.first == firstVideo && isMediaSlide(after.last, picture.path, video: false))
        _ = await AssistantTools.run("edit_playlist", ["playlist": "Media Slides Tools", "insert": ["media": picture.path], "before": "1"], confirm: { _ in true })
        let edited = kinds(tid)
        check("mediaSlide.tool.edit", edited.count == 4 && isMediaSlide(edited.first, picture.path, video: false))
        check("mediaSlide.tool.noBareMedia", !edited.contains { if case .media = $0 { return true }; return false })
        let bad = await AssistantTools.run("edit_playlist", ["playlist": "Media Slides Tools", "insert": ["media": video.path], "after": "No Such Item"], confirm: { _ in true })
        check("mediaSlide.tool.badPlaceMakesNothing", bad.isError && kinds(tid).count == 4 && !store.presentations.contains { $0.name == "Walk In" && !edited.contains(.presentation($0.id)) && $0.id != v?.id })
        for k in edited { if case .presentation(let id) = k, id != song.id { store.delete(id) } }
        store.editShow { $0.playlists.removeAll { $0.id == tid }; $0.macros.removeAll { $0.id == lights.id } }

        for x in items.compactMap({ i -> UUID? in if case .presentation(let id) = i.kind, id != song.id, id != other.id { return id }; return nil }) { store.delete(x) }
        store.delete(song.id); store.delete(other.id)
        store.editShow { $0.playlists.removeAll { $0.id == pl.id } }
    }

    /// Loads a type from what a drag of `item` would carry, as a drop target does.
    @MainActor private static func load<T: Transferable, S: Transferable>(_ type: T.Type, from item: S) async -> T? {
        let provider = NSItemProvider()
        provider.register(item)
        return await load(type, provider: provider)
    }

    @MainActor private static func load<T: Transferable>(_ type: T.Type, provider: NSItemProvider) async -> T? {
        await withCheckedContinuation { (k: CheckedContinuation<T?, Never>) in
            _ = provider.loadTransferable(type: type) { r in
                if case .success(let v) = r { k.resume(returning: v) } else { k.resume(returning: nil) }
            }
        }
    }
}
#endif
