import Foundation

/// Text commands, shared by TCP, UDP, RossTalk, OSC and HTTP. Help, Remote Commands lists them for operators
/// (RemoteCommands.swift); every word there is checked against this parser by the self-tests.
///
///     next | prev | previous | back
///     go to <command or section>             (go to slide 3, go to the bridge)
///     next item | prev item
///     clear [all] | clear slide|media|props|audio|messages|announcements|logo|stage|input
///     logo
///     bible <reference>                      (KJV slides, first one shown)
///     camera [name] | ndi [source]           (a live source on the video input layer; add "on media" for the media layer)
///     preset <name|number> on <camera> [then switch [after N]]   (a PTZ camera to a preset; CameraCueWords)
///     ptz stop [<camera>]                    (stop one PTZ camera moving, or every one)
///     ptz follow off [<camera>]              (stop Follow a person; only Show's buttons start it)
///     window <app>                           (another app's window on the media layer; add "on input" for the video input layer)
///     clear input                            (the video input layer; also "clear video input", "clear camera")
///     look <name>      (also looks, and mode, the old word)
///     macro <name>     (also macros)
///     props <name>     (also prop, and overlay or overlays, the old words; toggles)
///     message <name> key=value;key=value     (one token: message <name> <value>)
///     hide message | hide stage
///     stage message <text> | stage <text>
///     show mode [on|off|toggle] | edit mode | show|edit [page] (the operator window, as in CueStack)
///     stream [live|setup|close]              (the Stream panel over Show or Edit)
///     setup [page] | settings [page] | help [remote commands]   (Settings and Help windows)
///     edit macro <name>                      (the macro editor, Edit mode's Macros workspace)
///     open live [presentation|announcement]  (open what is live in the slide grid, as Command L)
///     reveal [in library]                    (the open presentation in the Library, as Option Command L)
///     timer start|stop|reset|restart <name>  (also timers)
///     section <name>                         (also group, the old word)
///     slide <n>                              (1 based, live or focused presentation)
///     item <n> [slide <m>]                   (1 based, focused or first playlist)
///     playlist <name> item <n> [slide <m>]   (a spot in a named playlist)
///     media <name>                           (a media bin item, or a YouTube tab video by title)
///     canvas <canvas> <media>                (a media bin item on a canvas)
///     canvas <canvas> clear                  (back to the main media layer)
///     presentation <name> [<n>]
///     pause | play | resume                  (media)
///     record [on|off|toggle|start|stop]      (also rec; OSC /record/on, /record/off, /record/toggle)
///     start recording | stop recording
///     stream start|stop|toggle               (going live; OSC /stream/start, /stream/stop, /stream/toggle)
///     go live | end stream | start stream | stop stream
///     ("stream on|off" turns streaming on this Mac on or off, the Stream panel's Turn on; it doesn't go live)
///     view monitors|service|playlists|media|audio|bibles|youtube|panel|mixer [on|off|toggle]   (ViewCommands)
///     view design <section> [open|fold|toggle]   (a Design sidebar section)
///     customize show [done] | screens identify | screens reopen | key <command>
///
/// Going live from a remote needs Settings, Control, Network, "Let remotes go live" (TextCommand.run).
/// Case insensitive. Names match exactly first, then by prefix; a UUID
/// matches by id.
@MainActor
enum CommandParser {
    static func parse(_ text: String) -> [Action] {
        // Everyday phrasings for the music, in the order people say them.
        switch text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "stop music", "stop the music", "fade music", "fade out music", "fade the music": return [.stopAudio]
        case "next track", "next song in the music", "skip track": return [.nextTrack]
        case "start recording", "start record", "record start", "recording on": return [.record(true)]
        case "stop recording", "stop record", "record stop", "recording off", "end recording": return [.record(false)]
        case "toggle recording", "recording toggle": return [.record(nil)]
        case "go live", "start stream", "start streaming", "stream start", "golive": return [.stream(true)]
        case "end stream", "stop stream", "stop streaming", "end the stream", "stream stop", "stream end": return [.stream(false)]
        case "toggle stream", "toggle streaming", "stream toggle": return [.stream(nil)]
        default: break
        }
        let line = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let first = line.split(whereSeparator: \.isWhitespace).first else { return [] }
        let head = first.lowercased()
        let rest = String(line.dropFirst(first.count)).trimmingCharacters(in: .whitespaces)
        let lower = rest.lowercased()
        let words = lower.split(whereSeparator: \.isWhitespace).map(String.init)
        let store = Store.shared
        let live = Live.shared

