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
            await customShortcuts(check)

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
        check("keymap.do.timersInEdit", ui.editTab == .timers)
        KeyMap.perform(.messages)
        check("keymap.do.messagesInEdit", ui.editTab == .messages)
        KeyMap.perform(.props)
        check("keymap.do.propsInEdit", ui.editTab == .props)
        KeyMap.perform(.stage)
        check("keymap.do.stageInEdit", ui.editTab == .messages && ui.messageFilter == .stage)
        // Keys follow a tab's name, not its place: a new order changes nothing they do.
        let wasOrder = ui.editTabOrder
        ui.editTabOrder = UIState.EditTab.allCases.reversed()
        KeyMap.perform(.timers)
        check("keymap.do.followsName", ui.editTab == .timers)
        ui.editTabOrder = wasOrder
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

    /// Settings, Shortcuts: a command given a key of its own on this Mac, the menu bar, Help and the remote reference
    /// following it, clashes and the Mac's own keys refused, the recorder, the connector, and resetting.
    private static func customShortcuts(_ check: (String, Bool) -> Void) async {
        typealias C = KeyMap.Combo
        let custom = CustomKeys.shared, rec = ShortcutRecorder.shared
        custom.resetAll()
        let mask: NSEvent.ModifierFlags = [.command, .shift, .option, .control]
        func items(_ menu: NSMenu?) -> [NSMenuItem] { (menu?.items ?? []).flatMap { [$0] + items($0.submenu) } }
        func menuKey(_ title: String) -> (String, NSEvent.ModifierFlags)? {
            items(NSApp.mainMenu).first { $0.title == title }.map { ($0.keyEquivalent.lowercased(), $0.keyEquivalentModifierMask.intersection(mask)) }
        }
        check("shortcuts.page", SettingsView.Page.system.contains(.shortcuts) && SettingsView.Page.named("keyboard shortcuts")?.page == .shortcuts)

        // Words both ways.
        check("shortcuts.words", C(spoken: "Control Shift K") == C(key: "k", modifiers: [.control, .shift]) && C(spoken: "Command Comma") == C(key: ",", modifiers: .command)
              && C(spoken: "cmd+opt+5") == C(key: "5", modifiers: [.command, .option]) && C(spoken: "Control") == nil && C(spoken: "Control Banana") == nil
              && C(key: ",", modifiers: .command).keys == "Command Comma")

        // A new key for Timers: everywhere follows it.
        let k = C(key: "k", modifiers: [.control, .shift])
        do { try KeyMap.setKey(k, for: .timers) } catch { check("shortcuts.set.threw", false) }
        check("shortcuts.set", KeyMap.shortcut(.timers).keys == "Control Shift K" && KeyMap.shortcut(.timers).isCustom)
        try? await Task.sleep(nanoseconds: 600_000_000)
        let t = menuKey("Timers")
        check("shortcuts.menu", t?.0 == "k" && t?.1 == [.control, .shift])
        check("shortcuts.help", HelpView.keyRows.contains { $0.0 == "Control Shift K" && $0.1 == "Timers" } && !HelpView.keyRows.contains { $0.0 == "Control C" })
        check("shortcuts.saved", CustomKeys().overrides["timers"] == k && UserDefaults.standard.data(forKey: CustomKeys.defaultsKey) != nil)

        // Refused, with the reason.
        check("shortcuts.clash", KeyMap.problem(C(key: "s", modifiers: .control), for: .timers)?.contains("Show") == true)
        check("shortcuts.clashKept", (try? KeyMap.setKey(C(key: "s", modifiers: .control), for: .timers)) == nil && KeyMap.shortcut(.timers).keys == "Control Shift K")
        check("shortcuts.reserved", KeyMap.problem(C(key: "q", modifiers: .command), for: .timers)?.contains("Quit") == true
              && KeyMap.problem(C(key: "m", modifiers: .command), for: .props)?.contains("Minimize") == true)
        check("shortcuts.needsModifier", KeyMap.problem(C(key: "k", modifiers: []), for: .timers) != nil
              && KeyMap.problem(C(key: "k", modifiers: .shift), for: .timers) != nil && KeyMap.problem(C(key: "k", modifiers: .option), for: .timers) != nil)
        check("shortcuts.noArrow", C(characters: "\u{F700}", flags: .command) == nil && C(characters: "\r", flags: .command) == nil)
        check("shortcuts.ownKeyFine", KeyMap.problem(k, for: .timers) == nil)

        // An older key a command now uses is that command's.
        do { try KeyMap.setKey(C(key: "1", modifiers: [.command, .control]), for: .props) } catch { check("shortcuts.former.threw", false) }
        check("shortcuts.formerYields", KeyMap.formerCommand("1", [.command, .control]) == nil && KeyMap.formerCommand("2", [.command, .control]) == .editMode)
        custom.set(.props, nil)

        // The recorder: a key press becomes the key; a clash or Escape changes nothing; nothing else sees the key.
        let window = NSApp.windows.first { $0.title == TestCopy.mainWindowTitle }
        func press(_ c: String, _ code: UInt16, _ flags: NSEvent.ModifierFlags) -> NSEvent {
            NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: window?.windowNumber ?? 0,
                             context: nil, characters: c, charactersIgnoringModifiers: c, isARepeat: false, keyCode: code)!
        }
        rec.start(.messages)
        check("shortcuts.rec.keyControlSteps", rec.recording == .command(.messages) && !KeyControl.shared.handle(press("\u{F704}", 122, [])))
        rec.take(press("m", 46, [.control, .option]))
        check("shortcuts.rec.saved", rec.recording == nil && KeyMap.shortcut(.messages).keys == "Control Option M" && rec.warning == nil)
        rec.start(.messages)
        rec.take(press("s", 1, [.control]))
        check("shortcuts.rec.clashWarns", rec.recording == nil && rec.warning?.target == .command(.messages) && rec.warning?.text.contains("Show") == true
              && KeyMap.shortcut(.messages).keys == "Control Option M")
        rec.start(.messages)
        rec.take(press("\u{1B}", 53, []))
        check("shortcuts.rec.escape", rec.recording == nil && KeyMap.shortcut(.messages).keys == "Control Option M")
        rec.start(.stage)
        rec.take(press("!", 18, [.command, .shift, .option]))
        check("shortcuts.rec.shiftDigit", KeyMap.shortcut(.stage).keys == "Option Shift Command 1" || rec.warning != nil)
        rec.clearWarning()

        // The remote reference shows a changed key in place of its default.
        do { try KeyMap.setKey(C(key: "9", modifiers: [.control, .command]), for: .showMode) } catch { check("shortcuts.remote.threw", false) }
        check("shortcuts.remoteHelp", KeyMap.current(forDefault: "Control S") == "Control Command 9" && KeyMap.current(forDefault: "Command Z") == "Command Z")

        // Per command reset.
        custom.set(.timers, nil)
        check("shortcuts.resetOne", KeyMap.shortcut(.timers).keys == "Control C" && !KeyMap.shortcut(.timers).isCustom && custom.overrides["timers"] == nil)
        // Giving a command its default key back is the same as resetting it.
        do { try KeyMap.setKey(C(key: "e", modifiers: .control), for: .editMode) } catch { check("shortcuts.defaultAgain.threw", false) }
        check("shortcuts.defaultAgain", custom.overrides["editMode"] == nil)

        // The connector reads and sets them.
        func tool(_ name: String, _ input: [String: Any]) async -> String? {
            (try? await ObjectTools.run(name, input, confirm: { _ in true }))?.text
        }
        let read = await tool("get_object", ["kind": "setting", "id": "shortcuts"]) ?? ""
        check("shortcuts.connector.read", read.contains("\"command\":\"showMode\"") && read.contains("Control Command 9") && read.contains("default_is_propresenter"))
        let set = await tool("set_object", ["kind": "setting", "id": "shortcuts", "object": ["value": ["bible": "Control Option B"]]])
        check("shortcuts.connector.set", set != nil && KeyMap.shortcut(.bible).keys == "Control Option B")
        let clash = await tool("set_object", ["kind": "setting", "id": "shortcuts", "object": ["value": ["bible": "Control E"]]])
        check("shortcuts.connector.clash", clash == nil && KeyMap.shortcut(.bible).keys == "Control Option B")
        let bad = await tool("set_object", ["kind": "setting", "id": "shortcuts", "object": ["value": ["nosuch": "Control J"]]])
        check("shortcuts.connector.unknown", bad == nil)
        _ = await tool("set_object", ["kind": "setting", "id": "shortcuts", "object": ["value": ["bible": "default"]]])
        check("shortcuts.connector.default", KeyMap.shortcut(.bible).keys == "Control B")
        _ = await tool("set_object", ["kind": "setting", "id": "shortcuts", "object": ["value": ["reset_all": true]]])
        check("shortcuts.resetAll", custom.overrides.isEmpty && UserDefaults.standard.data(forKey: CustomKeys.defaultsKey) == nil
              && KeyMap.shortcuts.allSatisfy { !$0.isCustom } && KeyMap.shortcut(.showMode).keys == "Control S")
        try? await Task.sleep(nanoseconds: 600_000_000)
        let back = menuKey("Timers")
        check("shortcuts.menuBack", back?.0 == "c" && back?.1 == .control)
        await sectionKeys(check)
    }

    /// Settings, Shortcuts' song sections: ProPresenter's layout by default, each recordable and resettable as one
    /// key on its own, the key handler and Help following, the slide grid's label, and the connector.
    private static func sectionKeys(_ check: (String, Bool) -> Void) async {
        typealias S = SectionHotkeys.Section
        let custom = CustomKeys.shared, rec = ShortcutRecorder.shared, live = Live.shared, store = Store.shared, ui = UIState.shared
        custom.resetAll()
        let v2 = S(kind: "verse", number: 2), tag = S(kind: "tag", number: 1), chorus = S(kind: "chorus", number: 1)
        check("sections.defaults", SectionHotkeys.defaults.count == 17 && SectionHotkeys.key(for: v2) == "s" && SectionHotkeys.key(for: tag) == "t"
              && SectionHotkeys.keys["c"] == chorus && v2.id == "verse2" && tag.id == "tag")
        check("sections.groupLabel", SectionHotkeys.key(forGroup: "Verse 2") == "s" && SectionHotkeys.key(forGroup: "Chorus") == "c"
              && SectionHotkeys.key(forGroup: "Final Chorus") == nil && SectionHotkeys.key(forGroup: "Pre-Chorus") == "p")

        // Refused, with the reason.
        check("sections.clash", SectionHotkeys.problem("a", for: v2)?.contains("Verse 1") == true)
        check("sections.number", SectionHotkeys.problem("5", for: v2)?.contains("macros") == true)
        check("sections.modifier", SectionHotkeys.problem("q", flags: .command, for: v2) != nil && SectionHotkeys.problem("q", flags: .shift, for: v2) == nil)
        check("sections.space", SectionHotkeys.problem(" ", for: v2) != nil)

        // A new key: the handler, Help and the grid's label follow; the old key does nothing.
        do { try SectionHotkeys.setKey("Q", for: v2) } catch { check("sections.set.threw", false) }
        check("sections.set", SectionHotkeys.key(for: v2) == "q" && SectionHotkeys.keys["q"] == v2 && SectionHotkeys.keys["s"] == nil
              && custom.sectionOverrides["verse2"] == "q" && CustomKeys().sectionOverrides["verse2"] == "q")
        check("sections.help", SectionHotkeys.helpRows.first?.0 == "A, Q, D, F, G, H" && HelpView.keyRows.contains { $0.0 == "A, Q, D, F, G, H" })
        check("sections.labelFollows", SectionHotkeys.key(forGroup: "verse 2") == "q")

        // Pressing it in the operator window jumps to Verse 2 of the live song, the next start after the live slide.
        func g(_ n: String) -> SlideGroup { SlideGroup(name: n, color: .white, slides: [Slide.text("\(n) a"), Slide.text("\(n) b")]) }
        let gv1 = g("Verse 1"), gc = g("Chorus"), gv2 = g("Verse 2")
        var p = Presentation(name: "Section Keys Shortcut Song", kind: .song, groups: [gv1, gc, gv2])
        let arr = Arrangement(name: "Sung", groupIDs: [gv1.id, gv2.id, gc.id, gv2.id])
        p.arrangements = [arr]; p.arrangementID = arr.id
        store.update(p)
        let o = p.ordered()
        let starts = o.filter { $0.group.id == gv2.id && $0.slideIndex == 0 }.map(\.index)
        ui.editing = false
        if let w = NSApp.windows.first(where: { $0.title == TestCopy.mainWindowTitle }), starts.count == 2 {
            w.makeFirstResponder(nil)
            func press(_ c: String, _ code: UInt16) -> Bool {
                KeyControl.shared.handle(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: w.windowNumber,
                                                          context: nil, characters: c, charactersIgnoringModifiers: c, isARepeat: false, keyCode: code)!)
            }
            live.perform(.triggerSlide(presentation: p.id, index: 0), source: "test")
            check("sections.key.jumps", press("q", 12) && live.slide?.index == starts[0])
            check("sections.key.next", press("q", 12) && live.slide?.index == starts[1])
            check("sections.key.wraps", press("q", 12) && live.slide?.index == starts[0])
            let before = live.slide?.index
            check("sections.key.oldKeyFree", !press("s", 1) && live.slide?.index == before)

            // The recorder: a section key is one key on its own; a clash warns and changes nothing.
            rec.start(.section(tag))
            rec.take(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: w.windowNumber,
                                      context: nil, characters: "y", charactersIgnoringModifiers: "y", isARepeat: false, keyCode: 16)!)
            check("sections.rec.saved", rec.recording == nil && SectionHotkeys.key(for: tag) == "y")
            rec.start(.section(tag))
            rec.take(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: w.windowNumber,
                                      context: nil, characters: "c", charactersIgnoringModifiers: "c", isARepeat: false, keyCode: 8)!)
            check("sections.rec.clashWarns", rec.warning?.target == .section(tag) && rec.warning?.text.contains("Chorus 1") == true && SectionHotkeys.key(for: tag) == "y")
            rec.clearWarning()
            live.perform(.clearAll, source: "test")
        } else { check("sections.key.window", false) }
        store.delete(p.id)

        // Per section reset.
        custom.setSection(tag, nil)
        check("sections.resetOne", SectionHotkeys.key(for: tag) == "t" && custom.sectionOverrides["tag"] == nil)
        do { try SectionHotkeys.setKey("S", for: v2) } catch { check("sections.defaultAgain.threw", false) }
        check("sections.defaultAgain", custom.sectionOverrides["verse2"] == nil)

        // The connector: read the sections, set one, refuse a clash, and go to <section> still parses.
        func tool(_ name: String, _ input: [String: Any]) async -> String? {
            (try? await ObjectTools.run(name, input, confirm: { _ in true }))?.text
        }
        let read = await tool("get_object", ["kind": "setting", "id": "shortcuts"]) ?? ""
        check("sections.connector.read", read.contains("\"section\":\"verse2\"") && read.contains("\"title\":\"Pre-Chorus\""))
        let set = await tool("set_object", ["kind": "setting", "id": "shortcuts", "object": ["value": ["sections": ["outro": "U"]]]])
        check("sections.connector.set", set != nil && SectionHotkeys.key(for: S(kind: "outro", number: 1)) == "u")
        let clash = await tool("set_object", ["kind": "setting", "id": "shortcuts", "object": ["value": ["sections": ["outro": "A"]]]])
        check("sections.connector.clash", clash == nil && SectionHotkeys.key(for: S(kind: "outro", number: 1)) == "u")
        let unknown = await tool("set_object", ["kind": "setting", "id": "shortcuts", "object": ["value": ["sections": ["coda": "K"]]]])
        check("sections.connector.unknown", unknown == nil)
        check("sections.remote", CommandParser.parse("go to Verse 2").count == 1 && CommandParser.parse("section Chorus").count == 1)
        _ = await tool("set_object", ["kind": "setting", "id": "shortcuts", "object": ["value": ["reset_all": true]]])
        check("sections.resetAll", custom.sectionOverrides.isEmpty && UserDefaults.standard.object(forKey: CustomKeys.sectionsKey) == nil
              && SectionHotkeys.key(for: S(kind: "outro", number: 1)) == "o")
    }
}
#endif
