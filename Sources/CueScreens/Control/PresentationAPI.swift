import Foundation

// MARK: - Presentation API compatibility
//
// Playback and show apps can drive a presentation app over the network API that ProPresenter publishes
// (renewedvision.com/propresenter/api, the OpenAPI document at openapi.propresenter.com). Churchfront Screens
// answers a set of those requests on its own port, so such an app can drive it with nothing changed on its
// side: next and previous, triggering a slide or a group of a presentation (the active one, the focused one, or
// one by its id), focusing a presentation or playlist, macros, looks, props, messages, timers, the stage message,
// clearing a layer, the live slide's text, and the status stream (POST /v1/status/updates) that controllers such
// as Bitfocus Companion keep open for live feedback. The request and answer shapes come only from that public
// documentation; no ProPresenter code is used. Ids are this app's own presentation, macro and look ids; names
// work where an id is expected.
//
// ProPresenter is a registered trademark of Renewed Vision, LLC. Churchfront Screens is not affiliated with,
// endorsed by or sponsored by Renewed Vision.
//
// Safety: the published API has no password, so this is off in a new library and has its own port (50001 by
// default) that answers nothing else. Other computers reach it only with "Accept control from other computers"
// on and their address allowed (NetAccess, checked by NetServer before a byte is read), and a web page in a
// browser can't drive it (RemoteAPI.browserRefusal).
//
// Capture (GET /v1/capture/start and /stop, and /v1/capture/status) is this app's recording to disk: start and
// stop record the program as the Stream panel's Record does, at the quality and in the folder set in Settings. It never
// starts or ends the live stream, which a password-less API shouldn't reach.
//
// Not answered (404), because this app has nothing that matches or it isn't built yet: timelines, capture
// settings and encodings, media and audio playlists by id, announcement-layer triggers, library listing by id beyond the one library,
// timer edits (PUT /v1/timer/{id}, increment), skip and seek on a transport layer, video input triggers,
// global groups, and "find my mouse". GETs that controllers read at connect answer with an empty value instead,
// so the controller doesn't flag a warning.
@MainActor
enum PresentationAPI {
    /// The compatibility port's whole answer: these paths only, never the remote's /api.
    static func serve(_ req: HTTPRequest) -> HTTPResponse {
        let path = normal(req.path)
        if let refusal = RemoteAPI.browserRefusal(req) { return refusal }
        guard handles(path) else { return .error(404, "not found") }
        return respond(req, path: path)
    }

    static func handles(_ path: String) -> Bool { path.hasPrefix("/v1/") || path == "/version" || path == "/v1" }

    /// True for the request that opens a status stream instead of getting one answer.
    nonisolated static func isStatusStream(_ req: HTTPRequest) -> Bool {
        req.method == "POST" && normal(req.path) == "/v1/status/updates"
    }

    /// The endpoints a status stream asks for: a JSON array of strings ("status/slide", "timers"), each as it
    /// would follow /v1/. A leading "/v1/" or "/" is accepted and kept, since the stream names an update by the
    /// string it was asked for. Nil for anything else.
    nonisolated static func streamEndpoints(_ body: Data) -> [String]? {
        guard let list = (try? JSONSerialization.jsonObject(with: body)) as? [Any], list.count <= 128 else { return nil }
        var out: [String] = []
        for v in list {
            guard let s = v as? String, !s.isEmpty, s.count <= 256 else { return nil }
            if !out.contains(s) { out.append(s) }
        }
        return out
    }

    nonisolated static func normal(_ p: String) -> String {
        var path = p
        while path.count > 1 && path.hasSuffix("/") { path.removeLast() }
        return path
    }