        // The operator window's switches: view <part> [on|off|toggle], customize show, screens identify|reopen, key <command>.
        if let a = ViewCommands.parse(head: head, rest: lower) { return a }
        // A PTZ camera to a preset (then switch to it), or stopped: preset <name> on <camera> [then switch [after N]],
        // ptz stop [<camera>] (CameraCueWords).
        if let a = CameraCueWords.parse(head: head, rest: rest) { return a }

        switch head {
        case "next", "go":
            // "go to slide 3", "go to the bridge"
            if head == "go", lower.hasPrefix("to ") {
                var target = String(rest.dropFirst(3)).trimmingCharacters(in: .whitespaces)
                if target.lowercased().hasPrefix("the ") { target = String(target.dropFirst(4)) }
                let inner = parse(target)
                return inner.isEmpty && !target.isEmpty ? [.triggerGroup(name: target)] : inner
            }
            switch lower {
            case "", "slide": return [.next]
            case "item", "song": return [.nextItem]
            default: return []
            }
        case "prev", "previous", "back":
            switch lower {
            case "", "slide": return [.previous]
            case "item", "song": return [.previousItem]
            default: return []
            }
        case "clear":
            switch lower {
            case "", "all", "everything": return [.clearAll]
            case "slide", "slides", "text", "lyrics": return [.clear(.slide)]
            case "media", "video", "background": return [.clear(.media)]
            case "input", "video input", "videoinput", "video_input", "camera", "cameras", "inputs", "video inputs": return [.clear(.videoInput)]
            case "audio", "music": return [.stopAudio]      // the music only; video and pictures stay
            case "props", "prop", "overlays", "overlay": return [.clear(.props)]
            case "messages", "message": return [.clear(.messages)]
            case "announcements", "announcement": return [.clear(.announcements)]
            case "logo", "to logo": return [.clearToLogo]
            case "stage", "stage message": return [.hideStageMessage]
            default: return []
            }
        case "logo":
            return rest.isEmpty ? [.clearToLogo] : []
        case "record", "rec", "recording":
            // A button that sends 1 on press ("record 1") starts; a toggle flips.
            switch lower {
            case "", "on", "start", "1", "true", "yes": return [.record(true)]
            case "off", "stop", "0", "false", "no", "end": return [.record(false)]
            case "toggle": return [.record(nil)]
            default: return []
            }
        case "bible", "scripture", "verse":
            // bible John 3:16, or bible KJV/WEB John 3:16 for versions side by side: make the passage's slides
            // and show the first. Without versions it uses the ones last picked in the Bible panel.
            let (names, ref) = BibleTools.splitVersions(rest)
            guard let versions = try? BibleLibrary.shared.versions(names.isEmpty ? BibleLibrary.shared.lastUsed : names),
                  let passages = try? versions[0].passages(ref) else { return [] }
            let p = BibleTools.save(Bible.presentation(passages, versions: names.isEmpty ? [versions[0]] : versions), addToService: false)
            return [.triggerSlide(presentation: p.id, index: 0)]
        case "music", "audio":
            // music <playlist> | music next | music stop
            switch lower {
            case "next", "skip": return [.nextTrack]
            case "stop", "off", "fade", "fade out": return [.stopAudio]
            default:
                return find(store.show.audioPlaylists, rest, name: \.name, id: \.id).map { [.playAudioPlaylist($0.id)] } ?? []
            }
        case "media":
            // media <name>: a media bin item on its layer, or else a video in Show's YouTube tab by its title (those
            // are kept apart from the bin since the tab became their home).
            let youtube = store.show.youtube.filter(\.fileExists)
            return store.show.media.first { $0.name.caseInsensitiveCompare(rest) == .orderedSame }
                .map { [.playMedia($0)] }
                ?? find(store.show.media, rest, name: \.name, id: \.id).map { [.playMedia($0)] }
                ?? find(youtube, rest, name: \.title, id: \.id).map { [.playMedia($0.media)] } ?? []
        case "canvas":
            // canvas <canvas name> <media name> | canvas <canvas name> clear. The canvas name is the longest
            // match at the start, so names with spaces work.
            let byLength = store.show.canvases.sorted { $0.name.count > $1.name.count }
            guard let c = byLength.first(where: { lower.hasPrefix($0.name.lowercased()) }) else { return [] }
            let what = String(rest.dropFirst(c.name.count)).trimmingCharacters(in: .whitespaces)
            if ["", "clear", "off", "main", "stop"].contains(what.lowercased()) { return [.canvasMedia(canvas: c.id, media: nil)] }
            let m = store.show.media.first { $0.name.caseInsensitiveCompare(what) == .orderedSame } ?? find(store.show.media, what, name: \.name, id: \.id)
            return m.map { [.canvasMedia(canvas: c.id, media: $0)] } ?? []
        case "span":
            // span <canvas name> [on|off|toggle]: one picture across the canvas's screens, or each screen its own.
            let byLength = store.show.canvases.sorted { $0.name.count > $1.name.count }
            guard let c = byLength.first(where: { lower.hasPrefix($0.name.lowercased()) }) ?? (store.show.canvases.count == 1 ? store.show.canvases.first : nil)
            else { return [] }
            let named = lower.hasPrefix(c.name.lowercased())
            let what = (named ? String(rest.dropFirst(c.name.count)) : rest).trimmingCharacters(in: .whitespaces).lowercased()
            switch what {
            case "on", "across", "yes": return [.spanCanvas(canvas: c.id, on: true)]
            case "off", "separate", "each", "no": return [.spanCanvas(canvas: c.id, on: false)]
            case "", "toggle": return [.spanCanvas(canvas: c.id, on: nil)]
            default: return []
            }
        case "playlist":
            // playlist <name> item <n> [slide <m>]: a spot in a named playlist
            guard let m = rest.range(of: #"^(.+?)\s+item\s+(\d+)(?:\s+slide\s+(\d+))?$"#, options: [.regularExpression, .caseInsensitive]) else { return [] }
            let parts = String(rest[m]).components(separatedBy: .whitespaces).filter { !$0.isEmpty }
            guard let itemAt = parts.lastIndex(where: { $0.lowercased() == "item" }),
                  let n = Int(parts[itemAt + 1]), n >= 1 else { return [] }
            let name = parts[..<itemAt].joined(separator: " ")
            let slide = parts.count > itemAt + 3 ? (Int(parts[itemAt + 3]) ?? 1) : 1
            guard let pl = find(store.show.playlists, name, name: \.name, id: \.id), n <= pl.items.count, slide >= 1 else { return [] }
            return [.triggerPlaylistItem(playlist: pl.id, item: n - 1, slide: slide - 1)]
        case "ndi", "camera", "input", "window", "app":
            // camera [name] and ndi [source] go on the video input layer, under the media, where Clear All leaves
            // them; window <app> goes on the media layer. "on media" or "on input" at the end picks the layer.
            let kind = head == "ndi" ? "ndi" : (head == "window" || head == "app") ? "window" : "camera"
            let (source, layer) = layerSuffix(rest)
            let input = layer.map { $0 == .videoInput } ?? (kind != "window")
            return (try? AssistantTools.mediaRef(kind + " " + source)).map { [input ? .playVideoInput($0) : .playMedia($0)] } ?? []
        // The words on the buttons (Looks, Macros, Props) work, and so do the older ones (mode, overlay).
        case "look", "looks", "mode":
            return find(store.show.looks, rest, name: \.name, id: \.id).map { [.setLook($0.id)] } ?? []
        case "macro", "macros":
            return find(store.show.macros, rest, name: \.name, id: \.id).map { [.macro($0.id)] } ?? []
        case "prop", "props", "overlay", "overlays":
            return find(store.show.props, rest, name: \.name, id: \.id).map { [.toggleProp($0.id)] } ?? []
        case "message":
            if lower == "hide" || lower == "clear" { return [.hideMessage] }
            return message(rest)
        case "hide":
            switch lower {
            case "message", "messages": return [.hideMessage]
            case "stage", "stage message": return [.hideStageMessage]
            default: return []
            }
        case "stage":
            // stage layout <name>: that layout on every stage screen
            if words.first?.lowercased() == "layout" {
                var name = words.dropFirst().joined(separator: " ")
                // stage layout <name> on <screen>: one stage screen only
                var screen: UUID? = nil
                if let r = name.range(of: " on ", options: [.caseInsensitive, .backwards]) {
                    let sname = String(name[r.upperBound...])
                    if let s = store.show.screens.first(where: { $0.name.caseInsensitiveCompare(sname) == .orderedSame }) {
                        screen = s.id
                        name = String(name[..<r.lowerBound])
                    }
                }
                return find(store.show.stageLayouts, name, name: \.name, id: \.id).map { [.setStageLayout(screen: screen, layout: $0.id)] } ?? []
            }
            // stage message <text>, as the Stage tab says it; stage <text> as before.
            if words.first == "message" {
                let text = String(rest.dropFirst("message".count)).trimmingCharacters(in: .whitespaces)
                return text.isEmpty ? [.hideStageMessage] : [.stageMessage(text)]
            }
            return rest.isEmpty ? [.hideStageMessage] : [.stageMessage(rest)]
        case "show", "edit", "stream", "setup", "engineer", "broadcast", "operator", "programmer":
            // stream start|stop|toggle goes live or ends the stream; an OSC button's 1 after it is ignored.
            if head == "stream", let w = words.first, words.count <= 2, words.count == 1 || Double(words[1]) != nil {
                switch w {
                case "start": return [.stream(true)]
                case "stop", "end": return [.stream(false)]
                case "toggle": return [.stream(nil)]
                default: break
                }
            }
            // show mode [on|off|toggle], edit mode (named as in CueStack).
            // The modes by name, each with an optional page (the older names still work):
            //   show [clock|messages|timers|stage|props|macros]
            //   edit [slides|design|macros|timers|messages|props|stage|service|library|clock] (timers and messages: Timers)
            //   edit timer|message|prop|macro <name>: that one's editor
            //   edit design [looks|themes|stage layouts|lower thirds|canvases|window|back]
            //   stream [on|off|live|setup|close] (the Stream panel) | setup [video out|video in|audio|midi|network|sync]
            let mode: UIState.Mode? = words.first == "mode" ? nil : UIState.Mode.named(head)
            if let mode {
                let page = words.joined(separator: " ")
                DispatchQueue.main.async { MainActor.assumeIsolated {
                    let ui = UIState.shared
                    switch mode {
                    case .operate:
                        ui.mode = .operate
                        if page == "clock" || page == "schedule" { ui.clockPanel = true }
                        // show messages|timers|stage|props|macros|cameras: that tab of the operator panel (Cameras
                        // only while camera control is on).
                        if let t = UIState.ShowTab.named(page), ui.shows(t.gate), t.available { ui.showTab = t }
                        // show tabs <names, in order> | show reset tabs: the operator tabs' order.
                        if ["reset tabs", "tabs reset", "reset tab order"].contains(page) { ui.showTabOrder = UIState.ShowTab.allCases }
                        if page.hasPrefix("tabs "), let o = TabOrder.parse(String(page.dropFirst(5)), named: UIState.ShowTab.named) { ui.showTabOrder = o }
                    case .program:
                        ui.mode = .program
                        switch page {
                        case "slides": ui.sidebar = .playlists; ui.editTab = .slides
                        case "macros": ui.editMacro(nil)
                        case "clock", "schedule": ui.sidebar = .playlists; ui.editTab = .slides; ui.editDrawer = .clock; ui.editDrawerOff = false
                        // The old Timers and messages workspace's words open Timers, its first part.
                        case "tools", "screens", "timers and messages", "timers", "timer": ui.editTimer(nil)
                        case "messages", "message": ui.messageFilter = .all; ui.editMessage(nil)
                        case "stage", "stage messages", "stage message": KeyMap.openStage()
                        case "phrases", "quick phrases", "stage phrases": ui.editStagePhrases()
                        case "props", "prop", "overlays", "overlay": ui.editProp(nil)
                        // edit cameras: the Cameras tab, while camera control is on.
                        case "cameras", "ptz", "ptz cameras": CamerasTabState.open(nil)
                        // edit camera <name>: the Cameras tab on that camera.
                        case _ where page.hasPrefix("camera "):
                            CamerasTabState.open(Store.shared.show.camera(named: String(page.dropFirst("camera ".count)))?.id)
                        case "reset tabs", "tabs reset", "reset tab order": ui.editTabOrder = UIState.EditTab.allCases
                        // edit tabs <names, in order>: Edit's tab order.
                        case _ where page.hasPrefix("tabs "):
                            if let o = TabOrder.parse(String(page.dropFirst(5)), named: UIState.EditTab.named) { ui.editTabOrder = o }
                        case "design window", "design separate window": DesignWindow.open(); DesignWindow.popOut()
                        case "design back", "design here": DesignWindow.bringBack()
                        case _ where page.hasPrefix("timer "):
                            // edit timer <name>: the one timer editor, Edit mode's Timers tab, on that timer.
                            let name = String(page.dropFirst("timer ".count))
                            ui.editTimer(find(Store.shared.show.timers, name, name: \.name, id: \.id)?.id)
                        case _ where page.hasPrefix("message "):
                            let name = String(page.dropFirst("message ".count))
                            ui.editMessage(find(Store.shared.show.messages, name, name: \.name, id: \.id)?.id)
                        case _ where page.hasPrefix("prop ") || page.hasPrefix("overlay "):
                            // edit prop <name>: Design, on that prop.
                            let name = String(page.drop(while: { $0 != " " }).dropFirst())
                            ui.editProp(find(Store.shared.show.props, name, name: \.name, id: \.id)?.id)
                        case _ where page.hasPrefix("macro "):
                            // edit macro <name>: the one macro editor, on that macro.
                            let name = String(page.dropFirst("macro ".count))
                            if let m = find(Store.shared.show.macros, name, name: \.name, id: \.id) { ui.editMacro(m.id) } else { ui.editMacro(nil) }
                        default:
                            // edit design [looks|themes|stage layouts|lower thirds|canvases], or one of those alone.
                            let section = page.hasPrefix("design") ? String(page.dropFirst(6)).trimmingCharacters(in: .whitespaces) : page
                            if page.hasPrefix("design") || DesignWindow.Pick.named(section) != nil {
                                DesignWindow.open(DesignWindow.Pick.named(section))
                            } else if let m = UIState.SidebarMode.allCases.first(where: { $0.rawValue.lowercased() == page }) {
                                ui.sidebar = m; ui.editTab = .slides
                            }
                        }
                    case .broadcast:
                        if page == "on" || page == "off" { Broadcast.shared.enabled = page == "on"; return }
                        // stream close|hide closes the panel; the stream itself carries on.
                        if ["close", "hide", "panel off"].contains(page) { ui.streamPanel = false; return }
                        ui.openStream(UIState.BroadcastPage.allCases.first { $0.rawValue.lowercased() == page })
                    case .engineer:
                        // Setup's pages are in Settings now: setup [video out|video in|audio|midi|network|sync] opens
                        // the Settings page that holds it.
                        let p = page.isEmpty ? nil : UIState.EngineerPage.allCases.first { $0.rawValue.lowercased().hasPrefix(page) }
                        ui.openSetup(p ?? ui.engineerPage)
                    }
                } }
                switch mode {
                case .operate: return [.showMode(true)]
                case .program: return [.showMode(false)]
                default: return [.wait(0)]   // done above; a step that does nothing, so the reply isn't "unknown command"
                }
            }
            guard words.first == "mode" else { return [] }
            let w = words.dropFirst().first
            if head == "edit" { return w == nil ? [.showMode(false)] : [] }
            switch w {
            case nil, "on", "1", "true", "yes": return [.showMode(true)]
            case "off", "0", "false", "no": return [.showMode(false)]
            case "toggle": return [.showMode(nil)]
            default: return []
            }
        case "previews":
            // The Outputs previews, in Show and Edit alike: which screens they show and how tall they are.
            //   previews all | only <screen> | add <screen> | remove <screen> | bigger | smaller | reset | <points>
            let w = words.first?.lowercased() ?? ""
            let name = words.dropFirst().joined(separator: " ")
            DispatchQueue.main.async { MainActor.assumeIsolated { previews(w, name) } }
            return [.wait(0)]   // done above; a step that does nothing, so the reply isn't "unknown command"
        case "open", "reveal":
            // open live [presentation|announcement] and reveal [in library]: what Command L, Shift Command L and
            // Option Command L do (KeyMap), in the operator window.
            let c: KeyMap.Command?
            switch (head, lower) {
            case ("open", "live"), ("open", "live presentation"): c = .showLivePresentation
            case ("open", "live announcement"): c = .showLiveAnnouncement
            case ("reveal", ""), ("reveal", "in library"): c = .revealInLibrary
            default: c = nil
            }
            guard let c else { return [] }
            DispatchQueue.main.async { MainActor.assumeIsolated { KeyMap.perform(c) } }
            return [.wait(0)]   // done above; a step that does nothing, so the reply isn't "unknown command"
        case "timer", "timers":
            guard let verb = words.first else { return [] }
            let name = String(rest.dropFirst(verb.count)).trimmingCharacters(in: .whitespaces)
            let timers = store.show.timers
            let t = name.isEmpty ? (timers.count == 1 ? timers.first : nil)
                                 : find(timers, name, name: \.name, id: \.id)
            guard let t else { return [] }
            switch verb {
            case "start": return [.startTimer(t.id)]
            case "stop", "pause": return [.stopTimer(t.id)]
            case "reset": return [.resetTimer(t.id)]
            case "restart": return [.resetTimer(t.id), .startTimer(t.id)]
            default: return []
            }
        case "group", "section":
            guard !rest.isEmpty else { return [] }
            return [.triggerGroup(name: groupName(rest) ?? rest)]
        case "slide":
            guard words.count == 1, let n = Int(words[0]), n >= 1,
                  let pid = live.slide?.presentationID ?? live.focusPresentationID,
                  let p = store.presentation(pid), n <= p.ordered().count else { return [] }
            return [.triggerSlide(presentation: pid, index: n - 1)]
        case "item":
            // item <n> [slide <m>]
            guard let n = words.first.flatMap({ Int($0) }), n >= 1 else { return [] }
            var slide = 1
            if words.count == 3, words[1] == "slide", let m = Int(words[2]), m >= 1 { slide = m }
            else if words.count == 2, let m = Int(words[1]), m >= 1 { slide = m }
            else if words.count != 1 { return [] }
            guard let pl = store.playlist(live.focusPlaylistID) ?? store.numberedPlaylists.first,
                  n <= pl.items.count else { return [] }
            return [.triggerPlaylistItem(playlist: pl.id, item: n - 1, slide: slide - 1)]
        case "presentation", "song":
            return presentation(rest)
        case "settings", "preferences":
            // settings [screens|ports|inputs|audio|control|midi|network|sync|connections|library|general|shortcuts]
            // Settings' old Timers, messages and props page: settings items|timers|messages|props opens where they
            // are changed now, in Edit mode.
            if ["items", "timers", "timer", "messages", "message", "props", "prop", "overlays", "timers and messages",
                "timers, messages, props", "timers, messages and props"].contains(lower) {
                DispatchQueue.main.async { MainActor.assumeIsolated { _ = UIState.shared.openShowItems(lower) } }
                return [.wait(0)]
            }
            let home = SettingsView.Page.named(lower) ?? (lower.isEmpty ? (page: SettingsView.Page.video, tab: nil) : nil)
            guard let home else { return [] }
            DispatchQueue.main.async { MainActor.assumeIsolated { UIState.shared.openSettings(home.page, tab: home.tab) } }
            return [.wait(0)]
        case "help":
            // help [keys|remote commands]: the Help window on that page.
            let tab: HelpView.Tab? = lower.isEmpty || lower == "keys" ? .keys : lower.hasPrefix("remote") || lower == "commands" ? .remote : nil
            guard let tab else { return [] }
            DispatchQueue.main.async { MainActor.assumeIsolated { UIState.shared.openHelp(tab) } }
            return [.wait(0)]
        case "pause":
            return rest.isEmpty || lower == "media" ? [.pauseMedia] : []
        case "play", "resume":
            return rest.isEmpty || lower == "media" ? [.resumeMedia] : []
        default:
            return []
        }
    }

