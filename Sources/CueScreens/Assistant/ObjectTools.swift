import Foundation

/// Read, write and delete any stored thing in the library as JSON, so Claude can program and change
/// all of it. The friendly tools stay for everyday work; these reach everything else, including
/// what a person sets in the UI that no friendly tool covers: stage layouts, props, lower thirds, macros
/// with MIDI, OSC and network sends, mappings, audio playlists, every theme field, slide elements, the show
/// profile and the logo. Changes go through the same Store paths as the UI, so what is live follows by id
/// and each change is one Edit > Undo step (and the undo tool).
@MainActor
enum ObjectTools {
    /// The kinds in show.json, by the name the tools use and the key it is stored under.
    nonisolated static let collections: [(kind: String, key: String, what: String)] = [
        ("playlist", "playlists", "service orders"),
        ("theme", "themes", "text styles for slides: font, size, colour, box, background, effects"),
        ("look", "looks", "what each screen shows: its layers (video: the video input layer under the media; media, slide, announcements, props, messages), theme, stage layout and lower third"),
        ("screen", "screens", "outputs (the friendly set_screen covers outputs and masks). Stage NDI uses stageNDIOrientation: landscape (default) or portrait"),
        ("stage_layout", "stageLayouts", "stage display designs. orientation is landscape (default, 1920x1080) or portrait (1080x1920). The Stage Canvas picker converts existing coordinates. Each item: kind (currentSlide, nextSlide, currentText, nextText, notes, clock, timer, stageMessage, groupName, nextGroup, playlistItem, videoCountdown, playback, screen: another screen's output, camera: a camera live, website: a web page live, its address in address, e.g. https://example.org), box {x,y,w,h on the layout canvas}, size, color, showChords, numbers, timerID, screenID (for screen), cameraID (for camera: the camera's id, from the broadcast tool's status; several cameras can show at once, and one also on the media layer runs once for both), and optional style (left out = built-in default): font (family), weight (100-900), hAlign (leading|center|trailing), vAlign (top|middle|bottom), uppercase, chordColor, chordScale (chords against the words, 0.7), fill (box behind), cornerRadius, borderColor, borderWidth, padding (8), labelColor (timer name, playback times), showLabel (timer name), overrunColor (timer past zero), accentColor (playback next section), prefix (text before, e.g. next group \"Next: \"), showKey (key beside the group name), clockFormat (e.g. h:mm, HH:mm:ss)"),
        ("prop", "props", "props (overlays): logos, bugs, full screen graphics over everything, made and drawn in Edit, Props"),
        ("lower_third", "lowerThirds", "lower third designs for the stream or side screens"),
        ("message", "messages", "audience and stage messages, with {fields}. destination: audience (the default, when left out), stage (shown as the stage message on the stage screens) or both. styleID: the message_style it is drawn with on the audience screens. Its style (text), box and fill (bar colour) are its style's: setting them changes that style, and so every message that picks it; give styleID to pick another style first. A new message without styleID joins a style that looks the same, or gets one of its own"),
        ("message_style", "messageStyles", "how messages look on the audience screens, shared by every message that picks one (Design, Message styles): name, style (text: font, size, weight, color, hAlign, vAlign, uppercase, outline), box {x,y,w,h on the 1920x1080 canvas; a bar along the bottom is 0,960,1920,120} and fill (the bar's colour behind the words, {r,g,b,a} 0 to 1). Deleting one moves its messages to the first other style"),
        ("timer", "timers", "countdowns, countdowns to a time, elapsed timers"),
        ("macro", "macros", "buttons that run actions, including MIDI, OSC, TCP, UDP, RossTalk and HTTP sends. The list's order is Show mode's (set_object position moves one); the first ten without a key of their own run from 1 to 9 and 0 by position. key: its own key in Show mode, one key with no modifier: a letter, number, punctuation key or F8 to F11, F13 to F19 (\"Q\", \"5\", \"F8\"); null clears it. A key used by another macro, a song section, a menu command or the clear keys (F1 to F7, F12) is refused; it wins over a position number"),
        ("mapping", "mappings", "MIDI, OSC and network triggers that run actions"),
        ("audio_playlist", "audioPlaylists", "walk-in music and other music playlists"),
        ("canvas", "canvases", "media surfaces across screens"),
        ("prop_collection", "propCollections", "groups of props"),
        ("media", "media", "the media bin: files the app plays"),
        ("media_collection", "mediaCollections", "groups of media bin items (ids from media)"),
        ("media_folder", "mediaFolders", "folders on this Mac shown in the media and audio browser: path and name"),
        ("playlist_folder", "playlistFolders", "folders in the playlist bin: name and playlist ids in order"),
        ("camera", "cameras", "PTZ cameras Screens can move (Settings, Video inputs, Camera control; get_cameras says which is on air): name, travelSeconds (time given to a preset recall before switching, 0 to 10, default 1), speed (0.05 to 1), upsideDown (true when the camera hangs upside down: Screens turns its picture in the camera panels the right way up; nothing on the camera changes; its video input on air is turned by setting videoInputs). Read only here (the operator's, in Settings): host, port and pictureStream (its address), inputID (the video input that shows it, how Screens tells it is on air), switchMacroID (the macro that puts it on air). Cameras are added by the operator; removing one asks the operator; the login is never here"),
    ]
    /// Single settings in show.json.
    nonisolated static let settings: [(key: String, what: String)] = [
        ("control", "MIDI, network control, Churchfront Tracks sync, guide track (the remote password is never shown or set here)"),
        ("logo", "the media shown by Clear to logo (Design, Brand, Logo)"),
        ("brand", "the church's colours and fonts (Design, Brand, Colours and fonts), as {value: {accent, dark, light: {r, g, b, a} (0 to 1), headingFont, bodyFont: {family, weight 100 to 900}, swatches: [{name, color}]}}; each part may be left out or null. New themes, lower thirds and message styles (Design's + and set_object without an id) start from it: words in the body font (a lower third's first line in the heading font) and light colour, on the dark background or bar, edges in the accent; design_graphic and dress_service use its colours when no palette is named, and its fonts"),
        ("slideTransition", "the show's text transition"),
        ("mediaTransition", "the show's media transition"),
        ("typeThemes", "each presentation kind's default theme id"),
        ("showProfile", "what Show mode leaves open, locks or hides"),
        ("actionColors", "the colour of each kind of slide action's chip on the slide thumbnails, as {value: {kind: {r, g, b, a}}} (0 to 1); kinds: " + ActionCategory.allCases.map { "\($0.rawValue) (\($0.title.lowercased()))" }.joined(separator: ", ") + "; a kind left out takes its default"),
        ("mix", "the audio mix (not in the show file): {value: {music, video, main (0 to 1), musicMuted, videoMuted, mainMuted}}"),
        ("softLoops", "video files that loop with a 2 s soft crossfade from their end into their start, as {value: [file paths]}; the copies are made in the background, one at a time"),
        ("stagePhrases", "the stage message's quick phrases, one tap each in Show's Stage card (edited in Edit, Messages), as {value: [phrases in order]}; [] for none. A show from before they were kept has the first five: " + ShowConfig.defaultStagePhrases.joined(separator: ", ")),
        ("serviceTimes", "when the church meets, as {value: [{weekday 1 Sunday to 7, hour, minute}]}: a timer of kind toNextService counts to the next one"),
        ("goLiveSchedule", "the stream going live by the clock, as {value: {warningMinutes (1 to 15, default 2: how long before each the operator window counts down with Cancel and Go live now), entries: [{weekday 1 Sunday to 7, hour, minute, enabled, noEnd (true: runs until the operator ends it, the usual way; an entry with no minutes and no endsAtTime has no end), endsAtTime (false: ends after minutes; true: at endHour:endMinute), minutes, endHour, endMinute, macroID (optional: a macro's id, run just before the schedule starts the stream)}]}}. At the time it goes live to the saved destination; the recording follows through record when streaming. A stream already live is left alone, and only a stream the schedule started is ended, at its end if it has one. Adding or changing a go-live time asks the operator first; the broadcast tool's status gives the next go-live"),
        ("remote", "remotes (Companion, Stream Deck): state (off, waiting, connected), who is connected, the last remote commands, whether remotes may go live (allowRemoteGoLive, Settings, Control, Network: the one field set_object takes here; true asks the operator first), how to connect, and every remote command and Presentation API request the app answers"),
        ("shortcuts", "this Mac's menu keys (Settings, Shortcuts; not in the show file): each command with its key, its default (ProPresenter 7's where it has the same command) and whether it was changed. Set {value: {<command>: \"Control Shift K\"}} to give a command a key (Command or Control with a letter, number or punctuation key; a key another command or the Mac uses is refused), {value: {<command>: \"default\"}} to put one back, or {value: {reset_all: true}} for every default. Also the song sections' single keys (verse1 to verse6, chorus1 to chorus3, bridge1 to bridge3, prechorus, tag, intro, ending, outro; ProPresenter's layout by default): {value: {sections: {verse2: \"Q\", tag: \"default\"}}}, one letter or punctuation key with no modifier"),
        ("cameraSettings", "camera control (Settings, Video inputs): {enabled, practice}. practice: nothing is sent to any camera, each camera command is logged as what would have been sent (Edit > Cameras). Read only here: only the operator turns camera control or practice on or off"),
        ("videoInputs", "each video input's own options (Settings, Video inputs), by the input's id (the broadcast tool's cameras give it): get lists the inputs on this Mac and any with an option set, as {inputs: [{id, name, connected, upsideDown}]}. upsideDown: its picture is turned half round wherever it shows (screens, Stream, Stream NDI, Multiview, the program and preview pictures, recordings); nothing on the camera changes. It is separate from a PTZ camera's upsideDown (kind camera), which turns only that camera's picture in the camera panels. Set {value: {<input id or name>: {upsideDown: true}}}; false puts it back"),
        ("recording", "this Mac's recording options (not in the show file): {value: {recordWithStream (start a recording when a stream starts, stop it when the stream ends), quality (High 1080p 20 Mbps, Standard 1080p 12 Mbps, Small 720p 5 Mbps; the stream's quality is separate), folder (read only here; the broadcast tool's recordings_folder changes it)}}"),
    ]
    nonisolated static let names = ["get_object", "set_object", "delete_object", "undo"]
    static func handles(_ name: String) -> Bool { names.contains(name) }

