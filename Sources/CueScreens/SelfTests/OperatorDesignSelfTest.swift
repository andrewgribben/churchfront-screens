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

        // M1: five tabs, Messages first and opened first.
        check("m1.tabs.order", UIState.ShowTab.allCases.map(\.rawValue) == ["Messages", "Timers", "Stage", "Props", "Macros"])
        check("m1.tabs.default", UIState().showTab == .messages)
        check("m1.tabs.gates", UIState.ShowTab.allCases.map(\.gate) == [.messages, .timers, .stage, .overlays, .macros])
        // Lock, never hide: each tab's gate has no hidden state, a saved "hidden" reads as locked, and
        // the standard profile leaves all five open.
        check("m1.lock.noHidden", UIState.ShowTab.allCases.allSatisfy { !$0.gate.states.contains(.hidden) && $0.gate.states.contains(.locked) })
        check("m1.lock.standardOpen", UIState.ShowTab.allCases.allSatisfy { ShowProfile().state($0.gate) == .open })
        let saved = try? JSONDecoder().decode(ShowProfile.self, from: Data(#"{"states":{"timers":"hidden","macros":"hidden"}}"#.utf8))
        check("m1.lock.savedHiddenLocked", saved?.state(.timers) == .locked && saved?.state(.macros) == .locked)
        check("m1.lock.otherGatesStillHide", ShowGate.screensButton.states.contains(.hidden) && ShowProfile().state(.sync) == .hidden)
        check("m1.tabs.named", UIState.ShowTab.named("overlays") == .props && UIState.ShowTab.named("Timers") == .timers
              && UIState.ShowTab.named("nothing") == nil)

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
        check("m3.tabs.order", UIState.EditTab.allCases.map(\.rawValue) == ["Slides", "Design", "Macros", "Timers and messages"])
        ui.editTab = .slides   // from a known tab: the last one used is kept between launches
        ui.editTab = .macros
        check("m3.inspector.macros", ui.inspector == .macro && ui.bottom == .macros && !ui.browserOff)
        ui.inspector = .tools
        check("m3.inspector.tools", ui.editTab == .tools)
        ui.inspector = .slide
        check("m3.inspector.slides", ui.editTab == .slides)
        check("m3.sidebar.noLooksTab", UIState.SidebarMode.allCases.map(\.rawValue) == ["Service", "Library"])
        check("m3.named", UIState.EditTab.named("canvases") == .design && UIState.EditTab.named("timers") == .tools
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
        check("m3.command.tools", ui.editTab == .tools)
        _ = CommandParser.parse("edit looks")
        try? await Task.sleep(nanoseconds: 200_000_000)
        check("m3.command.looksStillWork", ui.editTab == .design && { if case .look = design.pick { return true }; return false }())
        check("m3.command.modeStillParses", CommandParser.parse("show mode") == [.showMode(true)] && CommandParser.parse("edit mode") == [.showMode(false)])
    }
}
#endif
