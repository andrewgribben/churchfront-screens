import Foundation

/// Ask Claude's live-change check: before one of Claude's tool calls runs (each call of a batch too), whether it
/// would change what is on air now. What is live comes from the app's own state (Live and the show, the same state
/// get_now reports), never from what Claude says. A call that would change it pauses the panel for the operator's
/// Allow or Don't allow (AskClaude.confirmLive); a call that touches nothing on air runs as before.
///
/// Covered: the presentation on the slide layer or the announcements layer (its slides, backgrounds, transitions,
/// slide actions, key, theme), the playlist item that is live (moving it, replacing the playlist's items), the look
/// in use, props and the message on screen (and the message's style), and the live tool's commands (next, clear,
/// trigger, look, macro and the rest). Going live or streaming keeps its own two steps (AssistantTools.run), so the
/// live tool's go-live words are left to it.
@MainActor
enum AskLive {
    /// What is on air now.
    struct OnAir {
        var slide: Live.Cue? = nil
        var announcement: Live.Cue? = nil
        var lookID: UUID? = nil
        /// The look the live slide asks for on the audience screens, when it has its own.
        var slideLookID: UUID? = nil
        var props: Set<UUID> = []
        var messageID: UUID? = nil
        var streaming = false

        /// The app's state now.
        @MainActor static func now() -> OnAir {
            let live = Live.shared
            return OnAir(slide: live.currentSlide != nil ? live.slide : nil,
                         announcement: live.playSlide(live.announcement) != nil ? live.announcement : nil,
                         lookID: Store.shared.show.lookID, slideLookID: live.currentSlide?.slide.audienceLookID,
                         props: live.props, messageID: live.message?.id, streaming: Broadcast.shared.streaming)
        }

        var looks: Set<UUID> { Set([lookID, slideLookID].compactMap { $0 }) }
        /// The playlist item live on the slide layer, else the announcements layer.
        var item: Live.Cue? { [slide, announcement].compactMap { $0 }.first { $0.playlistID != nil && $0.itemIndex != nil } }
    }

    /// The operator's question: what is on air (shown in red, the app's on-air colour), what Claude would change, and
    /// the step's words if the operator says no.
    struct Ask: Equatable {
        var live: String
        var change: String
        var skipped: String
    }

    // MARK: The check

    /// Nil when the call changes nothing on air; otherwise the question to put to the operator.
    static func check(_ name: String, _ input: [String: Any]) -> Ask? { check(name, input, .now()) }

