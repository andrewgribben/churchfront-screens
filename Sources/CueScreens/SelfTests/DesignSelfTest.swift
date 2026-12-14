// Development self-tests: compiled into debug builds only, never into a release.
#if DEBUG
import AppKit
import SwiftUI

/// CUESCREENS_DESIGNTEST=<dir> (with CUESCREENS_TOOLTEST, on a library copy):
/// type themes, Show mode gates, stage layouts on looks and slides, and
/// pictures of the operator window, Show mode, its customizer and the Looks,
/// Themes and Stage window. Puts Show mode back as it found it.
@MainActor
enum DesignSelfTest {
    static func run(_ dir: URL) async -> [String: Any] {
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        var r: [String: Any] = [:]
        let store = Store.shared, ui = UIState.shared, live = Live.shared
        let wasShowMode = ui.showMode
        let savedProfile = store.show.showProfile

        // Type themes, as seeded on load.
        var types: [String: String] = [:]
        for k in PresentationKind.allCases { types[k.rawValue] = store.typeTheme(k)?.name ?? "none" }
        r["type_themes"] = types
        var own: [String: Int] = [:], follow: [String: Int] = [:]
        for p in store.presentations {
            let key = "\(p.kind.rawValue)/\(store.theme(for: p).name)"
            if p.themeID == nil { follow[key, default: 0] += 1 } else { own[key, default: 0] += 1 }
        }
        r["following_type"] = follow
        r["own_theme"] = own
        // A type theme change reaches presentations that follow it, and not the ones with their own.
        if let song = store.presentations.first(where: { $0.kind == .song && $0.themeID == nil }),
           let other = store.show.themes.first(where: { $0.id != store.typeTheme(.song)?.id }) {
            let before = store.typeTheme(.song)?.id
            store.setTypeTheme(.song, other.id)
            r["follows_type_change"] = store.theme(for: song).id == other.id
            store.setTypeTheme(.song, before)
            r["type_change_undone"] = store.theme(for: song).id == before
        }

        // Show mode gates.
        ui.customizingShow = false
        ui.showMode = false
        r["edit_mode_all_open"] = ShowGate.allCases.allSatisfy { ui.gate($0) == .open }
        ui.showMode = true
        store.editShow { $0.showProfile = ShowProfile() }
        r["standard_hidden"] = ShowGate.allCases.filter { ui.gate($0) == .hidden }.map(\.rawValue)
        r["standard_tabs"] = UIState.SidebarMode.visible.map(\.rawValue)
        r["standard_tools"] = UIState.Tool.visible.map(\.rawValue)
        store.editShow { $0.showProfile.set(.switchPlaylist, .locked); $0.showProfile.set(.editPlaylist, .locked); $0.showProfile.set(.timers, .locked) }
        r["locked_switch_refused"] = !ui.allows(.switchPlaylist)
        r["locked_timers_shown"] = UIState.Tool.visible.contains(.timers)
        r["edit_slides_still_open"] = ui.allows(.editSlides)
        ui.customizingShow = true
        r["customizing_all_open"] = ShowGate.allCases.allSatisfy { ui.gate($0) == .open }
        // A gate can't take a state it doesn't have; an unknown state from a newer build is dropped.
        var p = ShowProfile(); p.set(.monitors, .locked)
        r["no_lock_for_monitors"] = p.state(.monitors) == .open
        let json = #"{"states":{"timers":"open","ask":"sideways","nothing":"hidden"}}"#
        let decoded = try? JSONDecoder().decode(ShowProfile.self, from: Data(json.utf8))
        r["lenient_profile"] = decoded.map { $0.state(.timers) == .open && $0.state(.ask) == .hidden } ?? false
        r["cycle_switch_playlist"] = [ShowProfile().next(.switchPlaylist).rawValue, { var q = ShowProfile(); q.set(.switchPlaylist, .hidden); return q.next(.switchPlaylist).rawValue }()]

        // Stage layouts: a slide's action, then a look clears it.
        if let stage = store.show.screens.first(where: { $0.role == .stage }) {
            var second = store.show.stageLayouts.first { $0.id != store.stageLayoutID(for: stage) }
            if second == nil {
                var l = Defaults.stageLayout(); l.name = "Design Test Layout"
                store.editShow { $0.stageLayouts.append(l) }
                second = l
            }
            let before = store.stageLayoutID(for: stage)
            live.perform(.setStageLayout(screen: nil, layout: second!.id))
            r["stage_action_applies"] = store.stageLayoutID(for: stage) == second!.id
            live.perform(.setLook(store.currentLook.id))
            r["look_clears_stage_action"] = store.stageLayoutID(for: stage) == before
            r["parser_stage_layout"] = CommandParser.parse("stage layout \(second!.name)") == [.setStageLayout(screen: nil, layout: second!.id)]
            r["parser_stage_message_kept"] = CommandParser.parse("stage Two minutes") == [.stageMessage("Two minutes")]
        } else {
            r["stage"] = "no stage screen in this library"
        }

        // Inspector fields can outlive the selected item while SwiftUI removes the inspector.
        let first = StageItem(kind: .clock, box: .safe, size: 72)
        let second = StageItem(kind: .timer, box: .safe, size: 48)
        var stageLayout = StageLayout(name: "Inspector test", items: [first, second])
        let layoutBinding = Binding(get: { stageLayout }, set: { stageLayout = $0 })
        let field = StageLayoutEditor.itemBinding(for: first, in: layoutBinding).size
        stageLayout.items.swapAt(0, 1)
        field.wrappedValue = 90
        r["stage_inspector_follows_item_after_reorder"] = stageLayout.items.map(\.size) == [48, 90]
        stageLayout.items.removeLast()
        let valueAfterDelete = field.wrappedValue
        field.wrappedValue = 110
        r["stage_inspector_binding_survives_delete"] = valueAfterDelete == first.size && stageLayout.items == [second]

        // Pictures.
        func capture(_ view: some View, _ size: CGSize, _ name: String) async {
            let w = NSWindow(contentRect: NSRect(origin: CGPoint(x: 60, y: 60), size: size), styleMask: [.titled, .resizable], backing: .buffered, defer: false)
            w.isReleasedWhenClosed = false
            w.animationBehavior = .none
            w.contentView = NSHostingView(rootView: view.preferredColorScheme(.dark))
            w.orderFront(nil)
            try? await Task.sleep(nanoseconds: 1_800_000_000)
            if let v = w.contentView, let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds) {
                v.cacheDisplay(in: v.bounds, to: rep)
                try? rep.representation(using: .png, properties: [:])?.write(to: dir.appendingPathComponent(name + ".png"))
            }
            w.close()
        }
        let big = CGSize(width: 1560, height: 940)
        ui.customizingShow = false
        ui.showMode = false
        ui.sidebar = .library
        await capture(MainView(), big, "1-edit-mode-library")
        ui.showMode = true
        ui.sidebar = .playlists
        await capture(MainView(), big, "2-show-mode")
        ui.customizingShow = true
        await capture(MainView(), big, "3-customizing")
        ui.customizingShow = false
        // Show mode's operator panel, each tab, then a tab locked by the Show profile.
        store.editShow { $0.showProfile = ShowProfile() }
        let prop = Prop(name: "Test logo", elements: Slide.text("GCC").elements)
        store.editShow { $0.props.append(prop) }
        ui.customizingShow = false
        ui.showMode = true
        if let m = store.show.messages.first {
            let v = Dictionary(uniqueKeysWithValues: m.tokens.map { ($0, "427") })
            ui.messageValues[m.id] = v
            live.perform(.showMessage(m.id, v))
        }
        for tab in UIState.ShowTab.allCases {
            ui.showTab = tab
            if tab == .timers, let t = store.show.timers.first { live.perform(.startTimer(t.id)) }
            if tab == .props { live.perform(.toggleProp(prop.id)) }
            await capture(MainView(), big, "m1-\(tab.rawValue.lowercased())")
        }
        store.editShow { $0.showProfile.set(.overlays, .locked) }
        ui.showTab = .props
        await capture(MainView(), big, "m1-props-locked")
        store.editShow { $0.showProfile = savedProfile }
        live.perform(.hideMessage)
        live.perform(.clear(.props))
        for t in store.show.timers { live.perform(.stopTimer(t.id)); live.perform(.resetTimer(t.id)) }

