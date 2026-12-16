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
    }
}
#endif