    static func check(_ name: String, _ input: [String: Any], _ air: OnAir) -> Ask? {
        let store = Store.shared
        switch name {
        case "live":
            let cmd = (input["command"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !cmd.isEmpty, !viewOnly(cmd) else { return nil }
            // Going live keeps the gate's own question and second step.
            if !air.streaming, CommandParser.goesLive(cmd) { return nil }
            return Ask(live: summary(air), change: "Let Claude send \u{201C}\(cmd)\u{201D} to the screens now?",
                       skipped: "Skipped \u{201C}\(cmd)\u{201D} on the screens")

        case _ where presentationWords[name] != nil:
            guard let p = try? AssistantTools.presentation(input["presentation"]) else { return nil }
            // A transition with no presentation is the show's, for the next change: not on air.
            if name == "set_transition", input["presentation"] == nil { return nil }
            return onAir(p, air, change: presentationWords[name]!)

        case "design_graphic":
            guard let attach = input["attach_to"] as? [String: Any],
                  let p = try? AssistantTools.presentation(attach["presentation"]) else { return nil }
            return onAir(p, air, change: "put a new background on it")

        case "dress_service":
            let pl: Playlist? = {
                if let v = input["playlist"] as? String, !v.isEmpty { return try? AssistantTools.playlist(v) }
                return store.currentPlaylist
            }()
            guard let pl else { return nil }
            let ids = Set(pl.items.compactMap { i -> UUID? in if case .presentation(let id) = i.kind { return id } else { return nil } })
            for c in [air.slide, air.announcement].compactMap({ $0 }) where ids.contains(c.presentationID) {
                guard let p = store.presentation(c.presentationID) else { continue }
                return onAir(p, air, change: "fill in the missing backgrounds in \(pl.name), which holds it")
            }
            return nil

        case "set_theme":
            guard let th = AssistantTools.theme(input["name"]), let p = themed(th.id, air) else { return nil }
            return Ask(live: liveWords(p, air), change: "Let Claude change the theme \(th.name), which it uses?",
                       skipped: "Didn't change \(th.name): it is on air")

        case "update_playlist":
            guard input["items"] != nil, let pl = try? AssistantTools.playlist(input["playlist"]),
                  let c = air.item, c.playlistID == pl.id else { return nil }
            return Ask(live: itemWords(c), change: "Let Claude replace the items of \(pl.name)?",
                       skipped: "Didn't change \(pl.name): its item is on air")

        case "edit_playlist":
            guard let ref = input["move"] as? String, let c = air.item, let pid = c.playlistID, let i = c.itemIndex else { return nil }
            let pl: Playlist? = input["playlist"].map { try? AssistantTools.playlist($0) } ?? store.playlist(pid)
            guard let pl, pl.id == pid, refers(ref, to: i, in: pl) else { return nil }
            return Ask(live: itemWords(c), change: "Let Claude move it in \(pl.name)?",
                       skipped: "Didn't move the live item in \(pl.name)")

        case "set_look":
            let n = (input["name"] as? String ?? "").trimmingCharacters(in: .whitespaces)
            guard let l = store.show.looks.first(where: { $0.name.caseInsensitiveCompare(n) == .orderedSame }),
                  air.looks.contains(l.id) else { return nil }
            return Ask(live: "\(l.name) is the look in use now.", change: "Let Claude change which layers it shows?",
                       skipped: "Didn't change \(l.name): it is the look in use")

        case "create_message":
            let n = input["name"] as? String ?? "Message"
            guard let id = air.messageID, let m = store.show.messages.first(where: { $0.id == id }), m.name == n else { return nil }
            return Ask(live: "The message \(m.name) is on screen now.", change: "Let Claude change its words?",
                       skipped: "Didn't change \(m.name): it is on screen")

        case "set_object", "delete_object":
            return object(name == "delete_object", input["kind"] as? String ?? "", input["id"] as? String, air)

        default:
            return nil
        }
    }

    /// The friendly tools that change one presentation, and what they change, in the operator's words.
    static let presentationWords: [String: String] = [
        "update_presentation": "change its slides", "edit_slides": "change its slides", "set_group_slides": "change its slides",
        "add_group": "add a section to it", "set_slide_media": "change its backgrounds", "set_section_media": "change its backgrounds",
        "place_media": "change its backgrounds", "adjust_media": "change how its background sits",
        "set_transition": "change its transitions", "slide_actions": "change its slide actions",
        "set_song_key": "change its key on the stage display", "delete_presentation": "move it to the Trash",
    ]

    /// set_object and delete_object by kind. Deleting a live presentation, the look in use, a live playlist or a
    /// message style on screen is refused by the tool itself, so only props and messages ask before a delete.
    private static func object(_ deleting: Bool, _ kind: String, _ ref: String?, _ air: OnAir) -> Ask? {
        guard let ref = ref?.trimmingCharacters(in: .whitespaces), !ref.isEmpty else { return nil }   // a new one
        let store = Store.shared, show = store.show
        let verb = deleting ? "delete it" : "change it"
        func match<T: Identifiable>(_ list: [T], _ name: (T) -> String) -> T? where T.ID == UUID {
            if let u = UUID(uuidString: ref), let t = list.first(where: { $0.id == u }) { return t }
            let hits = list.filter { name($0).caseInsensitiveCompare(ref) == .orderedSame }
            return hits.count == 1 ? hits[0] : nil
        }
        switch kind {
        case "presentation" where !deleting:
            guard let p = try? AssistantTools.presentation(ref) else { return nil }
            return onAir(p, air, change: verb)
        case "playlist" where !deleting:
            guard let pl = match(show.playlists, \.name), let c = air.item, c.playlistID == pl.id else { return nil }
            return Ask(live: itemWords(c), change: "Let Claude change \(pl.name)?", skipped: "Didn't change \(pl.name): its item is on air")
        case "look" where !deleting:
            guard let l = match(show.looks, \.name), air.looks.contains(l.id) else { return nil }
            return Ask(live: "\(l.name) is the look in use now.", change: "Let Claude \(verb)?", skipped: "Didn't change \(l.name): it is the look in use")
        case "theme" where !deleting:
            guard let th = match(show.themes, \.name), let p = themed(th.id, air) else { return nil }
            return Ask(live: liveWords(p, air), change: "Let Claude change the theme \(th.name), which it uses?",
                       skipped: "Didn't change \(th.name): it is on air")
        case "prop":
            guard let pr = match(show.props, \.name), air.props.contains(pr.id) else { return nil }
            return Ask(live: "The prop \(pr.name) is on screen now.", change: "Let Claude \(verb)?",
                       skipped: (deleting ? "Didn't delete " : "Didn't change ") + "\(pr.name): it is on screen")
        case "message":
            guard let m = match(show.messages, \.name), m.id == air.messageID else { return nil }
            return Ask(live: "The message \(m.name) is on screen now.", change: "Let Claude \(verb)?",
                       skipped: (deleting ? "Didn't delete " : "Didn't change ") + "\(m.name): it is on screen")
        case "message_style" where !deleting:
            guard let st = match(show.messageStyles, \.name), let id = air.messageID,
                  let m = show.messages.first(where: { $0.id == id }), m.styleID == st.id else { return nil }
            return Ask(live: "The message \(m.name) is on screen now.", change: "Let Claude change its style, \(st.name)?",
                       skipped: "Didn't change \(st.name): a message on screen uses it")
        default:
            return nil
        }
    }

    // MARK: Words

    /// The live tool's commands that only change the operator's window (a tab, a mode, a panel, Settings, Help),
    /// never the screens.
    static let viewHeads: Set<String> = ["view", "customize", "customise", "key", "show", "edit", "setup", "settings",
                                         "help", "open", "reveal", "previews", "preview"]

    static func viewOnly(_ cmd: String) -> Bool {
        let words = cmd.lowercased().split(whereSeparator: \.isWhitespace).map(String.init)
        guard let head = words.first else { return true }
        if head == "screens" { return words.dropFirst().first.map { ["identify", "reopen"].contains($0) } ?? false }
        // The Stream panel opening or closing; going live and ending the stream are on air.
        if head == "stream" { return words.count == 2 && ["live", "setup", "close", "panel"].contains(words[1]) || words.count == 1 }
        return viewHeads.contains(head)
    }

    private static func onAir(_ p: Presentation, _ air: OnAir, change: String) -> Ask? {
        guard air.slide?.presentationID == p.id || air.announcement?.presentationID == p.id else { return nil }
        return Ask(live: liveWords(p, air), change: "Let Claude \(change)?", skipped: "Didn't change \(p.name): it is on air")
    }

    /// A presentation on air: where, and which slide.
    static func liveWords(_ p: Presentation, _ air: OnAir) -> String {
        let onSlide = air.slide?.presentationID == p.id, onAnn = air.announcement?.presentationID == p.id
        let n = onSlide ? air.slide.map { ", slide \($0.index + 1)" } ?? "" : ""
        switch (onSlide, onAnn) {
        case (true, true): return "\(p.name) is on screen now\(n), and on the announcements layer."
        case (true, false): return "\(p.name) is on screen now\(n)."
        default: return "\(p.name) is running on the announcements layer now."
        }
    }

    /// The live presentation a theme styles, by its own theme or its kind's.
    private static func themed(_ theme: UUID, _ air: OnAir) -> Presentation? {
        let store = Store.shared
        for c in [air.slide, air.announcement].compactMap({ $0 }) {
            guard let p = store.presentation(c.presentationID) else { continue }
            if (p.themeID ?? store.typeTheme(p.kind)?.id) == theme { return p }
        }
        return nil
    }

    private static func itemWords(_ c: Live.Cue) -> String {
        let store = Store.shared
        guard let pid = c.playlistID, let pl = store.playlist(pid), let i = c.itemIndex else { return "" }
        let name: String = {
            guard let it = pl.items[safe: i] else { return "Item \(i + 1)" }
            if case .presentation(let id) = it.kind { return it.label ?? store.presentation(id)?.name ?? "Item \(i + 1)" }
            return it.label ?? "Item \(i + 1)"
        }()
        return "\(name), item \(i + 1) of \(pl.name), is live now."
    }

    /// Whether edit_playlist's item reference (a number, "live" or a name) is item `index`.
    private static func refers(_ ref: String, to index: Int, in pl: Playlist) -> Bool {
        let r = ref.trimmingCharacters(in: .whitespaces)
        if r.lowercased() == "live" { return true }
        if let n = Int(r) { return n - 1 == index }
        guard let it = pl.items[safe: index] else { return false }
        let store = Store.shared
        let name: String
        switch it.kind {
        case .header(let h): name = h
        case .placeholder(let n): name = n
        case .presentation(let id): name = it.label ?? store.presentation(id)?.name ?? ""
        case .media(let m): name = m.name
        }
        return name.caseInsensitiveCompare(r) == .orderedSame
    }

    /// Everything on air, short, for a live command's question.
    static func summary(_ air: OnAir) -> String {
        let store = Store.shared, show = store.show
        var parts: [String] = []
        if let c = air.slide, let p = store.presentation(c.presentationID) { parts.append("\(p.name), slide \(c.index + 1)") }
        if let c = air.announcement, let p = store.presentation(c.presentationID) { parts.append("announcements \(p.name)") }
        if let id = air.messageID, let m = show.messages.first(where: { $0.id == id }) { parts.append("the message \(m.name)") }
        let props = show.props.filter { air.props.contains($0.id) }.map(\.name)
        if !props.isEmpty { parts.append("the prop\(props.count == 1 ? "" : "s") " + props.joined(separator: ", ")) }
        if parts.isEmpty { return "Nothing is on the slide layer now." }
        return "On air now: " + parts.joined(separator: "; ") + "."
    }
}

/// Ask Claude's check, carried with its request's task so it reaches every call of a batch and never the connector's
/// own calls from Claude Desktop or Claude Code.
final class AskLiveGate: @unchecked Sendable {
    /// Nil lets the call run; an outcome is returned to Claude in its place.
    let check: @MainActor (_ name: String, _ input: [String: Any]) async -> AssistantTools.Outcome?
    init(_ check: @escaping @MainActor (_ name: String, _ input: [String: Any]) async -> AssistantTools.Outcome?) { self.check = check }

    @TaskLocal static var current: AskLiveGate?
}