    nonisolated(unsafe) static let definitions: [[String: Any]] = {
        func tool(_ name: String, _ description: String, _ props: [String: Any], _ required: [String] = []) -> [String: Any] {
            ["name": name, "description": description, "input_schema": ["type": "object", "properties": props, "required": required]]
        }
        let kinds = ["presentation"] + collections.map(\.kind) + ["setting"]
        let str: [String: Any] = ["type": "string"]
        let kind: [String: Any] = ["type": "string", "enum": kinds]
        return [
            tool("get_object", "Read anything in the library exactly as it is stored, as JSON. Without id: that kind's list (id and name) and what its fields mean. With id: the whole thing, every field. Read before set_object, and use it as the shape for new ones. Kinds: " + kinds.joined(separator: ", ") + ". Settings (kind setting, id its key): " + settings.map(\.key).joined(separator: ", ") + ".",
                                ["kind": kind, "id": ["type": "string", "description": "Id or exact name (for setting: its key)"]], ["kind"]),
            tool("set_object", "Change or add anything in the library as JSON, live and safe during a service (what is on screen follows by id). With an existing id or name, the fields given are merged into it (objects merge, lists and values replace); replace true writes the whole object instead. Without one, it is added (an id is made; missing fields take defaults). Keep ids you read: slides, groups, elements and items are followed by id. Dictionaries keyed by id (a look's screens) are stored as a list of id, value, id, value. A picture element (kind media) added to a slide shows whole in its box (media.adjust.scaling \"fit\"); \"fill\" covers the box and crops. A website box (a web page live in a box on a slide or prop) is an element {kind: \"shape\", shape: \"rectangle\", name: \"Website\", box, source: {media: {_0: {id: <new uuid>, path: \"https://…\", kind: \"web\", loop: true, muted: false}}}}; media of kind web is never a background or layer, only a box's fill (edit_slides website makes one for you). Returns the saved object.",
                                ["kind": kind, "id": ["type": "string", "description": "Id or exact name of the one to change; omit to add"],
                                 "object": ["type": "object", "description": "The fields to set"],
                                 "replace": ["type": "boolean", "description": "Write the whole object instead of merging"],
                                 "position": ["type": "integer", "description": "Move it to this place in its list, 1 based (screens: the order of the Outputs previews and screen pickers; looks, stage layouts, macros, timers and the rest likewise). object can be {} to only move it."]], ["kind", "object"]),
            tool("delete_object", "Delete one thing. Presentations go to the Trash and are taken out of playlists. Something on screen now is refused.",
                                ["kind": ["type": "string", "enum": ["presentation"] + collections.map(\.kind)], "id": str], ["kind", "id"]),
            tool("undo", "Undo the last change to the library (yours or the operator's), as Edit > Undo does. list gives today's changes, newest first, as Edit's Changes today popover shows them (n, who: AI or You, what, time, undone). change takes back that one change (its n from list) whenever it was made, leaving later changes alone, as the popover's Undo does; if a later change touched the same things the operator is asked first. What is live on the screens is never changed by undo.",
                 ["list": ["type": "boolean", "description": "Only list today's changes"],
                  "change": ["type": "integer", "description": "Take back this one change, by its n from list"]]),
        ]
    }()

