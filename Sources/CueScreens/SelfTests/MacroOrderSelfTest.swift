// Development self-tests: compiled into debug builds only, never into a release.
#if DEBUG
import AppKit
import SwiftUI

extension BugfixSelfTest {
    /// Macros as one ordered list with a key each: an older show's groups become the order Show mode listed them in,
    /// keys are one per macro and refuse keys in use, position numbers give way to own keys, the key handler runs
    /// them in Show mode only, Edit's recorder sets them, reordering moves them, and the connector reads and sets
    /// order and keys.
    @MainActor static func macroOrderAndKeys(_ check: (String, Bool) -> Void) async {
        let ui = UIState.shared, store = Store.shared, live = Live.shared, rec = ShortcutRecorder.shared
        let wasShow = store.show, wasMode = ui.mode
        defer {
            rec.stop(); rec.clearWarning()
            live.perform(.hideStageMessage)
            store.editShow { $0 = wasShow }
            ui.mode = wasMode
        }
        func mk(_ name: String, key: String? = nil) -> Macro { Macro(name: name, actions: [.stageMessage("\(name) ran")], key: key) }
        func names(_ list: [Macro]) -> [String] { list.map(\.name) }

        // An older show with groups: each group but More in turn, then More, then every macro in no group.
        let a = mk("A"), b = mk("B"), c = mk("C"), d = mk("D"), e = mk("E"), f = mk("F")
        var old = try! ObjectTools.dict(Defaults.show()) as! [String: Any]
        old["macros"] = try! ObjectTools.dict([a, b, c, d, e, f])
        old["macroCollections"] = [
            ["id": UUID().uuidString, "name": "More", "items": [c.id.uuidString]],
            ["id": UUID().uuidString, "name": "Before", "items": [e.id.uuidString, d.id.uuidString]],
            ["id": UUID().uuidString, "name": "During", "items": [a.id.uuidString, e.id.uuidString, UUID().uuidString]],
        ]
        let migrated = try? ObjectTools.decode(ShowConfig.self, old)
        check("macroOrder.migrate.shownOrder", migrated.map { names($0.macros) } == ["E", "D", "A", "C", "B", "F"])
        let saved = migrated.flatMap { try? ObjectTools.dict($0) as? [String: Any] }
        check("macroOrder.migrate.groupsGone", saved != nil && saved?["macroCollections"] == nil)
        let again = saved.flatMap { try? ObjectTools.decode(ShowConfig.self, $0) }
        check("macroOrder.migrate.stable", again.map { names($0.macros) } == ["E", "D", "A", "C", "B", "F"])
        check("macroOrder.migrate.noGroupsKeepsOrder", MacroKeys.shownOrder([a, b, c], groups: []).map(\.id) == [a.id, b.id, c.id])

        // Keys load in one form, a bad one is dropped, and two macros never share one.
        var withKeys = old
        withKeys.removeValue(forKey: "macroCollections")
        var raw = try! ObjectTools.dict([a, b, c, d]) as! [[String: Any]]
        raw[0]["key"] = "Q"; raw[1]["key"] = "q"; raw[2]["key"] = "Control Q"; raw[3]["key"] = "f9"
        withKeys["macros"] = raw
        let keyed = try? ObjectTools.decode(ShowConfig.self, withKeys)
        check("macroKey.load.canonical", keyed?.macros[0].key == "q" && keyed?.macros[3].key == "F9")
        check("macroKey.load.dupDropped", keyed?.macros.count == 4 && keyed?.macros[1].key == nil)
        check("macroKey.load.badDropped", keyed?.macros.count == 4 && keyed?.macros[2].key == nil)
        check("macroKey.canonical.names", MacroKeys.canonical("Comma") == "," && MacroKeys.canonical("F8") == "F8"
              && MacroKeys.canonical("space") == nil && MacroKeys.canonical("ab") == nil && MacroKeys.title("q") == "Q")

        // Numbers by position give way to own keys; an own key wins over a position.
        var twelve = (1...12).map { mk("M\($0)") }
        twelve[2].key = "q"; twelve[11].key = "3"
        let k = MacroKeys.assignments(twelve)
        check("macroKey.assign.positions", k[twelve[0].id] == "1" && k[twelve[1].id] == "2" && k[twelve[3].id] == "4" && k[twelve[9].id] == "0")
        check("macroKey.assign.own", k[twelve[2].id] == "q" && k[twelve[11].id] == "3" && k[twelve[10].id] == nil)
        check("macroKey.assign.ownWins", MacroKeys.macro(forKey: "3", in: twelve)?.id == twelve[11].id)
        twelve[11].key = nil
        check("macroKey.assign.ownPositionUnused", MacroKeys.macro(forKey: "3", in: twelve) == nil
              && MacroKeys.macro(forKey: "0", in: twelve)?.id == twelve[9].id && MacroKeys.macro(forKey: "q", in: twelve)?.id == twelve[2].id)

        // Keys used elsewhere are refused.
        check("macroKey.refuse.clear", MacroKeys.problem("F2", for: a.id, in: twelve)?.contains("Clear slide") == true)
        let verse1 = SectionHotkeys.key(for: SectionHotkeys.defaults[0].section)
        check("macroKey.refuse.section", MacroKeys.problem(String(verse1), for: a.id, in: twelve)?.contains("Verse 1") == true)
        check("macroKey.refuse.otherMacro", MacroKeys.problem("q", for: a.id, in: twelve)?.contains("M3") == true)
        check("macroKey.refuse.ownIsFine", MacroKeys.problem("q", for: twelve[2].id, in: twelve) == nil && MacroKeys.problem("F8", for: a.id, in: twelve) == nil)
        check("macroKey.refuse.words", (try? MacroKeys.named("space", for: a.id, in: twelve)) == nil
              && (try? MacroKeys.named("Control J", for: a.id, in: twelve)) == nil && (try? MacroKeys.named("J", for: a.id, in: twelve)) == "j")

        // Reordering, as a drop between rows and Move Up and Move Down do.
        var order = ShowConfig()
        order.macros = [a, b, c, d]
        order.moveMacro(a.id, to: 3)
        check("macroOrder.move.down", names(order.macros) == ["B", "C", "A", "D"])
        order.moveMacro(d.id, to: 0)
        check("macroOrder.move.toTop", names(order.macros) == ["D", "B", "C", "A"])
        order.moveMacro(b.id, to: 4)
        check("macroOrder.move.toEnd", names(order.macros) == ["D", "C", "A", "B"])
        order.moveMacro(c.id, to: 1)
        check("macroOrder.move.sameSpot", names(order.macros) == ["D", "C", "A", "B"])

        // A copy keeps no key: the first in the list keeps it when a change settles the show.
        store.editShow { s in
            s.macros = [mk("Walk-in", key: "j"), mk("Worship"), mk("Sermon")]
            var copy = s.macros[0]; copy.id = UUID(); copy.name = "Walk-in copy"
            s.macros.append(copy)
        }
        check("macroKey.settle.copyLosesKey", store.show.macros[0].key == "j" && store.show.macros[3].key == nil)

        // The key handler: own key and numbers in Show mode, nothing in Edit mode or while typing.
        if let w = NSApp.windows.first(where: { $0.title == TestCopy.mainWindowTitle }) {
            func press(_ ch: String, _ code: UInt16) -> Bool {
                let e = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: w.windowNumber,
                                         context: nil, characters: ch, charactersIgnoringModifiers: ch, isARepeat: false, keyCode: code)!
                return KeyControl.shared.handle(e)
            }
            w.makeFirstResponder(nil)
            ui.mode = .operate
            live.perform(.hideStageMessage)
            // A macro runs its steps in a task of its own: give it a moment before reading the stage message.
            func ran() async -> String? { try? await Task.sleep(nanoseconds: 300_000_000); return live.stageMessage }
            var msg: String?
            var took = press("j", 38)
            msg = await ran()
            check("macroKey.run.own", took && msg == "Walk-in ran")
            took = press("2", 19)
            msg = await ran()
            check("macroKey.run.number", took && msg == "Worship ran")
            took = press("1", 18)
            msg = await ran()
            check("macroKey.run.ownTakesNoNumber", !took && msg == "Worship ran")
            store.editShow { $0.macros[2].key = "F8" }
            took = press("\u{F70B}", 100)
            msg = await ran()
            check("macroKey.run.functionKey", took && msg == "Sermon ran")
            ui.mode = .program
            live.perform(.hideStageMessage)
            took = press("j", 38)
            msg = await ran()
            check("macroKey.run.notInEdit", !took && msg == nil)
            ui.mode = .operate
            let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 80, height: 20))
            w.contentView?.addSubview(field)
            w.makeFirstResponder(field)
            took = press("j", 38)
            msg = await ran()
            check("macroKey.run.notWhileTyping", !took && msg == nil)
            w.makeFirstResponder(nil)
            field.removeFromSuperview()

            // Edit's recorder: a press becomes the key; a key in use or with a modifier warns and changes nothing.
            func ev(_ ch: String, _ code: UInt16, _ flags: NSEvent.ModifierFlags = []) -> NSEvent {
                NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: w.windowNumber,
                                 context: nil, characters: ch, charactersIgnoringModifiers: ch, isARepeat: false, keyCode: code)!
            }
            let worship = store.show.macros[1].id
            func worshipKey() -> String? { store.show.macros.first { $0.id == worship }?.key }
            rec.start(.macro(worship))
            took = KeyControl.shared.handle(ev("j", 38))
            msg = await ran()
            check("macroKey.rec.keyControlSteps", !took && msg == nil)
            rec.take(ev("k", 40))
            check("macroKey.rec.saved", rec.recording == nil && rec.warning == nil && worshipKey() == "k")
            rec.start(.macro(worship)); rec.take(ev("j", 38))
            check("macroKey.rec.otherMacroWarns", worshipKey() == "k" && rec.warning?.text.contains("Walk-in") == true)
            rec.start(.macro(worship)); rec.take(ev(String(verse1), 0))
            check("macroKey.rec.sectionWarns", worshipKey() == "k" && rec.warning?.text.contains("Verse 1") == true)
            rec.start(.macro(worship)); rec.take(ev("\u{F705}", 120))
            check("macroKey.rec.clearKeyWarns", worshipKey() == "k" && rec.warning?.text.contains("Clear slide") == true)
            rec.start(.macro(worship)); rec.take(ev(" ", 49))
            check("macroKey.rec.spaceWarns", worshipKey() == "k" && rec.warning != nil)
            rec.start(.macro(worship)); rec.take(ev("l", 37, [.control]))
            check("macroKey.rec.modifierWarns", worshipKey() == "k" && rec.warning != nil)
            rec.start(.macro(worship)); rec.take(ev("\u{1B}", 53))
            check("macroKey.rec.escape", rec.recording == nil && worshipKey() == "k")
            rec.clearWarning()
        } else {
            check("macroKey.mainWindow", false)
        }

        // A song section can't take a macro's key.
        check("macroKey.sectionRefusesMacroKey",
              SectionHotkeys.problem("k", for: SectionHotkeys.defaults[0].section)?.contains("Worship") == true)

        // The connector: order and keys read, set and cleared; groups are gone.
        func run(_ name: String, _ input: [String: Any]) async -> AssistantTools.Outcome {
            await AssistantTools.run(name, input, confirm: { _ in true })
        }
        func listed() async -> [[String: Any]] {
            let out = await run("get_object", ["kind": "macro"])
            let d = (try? JSONSerialization.jsonObject(with: Data(out.text.utf8))) as? [String: Any]
            return d?["items"] as? [[String: Any]] ?? []
        }
        var items = await listed()
        check("macroTools.list.positionKey", items.count == 4 && items[0]["position"] as? Int == 1 && items[0]["key"] as? String == "J"
              && items[1]["key"] as? String == "K" && items[3]["key"] as? String == "4" && items[1]["own_key"] as? Bool == true)
        var out = await run("set_object", ["kind": "macro", "id": "Sermon", "object": ["key": "L"]])
        check("macroTools.set.key", !out.isError && store.show.macros.first { $0.name == "Sermon" }?.key == "l")
        out = await run("set_object", ["kind": "macro", "id": "Sermon", "object": ["key": "J"]])
        check("macroTools.set.dupRefused", out.isError && store.show.macros.first { $0.name == "Sermon" }?.key == "l")
        out = await run("set_object", ["kind": "macro", "id": "Sermon", "object": ["key": "F1"]])
        check("macroTools.set.clearKeyRefused", out.isError && out.text.contains("Clear all"))
        out = await run("set_object", ["kind": "macro", "id": "Sermon", "object": ["key": NSNull()]])
        check("macroTools.set.keyCleared", !out.isError && store.show.macros.first { $0.name == "Sermon" }?.key == nil)
        out = await run("set_object", ["kind": "macro", "id": "Sermon", "object": [:], "position": 1])
        check("macroTools.set.position", !out.isError && store.show.macros.first?.name == "Sermon")
        out = await run("get_object", ["kind": "macro_collection"])
        check("macroTools.collectionsGone", out.isError && out.text.contains("one list"))
        out = await run("create_macro", ["name": "Notices", "commands": ["stage message Notices ran"], "key": "U", "position": 2])
        check("macroTools.create.keyPosition", !out.isError && store.show.macros[1].name == "Notices" && store.show.macros[1].key == "u")
        out = await run("create_macro", ["name": "Notices", "commands": ["clear all"]])
        check("macroTools.create.resaveKeepsKey", !out.isError && store.show.macros[1].name == "Notices" && store.show.macros[1].key == "u")
        out = await run("create_macro", ["name": "Notices", "commands": ["clear all"], "key": "none"])
        check("macroTools.create.keyCleared", !out.isError && store.show.macros[1].key == nil)
        out = await run("create_macro", ["name": "Bad", "commands": ["clear all"], "key": "J"])
        check("macroTools.create.dupRefused", out.isError && !store.show.macros.contains { $0.name == "Bad" })
        items = await listed()
        check("macroTools.list.afterMoves", items.compactMap { $0["name"] as? String } == ["Sermon", "Notices", "Walk-in", "Worship", "Walk-in copy"])
        check("macroTools.catalog.noGroups", (RemoteAPI.catalog()["macroCollections"] as? [Any])?.isEmpty == true)
    }
}
#endif
