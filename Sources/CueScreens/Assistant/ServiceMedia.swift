import Foundation
import AVFoundation

/// Pictures and videos put into a service at one place, in order, each as slides of its own. A picture is one slide,
/// shown whole. A video is one presentation that can carry the slides a church runs around a video: a blank lead-in
/// slide that runs a macro (lights down) and moves on by itself, the video slide, and a blank closing slide that
/// clears the media layer and runs macros (the look for what comes next). One call does what otherwise took a
/// download, a move and several slide edits.
@MainActor
enum ServiceMedia {
    typealias Outcome = AssistantTools.Outcome
    typealias ToolError = AssistantTools.ToolError

    struct Shape: Equatable {
        struct LeadIn: Equatable { var seconds: Double; var macro: UUID?; var label: String }
        struct Closing: Equatable { var macros: [UUID]; var label: String }
        var leadIn: LeadIn?
        var closing: Closing?
        /// Every macro the slides would run.
        var macros: [UUID] { (leadIn?.macro.map { [$0] } ?? []) + (closing?.macros ?? []) }
    }

    /// Where in a playlist: after an item (followed by its id, so it still means the same place later), at the top,
    /// or at the end.
    enum Place: Equatable {
        case after(UUID), top, end

        func index(in pl: Playlist) -> Int? {
            switch self {
            case .top: return 0
            case .end: return pl.items.count
            case .after(let id): return pl.items.firstIndex { $0.id == id }.map { $0 + 1 }
            }
        }
    }

    nonisolated(unsafe) static let shapeProps: [String: Any] = [
        "after": ["type": "string", "description": "Put it after this item of the playlist (its number, name, or \"live\"), as edit_playlist takes it"],
        "before": ["type": "string", "description": "Put it before this item"],
        "lead_in": ["type": "object", "description": "For a video: a blank slide before it that runs macro and moves on after seconds (lights down)",
                    "properties": ["seconds": ["type": "number"], "macro": ["type": "string", "description": "A macro's exact name"], "label": ["type": "string"]]],
        "closing": ["type": "object", "description": "For a video: a blank slide after it that clears the media layer and runs macros (the look for what comes next). The video slide then moves on to it at the video's length",
                    "properties": ["macros": ["type": "array", "items": ["type": "string"], "description": "Macros' exact names"], "label": ["type": "string"]]],
    ]

    nonisolated(unsafe) static let definitions: [[String: Any]] = [[
        "name": "service_media", "eager_input_streaming": true,
        "description": """
            Puts pictures and videos into a service as slides, in order, at one place, in one call. media lists files \
            in this library's Media folder or media bin (path or name), or videos in the YouTube tab (number, title, \
            YouTube id or link). A picture goes in as one slide shown whole (fit, never cropped). A video goes in as \
            one presentation: with lead_in, a blank slide first that runs a macro and moves on after its seconds; the \
            video slide (plays once, loop off); with closing, a blank slide last that clears the media layer and runs \
            its macros, and the video slide moves on to it at the video's length. Without lead_in the video slide \
            runs Lights: Video when the library has that macro. after or before gives the place (default the end of \
            playlist, default the current service).
            """,
        "input_schema": ["type": "object", "properties": [
            "playlist": ["type": "string", "description": "Name or id; default the current service"],
            "media": ["type": "array", "items": ["type": "string"]],
        ].merging(shapeProps) { a, _ in a }, "required": ["media"]],
    ]]

    static func handles(_ name: String) -> Bool { name == "service_media" }

    static func run(_ input: [String: Any]) async throws -> Outcome {
        let store = Store.shared
        guard let pl = try (input["playlist"] as? String).map({ try AssistantTools.playlist($0) }) ?? store.currentPlaylist else {
            throw ToolError(message: "There is no current service. Give playlist.")
        }
        let at = try place(in: pl, after: input["after"] as? String, before: input["before"] as? String)
        let shape = try shape(input)
        let names = (input["media"] as? [String] ?? []).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        guard !names.isEmpty else { throw ToolError(message: "Give media: the files or YouTube videos to add.") }
        var media: [(ref: MediaRef, title: String?)] = []
        for n in names { media.append(try find(n)) }
        let made = await insert(media, into: pl.id, at: at, shape: shape)
        guard !made.isEmpty else { throw ToolError(message: "None of those is a picture or video.") }
        let whereText = whereWords(at, in: pl)
        return Outcome(text: AssistantTools.json(["added": made.map(\.name), "playlist": pl.name, "where": whereText]),
                       summary: "Added \(made.map(\.name).joined(separator: ", ")) to \(pl.name) \(whereText)")
    }