    static func respond(_ req: HTTPRequest, path: String) -> HTTPResponse {
        let parts = path.split(separator: "/").map(String.init)      // ["v1", "presentation", "active", ...]
        let store = Store.shared, live = Live.shared
        // Each request that does something is noted, so the operator window's remote indicator and Settings,
        // Control, Network show Companion's last press as they do a text command's.
        func run(_ a: Action) -> HTTPResponse {
            ControlServices.shared.note("\(req.method) \(path)", source: "Presentation API", ok: true)
            live.perform(a, source: "Presentation API"); return ok()
        }
        func ok() -> HTTPResponse { HTTPResponse(status: 204, contentType: "text/plain", body: Data()) }
        let isRead = req.method == "GET" || req.method == "HEAD"

        if path == "/version" {
            return .json(["name": AppIdentity.name, "platform": "mac", "os_version": ProcessInfo.processInfo.operatingSystemVersionString,
                          "host_description": AppIdentity.name, "api_version": "v1"])
        }
        guard parts.first == "v1", parts.count >= 2 else { return .error(404, "not found") }
        let rest = Array(parts.dropFirst())

        // Every state a status stream can carry answers a GET with the same JSON.
        if isRead, let v = statusValue(rest.joined(separator: "/")) { return .json(v) }

        switch rest[0] {
        case "capture":
            // GET /v1/capture/start | stop: the recording.
            switch rest.dropFirst().first {
            case "start" where rest.count == 2: return run(.record(true))
            case "stop" where rest.count == 2: return run(.record(false))
            default: return .error(404, "not found")
            }

        case "trigger":
            switch rest.dropFirst().first {
            case "next": return run(.next)
            case "previous": return run(.previous)
            default: return .error(404, "not found")
            }

        case "presentation":
            guard rest.count >= 2 else { return .error(404, "not found") }
            // /v1/presentation/active | current | focused | <id> [/...]
            let which = rest[1]
            if which == "next" || which == "previous" { return .error(404, "not supported") }   // focus next/previous
            let p: Presentation? = which == "active" || which == "current" ? activePresentation()
                : which == "focused" ? focusedPresentation() : presentation(named: which)
            let tail = Array(rest.dropFirst(2))
            guard let p else { return .error(404, "no such presentation") }
            if tail.isEmpty { return .json(["presentation": json(p)]) }
            let isLive = live.slide?.presentationID == p.id
            switch tail[0] {
            case "focus":
                live.focusPresentationID = p.id
                focusedSinceLive = isLive ? nil : p.id
                return ok()
            case "trigger":
                focusedSinceLive = nil
                return run(.triggerSlide(presentation: p.id, index: 0))
            case "next" where tail.count >= 2 && tail[1] == "trigger":
                focusedSinceLive = nil
                return run(isLive ? .next : .triggerSlide(presentation: p.id, index: 0))
            case "previous" where tail.count >= 2 && tail[1] == "trigger":
                guard isLive else { return ok() }
                return run(.previous)
            case "group":
                // /group/<name>/trigger: the group's first slide in the presentation's order.
                guard tail.count >= 2 else { return .error(404, "not found") }
                let name = tail[1]
                let order = p.ordered()
                let hit = order.first { $0.group.name.caseInsensitiveCompare(name) == .orderedSame || $0.group.id.uuidString == name }
                    ?? order.first { $0.group.name.lowercased().hasPrefix(name.lowercased()) }
                guard let hit else { return .error(404, "no such group") }
                focusedSinceLive = nil
                // Director following a song through Churchfront Sync: Sync already has this section, and its
                // slides spread across it, so a second trigger from Director would pull the slide back.
                // And for a song with no slides here, "active" is still the last song: its group would be the
                // wrong words. While the feed is live the feed decides, whichever presentation was named.
                if DirectorFeed.shared.drives(p.id) || DirectorFeed.shared.following { return ok() }
                return run(.triggerSlide(presentation: p.id, index: hit.index))
            case "timeline":
                return .error(404, "not supported")
            default:
                // /<index>/trigger, 0 based as the published API counts.
                guard let i = Int(tail[0]), i >= 0, i < p.ordered().count else { return .error(404, "no such slide") }
                focusedSinceLive = nil
                return run(.triggerSlide(presentation: p.id, index: i))
            }

        case "library":
            // /v1/library/<library>/<presentation>/<cue>/trigger: this app has one library, so the first id is ignored.
            guard rest.count >= 5, rest[4] == "trigger", let p = presentation(named: rest[2]),
                  let i = Int(rest[3]), i >= 0, i < p.ordered().count else { return .error(404, "no such slide") }
            focusedSinceLive = nil
            return run(.triggerSlide(presentation: p.id, index: i))

        case "playlist":
            return playlistRequest(Array(rest.dropFirst()), run: run, ok: ok)

        case "clear":
            guard rest.count >= 3 else { return .error(404, "not found") }
            if rest[1] == "layer" {
                switch rest[2].lowercased() {
                case "slide", "presentation": return run(.clear(.slide))
                case "media": return run(.clear(.media))
                case "video_input": return run(.clear(.videoInput))
                case "audio": return run(.stopAudio)
                case "props": return run(.clear(.props))
                case "messages": return run(.clear(.messages))
                case "announcements": return run(.clear(.announcements))
                default: return .error(404, "no such layer")
                }
            }
            // A clear group: this app clears everything (its clears are by layer).
            return run(.clearAll)

        case "macro":
            guard rest.count >= 2, let m = find(store.show.macros, rest[1], name: \.name, id: \.id) else { return .error(404, "no such macro") }
            return run(.macro(m.id))

        case "look":
            guard rest.count >= 2, let l = find(store.show.looks, rest[1], name: \.name, id: \.id) else { return .error(404, "no such look") }
            return run(.setLook(l.id))
        case "looks":
            if rest.count >= 2, rest[1] == "current", req.method == "PUT" || req.method == "POST",
               let o = (try? JSONSerialization.jsonObject(with: req.body)) as? [String: Any],
               let id = (o["id"] as? [String: Any]).flatMap({ ($0["uuid"] as? String) ?? ($0["name"] as? String) }),
               let l = find(store.show.looks, id, name: \.name, id: \.id) {
                return run(.setLook(l.id))
            }
            return .error(404, "not found")

        case "prop":
            // /v1/prop/<id>/trigger shows it, /clear takes it down; a prop is a toggle here, so each checks first.
            guard rest.count >= 3, let pr = find(store.show.props, rest[1], name: \.name, id: \.id) else { return .error(404, "no such prop") }
            let shown = live.props.contains(pr.id)
            switch rest[2] {
            case "trigger": return shown ? ok() : run(.toggleProp(pr.id))
            case "clear": return shown ? run(.toggleProp(pr.id)) : ok()
            default: return .error(404, "not found")
            }

        case "message":
            guard rest.count >= 3, let m = find(store.show.messages, rest[1], name: \.name, id: \.id) else { return .error(404, "no such message") }
            switch rest[2] {
            case "trigger": return run(.showMessage(m.id, tokenValues(req.body)))
            case "clear": return live.message?.id == m.id ? run(.hideMessage) : ok()
            default: return .error(404, "not found")
            }

        case "stage":
            if rest.count >= 2, rest[1] == "message" {
                switch req.method {
                case "PUT", "POST": return run(.stageMessage(bodyString(req.body)))
                case "DELETE": return run(.hideStageMessage)
                default: return .error(405, "method not allowed")
                }
            }
            // /v1/stage/screen/<screen>/layout/<layout>
            if rest.count >= 5, rest[1] == "screen", rest[3] == "layout" {
                let stageScreens = store.show.screens.filter { $0.role == .stage }
                guard let s = find(stageScreens, rest[2], name: \.name, id: \.id),
                      let l = find(store.show.stageLayouts, rest[4], name: \.name, id: \.id) else { return .error(404, "no such stage screen or layout") }
                return run(.setStageLayout(screen: s.id, layout: l.id))
            }
            return .error(404, "not found")

        case "timer":
            // /v1/timer/<id>/start | stop | reset
            guard rest.count >= 3, let t = find(store.show.timers, rest[1], name: \.name, id: \.id) else { return .error(404, "no such timer") }
            switch rest[2] {
            case "start": return run(.startTimer(t.id))
            case "stop": return run(.stopTimer(t.id))
            case "reset": return run(.resetTimer(t.id))
            default: return .error(404, "not supported")
            }
        case "timers":
            // /v1/timers/start | stop | reset: every timer.
            guard rest.count >= 2 else { return .error(404, "not found") }
            let ids = store.show.timers.map(\.id)
            if ["start", "stop", "reset"].contains(rest[1]) { ControlServices.shared.note("\(req.method) \(path)", source: "Presentation API", ok: true) }
            switch rest[1] {
            case "start": ids.forEach { live.perform(.startTimer($0), source: "Presentation API") }
            case "stop": ids.forEach { live.perform(.stopTimer($0), source: "Presentation API") }
            case "reset": ids.forEach { live.perform(.resetTimer($0), source: "Presentation API") }
            default: return .error(404, "not found")
            }
            return ok()

        case "status":
            // PUT /v1/status/audience_screens true|false: this app's one switch for every output.
            if rest.count >= 2, rest[1] == "audience_screens", req.method == "PUT" || req.method == "POST" {
                let s = bodyString(req.body).lowercased()
                guard s == "true" || s == "false" else { return .error(400, "expected true or false") }
                live.showScreens = s == "true"
                return ok()
            }
            return .error(404, "not supported")

        case "transport":
            // /v1/transport/<layer>/play | pause, for the media and audio layers.
            guard rest.count >= 3 else { return .error(404, "not found") }
            switch rest[2] {
            case "play": return run(.resumeMedia)
            case "pause": return run(.pauseMedia)
            default: return .error(404, "not supported")
            }

        default:
            return .error(404, "not found")
        }
    }