    /// True when `text` would go live (stream start, go live, a stream toggle). Parsed only for the commands
    /// that can, since parsing others has effects of its own (a Bible passage is made into slides as it's read).
    /// previews <word> [screen]: the screens the Outputs previews show (kept between launches) or their height.
    @MainActor static func previews(_ word: String, _ name: String) {
        let ui = UIState.shared
        let screens = Store.shared.show.screens.filter(\.enabled)
        var hidden = Set((UserDefaults.standard.string(forKey: OutputPreviews.hiddenKey) ?? "").split(separator: ",").map(String.init))
        let screen = find(screens, name, name: \.name, id: \.id)
        switch word {
        case "all", "every": hidden = []
        case "only": guard let screen else { return }; hidden = Set(screens.filter { $0.id != screen.id }.map(\.id.uuidString))
        case "add", "show": guard let screen else { return }; hidden.remove(screen.id.uuidString)
        case "remove", "hide": guard let screen else { return }; hidden.insert(screen.id.uuidString)
        case "bigger", "taller": ui.outputsHeight = min(900, ui.outputsHeight + 60); return
        case "smaller", "shorter": ui.outputsHeight = max(UIState.outputsMin, ui.outputsHeight - 60); return
        case "reset": ui.outputsHeight = UIState.outputsDefault; return
        default:
            guard let h = Double(word), h.isFinite else { return }
            ui.outputsHeight = min(900, max(UIState.outputsMin, h)); return
        }
        UserDefaults.standard.set(hidden.sorted().joined(separator: ","), forKey: OutputPreviews.hiddenKey)
    }

