// Development self-tests: compiled into debug builds only, never into a release.
#if DEBUG
import Foundation

/// Show mode's operator panel and Edit mode's Design area, part of the bugfix suite: the five tabs and
/// their order, locks that never hide, a message's preview and one-press Show, +1 min on a countdown,
/// the Edit workspaces and the inspector that follows them, the Design source list and theme link with
/// its way back, and the connector words that reach each of them.
extension BugfixSelfTest {
    @MainActor static func operatorPanelAndDesign(_ check: (String, Bool) -> Void) async {
        let store = Store.shared, ui = UIState.shared, live = Live.shared, design = DesignWindow.shared
        let originalShow = store.show, wasMode = ui.mode, wasTab = ui.editTab, wasShowTab = ui.showTab
        let wasPick = design.pick, wasPresentation = ui.presentationID, wasMessage = live.message, wasTimers = live.timers
        defer {
            live.message = wasMessage
            live.timers = wasTimers
            design.pick = wasPick; design.backTo = nil
            ui.presentationID = wasPresentation
            ui.mode = wasMode; ui.editTab = wasTab; ui.showTab = wasShowTab
            store.editShow { $0 = originalShow }
        }

        // M1: the operator tabs, Messages first and opened first (Stage is a card in Messages), then Sync, which the
        // Show profile may hide.
        let five = UIState.ShowTab.allCases.filter { $0 != .sync && $0 != .cameras }
        check("m1.tabs.order", UIState.ShowTab.allCases.map(\.rawValue) == ["Messages", "Timers", "Props", "Macros", "Cameras", "Sync"])
        check("m1.tabs.default", UIState.ShowTab.restored(nil, visible: UIState.ShowTab.allCases) == .messages)
        check("m1.tabs.gates", five.map(\.gate) == [.messages, .timers, .overlays, .macros] && UIState.ShowTab.sync.gate == .sync)
        // Lock, never hide: each of the five tabs' gates has no hidden state, a saved "hidden" reads as locked, and
        // the standard profile leaves all five open. Sync hides in Show mode unless the church opens it.
        check("m1.lock.noHidden", five.allSatisfy { !$0.gate.states.contains(.hidden) && $0.gate.states.contains(.locked) })
        check("m1.lock.standardOpen", five.allSatisfy { ShowProfile().state($0.gate) == .open } && ShowProfile().state(.sync) == .hidden)
        let saved = try? JSONDecoder().decode(ShowProfile.self, from: Data(#"{"states":{"timers":"hidden","macros":"hidden"}}"#.utf8))
        check("m1.lock.savedHiddenLocked", saved?.state(.timers) == .locked && saved?.state(.macros) == .locked)
        check("m1.lock.otherGatesStillHide", ShowGate.screensButton.states.contains(.hidden) && ShowProfile().state(.sync) == .hidden)
        check("m1.tabs.named", UIState.ShowTab.named("overlays") == .props && UIState.ShowTab.named("Timers") == .timers
              && UIState.ShowTab.named("nothing") == nil)

        // New message and new timer straight from the Show operator panel, with Edit's defaults for the rest.
        let counts = (store.show.messages.count, store.show.timers.count)
        let madeMsg = ShowCreate.message(name: "  ", text: "{Child}, please come to the nursery")
        check("leftovers.newMessage", madeMsg.map { m in store.show.messages.last?.id == m.id && m.tokens == ["Child"] && !m.name.isEmpty
              && m.box == MessageDef(name: "", template: "").box } == true
              && ShowCreate.message(name: "Empty", text: "   ") == nil && store.show.messages.count == counts.0 + 1)
        let madeCount = ShowCreate.timer(name: "Test Walk-in", kind: .countdown, minutes: 3)
        let target = Date().addingTimeInterval(900)
        let madeTo = ShowCreate.timer(name: "", kind: .countdownToTime, at: target)
        check("leftovers.newTimer", madeCount?.duration == 180 && madeCount?.kind == .countdown && madeTo?.target == target
              && madeTo?.kind == .countdownToTime && ShowCreate.timer(name: "Zero", kind: .countdown, minutes: 0) == nil
              && store.show.timers.count == counts.1 + 2)
        check("leftovers.uniqueNames", ShowCreate.unique("Timer", ["timer", "Timer 2"]) == "Timer 3" && ShowCreate.unique("Timer", []) == "Timer")
        store.editShow { s in s.messages.removeAll { $0.id == madeMsg?.id }; s.timers.removeAll { [madeCount?.id, madeTo?.id].contains($0.id) } }

        // The one-time clear keys notice describes the key map the app actually uses.
        let keys = Dictionary(uniqueKeysWithValues: KeyControl.clearKeyMap.map { ($0.key, $0.action) })
        check("leftovers.clearKeysNotice", keys["F5"] == .stopAudio && keys["F6"] == .clear(.messages) && keys["F7"] == .clear(.announcements)
              && keys["F12"] == .clearToLogo && ClearKeysNotice.detail.contains("F5 clears audio") && ClearKeysNotice.detail.contains("F6 clears messages")
              && ClearKeysNotice.detail.contains("F12 the logo"))

        // A message: the preview fills in what was typed and leaves blanks as {Name}; one press shows it.
        let msg = MessageDef(name: "Test Parent Page", template: "Parent of {Child}, please come to the kids check in")
        let timer = TimerDef(name: "Test Countdown", kind: .countdown, duration: 300)
        store.editShow { $0.messages.append(msg); $0.timers.append(timer) }
        let blank = String(MessagePreview.text(msg, [:]).characters)
        let typed = String(MessagePreview.text(msg, ["Child": "427"]).characters)
        check("m1.message.previewBlank", blank == "Parent of {Child}, please come to the kids check in")
        check("m1.message.previewTyped", typed == "Parent of 427, please come to the kids check in")
        live.message = nil
        live.perform(.showMessage(msg.id, ["Child": "427"]))
        check("m1.message.onePress", live.message?.text == "Parent of 427, please come to the kids check in")
        check("m1.message.tabDot", ShowOperatorPanel.onAir(.messages))
        live.perform(.hideMessage)
        check("m1.message.hidden", live.message == nil && !ShowOperatorPanel.onAir(.messages))
        check("m1.message.joined", ShowOperatorPanel.joined(["Front Screens", "Stream"]) == "Front Screens and Stream"
              && ShowOperatorPanel.joined(["A", "B", "C"]) == "A, B and C")

        // +1 min on a countdown, shared with the connector's "timer add".
        live.timers[timer.id] = nil
        let before = live.timerValue(timer.id)
        live.addTime(to: timer.id, minutes: 1)
        check("m1.timer.plusOne", abs(live.timerValue(timer.id) - before - 60) < 0.5)
        _ = try? AssistantTools.liveExtra("timer add 1 Test Countdown")
        check("m1.timer.connectorAdd", abs(live.timerValue(timer.id) - before - 120) < 0.5)
        live.perform(.startTimer(timer.id))
        check("m1.timer.tabDot", ShowOperatorPanel.onAir(.timers))
        live.perform(.stopTimer(timer.id))

        // M3: the Edit workspaces, in the row under the toolbar, and the inspector that follows them.
        check("m3.tabs.order", UIState.EditTab.allCases.map(\.rawValue) == ["Slides", "Design", "Macros", "Timers", "Messages", "Props", "Cameras"])
        ui.editTab = .slides   // from a known tab: the last one used is kept between launches
        ui.editTab = .macros
        check("m3.inspector.macros", ui.inspector == .macro)
        ui.inspector = .tools
        check("m3.inspector.tools", ui.editTab == .timers)
        ui.inspector = .slide
        check("m3.inspector.slides", ui.editTab == .slides)
        check("m3.sidebar.noLooksTab", UIState.SidebarMode.allCases.map(\.rawValue) == ["Service", "Library"])
        check("m3.named", UIState.EditTab.named("canvases") == .design && UIState.EditTab.named("timers") == .timers
              && DesignWindow.Pick.named("lower thirds") == .lowerThird(nil) && DesignWindow.Pick.named("canvases") == .canvas(nil))

        // The theme link opens the theme in Design, and Back returns to the presentation it came from.
        if let p = store.presentations.first {
            ui.mode = .program
            ui.editTab = .slides
            let theme = store.theme(for: p)
            DesignWindow.open(.themes(theme.id), from: p.id)
            check("m3.themeLink.opens", ui.editTab == .design && design.pick == .themes(theme.id) && design.backTo == p.id)
            DesignWindow.goBack()
            check("m3.themeLink.back", ui.editTab == .slides && ui.presentationID == p.id && design.backTo == nil)
        }
        DesignWindow.open(.canvas(nil))
        check("m3.canvases.inDesign", ui.editTab == .design && { if case .canvas = design.pick { return true }; return false }())

        // Connector words: show <tab>, edit <workspace>, edit design <section>. They apply on the next main-queue turn.
        _ = CommandParser.parse("show timers")
        try? await Task.sleep(nanoseconds: 200_000_000)
        check("m1.command.showTab", ui.mode == .operate && ui.showTab == .timers)
        _ = CommandParser.parse("edit design stage layouts")
        try? await Task.sleep(nanoseconds: 200_000_000)
        check("m3.command.design", ui.mode == .program && ui.editTab == .design && { if case .stage = design.pick { return true }; return false }())
        _ = CommandParser.parse("edit timers and messages")
        try? await Task.sleep(nanoseconds: 200_000_000)
        check("m3.command.tools", ui.editTab == .timers)
        _ = CommandParser.parse("edit looks")
        try? await Task.sleep(nanoseconds: 200_000_000)
        check("m3.command.looksStillWork", ui.editTab == .design && { if case .look = design.pick { return true }; return false }())
        check("m3.command.modeStillParses", CommandParser.parse("show mode") == [.showMode(true)] && CommandParser.parse("edit mode") == [.showMode(false)])
    }
}
#endif