    /// /v1/playlist/...: focus a playlist and trigger its items. Playlists are numbered newest first, as everywhere.
    private static func playlistRequest(_ rest: [String], run: (Action) -> HTTPResponse, ok: () -> HTTPResponse) -> HTTPResponse {
        let store = Store.shared, live = Live.shared
        guard let first = rest.first else { return .error(404, "not found") }
        switch first {
        case "next", "previous":
            return .error(404, "not supported")          // focusing the next or previous playlist
        default: break
        }
        // Which playlist: active (the live slide's, for "presentation"), focused, or one by id, name or number.
        var tail = Array(rest.dropFirst())
        let pl: Playlist?
        switch first {
        case "active":
            guard let dest = tail.first, dest == "presentation" || dest == "announcement" else { return .error(404, "not found") }
            tail.removeFirst()
            let cue = dest == "presentation" ? live.slide : live.announcement
            pl = store.playlist(cue?.playlistID)
        case "focused": pl = store.playlist(live.focusPlaylistID ?? live.slide?.playlistID)
        default: pl = find(store.numberedPlaylists, first, name: \.name, id: \.id)
        }
        guard let pl else { return .error(404, "no such playlist") }
        let inPlaylist = live.slide?.playlistID == pl.id
        switch tail.first {
        case nil:
            return .error(405, "method not allowed")
        case "focus":
            live.focusPlaylistID = pl.id
            return ok()
        case "trigger":
            return run(.triggerPlaylistItem(playlist: pl.id, item: live.focusPlaylistID == pl.id ? (live.focusItemIndex ?? 0) : 0, slide: 0))
        case "next" where tail.count >= 2 && tail[1] == "trigger":
            if inPlaylist { return run(.nextItem) }
            return run(.triggerPlaylistItem(playlist: pl.id, item: 0, slide: 0))
        case "previous" where tail.count >= 2 && tail[1] == "trigger":
            return inPlaylist ? run(.previousItem) : ok()
        default:
            // /<index>/trigger or /<index>/<cue>/trigger, both 0 based.
            guard let i = Int(tail[0]), pl.items.indices.contains(i) else { return .error(404, "no such item") }
            let cue = tail.count >= 3 ? (Int(tail[1]) ?? 0) : 0
            guard tail.last == "trigger" else { return .error(404, "not found") }
            return run(.triggerPlaylistItem(playlist: pl.id, item: i, slide: max(0, cue)))
        }
    }

