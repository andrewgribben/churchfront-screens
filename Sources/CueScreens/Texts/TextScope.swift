import Foundation

/// What a texted request may do, enforced in code three times over, none of it by the wording of a prompt:
/// 1. Claude is offered only the tools listed here.
/// 2. Every call it makes is checked here before it runs (a batch call by call): a tool, an action or a file it was
///    not offered is turned down, never run. Nobody is at the Mac, so every question the tools would put to the
///    operator (deleting, a new place to send to, going live) is answered no.
/// 3. After a call runs, the library is compared with how it was (`broken`). If anything outside the allowed parts
///    changed, the whole call is put back and Claude is told it was refused. So a tool that turns out to reach
///    further than its name suggests still can't change settings, macros, looks, screens, cameras, the church
///    instructions or anything on screen.
/// The approved list and the request log are not in the library at all (TextSettings), so no tool can reach them.
@MainActor
enum TextScope {
    /// Reading the library, and preparing presentations, announcements and playlists.
    nonisolated static let allowed: Set<String> = [
        "get_show", "get_now", "get_presentation", "search_library", "get_object",
        "create_presentation", "update_presentation", "edit_slides", "set_group_slides", "add_group",
        "create_playlist", "edit_playlist", "update_playlist",
        "set_slide_media", "set_section_media", "place_media", "adjust_media",
        "bible", "search_lyrics", "service_media", "metube", "batch",
    ]

    /// get_object reads these kinds only: not settings, screens, macros' commands, cameras or the church instructions.
    nonisolated static let readableKinds: Set<String> = ["presentation", "playlist", "theme"]

    /// The tools sent with a texted request. No web tools: a page can't be fetched with library words in its address.
    static func definitions() -> [[String: Any]] {
        AssistantTools.definitions.filter { allowed.contains($0["name"] as? String ?? "") }
    }

    /// A refused call in a few plain words, for the log.
    static func plain(_ name: String, _ input: [String: Any]) -> String {
        switch name {
        case "live": "\u{201C}\(AskClaude.short(input["command"] as? String ?? "a live command"))\u{201D} on the screens"
        case "broadcast": "streaming or recording"
        case "set_object", "set_look", "set_theme", "set_screen", "set_canvas", "set_transition": "a change to settings"
        case "get_object", "get_show": "reading settings"
        case "delete_presentation", "delete_object": "deleting"
        case "create_macro", "slide_actions": "macros and actions"
        case "camera_move", "camera_preset", "get_cameras": "cameras"
        case "metube": "a download that isn't a YouTube video"
        case "batch": "several calls at once, one of them not allowed"
        case "undo": "undo"
        default: allowed.contains(name) ? "a file or part of the library a text can't use" : name.replacingOccurrences(of: "_", with: " ")
        }
    }

    /// Nil when the call may run; otherwise why not, as the tool result Claude gets back.
    static func refusal(_ name: String, _ input: [String: Any]) -> String? {
        guard allowed.contains(name) else {
            return "A texted request can't use \(name). Texts can read the library and prepare presentations, announcements and playlists; anything else needs the operator at the Mac. Tell the sender so."
        }
        switch name {
        case "batch":
            for call in input["calls"] as? [[String: Any]] ?? [] {
                let tool = call["tool"] as? String ?? ""
                if tool == "batch" { return "A batch can't hold a batch." }
                // A download answers later by itself, so it is its own call.
                if tool == "metube" { return "metube can't go in a batch. Call it on its own." }
                if let why = refusal(tool, call["input"] as? [String: Any] ?? [:]) { return why }
            }
            return nil
        case "get_object":
            let kind = (input["kind"] as? String ?? "").lowercased()
            guard readableKinds.contains(kind) else { return "A texted request can read presentations, playlists and themes with get_object, not \(kind.isEmpty ? "that" : kind)." }
        case "get_show":
            if ["screens", "all"].contains((input["section"] as? String ?? "").lowercased()) { return "A texted request can't read the screens' setup. Use section summary, presentations, playlists or media." }
        case "metube":
            let action = input["action"] as? String ?? "download"
            guard ["download", "list", "status"].contains(action) else { return "A texted request can download a YouTube video into a service, and list the videos. It can't play one or remove one." }
            if input["audio_only"] as? Bool == true { return "A texted request can't download music playlists." }
            if action == "download" {
                let url = input["url"] as? String ?? ""
                guard MeTube.videoID(url) != nil || MeTube.playlistID(url) != nil else { return "Only YouTube links are downloaded. Tell the sender this link was left alone." }
            }
        case "bible":
            if AskScope.blockedBibleActions.contains((input["action"] as? String ?? "").lowercased()) { return "A texted request can't import Bibles." }
        default: break
        }
        // Files: only ones already in this library or its media bin.
        return AskScope.refusal(name, input).map { $0.replacingOccurrences(of: "Ask Claude", with: "A texted request") }
    }

