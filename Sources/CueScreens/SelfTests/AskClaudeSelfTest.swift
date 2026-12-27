// Development self-tests: compiled into debug builds only, never into a release.
#if DEBUG
import AppKit

/// CUESCREENS_ASKCLAUDETEST=<report.json>: only the Ask Claude checks (they also run in BUGFIX).
@MainActor
enum AskClaudeSelfTest {
    static func runIfAsked() {
        guard let out = ProcessInfo.processInfo.environment["CUESCREENS_ASKCLAUDETEST"] else { return }
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 1_000_000_000)
            var r: [String: Any] = [:]
            await BugfixSelfTest.askClaude { r[$0] = $1 }
            r["failed"] = r.filter { ($0.value as? Bool) == false }.map(\.key).sorted()
            if let d = try? JSONSerialization.data(withJSONObject: r, options: [.prettyPrinted, .sortedKeys]) {
                try? d.write(to: URL(fileURLWithPath: out))
            }
            NSApp.terminate(nil)
        }
    }
}

extension BugfixSelfTest {
    /// Ask Claude, with a scripted Claude in place of the API (no network, no key): the scope (only the connector's
    /// tools without the file readers, plus the web tools, every call checked again before it runs, a batch call by
    /// call, paths outside the library turned down); going live asks twice, and the real confirm gate's on-air
    /// questions are the ones caught (answered no, so nothing streams); a request is one undo step and Undo all puts
    /// the library back.
    @MainActor static func askClaude(_ check: (String, Bool) -> Void) async {
        let store = Store.shared
        let wasDelay = AskClaude.armDelay
        AskClaude.armDelay = .milliseconds(60)
        defer { AskClaude.armDelay = wasDelay }

        // MARK: Scope
        let defs = AskScope.definitions()
        let names = Set(defs.compactMap { $0["name"] as? String })
        let listed = Set(AssistantTools.listed.compactMap { $0["name"] as? String })
        let served = Set(MCPBridge.mcpTools().compactMap { $0["name"] as? String })
        check("ask.scope.connectorListMinusBlocked", names == listed.subtracting(AskScope.blocked).union(AskScope.webToolNames))
        check("ask.scope.sameAsConnector", served == listed)
        check("ask.scope.noBlocked", names.isDisjoint(with: AskScope.blocked))
        check("ask.scope.webTools", defs.contains { $0["type"] as? String == "web_search_20260318" }
              && defs.contains { $0["type"] as? String == "web_fetch_20260318" }
              && !defs.contains { ($0["allowed_domains"] ?? $0["blocked_domains"]) != nil })
        check("ask.scope.noShellOrFiles", ["bash", "str_replace_based_edit_tool", "computer", "read_document", "import_library", "code_execution"]
              .allSatisfy { AskScope.refusal($0, [:]) != nil })
        check("ask.scope.allows", AskScope.refusal("get_now", [:]) == nil && AskScope.refusal("get_show", ["section": "summary"]) == nil)
        check("ask.scope.batchChecked", AskScope.refusal("batch", ["calls": [["tool": "get_show"], ["tool": "import_library", "input": ["path": "/tmp"]]]]) != nil
              && AskScope.refusal("batch", ["calls": [["tool": "get_show"], ["tool": "search_library", "input": ["query": "x"]]]]) == nil
              && AskScope.refusal("batch", ["calls": [["tool": "batch"]]]) != nil)
        check("ask.scope.bibleNoProPresenter", AskScope.refusal("bible", ["action": "import"]) != nil
              && AskScope.refusal("bible", ["action": "propresenter"]) != nil && AskScope.refusal("bible", ["action": "lookup", "reference": "John 3:16"]) == nil)
        let lib = URL(fileURLWithPath: "/tmp/ask-scope-library")
        check("ask.scope.pathsOutsideRefused",
              AskScope.refusal("set_slide_media", ["media": "/etc/hosts"], library: lib, mediaBin: []) != nil
              && AskScope.refusal("set_slide_media", ["media": "~/Desktop/a.png"], library: lib, mediaBin: []) != nil
              && AskScope.refusal("edit_slides", ["slides": [["background_media": "file:///Users/x/a.png"]]], library: lib, mediaBin: []) != nil
              && AskScope.refusal("set_slide_media", ["media": "/tmp/ask-scope-library-other/a.png"], library: lib, mediaBin: []) != nil)
        check("ask.scope.pathsInsideAllowed",
              AskScope.refusal("set_slide_media", ["media": "/tmp/ask-scope-library/Media/a.png"], library: lib, mediaBin: []) == nil
              && AskScope.refusal("set_slide_media", ["media": "/Volumes/Media/loop.mp4"], library: lib, mediaBin: ["/Volumes/Media/loop.mp4"]) == nil
              && AskScope.refusal("set_slide_media", ["media": "Christmas-Scene1"], library: lib, mediaBin: []) == nil)

        // MARK: Going live asks twice
        check("ask.onAir.questions", AskScope.goesOnAir("Let Claude start streaming this screen?")
              && AskScope.goesOnAir("Let Claude set the stream address to rtmp://x and start streaming this screen?")
              && AskScope.goesOnAir("Let Claude schedule the stream to go live Sunday 10:00?")
              && AskScope.goesOnAir("Let remotes (Companion, a Stream Deck, another computer) start the live stream without asking?")
              && !AskScope.goesOnAir("Move Way Maker to the Trash?"))
        // The real gate's questions for the stream are the ones caught (answered no: nothing starts).
        var asked: [String] = []
        _ = await AssistantTools.run("broadcast", ["action": "stream_start"]) { q in asked.append(q); return false }
        _ = await AssistantTools.run("live", ["command": "go live"]) { q in asked.append(q); return false }
        check("ask.onAir.gateCaught", asked.count == 2 && asked.allSatisfy(AskScope.goesOnAir) && !Broadcast.shared.streaming)

        func waitFor(_ cond: @MainActor () -> Bool) async {
            for _ in 0..<200 where !cond() { try? await Task.sleep(for: .milliseconds(10)) }
        }
        let a = AskClaude()
        let live = Task { await a.confirm("Let Claude start streaming this screen?") }
        await waitFor { a.question != nil }
        check("ask.onAir.firstStep", a.question?.onAir == true && a.question?.stage == 1 && a.phase == .asking && a.isOpen)
        a.answer(true)
        check("ask.onAir.secondStep", a.question?.stage == 2 && a.question?.armed == false)
        a.answer(true)          // too soon: a double click doesn't carry through
        check("ask.onAir.notArmedIgnored", a.question != nil)
        await waitFor { a.question?.armed == true }
        a.answer(true)
        check("ask.onAir.yesAfterBoth", await live.value == true && a.question == nil)

        let cancel = Task { await a.confirm("Let Claude start streaming this screen?") }
        await waitFor { a.question != nil }
        a.answer(true); a.answer(false)
        check("ask.onAir.cancelAtSecond", await cancel.value == false)
        let closing = Task { await a.confirm("Let Claude schedule the stream to go live Sunday 10:00?") }
        await waitFor { a.question != nil }
        a.closed()
        check("ask.onAir.closeIsNo", await closing.value == false)
        let trash = Task { await a.confirm("Move Test to the Trash?") }
        await waitFor { a.question != nil }
        a.answer(true)
        check("ask.question.otherOneStep", await trash.value == true)

        // MARK: A request: refused calls never run, one undo step, Undo all
        func use(_ id: String, _ name: String, _ input: [String: Any]) -> [String: Any] {
            ["type": "tool_use", "id": id, "name": name, "input": input]
        }
        let made = ["Ask test A", "Ask test B", "Ask test smuggled"]
        defer { for n in made { for p in store.presentations where p.name == n { store.delete(p.id) } } }
        let group: [[String: Any]] = [["name": "Verse 1", "slides": [["text": "Ask test words"]]]]
        let script: [ClaudeClient.Reply] = [
            .init(content: [use("t1", "read_document", ["path": "/etc/hosts"]),
                            use("t2", "create_presentation", ["name": "Ask test A", "kind": "other", "groups": group])], stopReason: "tool_use"),
            .init(content: [use("t3", "batch", ["calls": [["tool": "create_presentation", "input": ["name": "Ask test B", "kind": "other", "groups": group]]]]),
                            use("t4", "batch", ["calls": [["tool": "create_presentation", "input": ["name": "Ask test smuggled", "kind": "other", "groups": group]],
                                                          ["tool": "import_library", "input": ["path": "/tmp"]]]])], stopReason: "tool_use"),
            .init(content: [["type": "text", "text": "Made Ask test A and Ask test B."]], stopReason: "end_turn"),
        ]
        var turn = 0
        var sentTools: [String] = []
        var results: [[String: Any]] = []
        let s = AskClaude { _, tools, messages in
            sentTools = tools.compactMap { $0["name"] as? String }
            if let last = messages.last, last["role"] as? String == "user", let c = last["content"] as? [[String: Any]] { results += c }
            defer { turn += 1 }
            return script[min(turn, script.count - 1)]
        }
        let undoBefore = store.connectorUndoCount
        s.draft = "Make two test presentations"
        await s.run(s.draft)
        func has(_ n: String) -> Bool { store.presentations.contains { $0.name == n } }
        check("ask.run.done", s.phase == .done && s.reply == "Made Ask test A and Ask test B.")
        check("ask.run.toolsOffered", Set(sentTools) == names)
        check("ask.run.allowedRan", has("Ask test A") && has("Ask test B"))
        check("ask.run.refusedNeverRan", !has("Ask test smuggled")
              && results.filter { $0["is_error"] as? Bool == true }.compactMap { $0["tool_use_id"] as? String }.sorted() == ["t1", "t4"]
              && s.steps.filter { $0.state == .refused }.count == 2)
        check("ask.run.changes", s.changes.count == 2)
        check("ask.run.changesOpen", s.changes.allSatisfy { $0.presentationID != nil })
        check("ask.run.oneUndoStep", store.connectorUndoCount == undoBefore + 1 && (store.nextUndoName ?? "").hasPrefix("Ask Claude"))
        s.undoAll()
        check("ask.undoAll.removed", !has("Ask test A") && !has("Ask test B"))
        check("ask.undoAll.marked", s.undone)
        check("ask.undoAll.stepDropped", store.connectorUndoCount == undoBefore)

        // A follow-up keeps the conversation; Done starts afresh.
        turn = 2
        s.draft = "Thanks"
        await s.run(s.draft)
        check("ask.followUp.keepsConversation", (s.messages.first?["content"] as? String ?? "").contains("Make two test presentations"))
        s.finish()
        check("ask.done.resets", s.messages.isEmpty && s.phase == .idle && !s.isOpen)

        // A request that tries to go live: the panel asks twice; Cancel at the second step keeps it off air.
        var liveTurn = 0
        let l = AskClaude { _, _, _ in
            defer { liveTurn += 1 }
            return liveTurn == 0 ? .init(content: [use("g1", "broadcast", ["action": "stream_start"])], stopReason: "tool_use")
                                 : .init(content: [["type": "text", "text": "Left it off air."]], stopReason: "end_turn")
        }
        let running = Task { await l.run("Go live") }
        await waitFor { l.question != nil }
        let first = l.question?.stage == 1 && l.question?.onAir == true
        l.answer(true)
        await waitFor { l.question?.armed == true }
        l.answer(false)
        await running.value
        check("ask.live.cancelledOffAir", first && !Broadcast.shared.streaming && l.phase == .done && l.changes.isEmpty)

        // No key: the panel asks for one and keeps the request.
        let k = AskClaude()
        if Keychain.get(Keychain.anthropic) == nil {
            k.draft = "Add a slide"
            await k.run(k.draft)
            check("ask.noKey", k.phase == .noKey && k.draft == "Add a slide")
        }
        check("ask.model.default", AssistantPrefs.askModelDefault == "claude-sonnet-5-5"
              && AskClaudePanel.modelName("claude-sonnet-5-5") == "Claude Sonnet 5.5")
        check("ask.key.commandK", KeyMap.defaultShortcut(.askClaude).key == "k" && KeyMap.defaultShortcut(.askClaude).modifiers == .command)

        await askLive(check)
        askInShow(check)
        await churchInstructions(check)
    }