    /// A file in the library or the media bin, or a video in the YouTube tab.
    static func find(_ name: String) throws -> (ref: MediaRef, title: String?) {
        let store = Store.shared
        if let m = store.show.media.first(where: { $0.path == name || $0.name == name }), m.kind == .image || m.kind == .video { return (m, nil) }
        let path = (name as NSString).expandingTildeInPath
        if path.hasPrefix("/"), FileManager.default.fileExists(atPath: path), let m = MediaRef.from(url: URL(fileURLWithPath: path)), m.kind == .image || m.kind == .video {
            if let v = store.show.youtube.first(where: { $0.media.path == path }) { return (v.media, v.title) }
            // A picture that came by text is saved as "<time> <n> <name>" so files never collide: the slide takes the name.
            let stem = ((path as NSString).lastPathComponent as NSString).deletingPathExtension
            if path.hasPrefix(store.mediaDir.appendingPathComponent("Texts").path), let r = stem.range(of: #"^\d{6} \d+ "#, options: .regularExpression) {
                return (m, String(stem[r.upperBound...]))
            }
            return (m, nil)
        }
        if let v = try? MeTubeTools.video(name) {
            guard v.fileExists else { throw ToolError(message: "\(v.title)'s file is missing. Download it again.") }
            return (v.media, v.title)
        }
        throw ToolError(message: "\(name) isn't a picture or video in this library, its media bin or the YouTube tab.")
    }