    static func goesLive(_ text: String) -> Bool {
        let words = text.lowercased().split(whereSeparator: \.isWhitespace)
        guard let head = words.first, ["go", "golive", "start", "toggle", "stream"].contains(head),
              !(head == "go" && words.dropFirst().first == "to") else { return false }
        return parse(text).contains { if case .stream(let on) = $0 { return on != false } else { return false } }
    }

    // MARK: Names

    /// UUID first, then exact name, then name prefix. Case insensitive.
    static func find<T>(_ items: [T], _ query: String, name: (T) -> String, id: (T) -> UUID) -> T? {
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        guard !q.isEmpty else { return nil }
        if let u = UUID(uuidString: q), let hit = items.first(where: { id($0) == u }) { return hit }
        if let hit = items.first(where: { name($0).trimmingCharacters(in: .whitespaces).lowercased() == q }) { return hit }
        return items.first { name($0).lowercased().hasPrefix(q) }
    }

    /// The live presentation's own spelling of a group name.
    private static func groupName(_ q: String) -> String? {
        let live = Live.shared
        guard let pid = live.slide?.presentationID ?? live.focusPresentationID,
              let p = Store.shared.presentation(pid) else { return nil }
        return find(p.groups, q, name: \.name, id: \.id)?.name
    }

    private static func presentation(_ rest: String) -> [Action] {
        let all = Store.shared.presentations
        let words = rest.split(whereSeparator: \.isWhitespace).map(String.init)
        guard !words.isEmpty else { return [] }
        var number: Int? = nil
        var trimmed = rest
        if words.count > 1, let n = Int(words.last!), n >= 1 {
            number = n
            trimmed = words.dropLast().joined(separator: " ")
        }
        let exact = { (q: String) in all.first { $0.name.lowercased() == q.lowercased() } }
        var hit: Presentation? = exact(rest)
        var slide = 1
        if hit == nil, number != nil, let h = exact(trimmed) { hit = h; slide = number! }
        if hit == nil, let h = find(all, rest, name: \.name, id: \.id) { hit = h }
        if hit == nil, number != nil, let h = find(all, trimmed, name: \.name, id: \.id) { hit = h; slide = number! }
        guard let p = hit, slide <= max(1, p.ordered().count) else { return [] }
        return [.triggerSlide(presentation: p.id, index: slide - 1)]
    }

