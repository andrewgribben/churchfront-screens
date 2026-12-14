// Development self-tests: compiled into debug builds only, never into a release.
#if DEBUG
import AppKit
import Foundation

/// What the redesign audit found lost or out of date, part of the bugfix suite: the macro icon goes back to the
/// default, Show mode's Record gate locks or hides GO LIVE and the Stream panel, the AI changes count is in Edit's
/// workspace bar, the copy no longer sends people to Setup mode, the Record tab or Broadcast mode, the connector
/// knows the website box, and the View and Screens menus' switches have text commands. Nothing here goes live,
/// identifies displays or takes a screen.
extension BugfixSelfTest {
    @MainActor static func redesignAuditFixes(_ check: (String, Bool) -> Void) async {
        let ui = UIState.shared, store = Store.shared
        let wasMode = ui.mode, wasPanel = ui.streamPanel, wasProfile = store.show.showProfile
        let wasMonitors = ui.monitorsOff, wasService = ui.serviceOff, wasBin = ui.playlistBinOpen
        let wasBrowser = ui.browserOff, wasBottom = ui.bottom
        let wasMixer = UserDefaults.standard.object(forKey: ViewCommands.mixerKey)
        defer {
            if ui.customizingShow { ui.customizingShow = false }
            ui.mode = wasMode; ui.streamPanel = wasPanel
            store.editShow { $0.showProfile = wasProfile }
            ui.monitorsOff = wasMonitors; ui.serviceOff = wasService; ui.playlistBinOpen = wasBin
            ui.browserOff = wasBrowser; ui.bottom = wasBottom
            UserDefaults.standard.set(wasMixer, forKey: ViewCommands.mixerKey)
        }
        func settled() async { try? await Task.sleep(nanoseconds: 250_000_000) }

        // The macro icon menu starts with the default, nil, so a chosen icon can be taken back.
        check("audit.macroIcon.defaultFirst", MacroIcons.choices.first == .some(nil) && MacroIcons.choices.count == MacroIcons.all.count + 1
              && MacroIcons.title(nil).hasPrefix("Default") && MacroIcons.fallback == "bolt.fill")
        if let id = store.show.macros.first?.id {
            store.editShow { s in if let i = s.macros.firstIndex(where: { $0.id == id }) { s.macros[i].icon = "heart" } }
            store.editShow { s in if let i = s.macros.firstIndex(where: { $0.id == id }) { s.macros[i].icon = MacroIcons.choices[0] } }
            check("audit.macroIcon.backToDefault", store.show.macros.first { $0.id == id }?.icon == nil)
        }

        // Show mode's Record gate: open as standard (GO LIVE has been in every mode since the Stream panel), and it
        // can lock or hide. Saved libraries keep only what differs, so one with Record left alone stays open.
        check("audit.record.standardOpen", ShowGate.record.standard == .open && ShowProfile().state(.record) == .open)
        check("audit.record.locksAndHides", ShowGate.record.states == [.open, .locked, .hidden])
        let oldSaved = try? JSONDecoder().decode(ShowProfile.self, from: Data(#"{"states": {"record": "open"}}"#.utf8))
        check("audit.record.savedOpenStaysOpen", oldSaved?.state(.record) == .open)

        ui.streamPanel = false
        ui.mode = .operate
        store.editShow { $0.showProfile = ShowProfile() }
        ui.toggleStreamPanel()
        check("audit.record.openOpensPanel", ui.streamPanel && ui.streamPanelShown)
        ui.toggleStreamPanel()
        check("audit.record.openCloses", !ui.streamPanel)

        // Locked: the panel opens to watch, with its buttons off.
        store.editShow { $0.showProfile.set(.record, .locked) }
        check("audit.record.lockedState", ui.gate(.record) == .locked && !ui.allows(.record))
        ui.toggleStreamPanel()
        check("audit.record.lockedStillOpens", ui.streamPanel && ui.streamPanelShown)

        // Hidden: no panel in Show mode, and GO LIVE or View > Stream don't open it; Edit mode still has it.
        store.editShow { $0.showProfile.set(.record, .hidden) }
        check("audit.record.hiddenHidesOpenPanel", ui.streamPanel && !ui.streamPanelShown && !ui.shows(.record))
        ui.streamPanel = false
        ui.toggleStreamPanel()
        check("audit.record.hiddenRefuses", !ui.streamPanel)
        ui.mode = .program
        check("audit.record.editAlwaysOpen", ui.gate(.record) == .open)
        ui.toggleStreamPanel()
        check("audit.record.editOpens", ui.streamPanelShown)
        ui.mode = .operate
        check("audit.record.backToShowHidden", !ui.streamPanelShown)
        // Remotes are never gated: the commands still parse as before.
        check("audit.record.remotesUngated", CommandParser.parse("record toggle") == [.record(nil)] && CommandParser.parse("stream stop") == [.stream(false)])
        // While customizing, everything shows (the badge on GO LIVE changes it).
        ui.customizingShow = true
        check("audit.record.customizingShows", ui.gate(.record) == .open)
        ui.customizingShow = false
        check("audit.record.detail", ShowGate.record.detail.contains("going live") && ShowGate.record.detail.contains("recording"))
        store.editShow { $0.showProfile = ShowProfile() }
        ui.streamPanel = false
        ui.mode = .program

        // The AI changes count, back in Edit's workspace bar.
        let today = Date()
        func entry(_ who: ChangeEntry.Who) -> ChangeEntry { ChangeEntry(who: who, name: "test", before: store.snapshot()) }
        check("audit.aiCount.counts", EditWorkspaceBar.aiChangesToday([entry(.ai), entry(.you), entry(.ai)], now: today) == 2
              && EditWorkspaceBar.aiChangesToday([entry(.ai)], now: today.addingTimeInterval(-3 * 86_400)) == 0)

        // Copy that pointed at places that are gone.
        let tool = BroadcastTools.definitions.first?["description"] as? String ?? ""
        check("audit.copy.broadcastTool", tool.contains("GO") && tool.contains("Stream panel") && !tool.contains("Record tab") && !tool.contains("Broadcast mode"))
        check("audit.copy.toolsTabHelp", !EditWorkspaceBar.help(.tools).hasSuffix("sync and recording"))

        // The connector knows the website box: edit_slides website adds one, changes it, and takes it off.
        var slide = Slide.text("Welcome")
        try? SongTools.setWebsite(&slide, "example.org")
        func sites(_ s: Slide) -> [String] { s.elements.compactMap { if case .media(let m)? = $0.source, m.kind == .web { return m.path }; return nil } }
        check("audit.web.adds", sites(slide) == ["https://example.org"] && slide.elements.contains { $0.kind == .shape && $0.name == "Website" })
        try? SongTools.setWebsite(&slide, "https://example.com/page")
        check("audit.web.changes", sites(slide) == ["https://example.com/page"])
        check("audit.web.refusesNonWeb", (try? SongTools.setWebsite(&slide, "file:///etc/hosts")) == nil && sites(slide) == ["https://example.com/page"])
        // The shape set_object's description gives is the one the library stores.
        if let e = slide.elements.first(where: { $0.name == "Website" }), let json = try? ObjectTools.dict(e) as? [String: Any],
           let media = (json["source"] as? [String: Any])?["media"] as? [String: Any], let ref = media["_0"] as? [String: Any] {
            check("audit.web.shapeDescribed", ref["kind"] as? String == "web" && json["kind"] as? String == "shape" && json["shape"] as? String == "rectangle")
        } else { check("audit.web.shapeDescribed", false) }
        try? SongTools.setWebsite(&slide, "")
        check("audit.web.removes", sites(slide).isEmpty && slide.elements.contains { $0.kind == .text })
        let described = (ObjectTools.definitions + SongTools.definitions).compactMap { $0["description"] as? String }.joined()
        let stage = ObjectTools.collections.first { $0.kind == "stage_layout" }?.what ?? ""
        check("audit.web.described", described.contains("website") && described.contains("kind: \"web\"") && stage.contains("website"))

        // The View and Screens menus' switches by text command (and so the connector's live tool).
        typealias V = ViewCommands
        check("audit.view.resolves", V.resolve(head: "view", rest: "monitors off") == .some(.view(.monitors, false))
              && V.resolve(head: "view", rest: "service") == .some(.view(.service, nil))
              && V.resolve(head: "view", rest: "playlists toggle") == .some(.view(.playlists, nil))
              && V.resolve(head: "view", rest: "media browser on") == .some(.view(.media, true))
              && V.resolve(head: "view", rest: "audio hide") == .some(.view(.audio, false))
              && V.resolve(head: "view", rest: "mixer on") == .some(.view(.mixer, true)))
        check("audit.view.others", V.resolve(head: "customize", rest: "show") == .some(.customize(true))
              && V.resolve(head: "customize", rest: "show mode done") == .some(.customize(false))
              && V.resolve(head: "view", rest: "customize show") == .some(.customize(true))
              && V.resolve(head: "screens", rest: "identify") == .some(.identify)
              && V.resolve(head: "identify", rest: "displays") == .some(.identify)
              && V.resolve(head: "screens", rest: "reopen") == .some(.reopen)
              && V.resolve(head: "reopen", rest: "output windows") == .some(.reopen))
        check("audit.view.key", V.resolve(head: "key", rest: "monitors") == .some(.key(.monitors))
              && V.resolve(head: "key", rest: "show live presentation") == .some(.key(.showLivePresentation))
              && V.resolve(head: "key", rest: "Configure Screens") == .some(.key(.screens))
              && KeyMap.Command.allCases.allSatisfy { V.command($0.rawValue.lowercased()) == $0 })
        check("audit.view.unknown", CommandParser.parse("view nothing") == [] && CommandParser.parse("key nothing") == []
              && V.resolve(head: "screens", rest: "elsewhere") == nil && V.resolve(head: "next", rest: "") == nil)
        // Driven for real: each part on and off, as the menu does.
        for p in V.Part.allCases {
            _ = CommandParser.parse("view \(p.rawValue) on"); await settled()
            let on = V.isOn(p)
            _ = CommandParser.parse("view \(p.rawValue) off"); await settled()
            let off = !V.isOn(p)
            _ = CommandParser.parse("view \(p.rawValue)"); await settled()
            check("audit.view.drives.\(p.rawValue)", on && off && V.isOn(p))
        }
        ui.monitorsOff = true
        _ = CommandParser.parse("key monitors"); await settled()
        check("audit.view.keyRuns", !ui.monitorsOff)
        _ = CommandParser.parse("customize show"); await settled()
        let customizing = ui.customizingShow
        _ = CommandParser.parse("customize show done"); await settled()
        check("audit.view.customize", customizing && !ui.customizingShow && ui.mode == .program)
        let view = ConnectorTools.now()["view"] as? [String: Any]
        check("audit.view.getNow", view?["monitors"] as? Bool == true && view?["mixer"] != nil && view?["customizing_show"] as? Bool == false)
        let live = AssistantTools.definitions.first { $0["name"] as? String == "live" }?["description"] as? String ?? ""
        check("audit.view.liveDescribed", ["view monitors", "customize show", "screens identify", "key <command>"].allSatisfy(live.contains))
        let listed = RemoteCommands.text.flatMap(\.entries).map(\.command)
        check("audit.view.helpListed", listed.contains { $0.hasPrefix("view monitors") } && listed.contains { $0.hasPrefix("customize show") }
              && listed.contains { $0.hasPrefix("screens identify") } && listed.contains("key <command>"))

        // Clear all still leaves the video input up (the setting that changed that was removed on purpose).
        // (246.clearAllLeavesIt and 246.clearAllKeepsIt run it on a live input.)
        check("audit.clearAll.leavesInput", CommandParser.parse("clear all") == [.clearAll] && CommandParser.parse("clear input") == [.clear(.videoInput)])
    }
}
#endif