    static func run(_ name: String, _ input: [String: Any], confirm: (String) async -> Bool) async throws -> AssistantTools.Outcome {
        let kind = input["kind"] as? String ?? ""
        let ref = (input["id"] as? String)?.trimmingCharacters(in: .whitespaces)
        switch name {
        case "undo":
            if input["list"] as? Bool == true || input["change"] != nil { return try await changes(input, confirm: confirm) }
            let store = Store.shared
            guard let what = store.nextUndoName else { return .init(text: "Nothing to undo.") }
            let operatorsStep = store.nextUndoIsOperators
            let was = store.show, presentationsBefore = store.presentations
            store.undo()
            let kept = keptCameras(store.show, was: was)
            // The step was only the operator's camera setup (camera control or practice turned on or off), which
            // Claude must leave as it is: nothing would change, so the step is redone straight away (it stays on the
            // operator's undo list as it was) and Claude says so instead of "Undone".
            if operatorsStep, showJSON(kept) == showJSON(was), store.presentations == presentationsBefore, store.undoManager.canRedo {
                store.undoManager.redo()
                return .init(text: "Nothing was undone: the last change was the operator's camera setup (camera control or camera practice), which only the operator changes.",
                             summary: "Nothing undone")
            }
            applyKeptCameras(kept)
            return .init(text: "Undone.", summary: what.isEmpty ? "Undid the last change" : "Undid \(what)")
        case "get_object": return try get(kind, ref)
        case "set_object":
            guard var obj = input["object"] as? [String: Any] else { throw AssistantTools.ToolError(message: "Give object.") }
            // Let remotes go live: the connector may change it, and turning it on asks the operator first.
            if kind == "setting", ref == "remote" || ref == "control", let want = obj["allowRemoteGoLive"] as? Bool {
                obj.removeValue(forKey: "allowRemoteGoLive")
                if ref == "remote", !obj.isEmpty {
                    throw AssistantTools.ToolError(message: "Only allowRemoteGoLive can be set on remote; ports are in setting control.")
                }
                let changed = try await setRemoteGoLive(want, confirm: confirm)
                if obj.isEmpty || changed.isError { return changed }
            }
            return try set(kind, ref, obj, replace: input["replace"] as? Bool ?? false, position: (input["position"] as? Int) ?? (input["position"] as? Double).map(Int.init))
        case "delete_object":
            guard let ref else { throw AssistantTools.ToolError(message: "Give id.") }
            return try await delete(kind, ref, confirm: confirm)
        default: throw AssistantTools.ToolError(message: "Unknown tool \(name).")
        }
    }

    /// Today's changes, newest first and numbered from 1, as Edit's Changes today popover lists them; and taking one back.
    static func changes(_ input: [String: Any], confirm: (String) async -> Bool) async throws -> AssistantTools.Outcome {
        let store = Store.shared
        let today = Array(store.changes.filter { Calendar.current.isDateInToday($0.at) }.reversed())
        let n = (input["change"] as? Int) ?? (input["change"] as? Double).map(Int.init) ?? (input["change"] as? String).flatMap { Int($0) }
        guard let n else {
            if today.isEmpty { return .init(text: "No changes yet today.") }
            let time = DateFormatter()
            time.dateFormat = "HH:mm"
            return .init(text: AssistantTools.json(["changes": today.prefix(30).enumerated().map { i, e -> [String: Any] in
                var d: [String: Any] = ["n": i + 1, "who": e.who.rawValue, "what": e.name, "at": time.string(from: e.at)]
                if e.undone { d["undone"] = true }
                return d
            }]))
        }
        guard let e = today[safe: n - 1] else { throw AssistantTools.ToolError(message: "No change \(n) today; list gives \(today.count).") }
        guard !e.undone else { return .init(text: "\(e.name) was already taken back.") }
        let later = store.laterChanges(over: e)
        if !later.isEmpty, !(await confirm("Let Claude take back \"\(e.name)\"? Later changes also touched \(later.joined(separator: ", ")), and those go back as they were before it too.")) {
            return .init(text: "The operator said no. Nothing was taken back.", summary: "Kept \(e.name)")
        }
        keepCamerasOff { store.revert(e) }
        return .init(text: "Took back \(e.name)." + (later.isEmpty ? "" : " That also put back \(later.joined(separator: ", ")).") + " undo takes this back.",
                     summary: "Took back \(e.name)")
    }

    // MARK: JSON

    static let encoder: JSONEncoder = {
        let e = JSONEncoder()
        e.outputFormatting = [.sortedKeys]
        e.dateEncodingStrategy = .iso8601
        return e
    }()
    static let decoder: JSONDecoder = {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }()
    static func dict<T: Encodable>(_ v: T) throws -> Any { try JSONSerialization.jsonObject(with: encoder.encode(v), options: [.fragmentsAllowed]) }
    static func decode<T: Decodable>(_ t: T.Type, _ v: Any) throws -> T {
        try decoder.decode(t, from: JSONSerialization.data(withJSONObject: v, options: [.fragmentsAllowed]))
    }
    static func text(_ v: Any) -> String {
        guard let d = try? JSONSerialization.data(withJSONObject: v, options: [.sortedKeys, .fragmentsAllowed]) else { return "\(v)" }
        return String(data: d, encoding: .utf8) ?? ""
    }

    /// Objects merge key by key; anything else (lists, values) is replaced.
    static func merge(_ base: Any, _ patch: Any) -> Any {
        guard var b = base as? [String: Any], let p = patch as? [String: Any] else { return patch }
        for (k, v) in p { b[k] = b[k].map { merge($0, v) } ?? v }
        return b
    }

    static func label(_ o: [String: Any]) -> String {
        (o["name"] as? String) ?? (o["title"] as? String) ?? (o["path"] as? String).map { ($0 as NSString).lastPathComponent } ?? ""
    }