    /// message <name> key=value;key=value, or message <name> <value> for a
    /// message with one token.
    private static func message(_ rest: String) -> [Action] {
        let defs = Store.shared.show.messages
        let lower = rest.lowercased()
        var def: MessageDef? = nil
        for d in defs {
            let n = d.name.lowercased()
            guard !n.isEmpty, lower == n || lower.hasPrefix(n + " ") else { continue }
            if def == nil || n.count > def!.name.count { def = d }
        }
        var argText = ""
        if let d = def {
            argText = String(rest.dropFirst(d.name.count))
        } else if let eq = rest.firstIndex(of: "=") {
            let before = rest[..<eq]
            let cut = before.lastIndex(where: \.isWhitespace) ?? before.startIndex
            def = find(defs, String(rest[..<cut]), name: \.name, id: \.id)
            argText = String(rest[cut...])
        } else {
            def = find(defs, rest, name: \.name, id: \.id)
        }
        guard let def else { return [] }
        var values: [String: String] = [:]
        let tokens = def.tokens
        let args = argText.trimmingCharacters(in: .whitespaces)
        if !args.isEmpty {
            if args.contains("=") {
                for pair in args.split(whereSeparator: { $0 == ";" || $0 == "|" || $0 == "&" }) {
                    let kv = pair.split(separator: "=", maxSplits: 1).map {
                        $0.trimmingCharacters(in: .whitespaces)
                    }
                    guard kv.count == 2, !kv[0].isEmpty else { continue }
                    let key = tokens.first { $0.caseInsensitiveCompare(kv[0]) == .orderedSame } ?? kv[0]
                    values[key] = kv[1]
                }
            } else if let only = tokens.first {
                values[only] = args
            }
        }
        return [.showMessage(def.id, values)]
    }