    /// A presentation focused through the API after the live slide last changed presentation.
    private static var focusedSinceLive: UUID?

    /// Active is the live presentation, unless an app focused another one since: a playback app focuses a song as
    /// it loads and then triggers its groups on "active", which must mean the new song, not the last one.
    static func activePresentation() -> Presentation? {
        let live = Live.shared
        return Store.shared.presentation(focusedSinceLive ?? live.slide?.presentationID ?? live.focusPresentationID)
    }

    static func focusedPresentation() -> Presentation? {
        let live = Live.shared
        return Store.shared.presentation(live.focusPresentationID ?? live.slide?.presentationID)
    }

    // MARK: State: what a GET answers and the status stream sends

    /// The JSON for one readable endpoint, as named after /v1/ ("status/slide", "timers/current"), or nil for one this
    /// app doesn't answer. The status stream sends this value whenever it changes; a GET answers with it.
    static func statusValue(_ endpoint: String) -> Any? {
        var e = endpoint
        if e.hasPrefix("/") { e.removeFirst() }
        if e.hasPrefix("v1/") { e.removeFirst(3) }
        while e.hasSuffix("/") { e.removeLast() }
        let store = Store.shared, live = Live.shared, show = store.show
        let null = NSNull()

        switch e {
        case "status/slide":
            let cur = live.currentSlide, next = live.nextSlide
            return ["current": ["text": cur?.slide.plainText ?? "", "notes": cur?.slide.notes ?? "", "uuid": cur?.slide.id.uuidString ?? ""],
                    "next": ["text": next?.slide.plainText ?? "", "notes": next?.slide.notes ?? "", "uuid": next?.slide.id.uuidString ?? ""]]

        case "presentation/active", "presentation/current":
            return ["presentation": activePresentation().map { json($0) as Any } ?? null]
        case "presentation/focused":
            guard let p = focusedPresentation() else { return null }
            return ident(p.id, p.name, presentationIndex(p.id))
        case "presentation/slide_index":
            return ["presentation_index": slideIndex(live.slide)]
        case "announcement/slide_index":
            return ["announcement_index": slideIndex(live.announcement)]

        case "playlists":
            // Newest first, as numbered everywhere.
            return store.numberedPlaylists.enumerated().map { i, pl in ["id": ident(pl.id, pl.name, i), "field_type": "playlist", "children": []] as [String: Any] }
        case "playlist/active":
            return ["presentation": playlistPosition(live.slide), "announcements": playlistPosition(live.announcement)]
        case "playlist/focused":
            let id = live.focusPlaylistID ?? live.slide?.playlistID
            guard let pl = store.playlist(id) else { return ["playlist": null, "item": null] }
            let i = live.focusPlaylistID == pl.id ? live.focusItemIndex : live.slide?.itemIndex
            return ["playlist": playlistIdent(pl), "item": i.flatMap { itemIdent(pl, $0) } ?? null]

        case "libraries":
            return [ident(libraryID, "\(AppIdentity.name) Library", 0)]

        case "looks":
            return show.looks.enumerated().map { i, l in ["id": ident(l.id, l.name, i)] as [String: Any] }
        case "look/current", "looks/current":
            let cur = store.currentLook
            return ["id": ident(cur.id, cur.name, show.looks.firstIndex { $0.id == cur.id } ?? 0), "screens": [] as [Any]]

        case "macros":
            return show.macros.enumerated().map { i, m in ["id": ident(m.id, m.name, i), "color": color(m.color)] as [String: Any] }

        case "props":
            return show.props.enumerated().map { i, p in
                ["id": ident(p.id, p.name, i), "is_active": live.props.contains(p.id),
                 "auto_clear_enabled": (p.autoClear ?? 0) > 0, "auto_clear_duration": p.autoClear ?? 0] as [String: Any]
            }

        case "messages":
            return show.messages.enumerated().map { i, m in
                ["id": ident(m.id, m.name, i), "message": m.template, "is_active": live.message?.id == m.id,
                 "visible_on_network": false,
                 "tokens": m.tokens.map { ["name": $0, "text": ["text": m.start($0)]] as [String: Any] }] as [String: Any]
            }

        case "timers":
            return show.timers.enumerated().map { i, t -> [String: Any] in
                var d: [String: Any] = ["id": ident(t.id, t.name, i), "allows_overrun": t.allowsOverrun]
                switch t.kind {
                case .countdown: d["countdown"] = ["duration": Int(t.duration)]
                case .elapsed: d["elapsed"] = ["start_time": 0, "end_time": null]
                case .countdownToTime, .toNextService:
                    let c = Calendar.current.dateComponents([.hour, .minute, .second], from: t.target)
                    d["count_down_to_time"] = ["time_of_day": (c.hour ?? 0) * 3600 + (c.minute ?? 0) * 60 + (c.second ?? 0), "period": "24_hour"]
                }
                return d
            }
        case "timers/current":
            return show.timers.enumerated().map { i, t -> [String: Any] in
                let v = live.timerValue(t.id)
                let running = live.timers[t.id]?.running ?? false
                let over = t.kind != .elapsed && v < 0
                let state = over ? (running ? "overrunning" : "overran") : (running ? "running" : "stopped")
                return ["id": ident(t.id, t.name, i), "time": clock(v), "state": state]
            }
        case "timer/system_time":
            return Int(Date().timeIntervalSince1970)
        case "timer/video_countdown":
            return clock(live.videoRemaining ?? 0)

        case "stage/message":
            return live.stageMessage ?? ""
        case "stage/layouts":
            return show.stageLayouts.enumerated().map { i, l in ["id": ident(l.id, l.name, i)] as [String: Any] }
        case "stage/screens":
            return stageScreens().enumerated().map { i, s in ident(s.id, s.name, i) }
        case "stage/layout_map":
            return stageScreens().enumerated().compactMap { i, s -> [String: Any]? in
                guard let lid = store.stageLayoutID(for: s), let li = show.stageLayouts.firstIndex(where: { $0.id == lid }) else { return nil }
                return ["screen": ident(s.id, s.name, i), "layout": ident(lid, show.stageLayouts[li].name, li)]
            }

        case "status/audience_screens":
            return live.showScreens
        case "status/stage_screens":
            return live.showScreens
        case "status/screens":
            return show.screens.enumerated().map { i, s in ["id": ident(s.id, s.name, i), "screen_type": s.role == .stage ? "stage" : "audience"] as [String: Any] }
        case "status/layers":
            return ["video_input": live.videoInput != nil, "media": live.media != nil || live.logo, "slide": live.slide != nil,
                    "announcements": live.announcement != nil, "props": !live.props.isEmpty, "messages": live.message != nil,
                    "audio": AudioDeck.shared.playing != nil]

        case "transport/presentation/current":
            let m = live.media?.kind == .video ? live.media : nil
            let d = live.player.currentItem?.duration.seconds ?? 0
            return transport(m, playing: m != nil && live.player.rate != 0, duration: d.isFinite ? d : 0)
        case "transport/audio/current":
            let a = AudioDeck.shared
            return transport(a.playing, playing: a.playing != nil && !a.paused, duration: a.duration, audioOnly: true)
        case "transport/announcement/current":
            return transport(nil, playing: false, duration: 0)
        case "transport/presentation/time":
            let t = live.media?.kind == .video ? live.player.currentTime().seconds : 0
            return t.isFinite ? t : 0
        case "transport/audio/time":
            return AudioDeck.shared.playing == nil ? 0 : AudioDeck.shared.position
        case "transport/announcement/time":
            return 0

        case "capture/status":
            // The recording: active while it runs, with its length; error when the last start failed.
            let b = Broadcast.shared
            if b.recording, let t = b.recordStarted {
                return ["status": "active", "capture_time": clock(Date().timeIntervalSince(t)), "status_description": "Recording"]
            }
            if let e = b.recordFailure { return ["status": "error", "capture_time": "00:00:00", "status_description": e] }
            return ["status": "inactive", "capture_time": "00:00:00", "status_description": ""]

        // Read at connect by controllers; this app has none of these to list.
        case "clear/groups":
            return [["id": ident(clearAllID, "Clear All", 0), "icon": "All", "tint": color(.white),
                     "layers": ["audio_effects", "props", "messages", "announcements", "presentation", "presentation_media"]] as [String: Any]]
        case "groups", "video_inputs", "media/playlists", "audio/playlists":
            return [] as [Any]

        default:
            break
        }
        // /v1/playlist/<id>: a playlist's items.
        let parts = e.split(separator: "/").map(String.init)
        if parts.count == 2, parts[0] == "playlist", let pl = find(store.numberedPlaylists, parts[1], name: \.name, id: \.id) {
            return ["id": playlistIdent(pl), "items": pl.items.indices.compactMap { playlistItem(pl, $0) }]
        }
        return nil
    }

