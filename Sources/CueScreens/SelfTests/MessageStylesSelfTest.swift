// Development self-tests: compiled into debug builds only, never into a release.
#if DEBUG
import AppKit
import SwiftUI

extension BugfixSelfTest {
    /// Message styles: an older show's per-message look becomes shared styles (identical looks merge, every message
    /// looks as it did), styles survive a save, new messages pick one, the connector reads and writes them and its old
    /// message fields alias to the message's style, Design lists and edits them, and Messages picks one.
    @MainActor static func messageStyles(_ check: (String, Bool) -> Void) async {
        let ui = UIState.shared, store = Store.shared, live = Live.shared, design = DesignWindow.shared
        let wasShow = store.show, wasMode = ui.mode, wasEdit = ui.editTab, wasPick = design.pick, wasMsg = ui.messageToEdit
        defer {
            live.perform(.hideMessage)
            store.editShow { $0 = wasShow }
            ui.mode = wasMode; ui.editTab = wasEdit; design.pick = wasPick; ui.messageToEdit = wasMsg
        }
        func settled() async { try? await Task.sleep(nanoseconds: 300_000_000) }

        // An older show.json: three messages with their own look fields and no styles. Two look the same.
        var big = TextStyle(); big.size = 90; big.weight = 800
        let red = RGBA(r: 0.8, g: 0.1, b: 0.1, a: 1)
        let legacy: [[String: Any]] = [
            ["id": UUID().uuidString, "name": "Parent Page", "template": "Parent of {Child}",
             "style": try! ObjectTools.dict(TextStyle()), "box": try! ObjectTools.dict(MessageStyle.bottom),
             "fill": try! ObjectTools.dict(RGBA(r: 0, g: 0, b: 0, a: 0.75))],
            ["id": UUID().uuidString, "name": "Vehicle", "template": "{Message}", "destination": "both",
             "style": try! ObjectTools.dict(TextStyle()), "box": try! ObjectTools.dict(MessageStyle.bottom),
             "fill": try! ObjectTools.dict(RGBA(r: 0, g: 0, b: 0, a: 0.75))],
            ["id": UUID().uuidString, "name": "Fire", "template": "Please leave by the nearest exit",
             "style": try! ObjectTools.dict(big), "box": try! ObjectTools.dict(MessageStyle.fullScreen), "fill": try! ObjectTools.dict(red)],
        ]
        var old = try! ObjectTools.dict(Defaults.show()) as! [String: Any]
        old.removeValue(forKey: "messageStyles")
        old["messages"] = legacy
        let migrated = try? ObjectTools.decode(ShowConfig.self, old)
        let ms = migrated?.messages ?? [], ss = migrated?.messageStyles ?? []
        check("msgStyle.migrate.loads", ms.count == 3)
        check("msgStyle.migrate.merged", ss.count == 2)
        check("msgStyle.migrate.allStyled", ms.allSatisfy { m in ss.contains { $0.id == m.styleID } })
        check("msgStyle.migrate.sameShares", ms.count == 3 && ms[0].styleID == ms[1].styleID && ms[0].styleID != ms[2].styleID)
        check("msgStyle.migrate.unchanged", ms.count == 3 && migrated.map { s in
            s.messageStyle(for: ms[2]).style == big && s.messageStyle(for: ms[2]).box == MessageStyle.fullScreen
                && s.messageStyle(for: ms[2]).fill == red && s.messageStyle(for: ms[0]).box == MessageStyle.bottom } == true)
        check("msgStyle.migrate.names", Set(ss.map(\.name)) == ["Bar along the bottom", "Full-screen card"])
        check("msgStyle.migrate.keepsDestination", ms.count == 3 && ms[1].destination == .both)
        // Loading again changes nothing: the styles and ids are kept.
        let again = migrated.flatMap { try? ObjectTools.decode(ShowConfig.self, ObjectTools.dict($0)) }
        check("msgStyle.migrate.stable", again?.messageStyles == migrated?.messageStyles && again?.messages == migrated?.messages)
        // The old fields are still written, in step with the style, for older copies.
        let saved = (try? ObjectTools.dict(migrated!)) as? [String: Any]
        let savedFire = (saved?["messages"] as? [[String: Any]])?.first { $0["name"] as? String == "Fire" }
        check("msgStyle.oldFieldsWritten", (savedFire?["box"] as? [String: Any])?["h"] as? Double == 1080 && savedFire?["styleID"] != nil)

        // A message whose style is gone (from another library) joins a style that looks the same; with none, it keeps
        // its look in a new style with the id it named.
        var lost = migrated!
        let lostID = UUID()
        lost.messages[2].styleID = lostID
        lost.settleMessageStyles()
        check("msgStyle.dangling.joins", lost.messageStyles.count == 2 && lost.messages[2].styleID == ms[2].styleID)
        lost.messages[2].styleID = lostID
        lost.messages[2].fill = RGBA(r: 0, g: 1, b: 0, a: 1)
        lost.settleMessageStyles()
        check("msgStyle.dangling.new", lost.messageStyles.contains { $0.id == lostID && $0.fill.g == 1 && $0.box == MessageStyle.fullScreen }
              && lost.messages[2].styleID == lostID && lost.messageStyles.count == 3)

        // The real show: styles load, and new messages from Show and the connector pick the first style.
        store.editShow { $0 = migrated! }
        let first = store.show.messageStyles.first?.id
        let made = ShowCreate.message(name: "Lunch", text: "Lunch is served")
        check("msgStyle.new.show", made?.styleID == first && store.show.messageStyles.count == 2)
        _ = await AssistantTools.run("create_message", ["name": "Nursery", "template": "{Child} needs you"], confirm: { _ in true })
        check("msgStyle.new.connector", store.show.messages.first { $0.name == "Nursery" }?.styleID == first)

        // Changing a style reaches every message that picks it, and what goes up on the screens.
        let fireStyle = store.show.messages.first { $0.name == "Fire" }!.styleID!
        let parentID = store.show.messages.first { $0.name == "Parent Page" }!.id
        store.editShow { s in if let i = s.messageStyles.firstIndex(where: { $0.id == first }) { s.messageStyles[i].style.size = 77 } }
        check("msgStyle.edit.reachesAll", store.show.messages.filter { $0.styleID == first }.allSatisfy { $0.style.size == 77 }
              && store.show.messages.filter { $0.styleID == first }.count >= 3)
        check("msgStyle.render", store.show.messageElement(store.show.messages.first { $0.id == parentID }!, text: "x").style?.size == 77)

        // Picking another style for a message.
        store.editShow { s in if let i = s.messages.firstIndex(where: { $0.id == parentID }) { s.messages[i].styleID = fireStyle } }
        check("msgStyle.pick", store.show.messages.first { $0.id == parentID }?.box == MessageStyle.fullScreen)
        store.editShow { s in if let i = s.messages.firstIndex(where: { $0.id == parentID }) { s.messages[i].styleID = first } }

        // Connector: messageStyles read and written, and a message's old look fields alias to its style.
        let list = (try? ObjectTools.get("message_style", nil))?.text ?? ""
        check("msgStyle.connector.list", list.contains("Bar along the bottom") && list.contains("Full-screen card"))
        let changed = try? ObjectTools.set("message_style", "Full-screen card", ["fill": ["r": 0, "g": 0, "b": 1, "a": 1]], replace: false)
        check("msgStyle.connector.set", changed != nil && store.show.messages.first { $0.name == "Fire" }?.fill.b == 1)
        let aliased = try? ObjectTools.set("message", "Parent Page", ["style": ["size": 66]], replace: false)
        check("msgStyle.connector.alias", aliased != nil && store.show.messageStyles.first { $0.id == first }?.style.size == 66
              && store.show.messages.filter { $0.styleID == first }.allSatisfy { $0.style.size == 66 })
        let read = (try? ObjectTools.get("message", "Vehicle"))?.text ?? ""
        check("msgStyle.connector.readAlias", read.contains("\"styleID\"") && read.contains("\"size\":66"))
        let repick = try? ObjectTools.set("message", "Vehicle", ["styleID": fireStyle.uuidString], replace: false)
        check("msgStyle.connector.pick", repick != nil && store.show.messages.first { $0.name == "Vehicle" }?.box == MessageStyle.fullScreen)
        let added = try? ObjectTools.set("message_style", nil, ["name": "Top bar", "box": try! ObjectTools.dict(MessageStyle.top)], replace: false)
        check("msgStyle.connector.add", added != nil && store.show.messageStyles.contains { $0.name == "Top bar" && $0.box == MessageStyle.top })
        // Deleting a style moves its messages to the first other one; the tool kinds name it.
        _ = try? await ObjectTools.run("delete_object", ["kind": "message_style", "id": "Full-screen card"], confirm: { _ in true })
        check("msgStyle.connector.delete", !store.show.messageStyles.contains { $0.id == fireStyle }
              && store.show.messages.allSatisfy { m in store.show.messageStyles.contains { $0.id == m.styleID } })
        check("msgStyle.connector.kind", ObjectTools.collections.contains { $0.kind == "message_style" && $0.key == "messageStyles" })

        // Design: a Message styles section, words that open it, and its editor; Messages links back.
        check("msgStyle.design.section", DesignSection.named("message styles") == .messageStyles
              && DesignWindow.Pick.named("message styles") == .messageStyle(nil))
        DesignWindow.open(.messageStyle(nil)); await settled()
        check("msgStyle.design.opens", ui.editTab == .design && design.pick == .messageStyle(store.show.messageStyles.first?.id))
        ui.editMessage(parentID); await settled()
        check("msgStyle.edit.messages", ui.editTab == .messages && ui.messageToEdit == parentID)
        check("msgStyle.sample", MessageStylePreview.sample(store.show.messages.first { $0.id == parentID }) == "Parent of Child")
    }
}
#endif
