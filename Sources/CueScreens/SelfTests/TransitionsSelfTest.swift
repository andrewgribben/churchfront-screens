// Development self-tests: compiled into debug builds only, never into a release.
#if DEBUG
import Foundation

/// One transitions control, part of the bugfix suite: older show files and presentations load with the same
/// transitions, Design's Transitions page is reached by link, menu word and remote command, the list of
/// presentations with their own finds and clears them, the Show-mode quick picker has its own gate, and the
/// connector reads every level without changing any.
extension BugfixSelfTest {
    @MainActor static func oneTransitionsControl(_ check: (String, Bool) -> Void) async {
        let store = Store.shared, ui = UIState.shared, design = DesignWindow.shared
        let originalShow = store.show, wasMode = ui.mode, wasTab = ui.editTab, wasPick = design.pick
        var made: UUID?
        defer {
            if let made { store.delete(made) }
            design.pick = wasPick; design.backTo = nil
            ui.mode = wasMode; ui.editTab = wasTab
            store.editShow { $0 = originalShow }
        }

        // Existing libraries load unchanged: the old single dissolve time, the two layers, a screen's own and a
        // presentation's and slide's own all read back as they were written.
        let dec = JSONDecoder()
        let legacy = try? dec.decode(ShowConfig.self, from: Data(#"{"transition":0.7}"#.utf8))
        check("tr.load.legacyTime", legacy?.slideTransition == Transition(kind: .dissolve, duration: 0.7)
              && legacy?.mediaTransition == Transition(kind: .dissolve, duration: 0.7))
        var show = store.show
        show.slideTransition = Transition(kind: .push, duration: 0.8, direction: .up)
        show.mediaTransition = .cut
        if !show.screens.isEmpty { show.screens[0].mediaTransition = Transition(kind: .dip, duration: 1.5) }
        let again = (try? JSONEncoder().encode(show)).flatMap { try? dec.decode(ShowConfig.self, from: $0) }
        check("tr.load.roundTrip", again?.slideTransition == show.slideTransition && again?.mediaTransition == show.mediaTransition
              && again?.screens.map(\.mediaTransition) == show.screens.map(\.mediaTransition))
        var own = Slide.text("x")
        own.transition = Transition(kind: .wipe, duration: 1, direction: .right)
        var p = Presentation(name: "Transitions Test", kind: .song,
                             groups: [SlideGroup(name: "V", color: .white, slides: [own, .text("y"), .text("z")])])
        p.mediaTransition = Transition(kind: .zoom, duration: 0.3)
        let pAgain = (try? JSONEncoder().encode(p)).flatMap { try? dec.decode(Presentation.self, from: $0) }
        check("tr.load.presentation", pAgain?.mediaTransition == p.mediaTransition && pAgain?.slideTransition == nil
              && pAgain?.groups.first?.slides.first?.transition == own.transition)

        // Who sets their own: the presentation, with its one slide, and nothing else from this test.
        store.update(p); made = p.id
        let entries = TransitionOverrides.presentations(store.presentations)
        let mine = entries.first { $0.id == p.id }
        check("tr.overrides.found", mine?.slides == 1 && mine?.media == p.mediaTransition && mine?.words == nil)
        check("tr.overrides.describe", mine.map(TransitionsPage.describe) == "Words the show's, media Zoom 0.3 s, 1 slide with its own")
        var plain = p; plain.id = UUID(); TransitionOverrides.followShow(&plain)
        check("tr.overrides.followShow", TransitionOverrides.presentations([plain]).isEmpty)
        check("tr.overrides.note", TransitionOverrides.note(store.show, [p])?.contains("1 presentation") == true)

        // One home: Design's Transitions page, by link, by the words the Edit tabs and Design list know, and by remote.
        check("tr.home.named", DesignWindow.Pick.named("transitions") == .transitions && UIState.EditTab.named("transitions") == .design
              && DesignWindow.Pick.named("fades") == .transitions)
        ui.mode = .operate
        DesignWindow.open(.transitions)
        check("tr.home.link", ui.mode == .program && ui.editTab == .design && design.pick == .transitions)
        ui.editTab = .slides; design.pick = .look(nil)
        _ = CommandParser.parse("edit transitions")
        try? await Task.sleep(nanoseconds: 250_000_000)
        check("tr.home.command", ui.editTab == .design && design.pick == .transitions)
        check("tr.home.remoteListed", RemoteCommands.text.flatMap(\.entries).contains { $0.examples.contains("edit transitions") })

        // The quick picker is a part Show mode can lock or hide; it starts open, and old profiles keep it open.
        check("tr.gate.standardOpen", ShowGate.transitions.standard == .open && ShowProfile().state(.transitions) == .open
              && ShowGate.transitions.states == [.open, .locked, .hidden])
        let oldProfile = try? dec.decode(ShowProfile.self, from: Data(#"{"states":{"monitors":"hidden"}}"#.utf8))
        check("tr.gate.oldProfile", oldProfile?.state(.transitions) == .open)

        // The connector: report lists every level and changes nothing; set still sets the show's.
        let before = store.show.slideTransition
        let text = (try? TransitionTools.run("set_transition", ["layer": "both", "report": true]))?.text ?? ""
        check("tr.tool.report", text.hasPrefix("The show:") && text.contains("Transitions Test") && store.show.slideTransition == before)
        _ = try? TransitionTools.run("set_transition", ["layer": "slide", "kind": "cut"])
        check("tr.tool.set", store.show.slideTransition.kind == .cut)
    }
}
#endif