        // Edit mode's Design area: the looks grid, a theme reached from a song with the way back,
        // a stage layout, a lower third, canvases, the slide editor's theme link, and Design moved out.
        ui.showMode = false
        let d = DesignWindow.shared
        d.pick = .look(store.currentLook.id)
        ui.editTab = .design
        await capture(MainView(), big, "m3-looks")
        if let song = store.presentations.first(where: { $0.kind == .song }) ?? store.presentations.first {
            ui.editTab = .slides
            ui.presentationID = song.id
            ui.editing = true
            await capture(MainView(), big, "m3-editor")
            DesignWindow.open(.themes(store.theme(for: song).id), from: song.id)
            await capture(MainView(), big, "m3-theme")
            ui.editing = false
        }
        d.pick = .stage(nil).resolved
        await capture(MainView(), big, "m3-stage")
        if store.show.lowerThirds.isEmpty, var lt = LowerThird.starters.first { lt.id = UUID(); store.editShow { $0.lowerThirds.append(lt) } }
        d.pick = .lowerThird(nil).resolved
        await capture(MainView(), big, "m3-lowerthird")
        d.pick = .canvas(nil).resolved
        await capture(MainView(), big, "m3-canvases")
        d.poppedOut = true
        await capture(MainView(), big, "m3-popout-tab")
        await capture(DesignWindowView(), CGSize(width: 1320, height: 860), "m3-popout-window")
        d.poppedOut = false
        ui.editTab = .slides
        store.editShow { $0.props.removeAll { $0.id == prop.id } }

