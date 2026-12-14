import AppKit
import SwiftUI

/// The menu keys. Wherever this app has the same command, the key is the one ProPresenter 7 documents in its
/// public "Keyboard Shortcuts in ProPresenter" article (support.renewedvision.com/hc/en-us/articles/360042123293),
/// so an operator trained there already knows it. Command-M stays the Mac's Minimize. The clear keys (F1 to F12)
/// are `KeyControl.clearKeyMap`; the section letters are `SectionHotkeys`.
///
/// Keys this app used before that now belong to a ProPresenter command moved to a key of their own; the older key
/// still works wherever nothing else took it (`former`), so an operator's habit and a Stream Deck hotkey keep working.
enum KeyMap {
    enum Command: String, CaseIterable {
        case newPresentation, newSlide, searchSong, newPlaylist, importFiles, bible
        case showLivePresentation, showLiveAnnouncement, revealInLibrary
        case outputs, screens, design, designWindow, stageLayouts
        case showMode, editMode, timers, messages, props, stage
        case mediaBrowser, audioBrowser, service, playlists, monitors
    }

    struct Shortcut: Hashable {
        let command: Command
        let key: Character
        let modifiers: EventModifiers
        /// A word the menu item's title holds, to find it in the menu bar ("Playlists" in Show or Hide Playlists).
        let menu: String
        /// What it does, for Help.
        let does: String
        /// True when ProPresenter 7 documents this key for the same command.
        let proPresenter: Bool

        var keyboardShortcut: KeyboardShortcut { KeyboardShortcut(KeyEquivalent(key), modifiers: modifiers) }
        /// The key as Help writes it: "Shift Command N", "Control S".
        var keys: String { KeyMap.spoken(key, modifiers) }

        static func == (a: Shortcut, b: Shortcut) -> Bool { a.command == b.command }
        func hash(into h: inout Hasher) { h.combine(command) }
    }

    nonisolated static let shortcuts: [Shortcut] = [
        // File, as ProPresenter's File and Presentation menus.
        .init(command: .newPresentation, key: "n", modifiers: .command, menu: "New Presentation", does: "New presentation", proPresenter: true),
        .init(command: .newSlide, key: "n", modifiers: [.command, .shift], menu: "New Slide", does: "New slide in the open presentation, after the selected one", proPresenter: true),
        .init(command: .importFiles, key: "i", modifiers: [.command, .shift], menu: "Import", does: "Import files", proPresenter: true),
        .init(command: .searchSong, key: "n", modifiers: [.command, .control], menu: "Search for a Song", does: "Search for a song", proPresenter: false),
        .init(command: .newPlaylist, key: "n", modifiers: [.command, .option], menu: "New Playlist", does: "New playlist", proPresenter: false),
        .init(command: .bible, key: "b", modifiers: .control, menu: "Bible", does: "Bible: make scripture slides", proPresenter: true),
        // Live, as ProPresenter's Presentation menu.
        .init(command: .showLivePresentation, key: "l", modifiers: .command, menu: "Show Live Presentation", does: "Open the presentation that is live", proPresenter: true),
        .init(command: .showLiveAnnouncement, key: "l", modifiers: [.command, .shift], menu: "Show Live Announcement", does: "Open the announcement that is live", proPresenter: true),
        .init(command: .revealInLibrary, key: "l", modifiers: [.command, .option], menu: "Reveal in Library", does: "Show the open presentation in the Library", proPresenter: true),
        // Screens, as ProPresenter's Screens menu.
        .init(command: .outputs, key: "1", modifiers: .command, menu: "Show or Hide Screens", does: "Hide or show every output", proPresenter: true),
        .init(command: .screens, key: "1", modifiers: [.command, .option], menu: "Configure Screens", does: "Settings, Screens: which display each screen goes to", proPresenter: true),
        .init(command: .design, key: "1", modifiers: [.command, .shift], menu: DesignWindow.title, does: "Design: looks, themes, stage layouts and canvases", proPresenter: true),
        .init(command: .stageLayouts, key: "4", modifiers: .command, menu: "Edit Stage Layouts", does: "Design, on the stage layouts", proPresenter: true),
        .init(command: .designWindow, key: "1", modifiers: [.command, .option, .shift], menu: "Open Design in Separate Window", does: "Design in a window of its own, for a second display", proPresenter: false),
        // View, as ProPresenter's View menu.
        .init(command: .showMode, key: "s", modifiers: .control, menu: "Show", does: "Show mode", proPresenter: true),
        .init(command: .editMode, key: "e", modifiers: .control, menu: "Edit", does: "Edit mode", proPresenter: true),
        .init(command: .timers, key: "c", modifiers: .control, menu: "Timers", does: "Timers", proPresenter: true),
        .init(command: .messages, key: "m", modifiers: .control, menu: "Messages", does: "Messages", proPresenter: true),
        .init(command: .props, key: "p", modifiers: .control, menu: "Props", does: "Props", proPresenter: true),
        .init(command: .stage, key: "s", modifiers: [.command, .shift], menu: "Stage", does: "Stage: the stage message and layouts", proPresenter: true),
        .init(command: .mediaBrowser, key: "v", modifiers: .control, menu: "Media Browser", does: "Show or hide the media browser", proPresenter: true),
        .init(command: .audioBrowser, key: "3", modifiers: [.command, .option], menu: "Audio Browser", does: "Show or hide the audio browser", proPresenter: false),
        .init(command: .service, key: "s", modifiers: [.command, .option], menu: "Service", does: "Show or hide the service strip", proPresenter: false),
        .init(command: .playlists, key: "0", modifiers: [.command, .option], menu: "Playlists", does: "Show or hide the playlists", proPresenter: false),
        .init(command: .monitors, key: "p", modifiers: [.command, .option], menu: "Program and Next", does: "Show or hide the Program and Next monitors", proPresenter: false),
    ]