    // MARK: After a call

    /// The parts of the show a texted request may change. Everything else in show.json (macros, looks, themes,
    /// screens, control, cameras, timers, messages, props, the church instructions, the stream's schedule and so on)
    /// must come out of a call exactly as it went in.
    nonisolated static let openParts: Set<String> = ["playlists", "media", "youtube"]

    /// A macro a prepared slide may run when the operator shows it: one the church already has for its lights.
    static func lightsMacro(_ m: Macro) -> Bool { m.name.trimmingCharacters(in: .whitespaces).lowercased().hasPrefix("lights:") }

    /// Why a call's result is outside what a text may change, or nil when it is within it. `air` is what was on
    /// screen when the call began.
    static func broken(before: Store.Snapshot, after: Store.Snapshot, air: AskLive.OnAir) -> String? {
        let a = ChangeEntry.parts(before.show), b = ChangeEntry.parts(after.show)
        let touched = Set(a.keys).union(b.keys).filter { a[$0] != b[$0] }.subtracting(openParts)
        if !touched.isEmpty {
            let names = Set(touched.map(ChangeEntry.partName)).sorted().joined(separator: ", ")
            return "it would change \(names), which only the operator at the Mac can change"
        }
        // Nothing deleted, in any part a text may add to.
        let afterIDs = Set(after.presentations.map(\.id))
        if let gone = before.presentations.first(where: { !afterIDs.contains($0.id) }) { return "it would delete \(gone.name), and texts can't delete" }
        if let gone = before.show.playlists.first(where: { pl in !after.show.playlists.contains { $0.id == pl.id } }) { return "it would delete the playlist \(gone.name), and texts can't delete" }
        if before.show.media.contains(where: { m in !after.show.media.contains { $0.path == m.path } }) { return "it would take files out of the media bin, and texts can't delete" }
        if before.show.youtube.contains(where: { v in !after.show.youtube.contains { $0.id == v.id } }) { return "it would take videos out of the YouTube tab, and texts can't delete" }

        // What is on screen stays exactly as it is.
        let was = Dictionary(before.presentations.map { ($0.id, $0) }, uniquingKeysWith: { x, _ in x })
        let onScreen = Set([air.slide?.presentationID, air.announcement?.presentationID].compactMap { $0 })
        for p in after.presentations where onScreen.contains(p.id) {
            if let old = was[p.id], !TextRequestLog.same(old, p) { return "\(p.name) is on screen now, and a text can't change what is on screen" }
        }
        if let c = air.item, let pid = c.playlistID, let i = c.itemIndex,
           let old = before.show.playlists.first(where: { $0.id == pid }), let item = old.items[safe: i] {
            let now = after.show.playlists.first { $0.id == pid }
            if now?.items.contains(item) != true { return "item \(i + 1) of \(old.name) is on screen now, and a text can't change what is on screen" }
        }

        // New or changed slides: only the church's own lights macros and a clear of the media layer as what a slide
        // does when shown, and only picture, video and sound files from this library behind or on it.
        let macros = Dictionary(after.show.macros.map { ($0.id, $0) }, uniquingKeysWith: { x, _ in x })
        let root = Store.shared.root.standardizedFileURL.path
        let bin = Set(after.show.media.map(\.path)).union(after.show.youtube.map(\.media.path))
        for p in after.presentations {
            let old = was[p.id]
            if let old, old.groups == p.groups { continue }
            let none: (actions: Set<Action>, media: Set<MediaKey>, looks: Set<UUID>) = ([], [], [])
            let had = old.map { contents($0) } ?? none
            let has = contents(p)
            for action in has.actions.subtracting(had.actions) {
                switch action {
                case .macro(let id):
                    guard let m = macros[id], lightsMacro(m) else { return "a slide in \(p.name) would run a macro that isn't one of the church's Lights macros" }
                case .clear(.media): break
                default: return "a slide in \(p.name) would \(action.title.lowercased()) when shown, which a text can't set up"
                }
            }
            for m in has.media.subtracting(had.media) {
                guard fileKinds.contains(m.kind) else { return "a slide in \(p.name) would show a live source or a web page, which a text can't set up" }
                if m.kind != .color, !AskScope.inside(m.path, root: root, bin: bin) { return "a slide in \(p.name) would use a file from outside this library" }
            }
            if has.looks.subtracting(had.looks).isEmpty == false { return "a slide in \(p.name) would change the look when shown, which a text can't set up" }
        }
        for pl in after.show.playlists {
            let old = before.show.playlists.first { $0.id == pl.id }
            for it in pl.items where old?.items.contains(it) != true {
                if case .media(let m) = it.kind, !fileKinds.contains(m.kind) { return "an item in \(pl.name) would show a live source or a web page" }
            }
        }
        return nil
    }