    static func shape(_ input: [String: Any]) throws -> Shape {
        let macros = Store.shared.show.macros
        func macro(_ name: String) throws -> UUID {
            let n = name.trimmingCharacters(in: .whitespaces)
            if let m = macros.first(where: { $0.name.trimmingCharacters(in: .whitespaces).caseInsensitiveCompare(n) == .orderedSame }) { return m.id }
            throw ToolError(message: "There is no macro called \(n). Use a macro's exact name (get_show lists them).")
        }
        var s = Shape()
        if let l = input["lead_in"] as? [String: Any] {
            let name = (l["macro"] as? String ?? "").trimmingCharacters(in: .whitespaces)
            let secs = (l["seconds"] as? Double) ?? (l["seconds"] as? Int).map(Double.init) ?? 4
            s.leadIn = .init(seconds: min(max(secs, 0.5), 120), macro: name.isEmpty ? nil : try macro(name),
                             label: (l["label"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? "Lights down")
        }
        if let c = input["closing"] as? [String: Any] {
            s.closing = .init(macros: try (c["macros"] as? [String] ?? []).map(macro),
                              label: (c["label"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? "Blank")
        }
        return s
    }

    /// The place `after` or `before` names in a playlist, as edit_playlist reads an item: its number, its name, or
    /// "live". Neither is the end.
    static func place(in pl: Playlist, after: String?, before: String?) throws -> Place {
        let store = Store.shared, live = Live.shared
        func find(_ ref: String) throws -> Int {
            let r = ref.trimmingCharacters(in: .whitespaces)
            if r.lowercased() == "live" {
                if let c = live.slide ?? live.announcement, c.playlistID == pl.id, let i = c.itemIndex, pl.items.indices.contains(i) { return i }
                throw ToolError(message: "Nothing from \(pl.name) is on screen now.")
            }
            if let n = Int(r) {
                guard pl.items.indices.contains(n - 1) else { throw ToolError(message: "\(pl.name) has \(pl.items.count) items.") }
                return n - 1
            }
            let hits = pl.items.indices.filter { name(pl.items[$0], store).caseInsensitiveCompare(r) == .orderedSame }
            if hits.count == 1 { return hits[0] }
            if hits.count > 1 { throw ToolError(message: "\(r) is in \(pl.name) \(hits.count) times (items \(hits.map { String($0 + 1) }.joined(separator: ", "))). Say which by number.") }
            throw ToolError(message: "No item called \(r) in \(pl.name).")
        }
        if let a = after, !a.trimmingCharacters(in: .whitespaces).isEmpty { return .after(pl.items[try find(a)].id) }
        if let b = before, !b.trimmingCharacters(in: .whitespaces).isEmpty {
            let i = try find(b)
            return i == 0 ? .top : .after(pl.items[i - 1].id)
        }
        return .end
    }

    static func name(_ it: PlaylistItem, _ store: Store) -> String {
        switch it.kind {
        case .header(let h): return h
        case .placeholder(let n): return n
        case .presentation(let id): return it.label ?? store.presentation(id)?.name ?? ""
        case .media(let m): return m.name
        }
    }

    /// Where a place is, in words for a person: "after Announcements", "at the top", "at the end".
    static func whereWords(_ place: Place, in pl: Playlist) -> String {
        switch place {
        case .top: return "at the top"
        case .end: return "at the end"
        case .after(let id):
            guard let it = pl.items.first(where: { $0.id == id }) else { return "at the end" }
            let n = name(it, Store.shared)
            return n.isEmpty ? "at the end" : "after \(n)"
        }
    }

    /// A video's length in seconds, or nil when the file can't be read as a video.
    static func length(of url: URL) async -> Double? {
        let asset = AVURLAsset(url: url)
        guard let d = try? await asset.load(.duration) else { return nil }
        let s = CMTimeGetSeconds(d)
        return s.isFinite && s > 0 ? s : nil
    }

    /// A video as one presentation in the given shape. With neither a lead-in nor a closing slide it is the plain
    /// video slide a drop into the service makes.
    static func videoItem(_ media: MediaRef, title: String?, shape: Shape, length: Double?) -> Presentation? {
        let store = Store.shared
        guard media.kind == .video, var p = store.mediaSlide(media) else { return nil }
        if let title, !title.trimmingCharacters(in: .whitespaces).isEmpty { p.name = title }
        guard shape.leadIn != nil || shape.closing != nil, var video = p.groups.first?.slides.first else { return p }
        video.label = p.name
        var slides: [Slide] = []
        if let l = shape.leadIn {
            var s = Slide.text("", label: l.label)
            s.autoAdvance = l.seconds
            if let m = l.macro {
                s.actions = [.macro(m)]
                video.actions = []          // the lights go down on the lead-in, not again as the video starts
            }
            slides.append(s)
        }
        if let c = shape.closing {
            if let length { video.autoAdvance = length.rounded(.up) }
            slides.append(video)
            var s = Slide.text("", label: c.label)
            s.actions = [.clear(.media)] + c.macros.map { .macro($0) }
            slides.append(s)
        } else {
            slides.append(video)
        }
        p.groups[0].slides = slides
        return p
    }

    /// Puts the media into the playlist at the place, in order. Returns the presentations made (none for anything
    /// that isn't a picture or video). Pictures from the Media folder also land in the media bin.
    @discardableResult
    static func insert(_ media: [(ref: MediaRef, title: String?)], into playlistID: UUID, at place: Place, shape: Shape) async -> [Presentation] {
        let store = Store.shared
        var made: [Presentation] = [], files: [MediaRef] = []
        for m in media {
            if m.ref.kind == .video {
                let length = await length(of: m.ref.url)
                if let p = videoItem(m.ref, title: m.title, shape: shape, length: length) { made.append(p) }
            } else if var p = store.mediaSlide(m.ref) {
                if let t = m.title, !t.isEmpty { p.name = t }
                made.append(p)
                if !store.show.media.contains(where: { $0.path == m.ref.path }) { files.append(m.ref) }
            }
        }
        guard !made.isEmpty, let pl = store.playlist(playlistID) else { return [] }
        for p in made { store.update(p) }
        let at = min(place.index(in: pl) ?? pl.items.count, pl.items.count)
        store.editShow { s in
            for f in files where !s.media.contains(where: { $0.path == f.path }) { var f = f; f.fitWhole(); s.media.append(f) }
            guard let i = s.playlists.firstIndex(where: { $0.id == playlistID }) else { return }
            s.playlists[i].items.insert(contentsOf: made.map { PlaylistItem(kind: .presentation($0.id)) }, at: min(at, s.playlists[i].items.count))
        }
        Live.shared.log("Added \(made.map(\.name).joined(separator: ", ")) to \(pl.name) as slides")
        return made
    }
}