    /// An older key that still does its command.
    struct Former: Hashable {
        let key: Character
        let modifiers: EventModifiers
        let command: Command
        static func == (a: Former, b: Former) -> Bool { a.key == b.key && a.modifiers == b.modifiers && a.command == b.command }
        func hash(into h: inout Hasher) { h.combine(String(key)); h.combine(modifiers.rawValue); h.combine(command) }
    }

    /// The keys this app used before moving to ProPresenter's, still working. Three older keys are not here
    /// because ProPresenter's layout gave them to something else: Shift Command N (was Search for a Song, now New
    /// Slide), Option Command 1 (was the service strip, now Configure Screens) and Shift Command L (was Design in
    /// its own window, now Show Live Announcement).
    nonisolated static let former: [Former] = [
        .init(key: "1", modifiers: [.command, .control], command: .showMode),
        .init(key: "2", modifiers: [.command, .control], command: .editMode),
        .init(key: "i", modifiers: .command, command: .importFiles),
        .init(key: "b", modifiers: [.command, .shift], command: .bible),
        .init(key: "2", modifiers: [.command, .option], command: .mediaBrowser),
    ]

    nonisolated static func shortcut(_ c: Command) -> Shortcut { shortcuts.first { $0.command == c }! }

    /// The command an older key still does, from a key press: its character without modifiers and the modifiers held.
    nonisolated static func formerCommand(_ characters: String?, _ flags: NSEvent.ModifierFlags) -> Command? {
        guard let ch = characters?.lowercased(), ch.count == 1 else { return nil }
        let mods = eventModifiers(flags)
        return former.first { String($0.key) == ch && $0.modifiers == mods }?.command
    }

    /// AppKit's modifier flags as SwiftUI's, Command, Shift, Option and Control only.
    nonisolated static func eventModifiers(_ flags: NSEvent.ModifierFlags) -> EventModifiers {
        var m: EventModifiers = []
        if flags.contains(.command) { m.insert(.command) }
        if flags.contains(.shift) { m.insert(.shift) }
        if flags.contains(.option) { m.insert(.option) }
        if flags.contains(.control) { m.insert(.control) }
        return m
    }

    /// SwiftUI's modifiers as AppKit's, for comparing with a menu item's mask.
    nonisolated static func modifierFlags(_ m: EventModifiers) -> NSEvent.ModifierFlags {
        var f: NSEvent.ModifierFlags = []
        if m.contains(.command) { f.insert(.command) }
        if m.contains(.shift) { f.insert(.shift) }
        if m.contains(.option) { f.insert(.option) }
        if m.contains(.control) { f.insert(.control) }
        return f
    }