    /// Ask Claude in Show: the button and Command K open the same panel there; customising Show's layout hides it.
    @MainActor static func askInShow(_ check: (String, Bool) -> Void) {
        let ui = UIState.shared, ask = AskClaude.shared
        let wasMode = ui.mode, wasOpen = ask.isOpen
        defer { ui.mode = wasMode; ask.isOpen = wasOpen }
        ui.showMode = true
        ask.isOpen = false
        ask.toggle()
        check("ask.show.buttonOpens", ask.isOpen)
        ask.toggle()
        check("ask.show.buttonCloses", !ask.isOpen)
        KeyMap.perform(.askClaude)
        check("ask.show.commandK", ask.isOpen)
        KeyMap.perform(.askClaude)
        ui.showMode = false
        KeyMap.perform(.askClaude)
        check("ask.edit.commandK", ask.isOpen)
        ask.isOpen = false
        check("ask.show.keyDescribed", KeyMap.defaultShortcut(.askClaude).does.contains("Show"))
        check("ask.show.preamble", AskClaude.preamble.contains("Show") && AskClaude.preamble.contains("on air"))
    }

    /// The live-change check (AskLive): for each kind of thing on air, a call that changes the live one asks and the
    /// same call on one that isn't live doesn't; then a scripted request in Show where the operator says no to the
    /// live change and the rest goes through, then yes; Undo all takes the whole request back.
    @MainActor static func askLive(_ check: (String, Bool) -> Void) async {
        let store = Store.shared, live = Live.shared, ui = UIState.shared
        func noAsk(_ q: String) async -> Bool { false }
        let group: [[String: Any]] = [["name": "Verse 1", "slides": [["text": "Ask live words one"], ["text": "Ask live words two"]]]]
        for n in ["Ask live A", "Ask live B"] {
            _ = await AssistantTools.run("create_presentation", ["name": n, "kind": "other", "groups": group], confirm: noAsk)
        }
        _ = await AssistantTools.run("create_playlist", ["name": "Ask live service", "items": [["presentation": "Ask live A"], ["presentation": "Ask live B"]]], confirm: noAsk)
        _ = await AssistantTools.run("create_playlist", ["name": "Ask live other", "items": [["presentation": "Ask live B"]]], confirm: noAsk)
        let lookOn = Look(name: "Ask live look on"), lookOff = Look(name: "Ask live look off")
        let propOn = Prop(name: "Ask live prop on"), propOff = Prop(name: "Ask live prop off")
        let styleOn = MessageStyle(name: "Ask live style on"), styleOff = MessageStyle(name: "Ask live style off")
        var msgOn = MessageDef(name: "Ask live message on", template: "On"); msgOn.styleID = styleOn.id
        var msgOff = MessageDef(name: "Ask live message off", template: "Off"); msgOff.styleID = styleOff.id
        let wasLook = store.show.lookID
        store.editShow { s in
            s.looks += [lookOn, lookOff]; s.props += [propOn, propOff]
            s.messageStyles += [styleOn, styleOff]; s.messages += [msgOn, msgOff]
        }
        guard let a = store.presentations.first(where: { $0.name == "Ask live A" }),
              let b = store.presentations.first(where: { $0.name == "Ask live B" }),
              let pl = store.show.playlists.first(where: { $0.name == "Ask live service" }) else {
            check("ask.live.setup", false); return
        }
        let wasSlide = live.slide, wasAnn = live.announcement, wasMode = ui.mode
        defer {
            live.slide = wasSlide; live.announcement = wasAnn; ui.mode = wasMode
            store.editShow { s in
                s.lookID = wasLook
                s.looks.removeAll { [lookOn.id, lookOff.id].contains($0.id) }
                s.props.removeAll { [propOn.id, propOff.id].contains($0.id) }
                s.messages.removeAll { [msgOn.id, msgOff.id].contains($0.id) }
                s.messageStyles.removeAll { [styleOn.id, styleOff.id].contains($0.id) }
                s.playlists.removeAll { $0.name.hasPrefix("Ask live ") }
            }
            for p in store.presentations where p.name.hasPrefix("Ask live ") { store.delete(p.id) }
        }

        // What is on air, as the check reads it: A live from item 1 of the service, B nowhere.
        var air = AskLive.OnAir(slide: Live.Cue(presentationID: a.id, index: 1, playlistID: pl.id, itemIndex: 0),
                                lookID: lookOn.id, props: [propOn.id], messageID: msgOn.id)
        func asks(_ name: String, _ input: [String: Any]) -> Bool { AskLive.check(name, input, air) != nil }

        // The presentation or slide on screen.
        check("ask.live.presentation.live", asks("update_presentation", ["presentation": "Ask live A", "name": "x"])
              && asks("edit_slides", ["presentation": a.id.uuidString, "edits": []])
              && asks("set_slide_media", ["presentation": "Ask live A", "media": ""])
              && asks("set_object", ["kind": "presentation", "id": "Ask live A", "object": [:]]))
        check("ask.live.presentation.notLive", !asks("update_presentation", ["presentation": "Ask live B", "name": "x"])
              && !asks("edit_slides", ["presentation": b.id.uuidString, "edits": []])
              && !asks("set_object", ["kind": "presentation", "id": "Ask live B", "object": [:]])
              && !asks("set_transition", ["kind": "cut"]) && !asks("create_presentation", ["name": "Ask live A"]))
        check("ask.live.presentation.words", AskLive.check("update_presentation", ["presentation": "Ask live A"], air)?.live == "Ask live A is on screen now, slide 2.")

        // The playlist item that's live.
        check("ask.live.item.live", asks("update_playlist", ["playlist": "Ask live service", "items": [["presentation": "Ask live B"]]])
              && asks("edit_playlist", ["playlist": "Ask live service", "move": "live", "after": "2"])
              && asks("edit_playlist", ["playlist": "Ask live service", "move": "1", "after": "2"])
              && asks("edit_playlist", ["move": "Ask live A", "after": "2"])
              && asks("set_object", ["kind": "playlist", "id": "Ask live service", "object": [:]]))
        check("ask.live.item.notLive", !asks("update_playlist", ["playlist": "Ask live other", "items": []])
              && !asks("update_playlist", ["playlist": "Ask live service", "name": "Renamed"])
              && !asks("edit_playlist", ["playlist": "Ask live service", "move": "2", "before": "1"])
              && !asks("edit_playlist", ["playlist": "Ask live service", "insert": ["presentation": "Ask live B"], "after": "live"])
              && !asks("set_object", ["kind": "playlist", "id": "Ask live other", "object": [:]]))

        // The announcements running: B on the announcements layer.
        let annAir = AskLive.OnAir(announcement: Live.Cue(presentationID: b.id, index: 0, playlistID: pl.id, itemIndex: 1))
        check("ask.live.announcements.live", AskLive.check("update_presentation", ["presentation": "Ask live B"], annAir)?.live
              == "Ask live B is running on the announcements layer now."
              && AskLive.check("dress_service", ["playlist": "Ask live service"], annAir) != nil)
        check("ask.live.announcements.notLive", AskLive.check("update_presentation", ["presentation": "Ask live A"], annAir) == nil
              && AskLive.check("dress_service", ["playlist": "Ask live service"], AskLive.OnAir()) == nil)

        // The look in use.
        check("ask.live.look.live", asks("set_look", ["name": "ask live look on", "screens": []])
              && asks("set_object", ["kind": "look", "id": lookOn.id.uuidString, "object": [:]]))
        check("ask.live.look.notLive", !asks("set_look", ["name": "Ask live look off", "screens": []])
              && !asks("set_object", ["kind": "look", "id": "Ask live look off", "object": [:]]))

        // Props and messages on screen.
        check("ask.live.prop.live", asks("set_object", ["kind": "prop", "id": "Ask live prop on", "object": [:]])
              && asks("delete_object", ["kind": "prop", "id": propOn.id.uuidString]))
        check("ask.live.prop.notLive", !asks("set_object", ["kind": "prop", "id": "Ask live prop off", "object": [:]])
              && !asks("delete_object", ["kind": "prop", "id": propOff.id.uuidString]) && !asks("set_object", ["kind": "prop", "object": [:]]))
        check("ask.live.message.live", asks("set_object", ["kind": "message", "id": "Ask live message on", "object": [:]])
              && asks("create_message", ["name": "Ask live message on", "template": "New"])
              && asks("set_object", ["kind": "message_style", "id": "Ask live style on", "object": [:]]))
        check("ask.live.message.notLive", !asks("set_object", ["kind": "message", "id": "Ask live message off", "object": [:]])
              && !asks("create_message", ["name": "Ask live message off", "template": "New"])
              && !asks("set_object", ["kind": "message_style", "id": "Ask live style off", "object": [:]]))

        // Live control commands; the window's own switches and reads don't ask; going live keeps its own two steps.
        check("ask.live.command.live", ["next", "previous", "clear all", "clear props", "look Ask live look off", "macro Walk in",
                                        "props Ask live prop off", "message Ask live message off", "logo", "outputs off", "presentation Ask live B 1"]
              .allSatisfy { asks("live", ["command": $0]) })
        check("ask.live.command.notLive", ["show mode on", "edit mode", "show messages", "view media", "previews bigger", "stream setup", "settings"]
              .allSatisfy { !asks("live", ["command": $0]) }
              && !asks("get_now", [:]) && !asks("get_show", [:]) && !asks("open", ["presentation": "Ask live A"]))
        check("ask.live.command.goLiveLeftToGate", !asks("live", ["command": "go live"]))
        air.streaming = true
        check("ask.live.command.endStreamAsks", asks("live", ["command": "stream stop"]))
        air.streaming = false
        // Nothing on air: nothing asks.
        air = AskLive.OnAir()
        check("ask.live.nothingOnAir", !asks("update_presentation", ["presentation": "Ask live A"]) && !asks("set_look", ["name": "Ask live look on"])
              && !asks("set_object", ["kind": "prop", "id": "Ask live prop on", "object": [:]]))

        // From the app's own state: A put live on the slide layer.
        live.slide = Live.Cue(presentationID: a.id, index: 0, playlistID: pl.id, itemIndex: 0)
        check("ask.live.fromAppState", AskLive.OnAir.now().slide?.presentationID == a.id
              && AskLive.check("update_presentation", ["presentation": "Ask live A"]) != nil
              && AskLive.check("update_presentation", ["presentation": "Ask live B"]) == nil)
        // The connector's own calls (Claude Desktop, Claude Code) don't ask: only Ask Claude's task carries the check.
        var connectorAsked = false
        let direct = await AssistantTools.run("set_song_key", ["presentation": "Ask live A", "key": "C"]) { _ in connectorAsked = true; return false }
        check("ask.live.connectorUnchanged", !direct.isError && !connectorAsked)

        // A request in Show: a batch changes A (live) and B; the operator says no to A, B goes through, the run goes on.
        ui.showMode = true
        func use(_ id: String, _ name: String, _ input: [String: Any]) -> [String: Any] { ["type": "tool_use", "id": id, "name": name, "input": input] }
        func keyed(_ name: String, _ key: String) -> [String: Any] { ["tool": "set_song_key", "input": ["presentation": name, "key": key]] }
        var turn = 0
        var results: [[String: Any]] = []
        let script: [ClaudeClient.Reply] = [
            .init(content: [use("b1", "batch", ["calls": [keyed("Ask live A", "G"), keyed("Ask live B", "D")], "keep_going": true])], stopReason: "tool_use"),
            .init(content: [use("n1", "live", ["command": "next"])], stopReason: "tool_use"),
            .init(content: [["type": "text", "text": "Changed B; A and Next were skipped."]], stopReason: "end_turn"),
        ]
        let r = AskClaude { _, _, messages in
            if let last = messages.last, last["role"] as? String == "user", let c = last["content"] as? [[String: Any]] { results += c }
            defer { turn += 1 }
            return script[min(turn, script.count - 1)]
        }
        func waitFor(_ cond: @MainActor () -> Bool) async {
            for _ in 0..<300 where !cond() { try? await Task.sleep(for: .milliseconds(10)) }
        }
        func key(_ id: UUID) -> String { store.presentation(id)?.playKey ?? "" }
        let undoBefore = store.connectorUndoCount
        let running = Task { await r.run("Add notes to A and B, then go to the next slide") }
        await waitFor { r.question != nil }
        let q1 = r.question
        check("ask.live.panel.asks", q1?.live == "Ask live A is on screen now, slide 1." && q1?.onAir == false
              && r.phase == .asking && r.isOpen && key(a.id) != "G")
        r.answer(false)
        await waitFor { r.question != nil && r.question?.id != q1?.id }
        check("ask.live.panel.commandAsks", (r.question?.text ?? "").contains("next") && r.question?.live != nil)
        r.answer(false)
        await running.value
        check("ask.live.declined.skipped", key(a.id) != "G" && live.slide?.index == 0)
        check("ask.live.declined.restRan", key(b.id) == "D")
        check("ask.live.declined.toldClaude", results.contains { ($0["content"] as? String ?? "").contains("operator said no") })
        check("ask.live.declined.runCarriesOn", r.phase == .done && r.reply == "Changed B; A and Next were skipped.")
        check("ask.live.declined.steps", r.steps.filter { $0.state == .refused }.count == 2)
        check("ask.live.oneUndoStep", store.connectorUndoCount == undoBefore + 1)
        r.undoAll()
        check("ask.live.undoAll", key(b.id) != "D" && r.undone)

        // Allow: the live change is made.
        turn = 0; results = []
        let r2 = AskClaude { _, _, _ in
            defer { turn += 1 }
            return turn == 0 ? .init(content: [use("u1", "set_song_key", ["presentation": "Ask live A", "key": "E"])], stopReason: "tool_use")
                             : .init(content: [["type": "text", "text": "Done."]], stopReason: "end_turn")
        }
        let allowing = Task { await r2.run("Add a note to A") }
        await waitFor { r2.question != nil }
        r2.answer(true)
        await allowing.value
        check("ask.live.allowed", key(a.id) == "E")
        check("ask.live.allowedListed", r2.changes.count == 1)
        r2.undoAll()
        check("ask.live.allowedUndoAll", key(a.id) != "E")
        // Closing the panel on the question is a no.
        turn = 0
        let r3 = AskClaude { _, _, _ in
            defer { turn += 1 }
            return turn == 0 ? .init(content: [use("c1", "set_song_key", ["presentation": "Ask live A", "key": "F"])], stopReason: "tool_use")
                             : .init(content: [["type": "text", "text": "Left it."]], stopReason: "end_turn")
        }
        let closing = Task { await r3.run("Add a note to A") }
        await waitFor { r3.question != nil }
        r3.closed()
        await closing.value
        check("ask.live.closeIsNo", key(a.id) != "F" && r3.phase == .done && r3.steps.contains { $0.state == .refused })
    }
}
#endif