    private static func slideIndex(_ cue: Live.Cue?) -> Any {
        guard let cue, let p = Store.shared.presentation(cue.presentationID) else { return NSNull() }
        return ["index": cue.index, "presentation_id": ident(p.id, p.name, presentationIndex(p.id))] as [String: Any]
    }

    private static func playlistPosition(_ cue: Live.Cue?) -> [String: Any] {
        guard let pl = Store.shared.playlist(cue?.playlistID) else { return ["playlist": NSNull(), "item": NSNull()] }
        return ["playlist": playlistIdent(pl), "item": cue?.itemIndex.flatMap { itemIdent(pl, $0) } ?? NSNull()]
    }

    private static func playlistIdent(_ pl: Playlist) -> [String: Any] {
        ident(pl.id, pl.name, Store.shared.numberedPlaylists.firstIndex { $0.id == pl.id } ?? 0)
    }

    private static func itemName(_ item: PlaylistItem) -> String {
        switch item.kind {
        case .presentation(let pid): item.label ?? Store.shared.presentation(pid)?.name ?? "Missing presentation"
        case .header(let h): h
        case .placeholder(let n): n
        case .media(let m): m.name
        }
    }

    private static func itemIdent(_ pl: Playlist, _ i: Int) -> [String: Any]? {
        guard pl.items.indices.contains(i) else { return nil }
        return ident(pl.items[i].id, itemName(pl.items[i]), i)
    }

