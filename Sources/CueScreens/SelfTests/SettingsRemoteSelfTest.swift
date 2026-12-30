// Development self-tests: compiled into debug builds only, never into a release.
#if DEBUG
import AppKit
import Foundation

/// One home per setting, and remotes (Companion, Stream Deck), part of the bugfix suite: Setup's pages live in
/// Settings and every old way there still lands on them, one macro editor, the remote command reference parses
/// word for word (button words and the older aliases alike), remotes can't go live until the operator says so
/// (and the connector can't say so for them), the remote indicator's states, and the Presentation API requests
/// the Help page lists all answer.
extension BugfixSelfTest {
    @MainActor static func settingsHomesAndRemotes(_ check: (String, Bool) -> Void) async {
        let store = Store.shared, ui = UIState.shared, live = Live.shared, services = ControlServices.shared
        let originalShow = store.show, wasMode = ui.mode, wasTab = ui.editTab, wasMacro = ui.macroToEdit
        let wasShowTab = ui.showTab, wasEngineer = ui.engineerPage, wasHelp = ui.helpTab
        let wasPage = UserDefaults.standard.string(forKey: "settingsPage")
        let wasRecent = services.recent, wasPeers = services.peers, wasStatus = services.status
        let wasScreens = live.showScreens, wasMessage = live.message, wasTimers = live.timers, wasStage = live.stageMessage
        let wasFocus = live.focusPresentationID, wasFocusPlaylist = live.focusPlaylistID
        defer {
            services.recent = wasRecent; services.peers = wasPeers; services.status = wasStatus
            live.showScreens = wasScreens; live.message = wasMessage; live.timers = wasTimers; live.stageMessage = wasStage
            live.focusPresentationID = wasFocus; live.focusPlaylistID = wasFocusPlaylist; live.props = []
            ui.mode = wasMode; ui.editTab = wasTab; ui.macroToEdit = wasMacro; ui.showTab = wasShowTab
            ui.timerToEdit = nil; ui.messageToEdit = nil
            ui.engineerPage = wasEngineer; ui.helpTab = wasHelp
            UserDefaults.standard.set(wasPage, forKey: "settingsPage")
            store.editShow { $0 = originalShow }
        }
        func settled() async { try? await Task.sleep(nanoseconds: 250_000_000) }
        func page() -> String { UserDefaults.standard.string(forKey: "settingsPage") ?? "" }
        func tab(_ p: SettingsView.Page) -> String { UserDefaults.standard.string(forKey: SettingsView.tabKey(p)) ?? "" }

        // MARK: A. One home per setting

        check("home.settings.pages", SettingsView.Page.system == [.video, .cameras, .audio, .automation, .sync, .connections, .texts, .library, .general, .shortcuts]
              && SettingsView.Page.allCases == SettingsView.Page.system)
        // Macros, looks, timers, messages and props have no Settings page: a page saved as one opens on the first page.
        check("home.settings.noMacrosPage", SettingsView.Page(rawValue: "macros") == nil && SettingsView.Page(rawValue: "looks") == nil)
        check("home.settings.noItemsPage", SettingsView.Page(rawValue: "items") == nil
              && ["items", "timers", "messages", "props"].allSatisfy { SettingsView.Page.named($0) == nil }
              && SettingsView.ShowLink.allCases.map(\.rawValue) == ["Timers", "Messages", "Props", "Macros"])
        let homes = UIState.EngineerPage.allCases.map { SettingsView.home(of: $0) }
        check("home.setup.everyPageHasAHome", Set(homes.map { "\($0.page.rawValue)/\($0.tab ?? "")" }).count == UIState.EngineerPage.allCases.count
              && homes.allSatisfy { h in h.tab == nil || h.page.tabs.contains(h.tab!) })
        check("home.setup.notAMode", !UIState.Mode.visible.contains(.engineer))
        // Asking for Setup (a saved mode, the old key, a command) opens Settings and leaves the window's mode alone.
        ui.mode = .program
        let before = ui.settingsRequest
        ui.engineerPage = .network
        ui.mode = .engineer
        check("home.setup.modeOpensSettings", ui.mode == .program && ui.settingsRequest == before + 1
              && page() == "automation" && tab(.automation) == "Network")
        let savedMode = UserDefaults.standard.string(forKey: "uiMode")
        UserDefaults.standard.set("Setup", forKey: "uiMode")
        check("home.setup.savedModeOpensEdit", UIState.savedMode == .program)
        UserDefaults.standard.set(savedMode, forKey: "uiMode")
        _ = CommandParser.parse("setup video out"); await settled()
        check("home.command.setupVideoOut", page() == "video" && tab(.video) == "Ports" && ui.mode == .program)
        check("home.command.setupMidi", !CommandParser.parse("setup midi").isEmpty)
        await settled()
        check("home.command.setupMidiLands", page() == "automation" && tab(.automation) == "MIDI")
        check("home.command.settings", !CommandParser.parse("settings audio").isEmpty)
        await settled()
        check("home.command.settingsLands", page() == "audio")
        _ = CommandParser.parse("settings screens"); await settled()
        check("home.command.settingsScreens", page() == "video" && tab(.video) == "Screens")
        check("home.command.settingsUnknown", CommandParser.parse("settings nonsense").isEmpty)
        check("home.settings.named", SettingsView.Page.named("Companion")?.tab == "Network" && SettingsView.Page.named("ports")?.page == .video
              && SettingsView.Page.named("inputs")?.page == .cameras && SettingsView.Page.named("sync")?.page == .sync)
        // The Window menu no longer has its own Screen Setup window; Setup's key and Remote Commands are menu items.
        func menuItem(_ title: String, _ menu: NSMenu?) -> Bool {
            guard let menu else { return false }
            return menu.items.contains { $0.title == title || menuItem(title, $0.submenu) }
        }
        check("home.menu.noScreenSetupWindow", NSApp.mainMenu == nil || !menuItem("Screen Setup", NSApp.mainMenu))
        check("home.menu.setupInSettings", NSApp.mainMenu == nil || menuItem("Setup in Settings", NSApp.mainMenu))
        check("home.menu.remoteCommands", NSApp.mainMenu == nil || menuItem("Remote Commands", NSApp.mainMenu))

        // The names the remote reference uses: a new library's own, made here when this library lacks one.
        func named<T>(_ list: WritableKeyPath<ShowConfig, [T]>, _ name: String, _ make: () -> T, _ n: (T) -> String) -> T {
            if let hit = store.show[keyPath: list].first(where: { n($0).caseInsensitiveCompare(name) == .orderedSame }) { return hit }
            let made = make()
            store.editShow { $0[keyPath: list].append(made) }
            return made
        }
        let macro = named(\.macros, RemoteCommands.Sample.macro, { Macro(name: RemoteCommands.Sample.macro) }, \.name)

        // One macro editor: Edit mode's Macros workspace, from every link.
        ui.mode = .operate
        ui.editMacro(macro.id)
        check("home.macro.oneEditor", ui.mode == .program && ui.editTab == .macros && ui.macroToEdit == macro.id && ui.inspector == .macro)
        ui.editTab = .slides; ui.macroToEdit = nil
        _ = CommandParser.parse("edit macro \(RemoteCommands.Sample.macro)"); await settled()
        check("home.macro.command", ui.editTab == .macros && ui.macroToEdit == macro.id)

        // One home each for timers, messages and props: timers and messages in Edit mode's Timers and messages,
        // props in Design. Every old way to Settings' Timers, messages and props page lands there, and nothing in
        // the library changes on the way: the same ids, names and settings.
        let homeTimer = named(\.timers, "Home Test Timer", { TimerDef(name: "Home Test Timer", kind: .elapsed, allowsOverrun: false) }, \.name)
        let homeMessage = named(\.messages, "Home Test Message", { MessageDef(name: "Home Test Message", template: "{Child} to the door") }, \.name)
        let homeProp = named(\.props, "Home Test Prop", { Prop(name: "Home Test Prop", autoClear: 9) }, \.name)
        let kept = (store.show.timers, store.show.messages, store.show.props)
        ui.mode = .operate
        ui.editTimer(homeTimer.id)
        check("home.timer.oneEditor", ui.mode == .program && ui.editTab == .timers && ui.timerToEdit == homeTimer.id)
        ui.editMessage(homeMessage.id)
        check("home.message.oneEditor", ui.editTab == .messages && ui.messageToEdit == homeMessage.id)
        ui.mode = .operate
        ui.editProp(homeProp.id)
        check("home.prop.propsTab", ui.mode == .program && ui.editTab == .props && ui.propToEdit == homeProp.id)
        ui.editTab = .slides
        DesignWindow.open(.prop(homeProp.id))
        check("home.prop.designLinkAliases", ui.editTab == .props && ui.propToEdit == homeProp.id)
        check("home.prop.pickNamed", DesignWindow.Pick.named("props") == .prop(nil) && DesignWindow.Pick.named("overlays") == .prop(nil))
        ui.editTab = .slides; ui.timerToEdit = nil; ui.messageToEdit = nil
        _ = CommandParser.parse("edit timer Home Test Timer"); await settled()
        check("home.timer.command", ui.editTab == .timers && ui.timerToEdit == homeTimer.id)
        _ = CommandParser.parse("edit message Home Test Message"); await settled()
        check("home.message.command", ui.editTab == .messages && ui.messageToEdit == homeMessage.id)
        ui.editTab = .slides
        _ = CommandParser.parse("edit prop Home Test Prop"); await settled()
        check("home.prop.command", ui.editTab == .props && ui.propToEdit == homeProp.id)
        ui.editTab = .slides
        _ = CommandParser.parse("edit props"); await settled()
        check("home.props.command", ui.editTab == .props)
        ui.editTab = .slides
        _ = CommandParser.parse("edit design props"); await settled()
        check("home.props.designWordAliases", ui.editTab == .props)
        // The old Settings page's words: each opens the new home, never Settings.
        for (word, lands) in [("items", "timers"), ("timers", "timers"), ("messages", "messages"), ("timers, messages and props", "timers"), ("props", "props")] {
            ui.editTab = .slides
            let asked = ui.settingsRequest
            let parsed = !CommandParser.parse("settings \(word)").isEmpty
            await settled()
            let landed = ui.editTab == (lands == "props" ? .props : lands == "timers" ? .timers : .messages)
            check("home.settings.oldWord.\(word)", parsed && landed && ui.settingsRequest == asked && ui.mode == .program)
        }
        for (i, link) in SettingsView.ShowLink.allCases.enumerated() {
            ui.editTab = .slides
            link.open()
            check("home.settings.link\(i)", ui.editTab == [UIState.EditTab.timers, .messages, .props, .macros][i])
        }
        check("home.items.libraryUnchanged", store.show.timers == kept.0 && store.show.messages == kept.1 && store.show.props == kept.2
              && store.show.timers.contains { $0.id == homeTimer.id && $0.kind == .elapsed && !$0.allowsOverrun }
              && store.show.props.contains { $0.id == homeProp.id && $0.autoClear == 9 })
        ui.editTab = .slides

        // MARK: B. Remotes

        // A show with the names the reference's examples use.
        func group(_ name: String) -> SlideGroup { SlideGroup(name: name, color: SlideGroup.defaultColor(for: name), slides: [Slide.text(name)]) }
        let song = Presentation(name: RemoteCommands.Sample.presentation, kind: .song, groups: [group("Verse"), group(RemoteCommands.Sample.section)])
        store.update(song)
        typealias S = RemoteCommands.Sample
        let prop = named(\.props, S.prop, { Prop(name: S.prop) }, \.name)
        let look = named(\.looks, S.look, { Look(name: S.look) }, \.name)
        let message = named(\.messages, S.message, { MessageDef(name: S.message, template: "Parent of {\(S.messageField)}") }, \.name)
        let timer = named(\.timers, S.timer, { TimerDef(name: S.timer, kind: .countdown, duration: 300) }, \.name)
        let layout = named(\.stageLayouts, S.stageLayout, { StageLayout(name: S.stageLayout) }, \.name)
        let stage = named(\.screens, S.stageScreen, { ScreenConfig(name: S.stageScreen, role: .stage) }, \.name)
        // The camera examples need a camera by that name (no address: nothing is sent to one).
        let hadCameras = store.show.cameras
        if store.show.camera(named: S.camera) == nil { store.editShow { $0.cameras.append(Camera(name: S.camera)) } }
        let playlist = Playlist(name: S.playlist, items: [PlaylistItem(kind: .presentation(song.id))])
        store.editShow { $0.playlists.append(playlist) }
        live.focusPresentationID = song.id
        live.focusPlaylistID = playlist.id

        // Every example on the Help page is a command the app takes.
        // The examples run, so the Design sidebar's folds they change are put back after.
        let folds = UserDefaults.standard.string(forKey: DesignSection.foldedKey)
        var unknown: [String] = []
        for s in RemoteCommands.text { for e in s.entries { for x in e.examples where CommandParser.parse(x).isEmpty { unknown.append(x) } } }
        await settled()
        UserDefaults.standard.set(folds, forKey: DesignSection.foldedKey)
        check("remote.reference.everyExampleParses", unknown.isEmpty)
        store.editShow { $0.cameras = hadCameras }
        if !unknown.isEmpty { Live.shared.log("Remote reference examples not understood: " + unknown.joined(separator: ", ")) }
        check("remote.reference.covered", RemoteCommands.text.flatMap(\.entries).count >= 35 && RemoteCommands.presentationAPI.count >= 20)
        // The button words and the older words do the same thing.
        func same(_ a: String, _ b: String) -> Bool { let x = CommandParser.parse(a); return !x.isEmpty && x == CommandParser.parse(b) }
        check("remote.words.props", same("props \(S.prop)", "prop \(S.prop)") && same("props \(S.prop)", "overlay \(S.prop)")
              && same("props corner", "overlays corner") && CommandParser.parse("props \(S.prop)") == [.toggleProp(prop.id)])
        check("remote.words.looks", same("look \(S.look)", "looks \(S.look)") && same("look \(S.look)", "mode \(S.look)"))
        check("remote.words.macros", same("macro \(S.macro)", "macros \(S.macro)") && CommandParser.parse("macros \(S.macro)") == [.macro(macro.id)])
        check("remote.words.section", same("section Chorus", "group Chorus") && CommandParser.parse("section Chorus") == [.triggerGroup(name: "Chorus")])
        check("remote.words.stageMessage", CommandParser.parse("stage message Two minutes") == [.stageMessage("Two minutes")]
              && same("stage message Two minutes", "stage Two minutes") && CommandParser.parse("stage message") == [.hideStageMessage])
        check("remote.words.timers", same("timers start \(S.timer)", "timer start \(S.timer)") && CommandParser.parse("timer start \(S.timer)") == [.startTimer(timer.id)])
        check("remote.words.clears", same("clear props", "clear overlays") && same("clear audio", "stop music")
              && CommandParser.parse("clear messages") == [.clear(.messages)] && CommandParser.parse("hide message") == [.hideMessage])
        // Older words a Companion button may already send still do what they did.
        check("remote.words.oldStillWork", CommandParser.parse("stage layout \(S.stageLayout)") == [.setStageLayout(screen: nil, layout: layout.id)]
              && CommandParser.parse("clear to logo") == [.clearToLogo] && CommandParser.parse("next") == [.next]
              && CommandParser.parse("go to Chorus") == [.triggerGroup(name: "Chorus")])

        // Going live from a remote: off by default, refused with a reason, and the connector can't turn it on.
        check("remote.goLive.offByDefault", !ControlSettings().allowRemoteGoLive
              && (try? JSONDecoder().decode(ControlSettings.self, from: Data("{}".utf8)))?.allowRemoteGoLive == false
              && (try? JSONDecoder().decode(ControlSettings.self, from: Data(#"{"allowRemoteGoLive": true}"#.utf8)))?.allowRemoteGoLive == true)
        store.editShow { $0.control.allowRemoteGoLive = false }
        if !Broadcast.shared.streaming {
            check("remote.goLive.tcpRefused", TextCommand.reply("go live", source: "TCP") == "ERR " + TextCommand.goLiveRefusal)
            check("remote.goLive.toggleRefused", TextCommand.outcome("stream toggle", source: "UDP") == .refused(TextCommand.goLiveRefusal)
                  && TextCommand.outcome("start stream", source: "HTTP") == .refused(TextCommand.goLiveRefusal))
            NetworkControl.handleOSC(OSCMessage(address: "/stream/start", args: []))
            check("remote.goLive.oscRefused", services.recent.last.map { $0.source == "OSC" && !$0.ok } == true && !Broadcast.shared.streaming)
            // The command lists say refused, not unknown, for a command that was understood and not run.
            check("remote.goLive.listedRefused", services.recent.last?.result == "refused"
                  && { _ = TextCommand.outcome("nonsense words here", source: "TCP"); return services.recent.last?.result == "unknown" }())
            // Ending the stream is never refused.
            check("remote.goLive.endAllowed", TextCommand.outcome("end stream", source: "TCP") == .ok)
        }
        check("remote.goLive.startsStream", TextCommand.startsStream(.stream(true)) && !TextCommand.startsStream(.stream(false))
              && TextCommand.startsStream(.stream(nil)) == !Broadcast.shared.streaming && !TextCommand.startsStream(.next))
        _ = try? ObjectTools.set("setting", "control", ["value": ["allowRemoteGoLive": true, "tcpPort": store.show.control.tcpPort]], replace: false)
        check("remote.goLive.controlPatchIgnored", !store.show.control.allowRemoteGoLive && ObjectTools.operatorOnlyControlKeys.contains("allowRemoteGoLive"))
        // The connector may change Let remotes go live: on asks the operator, a no changes nothing, off never asks.
        var asked: String? = nil
        let no = await AssistantTools.run("set_object", ["kind": "setting", "id": "remote", "object": ["allowRemoteGoLive": true]]) { q in asked = q; return false }
        check("remote.goLive.connectorAsks", no.isError && asked?.contains("start the live stream") == true && !store.show.control.allowRemoteGoLive)
        asked = nil
        let yes = await AssistantTools.run("set_object", ["kind": "setting", "id": "remote", "object": ["allowRemoteGoLive": true]]) { q in asked = q; return true }
        check("remote.goLive.connectorTurnsOn", !yes.isError && asked != nil && store.show.control.allowRemoteGoLive
              && yes.text.contains("\"allowRemoteGoLive\":true"))
        asked = nil
        let off = await AssistantTools.run("set_object", ["kind": "setting", "id": "control", "object": ["allowRemoteGoLive": false]]) { q in asked = q; return true }
        check("remote.goLive.connectorTurnsOffWithoutAsking", !off.isError && asked == nil && !store.show.control.allowRemoteGoLive)
        let other = await AssistantTools.run("set_object", ["kind": "setting", "id": "remote", "object": ["allowRemoteGoLive": false, "tcpPort": 1]]) { _ in true }
        check("remote.goLive.remoteOnlyThatField", other.isError && store.show.control.tcpPort != 1)
        // Even with it on, the connector's own go-live still asks the operator.
        if !Broadcast.shared.streaming {
            asked = nil
            let live = await AssistantTools.run("live", ["command": "stream start"]) { q in asked = q; return false }
            check("remote.goLive.connectorStillAsksToGoLive", asked?.contains("start streaming") == true && !Broadcast.shared.streaming
                  && live.text.contains("didn't start"))
        }
        store.editShow { $0.control.allowRemoteGoLive = false }
        // Other remote commands carry on as before, with the TCP port's answers unchanged.
        check("remote.tcp.ok", TextCommand.reply("look \(S.look)", source: "TCP") == "OK" && store.show.lookID == look.id)
        check("remote.tcp.unknown", TextCommand.reply("fly to the moon", source: "TCP") == "ERR unknown command")

        // The indicator: off with nothing listening, waiting while a port listens, connected with a connection
        // open or a command in the last two minutes.
        services.status = [:]; services.peers = [:]; services.recent = []
        check("remote.indicator.off", services.remoteState() == .off)
        services.status["Presentation API"] = "Listening on 50001"
        check("remote.indicator.waiting", services.remoteState() == .waiting)
        services.setPeers("Presentation API", ["127.0.0.1"])
        check("remote.indicator.connected", services.remoteState() == .connected)
        services.setPeers("Presentation API", [])
        check("remote.indicator.peersCleared", services.peers["Presentation API"] == nil && services.remoteState() == .waiting)
        services.note("next", source: "TCP", ok: true)
        check("remote.indicator.recentCommand", services.remoteState() == .connected && services.lastRemote?.text == "next")
        check("remote.indicator.goesQuiet", services.remoteState(at: Date().addingTimeInterval(ControlServices.recentWindow + 5)) == .waiting)
        services.note("next", source: "Setup", ok: true)
        check("remote.indicator.notFromThisMac", services.lastRemote?.source == "TCP")
        check("remote.indicator.summary", RemoteIndicator.summary(.connected, last: services.lastRemote).hasPrefix("Remote connected. Last: next from TCP"))

        // Every Presentation API request the Help page lists is answered (the recording and the status stream
        // are left out: one records to disk, the other stays open), and each one that acts is noted.
        func filled(_ path: String) -> String {
            var p = path
            for (k, v) in [("presentation/<id>", "presentation/\(song.name)"), ("playlist/<id>", "playlist/\(playlist.name)"),
                           ("macro/<id>", "macro/\(macro.name)"), ("look/<id>", "look/\(look.name)"), ("prop/<id>", "prop/\(prop.name)"),
                           ("message/<id>", "message/\(message.name)"), ("timer/<id>", "timer/\(timer.name)"), ("group/<id>", "group/x"),
                           ("screen/<screen>", "screen/\(stage.name)"), ("layout/<layout>", "layout/\(layout.name)"),
                           ("<index>", "0"), ("<name>", RemoteCommands.Sample.section), ("<layer>", "slide")] {
                p = p.replacingOccurrences(of: k, with: v)
            }
            return p
        }
        var unanswered: [String] = []
        for e in RemoteCommands.presentationAPI where !e.path.hasPrefix("/v1/capture") && !e.path.hasPrefix("/v1/status/updates") {
            let body = e.path.hasSuffix("audience_screens") ? "true" : e.path.hasSuffix("stage/message") ? "Two minutes" : ""
            let req = HTTPRequest(method: e.method, path: filled(e.path), query: [:], headers: [:], body: Data(body.utf8))
            let r = PresentationAPI.respond(req, path: PresentationAPI.normal(req.path))
            if r.status >= 400 { unanswered.append("\(e.method) \(filled(e.path)) \(r.status)") }
        }
        check("remote.api.everyListedRequestAnswers", unanswered.isEmpty)
        if !unanswered.isEmpty { Live.shared.log("Presentation API requests not answered: " + unanswered.joined(separator: ", ")) }
        check("remote.api.noted", services.recent.contains { $0.source == "Presentation API" && $0.text.contains("/v1/trigger/next") })

        // The connector reads the reference and the remotes' state, and can't write it.
        let read = try? ObjectTools.get("setting", "remote")
        check("remote.connector.read", read.map { $0.text.contains("\"textCommands\"") && $0.text.contains("\"allowRemoteGoLive\":false")
              && $0.text.contains("props <name>") } == true)
        check("remote.connector.readOnly", (try? ObjectTools.set("setting", "remote", ["value": [:] as [String: Any]], replace: false)) == nil)
        // Help opens on its Remote commands page from a command, the menu or a link.
        ui.helpTab = .keys
        _ = CommandParser.parse("help remote commands"); await settled()
        check("remote.help.opens", ui.helpTab == .remote && HelpView.Tab.allCases == [.keys, .remote])
    }
}
#endif
