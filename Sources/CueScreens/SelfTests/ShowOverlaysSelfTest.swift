// Development self-tests: compiled into debug builds only, never into a release.
#if DEBUG
import Foundation

/// Overlays in Show mode's operator panel, part of the bugfix suite: the Overlays gate is open as
/// standard and still hides or locks, the panel's tiles follow the chosen collection, and a tile's
/// toggle puts the prop up and takes it down.
extension BugfixSelfTest {
    @MainActor static func showModeOverlays(_ check: (String, Bool) -> Void) {
        let store = Store.shared, ui = UIState.shared, live = Live.shared
        let originalShow = store.show, wasShowMode = ui.showMode, wasCustomizing = ui.customizingShow
        let originalProps = live.props
        defer {
            for id in live.props.subtracting(originalProps) { live.perform(.toggleProp(id)) }
            ui.customizingShow = wasCustomizing
            ui.showMode = wasShowMode
            store.editShow { $0 = originalShow }
        }

        // Standard Show mode lists the overlays; a church can still hide or lock them.
        check("showOverlays.standardOpen", ShowProfile().state(.overlays) == .open)
        // The operator panel's tabs lock, never hide.
        check("showOverlays.statesKept", ShowGate.overlays.states == [.open, .locked])
        ui.customizingShow = false
        ui.showMode = true
        store.editShow { $0.showProfile = ShowProfile() }
        check("showOverlays.shownInShowMode", ui.shows(.overlays) && ui.gate(.overlays) == .open)
        store.editShow { $0.showProfile.set(.overlays, .hidden) }
        check("showOverlays.hiddenReadsLocked", ui.shows(.overlays) && ui.gate(.overlays) == .locked)
        check("showOverlays.hiddenSaved", store.show.showProfile.states["overlays"] == .hidden)
        store.editShow { $0.showProfile.set(.overlays, .locked) }
        check("showOverlays.lockable", ui.shows(.overlays) && ui.gate(.overlays) == .locked)
        // The macros' lock is separate: locking macros leaves overlays open.
        store.editShow { $0.showProfile = ShowProfile(); $0.showProfile.set(.macros, .locked) }
        check("showOverlays.apartFromMacros", ui.gate(.overlays) == .open && ui.gate(.macros) == .locked)
        // A profile saved when overlays were hidden as standard holds no entry for them, so it shows them now.
        let old = try? JSONDecoder().decode(ShowProfile.self, from: Data(#"{"states":{"bottomDock":"open"}}"#.utf8))
        check("showOverlays.oldProfileOpen", old?.state(.overlays) == .open)

        // The tiles follow the collection on show, in its order.
        let a = Prop(name: "Test Overlay A"), b = Prop(name: "Test Overlay B"), c = Prop(name: "Test Overlay C")
        let set = ItemCollection(name: "Test Set", items: [c.id, a.id])
        store.editShow { $0.props += [a, b, c]; $0.propCollections.append(set) }
        let all = CollectionBar.visible(store.show.props, in: nil).map(\.id)
        check("showOverlays.allListed", [a.id, b.id, c.id].allSatisfy(all.contains))
        check("showOverlays.collectionOrder", CollectionBar.visible(store.show.props, in: set).map(\.id) == [c.id, a.id])

        // A tile's click: on, then off.
        live.perform(.toggleProp(b.id))
        check("showOverlays.toggleOn", live.props.contains(b.id))
        live.perform(.toggleProp(b.id))
        check("showOverlays.toggleOff", !live.props.contains(b.id))
    }
}
#endif