    /// Everything in a presentation that does something when shown: slide actions, the media behind and on its
    /// slides, and a look a slide would switch to.
    static func contents(_ p: Presentation) -> (actions: Set<Action>, media: Set<MediaKey>, looks: Set<UUID>) {
        var actions = Set<Action>(), media = Set<MediaKey>(), looks = Set<UUID>()
        for s in p.groups.flatMap(\.slides) {
            actions.formUnion(s.actions)
            if let id = s.audienceLookID { looks.insert(id) }
            for m in [s.media, s.audio].compactMap({ $0 }) { media.insert(MediaKey(kind: m.kind, path: m.path)) }
        }
        // Media placed on a slide sits in its elements, in shapes the model may grow: found by their stored form.
        if let d = try? JSONEncoder().encode(p.groups.flatMap(\.slides).map(\.elements)), let o = try? JSONSerialization.jsonObject(with: d) {
            func walk(_ v: Any) {
                if let d = v as? [String: Any] {
                    if let path = d["path"] as? String, let k = d["kind"] as? String, let kind = MediaKind(rawValue: k) { media.insert(MediaKey(kind: kind, path: path)) }
                    for x in d.values { walk(x) }
                } else if let a = v as? [Any] { a.forEach(walk) }
            }
            walk(o)
        }
        return (actions, media, looks)
    }

    struct MediaKey: Hashable { var kind: MediaKind; var path: String }

    /// Media a prepared slide may hold: files and plain colours, never a camera, an NDI source, a window or a web page.
    nonisolated static let fileKinds: Set<MediaKind> = [.image, .video, .audio, .color]

    // MARK: When texts wait

    /// A service is under way: the stream or a recording is running, or a slide or the announcements are on the
    /// screens. Texted requests wait until none of these is true.
    static var serviceLive: Bool {
        let b = Broadcast.shared
        if b.streaming || b.recording { return true }
        let air = AskLive.OnAir.now()
        return air.slide != nil || air.announcement != nil
    }
}
