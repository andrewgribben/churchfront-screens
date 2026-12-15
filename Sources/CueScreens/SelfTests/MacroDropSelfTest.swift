// Development self-tests: compiled into debug builds only, never into a release.
#if DEBUG
import AppKit

extension BugfixSelfTest {
    /// A macro tile from Edit > Slides' Macros drawer dropped onto a slide in the slide strip or the canvas: the
    /// macro becomes one of that slide's actions, the same as Actions > Add action, once only; the strip then picks
    /// the slide; Show mode's slide-editing lock turns the drop down; nothing goes live.
    @MainActor static func macroDrawerDrop(_ check: (String, Bool) -> Void) async {
        let store = Store.shared, ui = UIState.shared, live = Live.shared
        let wasShow = store.show, wasMode = ui.mode, wasMessage = live.stageMessage
        let macro = Macro(name: "Drop test macro", actions: [.stageMessage("Drop test macro ran")])
        let first = Slide.text("Drop test first"), second = Slide.text("Drop test second")
        let p = Presentation(name: "Macro drop test", groups: [SlideGroup(name: "Verse", color: .white, slides: [first, second])])
        defer {
            store.delete(p.id)
            store.editShow { $0 = wasShow }
            ui.mode = wasMode
            live.stageMessage = wasMessage
        }
        store.update(p)
        store.editShow { $0.macros.append(macro) }
        ui.mode = .program
        live.stageMessage = nil
        let wasLive = live.currentSlide?.slide.id
        func actions(_ id: UUID) -> [Action] {
            store.presentation(p.id)?.groups.flatMap(\.slides).first { $0.id == id }?.actions ?? []
        }

        let tile = SlideCommand(macro: macro)
        check("macroDrop.tile.isMacroAction", tile.actions == [.macro(macro.id)] && tile.media == nil)

        var picked: UUID?
        let took = store.dropped([tile], onSlide: second.id, in: p.id) { picked = second.id }
        check("macroDrop.adds", took && actions(second.id) == [.macro(macro.id)])
        check("macroDrop.onlyThatSlide", actions(first.id).isEmpty)
        check("macroDrop.picksSlide", picked == second.id)

        // The same as Actions > Add action: a second drop, or Add action after it, adds nothing more.
        store.dropped([tile], onSlide: second.id, in: p.id)
        RunMacroMenu.add(macro.id, slide: second.id, in: p.id)
        check("macroDrop.once", actions(second.id) == [.macro(macro.id)])
        var viaMenu = p.groups[0].slides[0]
        SlideCommand(title: "", actions: [.macro(macro.id)]).apply(to: &viaMenu)
        store.dropped([tile], onSlide: first.id, in: p.id)
        check("macroDrop.sameAsAddAction", actions(first.id) == viaMenu.actions)

        // Nothing runs or goes live on a drop.
        try? await Task.sleep(for: .milliseconds(300))
        check("macroDrop.nothingLive", live.stageMessage == nil && live.currentSlide?.slide.id == wasLive)

        // A slide that is not there, or Show mode with slide editing locked, turns the drop down.
        check("macroDrop.missingSlide", !store.dropped([tile], onSlide: UUID(), in: p.id))
        let third = Slide.text("Drop test third")
        var withThird = store.presentation(p.id)!
        withThird.groups[0].slides.append(third)
        store.update(withThird)
        store.editShow { $0.showProfile.set(.editSlides, .locked) }
        ui.mode = .operate
        picked = nil
        let lockedTook = store.dropped([tile], onSlide: third.id, in: p.id) { picked = third.id }
        check("macroDrop.lockedRefused", !lockedTook && actions(third.id).isEmpty && picked == nil)
    }
}
#endif
