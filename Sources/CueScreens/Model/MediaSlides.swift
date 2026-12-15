import Foundation

/// Pictures and videos put into a service go in as a slide of their own, not as a bare
/// media item: a slide can carry lighting cues and other actions, a bare item can't.
@MainActor
extension Store {
    /// The macro a video slide made here fires with it, found by name.
    static let videoLightsMacroName = "Lights: Video"

    /// A picture or video as a one-slide presentation of the Other type: the transparent
    /// lyrics theme, no words, the file behind the slide. A video plays once and holds its
    /// last frame, and fires the "Lights: Video" macro when the library has one; a picture
    /// is shown whole. Nil for anything that isn't a picture or video file.
    func mediaSlide(_ media: MediaRef) -> Presentation? {
        guard media.kind == .image || media.kind == .video, !media.path.isEmpty else { return nil }
        var m = media
        m.id = UUID()
        m.loop = false
        if m.kind == .video {
            // An adjustment from the bin may say loop; this one stops on its last frame.
            if m.adjust?.end != nil { m.adjust?.end = .hold }
        } else {
            m.fitWhole()
        }
        let name = (m.path as NSString).lastPathComponent
        let title = (name as NSString).deletingPathExtension.isEmpty ? name : (name as NSString).deletingPathExtension
        var slide = Slide.text("", label: title)
        slide.media = m
        if m.kind == .video, let macro = show.macros.first(where: {
            $0.name.trimmingCharacters(in: .whitespaces).caseInsensitiveCompare(Self.videoLightsMacroName) == .orderedSame
        }) {
            slide.actions = [.macro(macro.id)]
        }
        var p = Presentation(name: title, kind: .other,
                             groups: [SlideGroup(name: "Media", color: SlideGroup.defaultColor(for: "Media"), slides: [slide])])
        p.themeID = lyricsThemeID
        return p
    }

    /// The transparent lyrics theme: Worship Lyrics by name, else the one the library started with.
    private var lyricsThemeID: UUID? {
        if let t = show.themes.first(where: { $0.name.caseInsensitiveCompare("Worship Lyrics") == .orderedSame }) { return t.id }
        return show.themes.contains(where: { $0.id == Defaults.lyricsThemeID }) ? Defaults.lyricsThemeID : nil
    }

    /// Adds pictures and videos to a playlist at `index` (the end when nil or past it), each as a
    /// one-slide presentation. Files from Finder also land in the media bin (not with `addToBin` false: a YouTube
    /// video stays in its own tab). Returns how many went in.
    @discardableResult
    func insertMediaSlides(_ media: [MediaRef], into playlistID: UUID, at index: Int?, addToBin: Bool = true) -> Int {
        guard show.playlists.contains(where: { $0.id == playlistID }) else { return 0 }
        let made = media.compactMap(mediaSlide)
        guard !made.isEmpty else { return 0 }
        for p in made { update(p) }
        let files = !addToBin ? [] : media.filter { m in (m.kind == .image || m.kind == .video) && !show.media.contains { $0.path == m.path } }
        editShow { s in
            for m in files where !s.media.contains(where: { $0.path == m.path }) { s.media.append(m) }
            guard let i = s.playlists.firstIndex(where: { $0.id == playlistID }) else { return }
            let at = min(max(index ?? s.playlists[i].items.count, 0), s.playlists[i].items.count)
            s.playlists[i].items.insert(contentsOf: made.map { PlaylistItem(kind: .presentation($0.id)) }, at: at)
        }
        Live.shared.log("Added \(made.map(\.name).joined(separator: ", ")) to the service as slides")
        return made.count
    }
}
