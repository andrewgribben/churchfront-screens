// Development self-tests: compiled into debug builds only, never into a release.
#if DEBUG
import AppKit
import SwiftUI

extension BugfixSelfTest {
    /// Edit's tabs and Show's lower panel: tab orders dragged, kept and reset (keys follow names, not places),
    /// component tabs without the service column, message destinations, the slide inspector's background and
    /// macro, the Stage card, and the lower panel's one toggle with Media, Audio, Bibles and YouTube.
    @MainActor static func editTabsRework(_ check: (String, Bool) -> Void) async {
        let ui = UIState.shared, store = Store.shared, live = Live.shared
        let wasMode = ui.mode, wasEdit = ui.editTab, wasEditOrder = ui.editTabOrder, wasShowOrder = ui.showTabOrder
        let wasBottom = ui.bottom, wasOff = ui.browserOff, wasLower = ui.lowerTabOrder, wasShow = store.show
        defer {
            ui.mode = wasMode; ui.editTab = wasEdit; ui.editTabOrder = wasEditOrder; ui.showTabOrder = wasShowOrder
            ui.bottom = wasBottom; ui.browserOff = wasOff; ui.lowerTabOrder = wasLower
            live.perform(.hideMessage); live.perform(.hideStageMessage)
            store.editShow { $0 = wasShow }
        }
        func settled() async { try? await Task.sleep(nanoseconds: 300_000_000) }

        // Tab order: the first order, a move, the saved order read back, unknown names dropped, reset.
        check("tabs.edit.defaultOrder", UIState.EditTab.allCases.map(\.rawValue) == ["Slides", "Design", "Macros", "Timers", "Messages", "Props", "Cameras"])
        let moved = TabOrder.move(UIState.EditTab.props, onto: .slides, in: UIState.EditTab.allCases)
        check("tabs.move", moved.first == .props && moved.count == UIState.EditTab.allCases.count && Set(moved) == Set(UIState.EditTab.allCases))
        check("tabs.step", TabOrder.step(UIState.EditTab.slides, by: 1, in: UIState.EditTab.allCases)[1] == .slides
              && TabOrder.step(UIState.EditTab.slides, by: -1, in: UIState.EditTab.allCases) == UIState.EditTab.allCases)
        ui.editTabOrder = moved
        check("tabs.edit.saved", UserDefaults.standard.stringArray(forKey: TabOrder.editKey)?.first == "Props"
              && TabOrder.load(UIState.EditTab.self, key: TabOrder.editKey) == moved)
        UserDefaults.standard.set(["Nonsense", "Timers"], forKey: "selftest.tabOrder")
        let loaded = TabOrder.load(UIState.EditTab.self, key: "selftest.tabOrder")
        check("tabs.load.unknownDropped", loaded.first == .timers && loaded.count == UIState.EditTab.allCases.count)
        UserDefaults.standard.removeObject(forKey: "selftest.tabOrder")
        check("tabs.parse", TabOrder.parse("messages, slides", named: UIState.EditTab.named)?.prefix(2) == [.messages, .slides])

        // Remote words reorder and reset both rows.
        ui.mode = .program
        _ = CommandParser.parse("edit tabs macros, slides"); await settled()
        check("tabs.edit.command", ui.editTabOrder.prefix(2) == [.macros, .slides])
        _ = CommandParser.parse("edit reset tabs"); await settled()
        check("tabs.edit.reset", ui.editTabOrder == UIState.EditTab.allCases)
        _ = CommandParser.parse("show tabs props, messages"); await settled()
        check("tabs.show.command", ui.showTabOrder.prefix(2) == [.props, .messages])
        _ = CommandParser.parse("show reset tabs"); await settled()
        check("tabs.show.reset", ui.showTabOrder == UIState.ShowTab.allCases)

        // A reordered row doesn't change what a key does: the key opens its tab by name.
        ui.mode = .program
        ui.editTabOrder = UIState.EditTab.allCases.reversed()
        KeyMap.perform(.timers); await settled()
        check("tabs.keys.followName", ui.editTab == .timers)
        ui.editTabOrder = UIState.EditTab.allCases

        // Component tabs: no service column and no slides; Slides has them; Edit has no Program and Next monitors.
        for t in [UIState.EditTab.macros, .timers, .messages, .props] {
            ui.editTab = t
            check("tabs.component.\(t.rawValue.lowercased())", MainView.componentTab(ui) && !ui.browserVisible)
        }
        ui.editTab = .slides
        check("tabs.slides.notComponent", !MainView.componentTab(ui))
        check("tabs.edit.noMonitors", !ui.monitorsVisible)

        // Old words land on the new tabs.
        check("tabs.named.aliases", UIState.EditTab.named("timers and messages") == .timers && UIState.EditTab.named("stage") == .messages
              && UIState.EditTab.named("overlays") == .props && UIState.ShowTab.named("stage") == .messages)

        // Props are made in Edit's Props tab; Design has no Props section and sends a prop there.
        check("props.notInDesign", !DesignSection.allCases.map(\.rawValue).contains { $0.lowercased() == "props" })
        let prop = Prop(name: "Selftest prop")
        store.editShow { $0.props.append(prop) }
        DesignWindow.open(.prop(prop.id)); await settled()
        check("props.designRedirects", ui.mode == .program && ui.editTab == .props && ui.propToEdit == prop.id)
        ui.editProp(prop.id, canvas: true)
        check("props.canvasOpens", ui.propCanvasOpen && ui.editTab == .props)
        ui.editTab = .slides
        check("props.canvasClosesOffTab", !ui.propCanvasOpen)

        // Message destinations: audience on the messages layer, stage as the stage message, both on both. Hide
        // clears what a message put on stage, never a typed stage message.
        let audience = MessageDef(name: "Selftest audience", template: "Audience words")
        var stage = MessageDef(name: "Selftest stage", template: "Stage words"); stage.destination = .stage
        var both = MessageDef(name: "Selftest both", template: "Both words"); both.destination = .both
        store.editShow { $0.messages += [audience, stage, both] }
        check("messages.destination.default", audience.shows == .audience && MessageDestination.named("both") == .both)
        let old = try? JSONDecoder().decode(MessageDef.self, from: JSONEncoder().encode(MessageDef(name: "Old", template: "x")))
        check("messages.destination.oldDecodes", old?.destination == nil && old?.shows == .audience)
        check("messages.destination.encoded", (try? String(data: JSONEncoder().encode(stage), encoding: .utf8))??.contains("destination") == true)

        live.perform(.showMessage(audience.id, [:])); await settled()
        check("messages.audience.layer", live.message?.id == audience.id && live.stageMessage == nil)
        live.perform(.hideMessage); await settled()
        live.perform(.showMessage(stage.id, [:])); await settled()
        check("messages.stage.onStage", live.stageMessage == "Stage words" && live.stageMessageID == stage.id && live.message == nil)
        live.perform(.hideMessage); await settled()
        check("messages.stage.hideClears", live.stageMessage == nil && live.stageMessageID == nil)
        live.perform(.showMessage(both.id, [:])); await settled()
        check("messages.both", live.message?.id == both.id && live.stageMessage == "Both words")
        live.perform(.hideMessage); await settled()
        live.perform(.stageMessage("Typed")); await settled()
        live.perform(.hideMessage); await settled()
        check("messages.typedStageStays", live.stageMessage == "Typed" && live.stageMessageID == nil)
        live.perform(.hideStageMessage); await settled()

        // The tab bar's On air line names what is up.
        let pres = Presentation(name: "Selftest on air", groups: [SlideGroup(name: "Verse", color: SlideGroup.defaultColor(for: "Verse"), slides: [.text("One"), .text("Two")])])
        store.update(pres)
        live.perform(.triggerSlide(presentation: pres.id, index: 1)); await settled()
        let line = OnAirLine.text()
        check("onAir.line", line?.name == "Selftest on air" && line?.detail == "2 of 2")
        live.perform(.clearAll); await settled()

        // The slide inspector: Background from the media bin and Run a macro, both as a drop would do.
        let pic = MediaRef(path: "/tmp/selftest-background.png", kind: .image)
        let macro = Macro(name: "Selftest macro")
        store.editShow { $0.macros.append(macro) }
        let sid = pres.groups[0].slides[0].id
        SlideBackgroundRow.set(pic, slide: sid, in: pres.id)
        let withBg = store.presentation(pres.id)?.groups[0].slides[0]
        check("slide.background.set", withBg?.media?.path == pic.path && withBg?.media?.id != pic.id)
        SlideBackgroundRow.set(nil, slide: sid, in: pres.id)
        check("slide.background.cleared", store.presentation(pres.id)?.groups[0].slides[0].media == nil)
        RunMacroMenu.add(macro.id, slide: sid, in: pres.id)
        RunMacroMenu.add(macro.id, slide: sid, in: pres.id)
        check("slide.runMacro.once", store.presentation(pres.id)?.groups[0].slides[0].actions.filter { $0 == .macro(macro.id) }.count == 1)

        // Show's lower panel: Media, Audio, Bibles and YouTube, reorderable and kept; one toggle opens it on its
        // last tab; the media and audio keys and view words open it on theirs.
        ui.mode = .operate
        check("lower.tabs", UIState.Bottom.visible(in: .operate) == ui.lowerTabOrder
              && Set(ui.lowerTabOrder) == [.media, .audio, .bibles, .youtube])
        check("lower.edit.drawers", UIState.Bottom.visible(in: .program) == [.macros, .clock])
        ui.browserOff = true; ui.bottom = .bibles
        check("lower.tab.saved", UserDefaults.standard.string(forKey: "lowerTab") == "Bibles")
        ui.toggleLowerPanel()
        check("lower.toggle.opensLastTab", !ui.browserOff && ui.dockShows == .bibles)
        ui.toggleLowerPanel()
        check("lower.toggle.closes", ui.browserOff)
        KeyMap.perform(.mediaBrowser); await settled()
        check("lower.mediaKey.opensMedia", !ui.browserOff && ui.bottom == .media)
        KeyMap.perform(.audioBrowser); await settled()
        check("lower.audioKey.switchesTab", !ui.browserOff && ui.bottom == .audio)
        _ = CommandParser.parse("view youtube on"); await settled()
        check("lower.view.youtube", !ui.browserOff && ui.bottom == .youtube && ViewCommands.isOn(.youtube))
        _ = CommandParser.parse("view panel off"); await settled()
        check("lower.view.panelOff", ui.browserOff)
        _ = CommandParser.parse("view panel tabs bibles, youtube"); await settled()
        check("lower.view.order", ui.lowerTabOrder == [.bibles, .youtube, .media, .audio]
              && UserDefaults.standard.stringArray(forKey: TabOrder.lowerKey)?.first == "Bibles")
        _ = CommandParser.parse("view panel reset tabs"); await settled()
        check("lower.view.reset", ui.lowerTabOrder == UIState.Bottom.showSet)
        let state = ViewCommands.state()
        check("lower.getNow", state["panel_tab"] as? String == "youtube" && (state["panel_tabs"] as? [String])?.count == 4
              && state["edit_tabs"] != nil && state["show_tabs"] != nil)
        check("lower.liveDescribed", AssistantTools.listed.contains { ($0["description"] as? String)?.contains("view panel tabs") == true })

        // YouTube: words that aren't a link are sent as a search for the first match; links go as they are.
        check("youtube.searchTerm", MeTube.searchTerm("o come all ye faithful") == "ytsearch1:o come all ye faithful"
              && MeTube.searchTerm("https://video.example/1") == nil && MeTube.searchTerm("www.video.example") == nil)

        // The Bibles tab is the Bible sheet's own view, embedded.
        check("bibles.embedded", BibleSheet(embedded: true).embedded)
    }
}
#endif