    private static func playlistItem(_ pl: Playlist, _ i: Int) -> [String: Any]? {
        guard let id = itemIdent(pl, i) else { return nil }
        let item = pl.items[i]
        var d: [String: Any] = ["id": id, "is_hidden": false, "is_pco": false]
        switch item.kind {
        case .presentation(let pid):
            d["type"] = "presentation"
            d["presentation_info"] = ["presentation_uuid": pid.uuidString]
        case .header:
            d["type"] = "header"
            if let c = item.color { d["header_color"] = color(c) }
        case .placeholder: d["type"] = "placeholder"
        case .media(let m): d["type"] = m.kind == .camera || m.kind == .ndi || m.kind == .window ? "livevideo" : "media"
        }
        return d
    }

    private static func stageScreens() -> [ScreenConfig] { Store.shared.show.screens.filter { $0.role == .stage } }

    private static func transport(_ m: MediaRef?, playing: Bool, duration: Double, audioOnly: Bool = false) -> [String: Any] {
        ["is_playing": playing, "uuid": m?.id.uuidString ?? "", "name": m?.name ?? "", "artist": "",
         "audio_only": audioOnly, "duration": duration.isFinite ? duration : 0]
    }

    /// Seconds as the published API writes a timer: "00:05:00", "-00:00:12".
    static func clock(_ seconds: Double) -> String {
        let t = Int(abs(seconds).rounded(.down))
        let s = String(format: "%02d:%02d:%02d", t / 3600, (t % 3600) / 60, t % 60)
        return seconds < 0 && t > 0 ? "-" + s : s
    }

