// Development self-tests: compiled into debug builds only, never into a release.
#if DEBUG
import AppKit

extension BugfixSelfTest {
    static func slideEditing(_ check: (String, Bool) -> Void) async {
        let store = Store.shared, ui = UIState.shared, live = Live.shared
        let wasMode = ui.mode, wasTab = ui.editTab, wasSidebar = ui.sidebar, wasSearch = ui.search
        let wasPlaylist = ui.playlistID, wasItem = ui.itemIndex, wasPresentation = ui.presentationID
        let wasSelected = ui.selectedSlideID, wasScreens = live.showScreens, wasMessage = live.stageMessage
        let wasPresentations = store.presentations, wasShow = store.show
        let timer = TimerDef(name: "Slide editor test countdown")
        var armed = Slide.text("{timer:Slide editor test countdown}")
        armed.startsTimer = true
        armed.actions = [.stageMessage("Slide editor test cue")]
        let start = Slide.text("Service welcome")
        let a = Presentation(name: "Slide editor test A", groups: [
            SlideGroup(name: "Empty group", color: .white, slides: []),
            SlideGroup(name: "Welcome", color: .white, slides: [start, armed])
        ])
        let next = Slide.text("Service notices")
        let b = Presentation(name: "Slide editor test B", groups: [SlideGroup(name: "Notices", color: .white, slides: [next])])
        let empty = Presentation(name: "Slide editor test empty")
        let playlist = Playlist(name: "Slide editor test service", items: [
            PlaylistItem(kind: .header("Start of service")),
            PlaylistItem(kind: .placeholder("Later")),
            PlaylistItem(kind: .presentation(a.id)),
            PlaylistItem(kind: .presentation(b.id)),
            PlaylistItem(kind: .presentation(empty.id))
        ])
        defer {
            live.perform(.clearAll, source: "test")
            live.timers[timer.id] = nil
            live.stageMessage = wasMessage
            live.showScreens = wasScreens
            [a, b, empty].forEach { store.delete($0.id) }
            store.presentations = wasPresentations
            store.editShow { $0 = wasShow }
            ui.mode = wasMode; ui.editTab = wasTab; ui.sidebar = wasSidebar; ui.search = wasSearch
            ui.selectPresentation(wasPresentation, playlist: wasPlaylist, item: wasItem, slide: wasSelected)
            ui.playlistID = wasPlaylist; ui.selectedSlideID = wasSelected
        }

        store.update(a); store.update(b); store.update(empty)
        store.editShow { $0.playlists += [playlist]; $0.timers.append(timer); $0.showProfile.set(.fireSlides, .open) }
        live.showScreens = false
        live.stageMessage = nil
        ui.mode = .operate
        ui.sidebar = .playlists
        let grid = SlideGrid(presentationID: a.id, playlistID: playlist.id, item: 2)
        let slides = a.ordered()
        grid.activate(a, slides[0])
        check("slideEditing.showGridFires", live.playSlide(live.slide)?.slide.id == start.id)

        // The right-click Edit action targets the actual slide, even if it differs from the last click.
        grid.edit(a, slide: armed.id)
        check("slideEditing.contextTargetsSlide", ui.editing && ui.selectedSlideID == armed.id)
        ui.mode = .operate
        check("slideEditing.showClosesContextEditor", ui.showMode && !ui.editing)
        grid.edit(a, slide: armed.id)
        ui.finishSlideEditing()
        check("slideEditing.doneReturnsToShow", ui.showMode && !ui.editing && ui.presentationID == a.id
              && live.playSlide(live.slide)?.slide.id == start.id)

        ui.editTab = .timers
        Sidebar().tapItem(playlist, 3, playlist.items[3])
        KeyMap.perform(.editMode)
        check("slideEditing.entryUsesSelection", ui.editTab == .slides && ui.presentationID == b.id
              && ui.selectedSlideID == next.id && live.playSlide(live.slide)?.slide.id == start.id)
        Sidebar().tapItem(playlist, 2, playlist.items[2])
        check("slideEditing.sidebarOpensFirstSlide", ui.presentationID == a.id && ui.selectedSlideID == start.id)
        ui.stepEditSlide(by: 1)
        check("slideEditing.editorSelection", ui.selectedSlideID == armed.id)
        // Done from an editor opened in Edit goes to Show too, with the edited presentation's slides in view and
        // nothing sent live: Edit's Slides tab has no slide browser to return to.
        ui.finishSlideEditing()
        check("slideEditing.doneFromEditReturnsToShow", ui.showMode && !ui.editing && ui.presentationID == a.id
              && ui.playlistID == playlist.id && ui.itemIndex == 2)
        check("slideEditing.doneFromEditStaysOffAir", live.playSlide(live.slide)?.slide.id == start.id
              && live.timers[timer.id]?.running != true && live.stageMessage == nil && !live.showScreens)
        ui.mode = .program
        check("slideEditing.editAfterDoneKeepsSlide", ui.editing && ui.presentationID == a.id && ui.selectedSlideID == armed.id)

        grid.activate(a, slides[1])
        ui.openServicePresentation(a.id, in: playlist, item: 2, slide: slides[1], trigger: true)
        check("slideEditing.timelineSelectsSlide", ui.selectedSlideID == armed.id)
        ui.openServicePresentation(b.id, in: playlist, item: 3, trigger: true)
        check("slideEditing.stripSelectsPresentation", ui.presentationID == b.id && ui.selectedSlideID == next.id)
        let opened = await AssistantTools.run("open", ["presentation": a.id.uuidString, "slide": 2], confirm: { _ in false })
        let selected = ConnectorTools.now()["selected_slide"] as? [String: Any]
        check("slideEditing.connectorSelectsWithoutFiring", !opened.isError && ui.selectedSlideID == armed.id && selected?["canvas_n"] as? Int == 2)
        check("slideEditing.selectionLeavesProgramAlone", live.playSlide(live.slide)?.slide.id == start.id
              && live.timers[timer.id]?.running != true && live.stageMessage == nil && !live.showScreens)

        ui.mode = .operate
        ui.mode = .program
        check("slideEditing.entryKeepsValidSlide", ui.selectedSlideID == armed.id)
        ui.mode = .operate
        ui.presentationID = nil
        ui.mode = .program
        check("slideEditing.serviceFallbackSkipsOtherRows", ui.presentationID == a.id && ui.itemIndex == 2)
        Sidebar().tapItem(playlist, 4, playlist.items[4])
        check("slideEditing.emptyPresentation", ui.editing && ui.presentationID == empty.id && ui.selectedSlideID == nil)
        ui.mode = .operate; ui.presentationID = nil; ui.sidebar = .library; ui.search = "Slide editor test B"
        ui.mode = .program
        check("slideEditing.libraryFallbackUsesVisibleContext", ui.presentationID == b.id && ui.selectedSlideID == next.id)
        ui.mode = .operate; ui.presentationID = nil
        store.presentations = []
        ui.mode = .program
        check("slideEditing.emptyLibrary", !ui.editing && ui.selectedSlideID == nil)
        store.presentations = wasPresentations + [a, b, empty]

        ui.mode = .operate
        ui.openServicePresentation(a.id, in: playlist, item: 2, slide: slides[1], trigger: true)
        try? await Task.sleep(for: .milliseconds(250))
        check("slideEditing.showTimelineFires", live.playSlide(live.slide)?.slide.id == armed.id
              && live.timers[timer.id]?.running == true && live.stageMessage == "Slide editor test cue" && !live.showScreens)
    }
}
#endif