    static func find(_ list: [[String: Any]], _ ref: String, kind: String) throws -> Int {
        if let i = list.firstIndex(where: { ($0["id"] as? String)?.caseInsensitiveCompare(ref) == .orderedSame }) { return i }
        let hits = list.indices.filter { label(list[$0]).caseInsensitiveCompare(ref) == .orderedSame }
        if hits.count == 1 { return hits[0] }
        if hits.count > 1 { throw AssistantTools.ToolError(message: "\(hits.count) \(kind)s are called \(ref). Use the id (get_object lists them).") }
        throw AssistantTools.ToolError(message: "No \(kind) called \(ref).")
    }

    /// Control settings only the operator changes, in Settings: the remote password (never read or written here) and who
    /// may control the app from another computer, and the password-less presentation API port (read here, never
    /// written), and the Director address typed by hand (a computer the app trusts to drive the slides).
    /// A prompt-injected document must not be able to open the app to the network.
    /// Letting remotes start the live stream (allowRemoteGoLive) is written only by `setRemoteGoLive`, which asks the
    /// operator before turning it on.
    static let operatorOnlyControlKeys = ["remotePassword", "allowRemoteControl", "allowedHosts", "proPresenterAPIEnabled", "proPresenterAPIPort", "directorAddress", "allowRemoteGoLive"]

    /// Let remotes go live (Settings, Control, Network). Off needs nobody's yes; on asks the operator first, because
    /// from then on a Stream Deck press or a remote's "go live" puts the church on air without asking. A remote ending
    /// the stream always works either way.
    static func setRemoteGoLive(_ on: Bool, confirm: (String) async -> Bool) async throws -> AssistantTools.Outcome {
        let store = Store.shared
        if on && !store.show.control.allowRemoteGoLive {
            guard await confirm("Let remotes (Companion, a Stream Deck, another computer) start the live stream without asking? You can turn this off in Settings, Control, Network.") else {
                return .init(text: "The operator said no. Remotes still can't go live.", isError: true, summary: "Remotes still can't go live")
            }
        }
        if store.show.control.allowRemoteGoLive != on { store.editShow { $0.control.allowRemoteGoLive = on } }
        return .init(text: text(RemoteCommands.json()), summary: on ? "Let remotes go live" : "Remotes can't go live")
    }

    /// Undo and take-back from the connector leave the operator's camera setup as it is: camera control is never
    /// turned on (taking back the operator turning it off would be Claude turning it on), no camera is brought back
    /// or taken away, and no camera's address, video input or switch macro changes. Anything else the undo puts back
    /// (a camera's name, travel time and speed included) stays put back.
    static func keepCamerasOff(_ body: () -> Void) {
        let was = Store.shared.show
        body()
        applyKeptCameras(keptCameras(Store.shared.show, was: was))
    }

    /// `now` with the operator's camera setup as it was in `was`. Practice stays as the operator left it: an undo
    /// from here must neither turn it off (cameras would move in a rehearsal) nor on.
    static func keptCameras(_ now: ShowConfig, was: ShowConfig) -> ShowConfig {
        var s = now
        s.cameras = CameraTools.keepOperatorCameras(now.cameras, was: was.cameras)
        s.cameraSettings.enabled = was.cameraSettings.enabled ? now.cameraSettings.enabled : false
        s.cameraSettings.practice = was.cameraSettings.practice
        return s
    }

    /// Puts the kept camera setup in place, outside undo, when it differs from the show now.
    static func applyKeptCameras(_ kept: ShowConfig) {
        let store = Store.shared
        guard kept.cameras != store.show.cameras || kept.cameraSettings != store.show.cameraSettings else { return }
        store.withoutUndo { store.editShow { $0.cameras = kept.cameras; $0.cameraSettings = kept.cameraSettings } }
    }

    /// The show as sorted JSON, to tell whether a change changed anything.
    static func showJSON(_ s: ShowConfig) -> Data? {
        let e = JSONEncoder()
        e.outputFormatting = .sortedKeys
        return try? e.encode(s)
    }

    /// The remote password stays out of everything the connector reads or writes.
    static func redact(_ key: String, _ v: Any) -> Any {
        guard key == "control", var c = v as? [String: Any] else { return v }
        c.removeValue(forKey: "remotePassword")
        return c
    }

    static func collectionKey(_ kind: String) throws -> String {
        if kind == "macro_collection" {
            throw AssistantTools.ToolError(message: "Macros are one list now, with no groups. set_object macro with position moves one; key gives it its own key.")
        }
        guard let c = collections.first(where: { $0.kind == kind }) else {
            throw AssistantTools.ToolError(message: "Unknown kind \(kind). Kinds: presentation, \(collections.map(\.kind).joined(separator: ", ")), setting.")
        }
        return c.key
    }

    // MARK: Read

    static func get(_ kind: String, _ ref: String?) throws -> AssistantTools.Outcome {
        let store = Store.shared
        if kind == "presentation" {
            guard let ref, !ref.isEmpty else {
                return .init(text: text(store.presentations.map { ["id": $0.id.uuidString, "name": $0.name, "kind": $0.kind.rawValue] }))
            }
            let p = try AssistantTools.presentation(ref)
            return .init(text: text(try dict(p)))
        }
        let show = try dict(store.show) as? [String: Any] ?? [:]
        if kind == "setting" {
            guard let ref, !ref.isEmpty else {
                return .init(text: text(settings.map { ["key": $0.key, "what": $0.what] }))
            }
            guard settings.contains(where: { $0.key == ref }) else { throw AssistantTools.ToolError(message: "Settings: \(settings.map(\.key).joined(separator: ", ")).") }
            if ref == "mix" { return .init(text: text(mix())) }
            if ref == "recording" { return .init(text: text(recording())) }
            if ref == "videoInputs" { return .init(text: text(videoInputs())) }
            if ref == "shortcuts" { return .init(text: text(shortcuts())) }
            if ref == "remote" { return .init(text: text(RemoteCommands.json())) }
            return .init(text: text(redact(ref, show[ref] ?? NSNull())))
        }
        let key = try collectionKey(kind)
        let list = show[key] as? [[String: Any]] ?? []
        guard let ref, !ref.isEmpty else {
            // What the kind's fields mean comes with its list, not in every chat's tool list.
            let about = collections.first { $0.kind == kind }?.what ?? ""
            if kind == "macro" { return .init(text: text(["about": about, "items": macroList()])) }
            return .init(text: text(["about": about, "items": list.map { ["id": $0["id"] ?? "", "name": label($0)] }]))
        }
        return .init(text: text(list[try find(list, ref, kind: kind)]))
    }