    /// A message's token values from a trigger's body: [{"name": "Name", "text": {"text": "Sam"}}, ...].
    private static func tokenValues(_ body: Data) -> [String: String] {
        guard let list = (try? JSONSerialization.jsonObject(with: body)) as? [[String: Any]] else { return [:] }
        var out: [String: String] = [:]
        for t in list {
            guard let name = t["name"] as? String else { continue }
            if let text = (t["text"] as? [String: Any])?["text"] as? String { out[name] = text }
        }
        return out
    }

    /// A body that is a JSON string ("\"Hello\"") or plain text.
    private static func bodyString(_ body: Data) -> String {
        if let s = (try? JSONSerialization.jsonObject(with: body, options: [.fragmentsAllowed])) as? String { return s }
        return String(decoding: body, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: Shapes

    private static let libraryID = UUID(uuidString: "C0E5C2E0-0000-4000-8000-000000000001")!
    private static let clearAllID = UUID(uuidString: "C0E5C2E0-0000-4000-8000-000000000002")!

    private static func ident(_ id: UUID, _ name: String, _ index: Int) -> [String: Any] { ["uuid": id.uuidString, "name": name, "index": index] }
    private static func color(_ c: RGBA) -> [String: Any] { ["red": c.r, "green": c.g, "blue": c.b, "alpha": c.a] }
    private static func presentationIndex(_ id: UUID) -> Int { Store.shared.presentations.firstIndex { $0.id == id } ?? 0 }

    /// A presentation as the published API describes one: its groups in play order, each with its slides.
    static func json(_ p: Presentation) -> [String: Any] {
        var groups: [[String: Any]] = []
        var lastGroup: UUID? = nil
        for s in p.ordered() {
            let slide: [String: Any] = ["enabled": s.slide.enabled, "notes": s.slide.notes, "text": s.slide.plainText,
                                        "label": s.slide.label, "uuid": s.slide.id.uuidString]
            if s.group.id == lastGroup, var g = groups.popLast() {
                g["slides"] = (g["slides"] as? [[String: Any]] ?? []) + [slide]
                groups.append(g)
            } else {
                groups.append(["name": s.group.name, "uuid": s.group.id.uuidString, "color": color(s.group.color), "slides": [slide]])
                lastGroup = s.group.id
            }
        }
        return ["id": ident(p.id, p.name, presentationIndex(p.id)), "groups": groups, "has_timeline": false,
                "presentation_path": "", "destination": "presentation"]
    }

    private static func presentation(named s: String) -> Presentation? {
        let store = Store.shared
        if let id = UUID(uuidString: s), let p = store.presentation(id) { return p }
        return store.presentations.first { $0.name.caseInsensitiveCompare(s) == .orderedSame }
            ?? store.presentations.first { $0.name.lowercased().hasPrefix(s.lowercased()) }
    }

    private static func find<T>(_ list: [T], _ s: String, name: KeyPath<T, String>, id: KeyPath<T, UUID>) -> T? {
        if let u = UUID(uuidString: s), let hit = list.first(where: { $0[keyPath: id] == u }) { return hit }
        if let i = Int(s), list.indices.contains(i) { return list[i] }
        return list.first { $0[keyPath: name].caseInsensitiveCompare(s) == .orderedSame }
            ?? list.first { $0[keyPath: name].lowercased().hasPrefix(s.lowercased()) }
    }
}