        // One home per setting: each Settings page, Setup's pages among them, and the macro editor in Edit.
        let settingsSize = CGSize(width: 1400, height: 860)
        let wasPage = UserDefaults.standard.string(forKey: "settingsPage")
        for (page, tab, name) in [(SettingsView.Page.video, "Screens", "s1-settings-screens"), (.video, "Ports", "s2-settings-ports"),
                                  (.cameras, nil, "s3-settings-video-inputs"), (.audio, nil, "s4-settings-audio"),
                                  (.automation, "MIDI", "s5-settings-control-midi"), (.automation, "Network", "s6-settings-control-network"),
                                  (.sync, nil, "s7-settings-sync"), (.items, nil, "s8-settings-items")] as [(SettingsView.Page, String?, String)] {
            UserDefaults.standard.set(page.rawValue, forKey: "settingsPage")
            if let tab { UserDefaults.standard.set(tab, forKey: SettingsView.tabKey(page)) }
            await capture(SettingsView(), settingsSize, name)
        }
        UserDefaults.standard.set(wasPage, forKey: "settingsPage")
        if let m = store.show.macros.first { ui.editMacro(m.id) }
        await capture(MainView(), big, "s9-edit-macros-one-editor")
        // Show mode with the mixer and the bottom audio browser, whose device choices now link to Settings, Audio.
        ui.showMode = true
        UserDefaults.standard.set(true, forKey: "mixerOpen")
        ui.showTab = .macros
        await capture(MainView(), big, "s10-show-mixer-links")
        UserDefaults.standard.set(false, forKey: "mixerOpen")
        // One transitions control: Design's Transitions page with a screen and a song that set their own, the quick
        // picker in Show mode's foot bar and its popover, Edit mode with no bar over the slides, and Settings, General.
        let trShow = store.show
        let trSong = store.presentations.first(where: { $0.kind == .song }) ?? store.presentations.first
        if var p = trSong {
            p.mediaTransition = Transition(kind: .push, duration: 0.8, direction: .left)
            if !p.groups.isEmpty, !p.groups[0].slides.isEmpty { p.groups[0].slides[0].transition = Transition(kind: .dip, duration: 1) }
            store.update(p)
        }
        if let i = store.show.screens.firstIndex(where: { $0.enabled && $0.role != .stage }) {
            store.editShow { $0.screens[i].mediaTransition = Transition(kind: .dissolve, duration: 2) }
        }
        ui.showMode = false
        DesignWindow.open(.transitions)
        await capture(MainView(), big, "t1-design-transitions")
        ui.editTab = .slides
        ui.presentationID = trSong?.id
        await capture(MainView(), big, "t2-edit-slides-no-transition-bar")
        ui.showMode = true
        await capture(MainView(), big, "t3-show-quick-picker")
        await capture(TransitionQuickControls().padding(14).background(Signal.surface), CGSize(width: 520, height: 210), "t4-quick-picker-popover")
        ui.customizingShow = true
        await capture(MainView(), big, "t5-customize-transitions-gate")
        ui.customizingShow = false
        UserDefaults.standard.set(SettingsView.Page.general.rawValue, forKey: "settingsPage")
        await capture(SettingsView(), settingsSize, "t6-settings-general-link")
        UserDefaults.standard.set(wasPage, forKey: "settingsPage")
        if let trSong { store.update(trSong) }
        store.editShow { $0 = trShow }
        // Remotes: Help's Remote commands page, the indicator in the top bar with a remote connected, its popover.
        ui.helpTab = .remote
        await capture(HelpView(), CGSize(width: 820, height: 1500), "r1-help-remote-commands")
        ui.helpTab = .keys
        await capture(HelpView(), CGSize(width: 600, height: 900), "r2-help-keys")
        let services = ControlServices.shared
        let wasStatus = services.status, wasPeers = services.peers, wasRecent = services.recent
        services.status["Presentation API"] = "Listening on 50001"
        services.status["TCP"] = "Listening on 7788"
        services.setPeers("Presentation API", ["192.168.1.40"])
        services.note("GET /v1/trigger/next", source: "Presentation API", ok: true)
        services.note("macro Walk-in", source: "TCP", ok: true)
        services.note("go live", source: "TCP", ok: false)
        await capture(VStack(spacing: 0) { Toolbar(); Spacer() }, CGSize(width: 1560, height: 60), "r3-toolbar-remote-connected")
        await capture(RemotePopover(), CGSize(width: 440, height: 420), "r4-remote-popover")
        services.status = wasStatus; services.peers = wasPeers; services.recent = wasRecent