    /// Every macro in Show mode's order: its place (1 based), and the key that runs it in Show mode, its own or by
    /// position ("" for none).
    static func macroList() -> [[String: Any]] {
        let macros = Store.shared.show.macros, keys = MacroKeys.assignments(macros)
        return macros.enumerated().map { i, m in
            ["id": m.id.uuidString, "name": m.name, "position": i + 1, "key": keys[m.id].map(MacroKeys.title) ?? "",
             "own_key": m.key != nil] as [String: Any]
        }
    }

    private static func recording() -> [String: Any] {
        let b = Broadcast.shared
        return ["recordWithStream": b.recordWithStream, "quality": b.recordQuality.rawValue, "qualityText": b.recordQuality.text,
                "qualities": Broadcast.RecordQuality.allCases.map(\.rawValue), "folder": LibraryLocation.recordingsFolder.path]
    }

    /// Inputs the library names that may not be plugged in now: with an option set, in the media bin, on the video
    /// input layer or a PTZ camera's video input.
    private static func knownInputs() -> [String] {
        let show = Store.shared.show
        let refs = (show.media + [Live.shared.videoInput, Live.shared.media].compactMap { $0 }).filter { $0.kind == .camera }.map(CameraCaptures.id(of:))
        let cams = show.cameras.compactMap(\.inputID).map { $0.hasPrefix("camera:") ? String($0.dropFirst(7)) : $0 }
        var seen = Set<String>()
        return (Array(show.videoInputs.keys).sorted() + refs + cams).filter { !$0.isEmpty && seen.insert($0).inserted }
    }

    /// The inputs on this Mac, then any the library names that aren't plugged in now.
    private static func videoInputs() -> [String: Any] {
        let show = Store.shared.show
        let names = CameraFeed.displayNames()
        let here = CameraFeed.devices().map(\.uniqueID)
        let all = here + knownInputs().filter { !here.contains($0) }
        return ["inputs": all.map { id -> [String: Any] in
            ["id": id, "name": names[id] ?? id, "connected": here.contains(id), "upsideDown": show.isUpsideDown(input: id)]
        }]
    }

    /// Changes inputs' options from {<id or name>: {upsideDown}}.
    private static func setVideoInputs(_ patch: Any) throws -> AssistantTools.Outcome {
        guard let m = patch as? [String: Any], !m.isEmpty else {
            throw AssistantTools.ToolError(message: "Give {value: {<input id or name>: {upsideDown: true}}}.")
        }
        let names = CameraFeed.displayNames()
        let known = CameraFeed.devices().map(\.uniqueID) + knownInputs()
        var changes: [(String, Bool)] = []
        for (ref, v) in m {
            let want = ref.trimmingCharacters(in: .whitespaces)
            guard let id = known.first(where: { $0 == want }) ?? known.first(where: { names[$0]?.caseInsensitiveCompare(want) == .orderedSame }) else {
                throw AssistantTools.ToolError(message: "No video input \(ref). There are: " + known.map { "\(names[$0] ?? $0) (\($0))" }.joined(separator: ", ") + ".")
            }
            guard let o = v as? [String: Any], let on = o["upsideDown"] as? Bool, o.count == 1 else {
                throw AssistantTools.ToolError(message: "Give each input {upsideDown: true or false}.")
            }
            changes.append((id, on))
        }
        Store.shared.editShow { s in
            for (id, on) in changes { s.videoInputs[id, default: VideoInputOptions()].upsideDown = on }
            s.settleVideoInputs()
        }
        let what = changes.map { "\(names[$0.0] ?? $0.0) \($0.1 ? "upside down" : "the right way up")" }.joined(separator: ", ")
        return .init(text: text(videoInputs()), summary: "Video input: " + what)
    }

    private static func mix() -> [String: Any] {
        let d = AudioDeck.shared
        return ["music": d.volume, "video": d.videoVolume, "main": d.master,
                "musicMuted": d.musicMuted, "videoMuted": d.videoMuted, "mainMuted": d.mainMuted]
    }

    /// This Mac's menu keys, for setting shortcuts.
    static func shortcuts() -> [String: Any] {
        ["shortcuts": KeyMap.shortcuts.map { s -> [String: Any] in
            let d = KeyMap.defaultShortcut(s.command)
            return ["command": s.command.rawValue, "menu": s.menu, "does": s.does, "key": s.keys, "default": d.keys,
                    "changed": s.isCustom, "default_is_propresenter": d.proPresenter]
         },
         "sections": SectionHotkeys.defaults.map { d -> [String: Any] in
            let k = SectionHotkeys.key(for: d.section)
            return ["section": d.section.id, "title": d.section.title, "key": String(k).uppercased(), "default": String(d.key).uppercased(), "changed": k != d.key]
         },
         "go_to": "A section key jumps to the next start of that section in the live song (else its first); the live tool's go to <section> and section <name> do the same from a remote.",
         "fixed": "Not changeable: the clear keys (F1 to F7, F12), arrows and Space, Show mode's number keys (each macro's own key is set_object macro key), Command M (Minimize) and the Edit menu."]
    }

    // MARK: Write

