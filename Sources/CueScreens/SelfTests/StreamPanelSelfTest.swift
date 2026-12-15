// Development self-tests: compiled into debug builds only, never into a release.
#if DEBUG
import AppKit
import Foundation

/// Stream is a panel over Show or Edit, not a mode, part of the bugfix suite: the mode switch has two modes, every old
/// way to Stream (the mode, a saved mode, the commands, the menu key) opens the panel and leaves the mode alone, the
/// stream commands still parse, the connector sees whether the panel is open, and nothing here goes live.
extension BugfixSelfTest {
    @MainActor static func streamPanel(_ check: (String, Bool) -> Void) async {
        let ui = UIState.shared, b = Broadcast.shared
        let wasMode = ui.mode, wasPanel = ui.streamPanel, wasPage = ui.broadcastPage
        let savedMode = UserDefaults.standard.string(forKey: "uiMode")
        defer {
            ui.mode = wasMode; ui.streamPanel = wasPanel; ui.broadcastPage = wasPage
            UserDefaults.standard.set(savedMode, forKey: "uiMode")
        }
        func settled() async { try? await Task.sleep(nanoseconds: 250_000_000) }
        let wasStreaming = b.streaming

        check("stream.panel.twoModes", UIState.Mode.visible == [.operate, .program])
        // Asking for the old Stream mode opens the panel and keeps the mode.
        ui.streamPanel = false
        ui.mode = .program
        ui.mode = .broadcast
        check("stream.panel.modeOpensPanel", ui.mode == .program && ui.streamPanel)
        ui.streamPanel = false
        ui.mode = .operate
        ui.mode = .broadcast
        check("stream.panel.modeKeepsShow", ui.mode == .operate && ui.streamPanel)
        UserDefaults.standard.set("Stream", forKey: "uiMode")
        check("stream.panel.savedStreamOpensShow", UIState.savedMode == .operate)

        // The commands: stream [live|setup] opens the panel on that page, stream close shuts it.
        ui.streamPanel = false; ui.mode = .program
        check("stream.command.setupParses", CommandParser.parse("stream setup") == [.wait(0)])
        await settled()
        check("stream.command.setupLands", ui.streamPanel && ui.broadcastPage == .setup && ui.mode == .program)
        _ = CommandParser.parse("stream close"); await settled()
        check("stream.command.close", !ui.streamPanel && ui.mode == .program)
        _ = CommandParser.parse("stream live"); await settled()
        check("stream.command.live", ui.streamPanel && ui.broadcastPage == .live)
        _ = CommandParser.parse("stream hide"); await settled()
        _ = CommandParser.parse("broadcast"); await settled()
        check("stream.command.broadcastAlias", ui.streamPanel && ui.mode == .program)
        // Going live and ending by command parse as before (parsed here, never run).
        check("stream.command.goLiveWords", CommandParser.parse("stream start") == [.stream(true)] && CommandParser.parse("stream stop") == [.stream(false)]
              && CommandParser.parse("go live") == [.stream(true)] && CommandParser.parse("stream toggle") == [.stream(nil)])
        ui.openStream(.setup)
        check("stream.panel.openOnPage", ui.streamPanel && ui.broadcastPage == .setup)

        // The connector sees it.
        check("stream.connector.panelState", (ConnectorTools.now()["stream_panel"] as? Bool) == true)
        ui.streamPanel = false
        check("stream.connector.panelClosed", (ConnectorTools.now()["stream_panel"] as? Bool) == false)

        // Control-Command-3 is a View menu item on every Mac, streaming on or off.
        func item(_ menu: NSMenu?, _ match: (NSMenuItem) -> Bool) -> NSMenuItem? {
            guard let menu else { return nil }
            for i in menu.items { if match(i) { return i }; if let hit = item(i.submenu, match) { return hit } }
            return nil
        }
        let key = item(NSApp.mainMenu) { $0.title == "Stream" && $0.keyEquivalent == "3" }
        check("stream.menu.key", NSApp.mainMenu == nil
              || (key?.keyEquivalent == "3" && key?.keyEquivalentModifierMask.isSuperset(of: [.command, .control]) == true))

        // Help names the key and the GO LIVE button's new place; the old Stream mode row is gone.
        check("stream.help.key", HelpView.keyRows.contains { $0.0 == "Control Command 3" && $0.1.contains("Stream panel") && $0.1.contains("far right") }
              && !HelpView.keyRows.contains { $0.1 == "Stream mode" })
        check("stream.panel.neverWentLive", b.streaming == wasStreaming)
    }

    /// A service item's Edit button in Show mode switches to Edit and opens the editor there, even with Show mode's
    /// Edit slides locked; in Edit mode it opens the editor and leaves the mode alone. Done returns to Show either way.
    @MainActor static func itemEditSwitchesMode(_ check: (String, Bool) -> Void) {
        let ui = UIState.shared, store = Store.shared
        let wasMode = ui.mode, wasPresentation = ui.presentationID, wasTab = ui.editTab
        let wasProfile = store.show.showProfile
        defer {
            store.editShow { $0.showProfile = wasProfile }
            ui.mode = wasMode; ui.presentationID = wasPresentation; ui.editTab = wasTab
        }
        guard let p = store.presentations.first else { check("edit.item.hasPresentation", false); return }
        store.editShow { $0.showProfile.set(.editSlides, .locked) }
        ui.mode = .operate
        ui.editPresentation(p.id, item: nil)
        check("edit.item.showSwitchesToEdit", ui.mode == .program && ui.editing && ui.presentationID == p.id && ui.editTab == .slides)
        ui.finishSlideEditing()
        check("edit.item.doneReturnsToShow", ui.showMode && ui.presentationID == p.id)
        ui.mode = .program
        ui.editPresentation(p.id, item: nil)
        check("edit.item.editStaysInEdit", ui.mode == .program && ui.editing)
        ui.finishSlideEditing()
        check("edit.item.doneFromEditReturnsToShow", ui.showMode && ui.presentationID == p.id)
    }
}
#endif