    /// A key in words, modifiers in the Mac's order: "Control Option Shift Command 1".
    nonisolated static func spoken(_ key: Character, _ m: EventModifiers) -> String {
        var words: [String] = []
        if m.contains(.control) { words.append("Control") }
        if m.contains(.option) { words.append("Option") }
        if m.contains(.shift) { words.append("Shift") }
        if m.contains(.command) { words.append("Command") }
        words.append(String(key).uppercased())
        return words.joined(separator: " ")
    }

    /// Help's rows for the menu keys, in the table's order.
    nonisolated static var helpRows: [(String, String)] { shortcuts.map { ($0.keys, $0.does) } }

    /// Does a command, from its menu item or an older key.
    @MainActor static func perform(_ c: Command) {
        let ui = UIState.shared, live = Live.shared
        switch c {
        case .newPresentation: NewItems.presentation(.other)
        case .newSlide: newSlide()
        case .searchSong: NewItems.searchSong()
        case .newPlaylist: NewItems.playlist()
        case .importFiles: if ui.allows(.editLibrary) { ui.showImport = true }
        case .bible: if ui.allows(.editLibrary) { ui.showBible = true }
        case .showLivePresentation: open(live.slide)
        case .showLiveAnnouncement: open(live.announcement)
        case .revealInLibrary: revealInLibrary()
        case .outputs:
            live.showScreens.toggle()
            OutputWindows.shared.sync()
        case .screens: ui.openSettings(.video, tab: "Screens")
        case .design: DesignWindow.open(.look(nil))
        case .stageLayouts: DesignWindow.open(.stage(nil))
        case .designWindow: DesignWindow.popOut()
        case .showMode: live.perform(.showMode(true), source: "key")
        case .editMode: live.perform(.showMode(false), source: "key")
        case .timers: openTool(.timers)
        case .messages: openTool(.messages)
        case .props: openTool(.props)
        case .stage: openTool(.stage)
        case .mediaBrowser: ui.toggleBrowser(.media)
        case .audioBrowser: ui.toggleBrowser(.audio)
        case .service: ui.serviceOff.toggle()
        case .playlists: ui.playlistBinOpen.toggle()
        case .monitors: ui.monitorsOff.toggle()
        }
    }

    /// The New slide sheet on the open presentation, after the selected slide (or at the end).
    @MainActor private static func newSlide() {
        let ui = UIState.shared
        guard let pid = ui.presentationID, let p = Store.shared.presentation(pid), ui.allows(.editSlides) else { NSSound.beep(); return }
        let after = ui.selectedSlideID.flatMap { SlideClipboard.locate($0, in: p) != nil ? $0 : nil }
        OperatorWindow.bringForward()
        ui.newSlideAfter = NewSlideRequest(presentationID: pid, after: after)
    }

    /// Opens what is live in the slide grid, in its playlist when it was run from one.
    @MainActor private static func open(_ cue: Live.Cue?) {
        let ui = UIState.shared
        guard let c = cue, Store.shared.presentation(c.presentationID) != nil else { NSSound.beep(); return }
        if let pl = c.playlistID, Store.shared.show.playlists.contains(where: { $0.id == pl }) {
            ui.playlistID = pl
            ui.itemIndex = c.itemIndex
        }
        ui.presentationID = c.presentationID
    }

    /// The Library tab, on the open presentation: its section opened and a search that hides it cleared.
    @MainActor private static func revealInLibrary() {
        let ui = UIState.shared
        guard let pid = ui.presentationID, let p = Store.shared.presentation(pid), ui.shows(.libraryTab) else { NSSound.beep(); return }
        ui.sidebar = .library
        ui.collapsed.remove(p.kind.rawValue)
        if !ui.search.isEmpty, !p.name.localizedCaseInsensitiveContains(ui.search.trimmingCharacters(in: .whitespaces)) { ui.search = "" }
    }

    /// A tool: in Show mode its operator panel tab, in Edit mode the Timers and messages workspace on it.
    @MainActor static func openTool(_ tab: UIState.ShowTab) {
        let ui = UIState.shared
        if ui.showMode {
            guard ui.shows(tab.gate) else { NSSound.beep(); return }
            ui.showTab = tab
        } else {
            if ui.mode != .program { ui.mode = .program }
            ui.editTab = .tools
            if let t = UIState.Tool(rawValue: tab.rawValue) { ui.tool = t }
        }
    }
}

extension View {
    /// The key the key map gives this command.
    func keyboardShortcut(_ c: KeyMap.Command) -> some View { keyboardShortcut(KeyMap.shortcut(c).keyboardShortcut) }
}