    static func set(_ kind: String, _ ref: String?, _ obj: [String: Any], replace: Bool, position: Int? = nil) throws -> AssistantTools.Outcome {
        let store = Store.shared
        if kind == "presentation" {
            var json: Any = obj
            var existing: Presentation? = nil
            if let ref, !ref.isEmpty {
                existing = try AssistantTools.presentation(ref)
                if !replace { json = merge(try dict(existing!), obj) }
            }
            var d = json as? [String: Any] ?? [:]
            if let existing { d["id"] = existing.id.uuidString } else if d["id"] == nil { d["id"] = UUID().uuidString }
            var p = try decode(Presentation.self, d)
            fitNewPictures(&p, existing: existing)
            try verify(obj, try dict(p) as? [String: Any] ?? [:])
            if existing == nil, store.presentation(p.id) != nil { throw AssistantTools.ToolError(message: "A presentation with that id exists; give it as id to change it.") }
            store.update(p)
            return .init(text: text(try dict(store.presentation(p.id) ?? p)), summary: (existing == nil ? "Added " : "Changed ") + p.name)
        }
        var show = try dict(store.show) as? [String: Any] ?? [:]
        if kind == "setting" {
            guard let ref, settings.contains(where: { $0.key == ref }) else { throw AssistantTools.ToolError(message: "Settings: \(settings.map(\.key).joined(separator: ", ")).") }
            var patch: Any = obj["value"] ?? obj
            if ref == "mix" {
                // The mixer lives in the app's own preferences, not show.json.
                let d = AudioDeck.shared, m = patch as? [String: Any] ?? [:]
                func level(_ k: String) -> Float? { (m[k] as? NSNumber).map { max(0, min(1, $0.floatValue)) } }
                if let v = level("music") { d.volume = v }
                if let v = level("video") { d.videoVolume = v }
                if let v = level("main") { d.master = v }
                if let b = m["musicMuted"] as? Bool { d.musicMuted = b }
                if let b = m["videoMuted"] as? Bool { d.videoMuted = b }
                if let b = m["mainMuted"] as? Bool { d.mainMuted = b }
                return .init(text: text(mix()), summary: "Changed the mix")
            }
            if ref == "remote" {
                throw AssistantTools.ToolError(message: "remote takes only allowRemoteGoLive (true asks the operator first); ports are in setting control.")
            }
            if ref == "shortcuts" {
                // Kept in this Mac's preferences, as Settings, Shortcuts keeps them.
                let m = patch as? [String: Any] ?? [:]
                if m["reset_all"] as? Bool == true { CustomKeys.shared.resetAll() }
                var changed: [String] = []
                if let secs = m["sections"] as? [String: Any] {
                    for (id, v) in secs {
                        guard let sec = SectionHotkeys.defaults.first(where: { $0.section.id == id.lowercased() })?.section else {
                            throw AssistantTools.ToolError(message: "No section \(id). Sections: \(SectionHotkeys.defaults.map(\.section.id).joined(separator: ", ")).")
                        }
                        guard let words = v as? String else { throw AssistantTools.ToolError(message: "Give \(id) one key, such as \"Q\", or \"default\".") }
                        if words.lowercased() == "default" || words.lowercased() == "reset" { CustomKeys.shared.setSection(sec, nil); changed.append(id); continue }
                        guard words.count == 1, let k = words.first else {
                            throw AssistantTools.ToolError(message: "A section key is one key on its own, such as \"Q\" or \";\".")
                        }
                        try SectionHotkeys.setKey(k, for: sec)
                        changed.append(id)
                    }
                }
                for (name, v) in m where name != "reset_all" && name != "sections" {
                    guard let c = KeyMap.Command(rawValue: name) else {
                        throw AssistantTools.ToolError(message: "No command \(name). Commands: \(KeyMap.Command.allCases.map(\.rawValue).joined(separator: ", ")).")
                    }
                    guard let words = v as? String else { throw AssistantTools.ToolError(message: "Give \(name) a key in words, such as \"Control Shift K\", or \"default\".") }
                    if words.lowercased() == "default" || words.lowercased() == "reset" { CustomKeys.shared.set(c, nil); changed.append(name); continue }
                    guard let combo = KeyMap.Combo(spoken: words) else {
                        throw AssistantTools.ToolError(message: "\(words) names no key. Write it as Help does: \"Control Shift K\", \"Option Command 5\", \"Command Comma\".")
                    }
                    try KeyMap.setKey(combo, for: c)
                    changed.append(name)
                }
                return .init(text: text(shortcuts()), summary: m["reset_all"] as? Bool == true ? "Reset every shortcut" : "Changed shortcuts: \(changed.sorted().joined(separator: ", "))")
            }
            if ref == "recording" {
                // Kept in this Mac's preferences, beside the recordings folder.
                let b = Broadcast.shared, m = patch as? [String: Any] ?? [:]
                if let v = m["recordWithStream"] as? Bool { b.recordWithStream = v }
                if let q = m["quality"] as? String {
                    guard let quality = Broadcast.RecordQuality.named(q) else { throw AssistantTools.ToolError(message: "quality is High, Standard or Small.") }
                    guard !b.recording || quality == b.recordQuality else { throw AssistantTools.ToolError(message: "Stop recording before changing its quality.") }
                    b.recordQuality = quality
                }
                if let f = m["folder"] as? String, f != LibraryLocation.recordingsFolder.path {
                    throw AssistantTools.ToolError(message: "Change the folder with the broadcast tool's recordings_folder.")
                }
                return .init(text: text(recording()), summary: "Changed the recording options")
            }
            if ref == "videoInputs" { return try setVideoInputs(patch) }
            if ref == "cameraSettings" {
                throw AssistantTools.ToolError(message: "Camera control (Settings, Video inputs) and camera practice (Edit > Cameras) are turned on or off by the operator only.")
            }
            if ref == "control", var c = patch as? [String: Any] { for k in operatorOnlyControlKeys { c.removeValue(forKey: k) }; patch = c }
            show[ref] = replace || !(show[ref] is [String: Any]) ? patch : merge(show[ref]!, patch)
            if ref == "control", var c = show[ref] as? [String: Any] {          // never touched from here
                c["remotePassword"] = store.show.control.remotePassword
                c["allowRemoteControl"] = store.show.control.allowRemoteControl
                c["allowedHosts"] = store.show.control.allowedHosts
                c["proPresenterAPIEnabled"] = store.show.control.proPresenterAPIEnabled
                c["proPresenterAPIPort"] = store.show.control.proPresenterAPIPort
                c["directorAddress"] = store.show.control.directorAddress
                c["allowRemoteGoLive"] = store.show.control.allowRemoteGoLive
                show[ref] = c
            }
            try commit(show, check: nil)
            // Control changes made here take effect now, as an edit in Settings does (ports, MIDI, the guide
            // track and the vocal follower were only restarted by the Settings screens).
            if ref == "control" { ControlServices.shared.settingsChanged() }
            return .init(text: text(redact(ref, (try dict(store.show) as? [String: Any])?[ref] ?? NSNull())), summary: "Changed \(ref)")
        }
        let key = try collectionKey(kind)
        var list = show[key] as? [[String: Any]] ?? []
        var obj = obj
        if kind == "message" { aliasMessageLook(obj, ref: ref, in: list, show: &show) }
        if kind == "macro", let k = obj["key"] {
            // Checked as Edit, Macros checks a recorded key, and stored in its one form ("q", "F8").
            let id = ref.flatMap { r in (try? find(list, r, kind: kind)).flatMap { UUID(uuidString: list[$0]["id"] as? String ?? "") } }
                ?? (obj["id"] as? String).flatMap(UUID.init(uuidString:)) ?? UUID()
            if k is NSNull || (k as? String)?.trimmingCharacters(in: .whitespaces).isEmpty == true || (k as? String)?.lowercased() == "none" {
                obj["key"] = NSNull()
            } else if let words = k as? String {
                obj["key"] = try MacroKeys.named(words, for: id, in: Store.shared.show.macros)
            } else {
                throw AssistantTools.ToolError(message: "key is one key in words, such as \"Q\" or \"F8\", or null to clear it.")
            }
        }
        if kind == "camera" { try CameraTools.checkObjectChange(adding: ref?.isEmpty ?? true, obj) }
        var id: String
        var added = false
        if let ref, !ref.isEmpty {
            let i = try find(list, ref, kind: kind)
            id = list[i]["id"] as? String ?? ""
            var next = replace ? obj : (merge(list[i], obj) as? [String: Any] ?? obj)
            next["id"] = id
            list[i] = next
        } else {
            // A new theme, lower third or message style starts from the brand, as Design's + does; the fields given
            // are put on that.
            var next = (try? brandStart(kind, obj)) ?? obj
            // Canonical (upper case) form, as the library stores ids, so a lower case copy of one is caught below.
            id = (next["id"] as? String).flatMap { UUID(uuidString: $0)?.uuidString } ?? UUID().uuidString
            if list.contains(where: { ($0["id"] as? String) == id }) { throw AssistantTools.ToolError(message: "A \(kind) with that id exists; give it as id to change it.") }
            next["id"] = id
            list.append(next)
            added = true
        }
        // A place in the list, 1 based.
        if let position, let at = list.firstIndex(where: { ($0["id"] as? String) == id }) {
            let item = list.remove(at: at)
            list.insert(item, at: max(0, min(position - 1, list.count)))
        }
        show[key] = list
        try commit(show, check: (key, id), patch: obj)
        let saved = ((try dict(store.show) as? [String: Any])?[key] as? [[String: Any]] ?? []).first { ($0["id"] as? String) == id } ?? [:]
        return .init(text: text(saved), summary: (added ? "Added \(kind) " : "Changed \(kind) ") + label(saved))
    }

