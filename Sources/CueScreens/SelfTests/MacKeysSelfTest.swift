// Development self-tests: compiled into debug builds only, never into a release.
#if DEBUG
import Foundation
import AppKit

/// Development check for the Mac keys and commands: CUESCREENS_MACKEYSTEST=<report.json> on a throwaway
/// library (CUESCREENS_LIBRARY). Opens no ports and no connector, so it can run beside the operator's own copy.
/// Library undo and redo, slide Delete, Cut and Paste with undo, undo never reopening an output, and a double
/// click on the toolbar zooming the window, and the menu keys on ProPresenter 7's layout (KeyMap) with the older
/// keys still working. Writes every check as true or false plus "failed", then quits.
@MainActor
enum MacKeysSelfTest {
    static func runIfAsked() {
        guard let out = ProcessInfo.processInfo.environment["CUESCREENS_MACKEYSTEST"] else { return }
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            var r: [String: Any] = [:]
            func check(_ name: String, _ ok: Bool) { r[name] = ok }
            let store = Store.shared, ui = UIState.shared
            Store.testActing = true
            func settle() async { try? await Task.sleep(nanoseconds: 1_000_000_000) }   // past the 0.8 s burst

            // A presentation deleted and brought back, with its playlist place.
            if let p = store.presentations.first(where: { pr in store.show.playlists.contains { pl in pl.items.contains { if case .presentation(pr.id) = $0.kind { return true }; return false } } }) {
                let inPlaylists = store.show.playlists.map { $0.items.count }
                store.delete(p.id)
                check("delete removes", store.presentation(p.id) == nil)
                await settle()
                store.undo()
                check("undo restores presentation", store.presentation(p.id)?.groups == p.groups)
                check("undo restores playlist items", store.show.playlists.map { $0.items.count } == inPlaylists)
                await settle()
                store.redo()
                check("redo deletes again", store.presentation(p.id) == nil)
                await settle()
                store.undo()
                await settle()
            } else { check("library has a playlist song", false) }

            // A show edit, with an output change in between that undo must leave alone.
            if !store.show.playlists.isEmpty {
                let name = store.show.playlists[0].name
                store.editShow { $0.playlists[0].name = "Renamed by test" }
                await settle()
                Store.testActing = false
                if !store.show.screens.isEmpty { store.editShow { $0.screens[0].enabled.toggle() } }
                let enabled = store.show.screens.first?.enabled
                Store.testActing = true
                store.undo()
                check("undo renames back", store.show.playlists[0].name == name)
                check("undo leaves screens alone", store.show.screens.first?.enabled == enabled)
                if !store.show.screens.isEmpty { Store.testActing = false; store.editShow { $0.screens[0].enabled.toggle() }; Store.testActing = true }
                await settle()
            }

            // Typing bursts are one step.
            if !store.show.playlists.isEmpty {
                let name = store.show.playlists[0].name
                for i in 1...5 { store.editShow { $0.playlists[0].name = name + String(repeating: "x", count: i) } }
                store.undo()
                check("a burst is one undo", store.show.playlists[0].name == name)
                await settle()
            }

            // Slide grid: Delete, undo, Cut, Paste.
            let window = NSApp.windows.first { $0.title == TestCopy.mainWindowTitle }
            check("operator window uses the application name", window?.title == "Churchfront Screens")
            if let p = store.presentations.first(where: { $0.groups.contains { $0.slides.count >= 2 } }), let window {
                ui.editing = false
                ui.presentationID = p.id
                let g = p.groups.first { $0.slides.count >= 2 }!
                let count = p.groups.flatMap(\.slides).count
                ui.selectedSlideID = g.slides[0].id
                let ok = KeyControl.shared.slideCommand("delete", in: window)
                check("delete slide", ok && store.presentation(p.id)?.groups.flatMap(\.slides).count == count - 1)
                check("next slide selected", ui.selectedSlideID == g.slides[1].id)
                await settle()
                store.undo()
                check("undo brings slide back", store.presentation(p.id)?.groups.flatMap(\.slides).count == count)
                await settle()
                ui.selectedSlideID = g.slides[0].id
                _ = KeyControl.shared.slideCommand("x", in: window)
                check("cut removes", store.presentation(p.id)?.groups.flatMap(\.slides).count == count - 1)
                await settle()
                _ = KeyControl.shared.slideCommand("v", in: window)
                check("paste puts it back", store.presentation(p.id)?.groups.flatMap(\.slides).count == count)
            } else { check("library has a two slide group", false) }

            // Double click on the toolbar: the window zooms (or does what System Settings says).
            if let window {
                window.setFrame(NSRect(x: 100, y: 100, width: 1200, height: 760), display: true)
                try? await Task.sleep(nanoseconds: 500_000_000)
                let before = window.frame
                let point = NSPoint(x: window.frame.width / 2 - 260, y: window.contentLayoutRect.maxY - 40)
                for n in 1...2 {
                    for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                        if let e = NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                                      windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: n, pressure: 1) {
                            if type == .leftMouseDown && n == 1 {
                                // The first press starts a window drag, which waits for the release.
                                NSApp.postEvent(NSEvent.mouseEvent(with: .leftMouseUp, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                                                   windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 0)!, atStart: false)
                            }
                            window.sendEvent(e)
                        }
                    }
                }
                try? await Task.sleep(nanoseconds: 800_000_000)
                r["frame before"] = NSStringFromRect(before)
                r["frame after"] = NSStringFromRect(window.frame)
                check("double click zooms", window.frame != before)
            }

            // The menu keys, on ProPresenter 7's layout.
            await keyMap(check)

            r["failed"] = r.filter { ($0.value as? Bool) == false }.map(\.key).sorted()
            if let data = try? JSONSerialization.data(withJSONObject: r, options: [.prettyPrinted, .sortedKeys]) {
                try? data.write(to: URL(fileURLWithPath: out))
            }
            NSApp.terminate(nil)
        }
    }

    /// The key map: ProPresenter 7's keys (its public "Keyboard Shortcuts in ProPresenter" article,
    /// support.renewedvision.com/hc/en-us/articles/360042123293) for the commands this app shares, each in the
    /// menu bar once, Command M left as Minimize, the older keys still working, and Help listing them all.
    private static func keyMap(_ check: (String, Bool) -> Void) async {
        typealias C = KeyMap.Command
        let pp: [C: String] = [
            .newPresentation: "Command N", .newSlide: "Shift Command N", .importFiles: "Shift Command I", .bible: "Control B",
            .showLivePresentation: "Command L", .showLiveAnnouncement: "Shift Command L", .revealInLibrary: "Option Command L",
            .outputs: "Command 1", .screens: "Option Command 1", .design: "Shift Command 1", .stageLayouts: "Command 4",
            .showMode: "Control S", .editMode: "Control E", .timers: "Control C", .messages: "Control M", .props: "Control P",
            .stage: "Shift Command S", .mediaBrowser: "Control V",
        ]
        for (c, keys) in pp { check("keymap.pp.\(c.rawValue)", KeyMap.shortcut(c).keys == keys && KeyMap.shortcut(c).proPresenter) }
        check("keymap.pp.onlyThose", KeyMap.shortcuts.filter(\.proPresenter).count == pp.count)
        check("keymap.everyCommand", Set(KeyMap.shortcuts.map(\.command)) == Set(C.allCases) && KeyMap.shortcuts.count == C.allCases.count)
        let combos = KeyMap.shortcuts.map { "\($0.key)\($0.modifiers.rawValue)" }
        check("keymap.noTwoAlike", Set(combos).count == combos.count)
        check("keymap.commandMFree", !KeyMap.shortcuts.contains { $0.key == "m" && $0.modifiers == .command })
        check("keymap.formerFree", KeyMap.former.allSatisfy { f in !combos.contains("\(f.key)\(f.modifiers.rawValue)") })
        // The keys the ProPresenter layout took are no longer the old commands' keys.
        check("keymap.moved", KeyMap.shortcut(.searchSong).keys == "Control Command N" && KeyMap.shortcut(.service).keys == "Option Command S"
              && KeyMap.shortcut(.designWindow).keys == "Option Shift Command 1")

        // The menu bar: each key on its own item, once.
        let mask: NSEvent.ModifierFlags = [.command, .shift, .option, .control]
        func items(_ menu: NSMenu?) -> [NSMenuItem] { (menu?.items ?? []).flatMap { [$0] + items($0.submenu) } }
        let all = items(NSApp.mainMenu)
        check("keymap.menu.built", !all.isEmpty)
        for s in KeyMap.shortcuts {
            let flags = KeyMap.modifierFlags(s.modifiers)
            let hits = all.filter { $0.keyEquivalent.lowercased() == String(s.key) && $0.keyEquivalentModifierMask.intersection(mask) == flags }
            check("keymap.menu.\(s.command.rawValue)", hits.count == 1 && hits[0].title.contains(s.menu))
        }
        let minimize = all.filter { $0.keyEquivalent == "m" && $0.keyEquivalentModifierMask.intersection(mask) == .command }
        check("keymap.menu.commandMMinimizes", minimize.count == 1 && minimize[0].title == "Minimize")

        let ui = UIState.shared, live = Live.shared, store = Store.shared
        let window = NSApp.windows.first { $0.title == TestCopy.mainWindowTitle }
        // The older keys, through the key handler.
        check("keymap.former.lookup", KeyMap.formerCommand("2", [.command, .control]) == .editMode && KeyMap.formerCommand("I", .command) == .importFiles
              && KeyMap.formerCommand("b", [.command, .shift]) == .bible && KeyMap.formerCommand("2", [.command, .option]) == .mediaBrowser
              && KeyMap.formerCommand("n", [.command, .shift]) == nil && KeyMap.formerCommand("l", [.command, .shift]) == nil)
        if let w = window {
            w.makeFirstResponder(nil)
            func press(_ c: String, _ code: UInt16, _ flags: NSEvent.ModifierFlags) -> Bool {
                let e = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: w.windowNumber,
                                         context: nil, characters: c, charactersIgnoringModifiers: c, isARepeat: false, keyCode: code)!
                return KeyControl.shared.handle(e)
            }
            let wasShow = ui.showMode
            ui.showMode = true
            check("keymap.former.controlCommand2", press("2", 19, [.command, .control]) && ui.mode == .program)
            check("keymap.former.controlCommand1", press("1", 18, [.command, .control]) && ui.mode == .operate)
            ui.showMode = wasShow
        } else { check("keymap.former.window", false) }

        // What the new keys do.
        let wasShow = ui.showMode
        ui.showMode = false
        KeyMap.perform(.timers)
        check("keymap.do.timersInEdit", ui.editTab == .tools && ui.tool == .timers)
        KeyMap.perform(.messages)
        check("keymap.do.messagesInEdit", ui.editTab == .tools && ui.tool == .messages)
        ui.showMode = true
        KeyMap.perform(.props)
        check("keymap.do.propsInShow", ui.showMode && ui.showTab == .props)
        KeyMap.perform(.messages)
        check("keymap.do.messagesInShow", ui.showTab == .messages)
        ui.showMode = wasShow
        ui.editTab = .slides

        let songs = store.presentations.filter { !$0.groups.flatMap(\.slides).isEmpty && $0.kind != .announcement }
        if songs.count >= 2 {
            let a = songs[0], b = songs[1]
            ui.editing = false
            live.perform(.triggerSlide(presentation: a.id, index: 0), source: "test")
            ui.presentationID = b.id
            KeyMap.perform(.showLivePresentation)
            check("keymap.do.showLive", ui.presentationID == a.id)
            ui.sidebar = .playlists
            KeyMap.perform(.revealInLibrary)
            check("keymap.do.reveal", ui.sidebar == .library && !ui.collapsed.contains(a.kind.rawValue))
            ui.sidebar = .playlists
            ui.selectedSlideID = a.groups.flatMap(\.slides).first?.id
            KeyMap.perform(.newSlide)
            check("keymap.do.newSlide", ui.newSlideAfter?.presentationID == a.id && ui.newSlideAfter?.after == ui.selectedSlideID)
            ui.newSlideAfter = nil
            live.perform(.clearAll, source: "test")
        } else { check("keymap.do.twoPresentations", false) }

        // Remotes reach the same commands.
        check("keymap.remote.openLive", !CommandParser.parse("open live").isEmpty && !CommandParser.parse("open live announcement").isEmpty)
        check("keymap.remote.reveal", !CommandParser.parse("reveal in library").isEmpty && CommandParser.parse("open nonsense").isEmpty)
        try? await Task.sleep(nanoseconds: 300_000_000)
        ui.sidebar = .playlists

        // Help lists every key once, ProPresenter's included.
        let rows = HelpView.keyRows.map(\.0)
        check("keymap.help.unique", Set(rows).count == rows.count)
        check("keymap.help.everyKey", KeyMap.shortcuts.allSatisfy { rows.contains($0.keys) })
        check("keymap.help.former", HelpView.keyRows.contains { $0.0 == "Older keys" && $0.1.contains("Control Command 1") })
        check("keymap.help.minimize", HelpView.keyRows.contains { $0.0 == "Command M" && $0.1.contains("Minimize") })
    }
}
#endif