    /// "<source> on media" or "<source> on input": the source, and the layer asked for (nil when none was).
    static func layerSuffix(_ rest: String) -> (String, Layer?) {
        let pattern = #"(?:^|\s+)(?:on|to)\s+(?:the\s+)?(media|(?:video\s+)?input)(?:\s+layer)?$"#
        guard let r = rest.range(of: pattern, options: [.regularExpression, .caseInsensitive]) else { return (rest, nil) }
        let layer: Layer = rest[r].lowercased().contains("media") ? .media : .videoInput
        return (String(rest[..<r.lowerBound]).trimmingCharacters(in: .whitespaces), layer)
    }
}

/// The path every incoming line of text takes: a text mapping first, then
/// the command parser.
@MainActor
enum TextCommand {
    /// Ways in from the network. Their commands can't put this Mac's other windows or its cameras on a screen:
    /// that would let anyone who can reach the port show the operator's mail or files to the room (security
    /// review). The operator still can, from Settings, a macro or the assistant. A camera action from a remote may
    /// switch only through the camera's own switch macro, never by putting its input on screen (CameraCues.switchTo).
    static let networkSources: Set<String> = ["TCP", "UDP", "OSC", "HTTP", "RossTalk", "Playback"]

    /// Puts another app's window or a camera on a layer. Judged on what a command does, not how it's
    /// worded, so "go to camera", a media bin item that is a window, or a canvas command are refused alike.
    static func capturesThisMac(_ a: Action) -> Bool {
        switch a {
        case .playMedia(let m), .playVideoInput(let m): return m.kind == .window || m.kind == .camera
        case .canvasMedia(_, let m): return m.map { $0.kind == .window || $0.kind == .camera } ?? false
        default: return false
        }
    }