    /// A new theme, lower third or message style in the brand's fonts and colours, with the given fields merged in;
    /// nil for other kinds or a library with no brand.
    static func brandStart(_ kind: String, _ obj: [String: Any]) throws -> [String: Any]? {
        let brand = Store.shared.show.brand, name = obj["name"] as? String
        guard !brand.isEmpty else { return nil }
        let base: Any
        switch kind {
        case "theme": base = try dict(brand.theme(named: name ?? "Theme"))
        case "message_style": base = try dict(brand.messageStyle(named: name ?? "Message style"))
        case "lower_third": base = try dict(brand.lowerThird(LowerThird(name: name ?? "Lower third")))
        default: return nil
        }
        var d = merge(base, obj) as? [String: Any]
        d?.removeValue(forKey: "id")
        if obj["id"] != nil { d?["id"] = obj["id"] }
        return d
    }

    /// A message's look fields (style, box, fill) as older connectors and copies wrote them are its style's now:
    /// they are written to the style the message picks (the one the patch gives in styleID, else its own), and
    /// the message's fields follow from it when the show settles. A new message naming no style keeps them on
    /// itself, and joins a style that looks the same or gets one of its own.
    static func aliasMessageLook(_ obj: [String: Any], ref: String?, in list: [[String: Any]], show: inout [String: Any]) {
        let look = obj.filter { ["style", "box", "fill"].contains($0.key) }
        guard !look.isEmpty else { return }
        let own = ref.flatMap { r in (try? find(list, r, kind: "message")).map { list[$0]["styleID"] as? String } } ?? nil
        guard let styleID = (obj["styleID"] as? String) ?? own,
              var styles = show["messageStyles"] as? [[String: Any]],
              let j = styles.firstIndex(where: { ($0["id"] as? String)?.caseInsensitiveCompare(styleID) == .orderedSame }) else { return }
        for (k, v) in look { styles[j][k] = styles[j][k].map { merge($0, v) } ?? v }
        show["messageStyles"] = styles
    }

    /// Decodes the edited show and saves it the way the UI does. The decoders are lenient (a bad entry is
    /// left out), so a change that would drop anything is refused instead of saved.
    static func commit(_ show: [String: Any], check: (key: String, id: String)?, patch: [String: Any]? = nil, removingCamera: UUID? = nil) throws {
        let store = Store.shared
        let new: ShowConfig
        do { new = try decode(ShowConfig.self, show) } catch { throw AssistantTools.ToolError(message: "That doesn't fit: \(describe(error))") }
        let after = try dict(new) as? [String: Any] ?? [:]
        let before = try dict(store.show) as? [String: Any] ?? [:]
        for c in collections {
            let want = (show[c.key] as? [Any])?.count ?? 0
            let got = (after[c.key] as? [Any])?.count ?? 0
            // More is fine: a message with a look no style has gets a style of its own when the show settles.
            if got < want || (got > want && c.key != "messageStyles") {
                let why = check.map { $0.key == c.key } == true ? "the \(c.kind) doesn't fit the stored shape (read one with get_object for the shape)" : "it would drop \(want - got) \(c.kind)(s)"
                throw AssistantTools.ToolError(message: "Not saved: \(why).")
            }
            _ = before
        }
        if let check {
            guard let saved = (after[check.key] as? [[String: Any]] ?? []).first(where: { ($0["id"] as? String) == check.id }) else {
                throw AssistantTools.ToolError(message: "Not saved: it doesn't fit the stored shape.")
            }
            if let patch { try verify(patch, saved) }
        }
        store.editShow { s in
            var n = new
            n.lookID = s.lookID                       // what is live is the live tool's job
            n.directorLinks = s.directorLinks
            n.control.remotePassword = s.control.remotePassword
            n.control.allowRemoteControl = s.control.allowRemoteControl
            n.control.allowedHosts = s.control.allowedHosts
            n.control.proPresenterAPIEnabled = s.control.proPresenterAPIEnabled
            n.control.proPresenterAPIPort = s.control.proPresenterAPIPort
            n.control.directorAddress = s.control.directorAddress
            // Camera control's switch, which cameras there are, and each camera's address, video input and switch
            // macro are the operator's: a change from here can rename a camera or change its travel time and speed,
            // never add one, point one elsewhere, relink it or turn camera control on. Removing one is
            // `delete(kind: camera)`, after the operator says yes.
            n.cameraSettings = s.cameraSettings
            let kept = removingCamera.map { id in s.cameras.filter { $0.id != id } } ?? s.cameras
            n.cameras = CameraTools.keepOperatorCameras(n.cameras, was: kept)
            // The cameras' presets change only through camera_preset, which talks to the camera too.
            n.cameraPresets = s.cameraPresets
            s = n
        }
    }