        // The Stream panel over Show and over Edit, its two pages, and as it reads with streaming off on this Mac.
        // Nothing goes live: the panel is only drawn.
        let bc = Broadcast.shared, wasEnabled = bc.enabled, wasPanel = ui.streamPanel, wasStreamPage = ui.broadcastPage
        bc.enabled = true
        ui.customizingShow = false
        ui.showMode = true; ui.broadcastPage = .live; ui.streamPanel = true
        await capture(MainView(), big, "st1-show-stream-panel-live")
        ui.broadcastPage = .setup
        await capture(MainView(), big, "st2-show-stream-panel-setup")
        ui.showMode = false; ui.broadcastPage = .live
        await capture(MainView(), big, "st3-edit-stream-panel-live")
        ui.streamPanel = false
        await capture(MainView(), big, "st4-edit-stream-panel-closed")
        bc.enabled = false; ui.streamPanel = true
        await capture(MainView(), big, "st5-stream-panel-off-on-this-mac")
        ui.broadcastPage = .setup
        await capture(MainView(), big, "st5b-stream-panel-off-setup")
        // The whole Setup page, Recording and Remotes included, and the panel beside the slide editor in Edit.
        bc.enabled = true
        await capture(StreamPanel(), CGSize(width: StreamPanel.width, height: 2700), "st10-stream-setup-whole")
        let wasEditing = ui.editing, wasPresentation = ui.presentationID
        if let p = store.presentations.first {
            ui.showMode = false; ui.editTab = .slides; ui.presentationID = p.id; ui.editing = true; ui.broadcastPage = .live
            await capture(MainView(), big, "st11-edit-editor-beside-stream-panel")
        }
        ui.editing = wasEditing; ui.presentationID = wasPresentation
        // GO LIVE in each state, with Remote for comparison, drawn as previews (nothing goes live).
        await capture(HStack(spacing: 12) {
            GoLiveControl(); GoLiveControl(preview: .live); GoLiveControl(preview: .liveRecording); GoLiveControl(preview: .recording)
            GoLiveControl(preview: .failed(recording: false)); RemoteIndicator()
        }.padding(12).background(Signal.chrome), CGSize(width: 760, height: 60), "st6-golive-states")
        // The whole top bar, wide and at the narrowest window, with GO LIVE last at the right end.
        await capture(VStack(spacing: 0) { Toolbar(); Spacer() }, CGSize(width: 2000, height: 60), "st7-top-bar-wide")
        await capture(VStack(spacing: 0) { Toolbar(); Spacer() }, CGSize(width: MainView.minWidth, height: 60), "st8-top-bar-narrowest")
        r["stream_panel_never_live"] = !bc.streaming
        bc.enabled = wasEnabled; ui.streamPanel = wasPanel; ui.broadcastPage = wasStreamPage

        // Back as found: this test shares Show mode's preference with the real app.
        store.editShow { $0.showProfile = savedProfile }
        ui.customizingShow = false
        ui.showMode = wasShowMode
        return r
    }
}
#endif