    /// Starts the live stream when run now: go live, stream start, or a toggle while off the air.
    static func startsStream(_ a: Action) -> Bool {
        if case .stream(let on) = a { return on ?? !Broadcast.shared.streaming }
        return false
    }

    /// What a remote is told when it may not go live.
    static let goLiveRefusal = "going live from a remote is off (Settings, Control, Network)"

    /// Runs a line and says how it went: "OK", or "ERR" and why, as the TCP port answers.
    static func reply(_ line: String, source: String) -> String {
        switch outcome(line, source: source) {
        case .ok: return "OK"
        case .unknown: return "ERR unknown command"
        case .refused(let why): return "ERR " + why
        }
    }

    enum Outcome: Equatable { case ok, unknown, refused(String) }

    @discardableResult
    static func run(_ line: String, source: String) -> Bool { outcome(line, source: source) == .ok }

    static func outcome(_ line: String, source: String) -> Outcome {
        let t = line.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return .unknown }
        let fromNetwork = networkSources.contains(source)
        // A text mapping is the operator's own (Settings, Control), so it may show what it was set up to show.
        if ControlRouter.handle(.text(t), source: source) { ControlServices.shared.note(t, source: source, ok: true); return .ok }
        let actions = CommandParser.parse(t)
        if fromNetwork, actions.contains(where: capturesThisMac) {
            ControlServices.shared.note(t, source: source, ok: false, refused: "windows and cameras go on screen only from this Mac")
            Live.shared.log("\(source): windows and cameras go on screen only from this Mac (or a macro set up here)")
            return .refused("windows and cameras go on screen only from this Mac")
        }
        // Going live from a remote waits for the operator's yes in Settings (off by default): one mis-pressed
        // Stream Deck key must not put the church on air. Ending the stream always works.
        if fromNetwork, !Store.shared.show.control.allowRemoteGoLive, actions.contains(where: startsStream) {
            ControlServices.shared.note(t, source: source, ok: false, refused: goLiveRefusal)
            Live.shared.log("\(source): \(goLiveRefusal)")
            return .refused(goLiveRefusal)
        }
        ControlServices.shared.note(t, source: source, ok: !actions.isEmpty)
        guard !actions.isEmpty else {
            Live.shared.log("\(source): unknown command \"\(t)\"")
            return .unknown
        }
        for a in actions { Live.shared.perform(a, source: source) }
        return .ok
    }
}