    /// The lenient decoders skip a field they don't know and default one of the wrong type, which would
    /// save a change that quietly did nothing. Every field given must come back as given.
    /// A picture added to a slide here shows whole in its box, as one placed in the editor or with
    /// place_media does, unless the JSON gives its media an adjust of its own (scaling fill to cover the box).
    static func fitNewPictures(_ p: inout Presentation, existing: Presentation?) {
        let old = Set((existing?.groups ?? []).flatMap { $0.slides.flatMap { $0.elements.map(\.id) } })
        for g in p.groups.indices {
            for s in p.groups[g].slides.indices {
                for e in p.groups[g].slides[s].elements.indices {
                    let el = p.groups[g].slides[s].elements[e]
                    guard el.kind == .media, !old.contains(el.id), var m = el.media, m.adjust == nil else { continue }
                    m.fitWhole()
                    p.groups[g].slides[s].elements[e].media = m
                }
            }
        }
    }

    static func verify(_ patch: [String: Any], _ saved: [String: Any], at path: String = "") throws {
        var unknown: [String] = [], wrong: [String] = []
        for (k, v) in patch where k != "id" {
            let here = path.isEmpty ? k : path + "." + k
            guard let s = saved[k] else { if !(v is NSNull) { unknown.append(here) }; continue }
            if let pv = v as? [String: Any] {
                guard let sv = s as? [String: Any] else { wrong.append(here); continue }
                do { try verify(pv, sv, at: here) } catch let e as AssistantTools.ToolError { throw e }
            } else if let pa = v as? [Any] {
                guard let sa = s as? [Any], sa.count == pa.count else { wrong.append(here); continue }
            } else if !same(v, s) { wrong.append(here) }
        }
        if !unknown.isEmpty {
            throw AssistantTools.ToolError(message: "Not saved: unknown field \(unknown.joined(separator: ", ")). Fields here: \(saved.keys.sorted().joined(separator: ", ")).")
        }
        if !wrong.isEmpty {
            throw AssistantTools.ToolError(message: "Not saved: \(wrong.joined(separator: ", ")) didn't take (wrong type or value). Read one with get_object for the shape.")
        }
    }
    static func same(_ a: Any, _ b: Any) -> Bool {
        if let x = a as? NSNumber, let y = b as? NSNumber { return abs(x.doubleValue - y.doubleValue) < 1e-9 || x == y }
        if let x = a as? String, let y = b as? String {
            if x == y { return true }
            if let dx = ISO8601DateFormatter().date(from: x), let dy = ISO8601DateFormatter().date(from: y) { return abs(dx.timeIntervalSince(dy)) < 1 }
            return x.caseInsensitiveCompare(y) == .orderedSame && UUID(uuidString: x) != nil
        }
        return (a as? NSObject)?.isEqual(b) ?? false
    }

    static func describe(_ e: Error) -> String {
        switch e {
        case DecodingError.keyNotFound(let k, let c): return "\(path(c.codingPath + [k])) is missing"
        case DecodingError.typeMismatch(_, let c), DecodingError.valueNotFound(_, let c): return "\(path(c.codingPath)): \(c.debugDescription)"
        case DecodingError.dataCorrupted(let c): return "\(path(c.codingPath)): \(c.debugDescription)"
        default: return e.localizedDescription
        }
    }
    static func path(_ p: [CodingKey]) -> String { p.map { $0.intValue.map { "[\($0)]" } ?? $0.stringValue }.joined(separator: ".") }

    // MARK: Delete

    static func delete(_ kind: String, _ ref: String, confirm: (String) async -> Bool) async throws -> AssistantTools.Outcome {
        let store = Store.shared, live = Live.shared
        if kind == "presentation" {
            let p = try AssistantTools.presentation(ref)
            if live.slide?.presentationID == p.id || live.announcement?.presentationID == p.id {
                throw AssistantTools.ToolError(message: "\(p.name) is on screen now. Clear it first.")
            }
            store.delete(p.id)
            return .init(text: "Moved to the Trash.", summary: "Deleted \(p.name)")
        }
        let key = try collectionKey(kind)
        var show = try dict(store.show) as? [String: Any] ?? [:]
        var list = show[key] as? [[String: Any]] ?? []
        let i = try find(list, ref, kind: kind)
        let id = list[i]["id"] as? String ?? ""
        let name = label(list[i])
        if kind == "camera", !(await confirm("Let Claude remove the camera \(name)? Its login stays in the Keychain until it is added again or cleared.")) {
            return .init(text: "The operator said no. \(name) was kept.", summary: "Kept the camera \(name)")
        }
        if kind == "look", UUID(uuidString: id) == store.show.lookID { throw AssistantTools.ToolError(message: "\(name) is the live look. Switch looks first.") }
        if kind == "playlist", let u = UUID(uuidString: id), live.slide?.playlistID == u || live.announcement?.playlistID == u {
            throw AssistantTools.ToolError(message: "\(name) is on screen now.")
        }
        list.remove(at: i)
        show[key] = list
        if kind == "message_style", let u = UUID(uuidString: id) {
            // Its messages move to the first other style, so none is left without a look.
            let using = store.show.messages(styled: u)
            if !using.isEmpty {
                if let up = live.message, using.contains(where: { $0.id == up.id }) {
                    throw AssistantTools.ToolError(message: "\(name) is on screen now in \(using.first { $0.id == up.id }?.name ?? "a message"). Take the message down first.")
                }
                guard let next = list.first?["id"] as? String else {
                    throw AssistantTools.ToolError(message: "\(name) is the only message style and \(using.count) message(s) use it. Add another style first.")
                }
                show["messages"] = (show["messages"] as? [[String: Any]] ?? []).map { m in
                    var m = m
                    if (m["styleID"] as? String) == id { m["styleID"] = next }
                    return m
                }
            }
        }
        try commit(show, check: nil, removingCamera: kind == "camera" ? UUID(uuidString: id) : nil)
        return .init(text: "Deleted.", summary: "Deleted \(kind) \(name)")
    }
}
