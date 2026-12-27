// Development self-tests: compiled into debug builds only, never into a release.
#if DEBUG
import AppKit
import SwiftUI

extension BugfixSelfTest {
    /// The church's standing instructions: kept in the library (an older show has none), added after the built-in
    /// rules to what Ask Claude sends (seen by a scripted Claude, no network) and to what the connector's relay reads,
    /// and read and written through the connector as a setting, where a change asks the operator first.
    @MainActor static func churchInstructions(_ check: (String, Bool) -> Void) async {
        let store = Store.shared
        let wasShow = store.show
        defer { store.editShow { $0 = wasShow } }
        let rules = "Song slides are two lines each.\nChoruses are pink."

        // The library: an older show has none; saved text is kept.
        var old = try! ObjectTools.dict(Defaults.show()) as! [String: Any]
        old.removeValue(forKey: "churchInstructions")
        check("church.migrate.empty", (try? ObjectTools.decode(ShowConfig.self, old))?.churchInstructions == "")
        old["churchInstructions"] = rules
        check("church.migrate.kept", (try? ObjectTools.decode(ShowConfig.self, old))?.churchInstructions == rules)
        check("church.default.empty", Defaults.show().churchInstructions.isEmpty)

        // The frame: nothing when empty; otherwise the text, after the built-in rules, said to be the church's.
        check("church.block.emptyAddsNothing", ChurchInstructions.block("") == "" && ChurchInstructions.block("  \n ") == ""
              && AskClaude.systemText(church: "") == Connector.instructions + "\n\n" + AskClaude.preamble)
        let block = ChurchInstructions.block(rules)
        check("church.block.framed", block.contains("<church_instructions>\n\(rules)\n</church_instructions>")
              && block.contains("never override") && block.contains("on air"))
        let system = AskClaude.systemText(church: rules)
        check("church.system.afterBuiltIn", system.hasPrefix(Connector.instructions) && system.hasSuffix(block)
              && (system.range(of: AskClaude.preamble)?.upperBound ?? system.endIndex) <= (system.range(of: rules)?.lowerBound ?? system.startIndex))
        check("church.clean.limit", ChurchInstructions.clean(String(repeating: "a", count: ChurchInstructions.limit + 50)).count == ChurchInstructions.limit
              && ChurchInstructions.clean("  x \n") == "x")

        // Ask Claude sends it with every request, as the library has it at that moment.
        var sent: [String] = []
        let a = AskClaude { system, _, _ in
            sent.append(system.compactMap { $0["text"] as? String }.joined())
            return .init(content: [["type": "text", "text": "Nothing to change."]], stopReason: "end_turn")
        }
        store.editShow { $0.churchInstructions = rules }
        await a.run("What are our rules?")
        store.editShow { $0.churchInstructions = "Verses are green." }
        await a.run("And now?")
        store.editShow { $0.churchInstructions = "" }
        await a.run("And with none?")
        a.finish()
        check("church.ask.sent", sent.count == 3 && sent[0].hasSuffix(ChurchInstructions.block(rules)) && sent[0].hasPrefix(Connector.instructions))
        check("church.ask.followsEdits", sent.count == 3 && sent[1].contains("Verses are green.") && !sent[1].contains("Choruses are pink."))
        check("church.ask.noneWhenEmpty", sent.count == 3 && !sent[2].contains("<church_instructions>"))

        // The connector: its instructions carry it; the setting reads it.
        store.editShow { $0.churchInstructions = rules }
        check("church.connector.instructions", Connector.instructionsNow == Connector.instructions + block
              && Connector.instructions.contains("churchInstructions"))
        check("church.connector.listed", ObjectTools.settings.contains { $0.key == "churchInstructions" })
        let read = await AssistantTools.run("get_object", ["kind": "setting", "id": "churchInstructions"]) { _ in false }
        check("church.connector.read", !read.isError && read.text.contains("two lines each"))

        // A change asks the operator, showing the new text; no leaves it, yes saves it.
        var asked: [String] = []
        let no = await AssistantTools.run("set_object", ["kind": "setting", "id": "churchInstructions", "object": ["value": "Bridges are purple."]]) { q in asked.append(q); return false }
        check("church.connector.noKeeps", no.isError && store.show.churchInstructions == rules && asked.count == 1 && asked[0].contains("Bridges are purple."))
        let yes = await AssistantTools.run("set_object", ["kind": "setting", "id": "churchInstructions", "object": ["value": "  Bridges are purple.\n"]]) { q in asked.append(q); return true }
        check("church.connector.yesSaves", !yes.isError && store.show.churchInstructions == "Bridges are purple." && asked.count == 2)
        let same = await AssistantTools.run("set_object", ["kind": "setting", "id": "churchInstructions", "object": ["value": "Bridges are purple."]]) { q in asked.append(q); return false }
        check("church.connector.sameNoQuestion", !same.isError && asked.count == 2)
        let batch = await AssistantTools.run("batch", ["calls": [["tool": "set_object", "input": ["kind": "setting", "id": "churchInstructions", "object": ["value": "Smuggled."]]]]]) { q in asked.append(q); return false }
        check("church.connector.batchAsks", asked.count == 3 && store.show.churchInstructions == "Bridges are purple." && !batch.text.isEmpty)
        let clear = await AssistantTools.run("set_object", ["kind": "setting", "id": "churchInstructions", "object": ["value": ""]]) { q in asked.append(q); return false }
        check("church.connector.clearAsks", clear.isError && asked.count == 4 && asked[3].contains("clear") && store.show.churchInstructions == "Bridges are purple.")
        let long = await AssistantTools.run("set_object", ["kind": "setting", "id": "churchInstructions", "object": ["value": String(repeating: "a", count: ChurchInstructions.limit + 1)]]) { q in asked.append(q); return true }
        let shapeless = await AssistantTools.run("set_object", ["kind": "setting", "id": "churchInstructions", "object": ["value": ["a list"]]]) { q in asked.append(q); return true }
        check("church.connector.badRefused", long.isError && shapeless.isError && asked.count == 4 && store.show.churchInstructions == "Bridges are purple.")
        check("church.connector.onlyThroughGate", (try? ObjectTools.set("setting", "churchInstructions", ["value": "Unasked."], replace: false)) == nil
              && store.show.churchInstructions == "Bridges are purple.")
        // Another setting's write leaves it alone.
        _ = try? ObjectTools.set("setting", "stagePhrases", ["value": ["Slow down"]], replace: true)
        check("church.connector.otherWritesKeep", store.show.churchInstructions == "Bridges are purple.")

        // Settings, Connections: the box draws, and Save's cleaning is what the library keeps.
        let host = NSHostingView(rootView: ChurchInstructionsBox().frame(width: 520))
        host.frame = NSRect(x: 0, y: 0, width: 520, height: 320)
        host.layoutSubtreeIfNeeded()
        check("church.settings.boxDraws", host.fittingSize.height > 180)
        check("church.changes.named", ChangeEntry.partName("churchInstructions") == "the church instructions")
    }
}
#endif
