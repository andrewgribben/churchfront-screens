import AppKit
import SwiftUI

/// The menu keys. Wherever this app has the same command, the key is the one ProPresenter 7 documents in its
/// public "Keyboard Shortcuts in ProPresenter" article (support.renewedvision.com/hc/en-us/articles/360042123293),
/// so an operator trained there already knows it. Command-M stays the Mac's Minimize. The clear keys (F1 to F12)
/// are `KeyControl.clearKeyMap`; the section letters are `SectionHotkeys`.
///
/// Keys this app used before that now belong to a ProPresenter command moved to a key of their own; the older key
/// still works wherever nothing else took it (`former`), so an operator's habit and a Stream Deck hotkey keep working.
///
/// Settings, Shortcuts lets this Mac give any command a key of its own (`CustomKeys`); `shortcut(_:)` and
/// `shortcuts` are the keys in use, `defaults` the table below.
enum KeyMap {
    enum Command: String, CaseIterable {
        case newPresentation, newSlide, searchSong, newPlaylist, importFiles, bible
        case showLivePresentation, showLiveAnnouncement, revealInLibrary
        case outputs, screens, design, designWindow, stageLayouts
        case showMode, editMode, timers, messages, props, stage
        case mediaBrowser, audioBrowser, service, playlists, monitors
        case askClaude
    }

    struct Shortcut: Hashable {
        let command: Command
        var key: Character
        var modifiers: EventModifiers
        /// A word the menu item's title holds, to find it in the menu bar ("Playlists" in Show or Hide Playlists).
        let menu: String
        /// What it does, for Help.
        let does: String
        /// True when ProPresenter 7 documents this key for the same command.
        let proPresenter: Bool
        /// True when this Mac gave the command a key of its own in Settings, Shortcuts.
        var isCustom = false

        var keyboardShortcut: KeyboardShortcut { KeyboardShortcut(KeyEquivalent(key), modifiers: modifiers) }
        /// The key as Help writes it: "Shift Command N", "Control S".
        var keys: String { KeyMap.spoken(key, modifiers) }

        static func == (a: Shortcut, b: Shortcut) -> Bool { a.command == b.command }
        func hash(into h: inout Hasher) { h.combine(command) }
    }

    /// The keys in use on this Mac: the defaults, with any changed in Settings, Shortcuts.
    @MainActor static var shortcuts: [Shortcut] {
        let custom = CustomKeys.shared.overrides
        return defaults.map { d in
            guard let c = custom[d.command.rawValue], let k = c.character else { return d }
            var s = d
            s.key = k
            s.modifiers = EventModifiers(rawValue: c.modifiers)
            s.isCustom = true
            return s
        }
    }

    /// The keys a new Mac starts with: ProPresenter 7's where it has the same command.
    nonisolated static let defaults: [Shortcut] = [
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
        .init(command: .mediaBrowser, key: "v", modifiers: .control, menu: "Media Browser", does: "Open the lower panel on Media, or close it", proPresenter: true),
        .init(command: .audioBrowser, key: "3", modifiers: [.command, .option], menu: "Audio Browser", does: "Open the lower panel on Audio, or close it", proPresenter: false),
        .init(command: .service, key: "s", modifiers: [.command, .option], menu: "Service", does: "Show or hide the service strip", proPresenter: false),
        .init(command: .playlists, key: "0", modifiers: [.command, .option], menu: "Playlists", does: "Show or hide the playlists", proPresenter: false),
        .init(command: .monitors, key: "p", modifiers: [.command, .option], menu: "Program and Next", does: "Show or hide the Program and Next monitors", proPresenter: false),
        .init(command: .askClaude, key: "k", modifiers: .command, menu: "Ask Claude", does: "Ask Claude to change this library (Edit and Show)", proPresenter: false),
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

    /// The key a command has on this Mac.
    @MainActor static func shortcut(_ c: Command) -> Shortcut { shortcuts.first { $0.command == c }! }
    /// The key a command starts with.
    nonisolated static func defaultShortcut(_ c: Command) -> Shortcut { defaults.first { $0.command == c }! }

    /// The command an older key still does, from a key press: its character without modifiers and the modifiers held.
    /// An older key a command on this Mac now uses (Settings, Shortcuts) is that command's alone.
    @MainActor static func formerCommand(_ characters: String?, _ flags: NSEvent.ModifierFlags) -> Command? {
        guard let ch = characters?.lowercased(), ch.count == 1 else { return nil }
        let mods = eventModifiers(flags)
        guard !shortcuts.contains(where: { String($0.key) == ch && $0.modifiers == mods }) else { return nil }
        return former.first { String($0.key) == ch && $0.modifiers == mods }?.command
    }

    /// A key and its modifiers, as Settings, Shortcuts records it and the connector names it.
    struct Combo: Codable, Hashable {
        var key: String
        var modifiers: Int
        var character: Character? { key.count == 1 ? key.first : nil }
        var eventModifiers: EventModifiers { EventModifiers(rawValue: modifiers) }
        var keys: String { character.map { KeyMap.spoken($0, eventModifiers) } ?? key }
        init(key: Character, modifiers: EventModifiers) { self.key = String(key).lowercased(); self.modifiers = modifiers.rawValue }
        /// From a key press, the key as it is without Shift ("1" for Shift Command 1): nil for a key with no
        /// character to show in a menu (an arrow, an F-key, Return).
        init?(event e: NSEvent) {
            self.init(characters: e.characters(byApplyingModifiers: []), flags: e.modifierFlags)
        }
        init?(characters: String?, flags: NSEvent.ModifierFlags) {
            guard let ch = characters?.lowercased(), ch.count == 1, let c = ch.first,
                  let scalar = c.unicodeScalars.first, scalar.value >= 0x21, scalar.value < 0x7F else { return nil }
            self.init(key: c, modifiers: KeyMap.eventModifiers(flags))
        }
        /// From words, as Help writes keys: "Control Shift K", "Command Comma". Nil when it names no single key.
        init?(spoken: String) {
            var mods: EventModifiers = []
            var rest: [String] = []
            for w in spoken.split(whereSeparator: { $0 == " " || $0 == "+" }).map({ $0.lowercased() }) {
                switch w {
                case "control", "ctrl", "⌃": mods.insert(.control)
                case "option", "opt", "alt", "⌥": mods.insert(.option)
                case "shift", "⇧": mods.insert(.shift)
                case "command", "cmd", "⌘": mods.insert(.command)
                default: rest.append(w)
                }
            }
            guard rest.count <= 2 else { return nil }
            let name = rest.joined(separator: " ")
            let key = KeyMap.keyNames.first { $0.value.lowercased() == name }?.key ?? (name.count == 1 ? name.first : nil)
            guard let key, let scalar = key.unicodeScalars.first, scalar.value >= 0x21, scalar.value < 0x7F else { return nil }
            self.init(key: key, modifiers: mods)
        }
    }

    /// Punctuation keys by name, as Help writes them.
    nonisolated static let keyNames: [Character: String] = [
        ",": "Comma", ".": "Period", "/": "Slash", ";": "Semicolon", "'": "Quote", "[": "Left Bracket", "]": "Right Bracket",
        "-": "Minus", "=": "Equals", "`": "Grave", "\\": "Backslash",
    ]

    /// Keys a command can't take: the Mac's own and this app's fixed ones (the clear keys, slide keys and section
    /// letters need no modifier, so they are never in the way of a key that has one).
    nonisolated static let reserved: [(combo: Combo, what: String)] = [
        (Combo(key: "q", modifiers: .command), "Quit"), (Combo(key: "q", modifiers: [.command, .option]), "Relaunch"),
        (Combo(key: "w", modifiers: .command), "Close Window"), (Combo(key: "m", modifiers: .command), "Minimize"),
        (Combo(key: "h", modifiers: .command), "Hide"), (Combo(key: "h", modifiers: [.command, .option]), "Hide Others"),
        (Combo(key: ",", modifiers: .command), "Settings"), (Combo(key: "?", modifiers: .command), "Help"),
        (Combo(key: "/", modifiers: [.command, .shift]), "Help"),
        (Combo(key: "z", modifiers: .command), "Undo"), (Combo(key: "z", modifiers: [.command, .shift]), "Redo"),
        (Combo(key: "x", modifiers: .command), "Cut"), (Combo(key: "c", modifiers: .command), "Copy"),
        (Combo(key: "v", modifiers: .command), "Paste"), (Combo(key: "v", modifiers: [.command, .option, .shift]), "Paste and Match Style"),
        (Combo(key: "d", modifiers: .command), "Duplicate"), (Combo(key: "a", modifiers: .command), "Select All"),
        (Combo(key: "f", modifiers: .command), "Find in Library"), (Combo(key: "s", modifiers: .command), "Save"),
        (Combo(key: "f", modifiers: [.command, .control]), "Enter Full Screen"),
        (Combo(key: "t", modifiers: [.command, .option]), "Adjust Timing"),
        (Combo(key: ".", modifiers: .command), "Stop All Camera Movement"),
        (Combo(key: "3", modifiers: [.command, .control]), "Stream"), (Combo(key: "4", modifiers: [.command, .control]), "Setup in Settings"),
    ]

    /// Why a command can't take a key, or nil when it can.
    @MainActor static func problem(_ combo: Combo, for c: Command) -> String? {
        let m = combo.eventModifiers
        guard combo.character != nil else { return "Use a letter, number or punctuation key." }
        guard m.contains(.command) || m.contains(.control) else {
            return "Hold Command or Control with the key: on its own it would type into a slide or jump to a section."
        }
        if let r = reserved.first(where: { $0.combo == combo }) { return "\(combo.keys) is \(r.what), which every Mac app keeps." }
        if let other = shortcuts.first(where: { $0.command != c && Combo(key: $0.key, modifiers: $0.modifiers) == combo }) {
            return "\(combo.keys) is already \(other.menu). Give that one another key first."
        }
        return nil
    }

    /// Gives a command a key on this Mac. Throws with the reason when it can't take it.
    @MainActor static func setKey(_ combo: Combo, for c: Command) throws {
        if let p = problem(combo, for: c) { throw AssistantTools.ToolError(message: p) }
        CustomKeys.shared.set(c, combo == Combo(key: defaultShortcut(c).key, modifiers: defaultShortcut(c).modifiers) ? nil : combo)
    }

    /// The key Help shows for a key named by its default ("Control S" when Show mode still has it, else its new key).
    @MainActor static func current(forDefault keys: String) -> String {
        defaults.first { $0.keys == keys }.map { shortcut($0.command).keys } ?? keys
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
        words.append(keyNames[key] ?? String(key).uppercased())
        return words.joined(separator: " ")
    }

    /// Help's rows for the menu keys, in the table's order.
    @MainActor static var helpRows: [(String, String)] { shortcuts.map { ($0.keys, $0.does) } }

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
        case .stage: openStage()
        case .mediaBrowser: ui.toggleBrowser(.media)
        case .audioBrowser: ui.toggleBrowser(.audio)
        case .service: ui.serviceOff.toggle()
        case .playlists: ui.playlistBinOpen.toggle()
        case .monitors: ui.monitorsOff.toggle()
        case .askClaude: AskClaude.shared.toggle()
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
        let playlist = Store.shared.playlist(c.playlistID)?.id
        ui.selectPresentation(c.presentationID, playlist: playlist, item: playlist == nil ? nil : c.itemIndex,
                              slide: Live.shared.playSlide(c)?.slide.id)
    }

    /// The Library tab, on the open presentation: its section opened and a search that hides it cleared.
    @MainActor private static func revealInLibrary() {
        let ui = UIState.shared
        guard let pid = ui.presentationID, let p = Store.shared.presentation(pid), ui.shows(.libraryTab) else { NSSound.beep(); return }
        ui.sidebar = .library
        ui.collapsed.remove(p.kind.rawValue)
        if !ui.search.isEmpty, !p.name.localizedCaseInsensitiveContains(ui.search.trimmingCharacters(in: .whitespaces)) { ui.search = "" }
    }

    /// A tool: in Show mode its operator panel tab, in Edit mode its own tab (Timers, Messages, Props, Macros). Sync
    /// has no Edit tab: from Edit it opens Settings on Sync.
    @MainActor static func openTool(_ tab: UIState.ShowTab) {
        let ui = UIState.shared
        if ui.showMode {
            guard ui.shows(tab.gate), tab.available else { NSSound.beep(); return }
            ui.showTab = tab
        } else {
            if ui.mode != .program { ui.mode = .program }
            ui.showTab = tab
            switch tab {
            case .timers: ui.editTimer(nil)
            case .messages: ui.messageFilter = .all; ui.editMessage(nil)
            case .props: ui.editProp(nil)
            case .macros: ui.editMacro(nil)
            case .cameras: CamerasTabState.open(nil)
            case .sync: ui.openSetup(.sync)
            }
        }
    }

    /// Stage (Shift Command S): the stage message lives in Messages now. Show mode: the Messages tab, with its Stage
    /// card. Edit mode: the Messages tab on the stage screens' messages.
    @MainActor static func openStage() {
        let ui = UIState.shared
        if ui.showMode {
            guard ui.shows(.stage), ui.shows(.messages) else { NSSound.beep(); return }
            ui.showTab = .messages
        } else {
            if ui.mode != .program { ui.mode = .program }
            ui.messageFilter = .stage
            ui.editMessage(ui.messageToEdit.flatMap { id in Store.shared.show.messages.first { $0.id == id && $0.shows.toStage }?.id }
                           ?? Store.shared.show.messages.first { $0.shows.toStage }?.id)
        }
    }
}

extension View {
    /// The key the key map gives this command.
    func keyboardShortcut(_ c: KeyMap.Command) -> some View { keyboardShortcut(KeyMap.shortcut(c).keyboardShortcut) }
}

/// The keys this Mac gave commands in Settings, Shortcuts, kept in this Mac's preferences (not the show file, so
/// another Mac opening the library keeps its own).
@MainActor
@Observable
final class CustomKeys {
    static let shared = CustomKeys()
    nonisolated static let defaultsKey = "customShortcuts"
    /// Command raw value to its key.
    private(set) var overrides: [String: KeyMap.Combo]
    /// Section id ("verse2") to its key, a single lowercase character.
    private(set) var sectionOverrides: [String: String]
    nonisolated static let sectionsKey = "customSectionKeys"

    init(defaults: UserDefaults = .standard) {
        let saved = (defaults.data(forKey: Self.defaultsKey)).flatMap { try? JSONDecoder().decode([String: KeyMap.Combo].self, from: $0) } ?? [:]
        // A key the command or section list no longer has is dropped.
        overrides = saved.filter { KeyMap.Command(rawValue: $0.key) != nil }
        sectionOverrides = (defaults.dictionary(forKey: Self.sectionsKey) as? [String: String] ?? [:])
            .filter { e in e.value.count == 1 && SectionHotkeys.defaults.contains { $0.section.id == e.key } }
    }

    /// Sets a command's key, or puts it back to its default with nil.
    func set(_ c: KeyMap.Command, _ combo: KeyMap.Combo?) {
        overrides[c.rawValue] = combo
        save()
    }

    /// Sets a section's key, or puts it back to its default with nil.
    func setSection(_ s: SectionHotkeys.Section, _ key: Character?) {
        sectionOverrides[s.id] = key.map(String.init)
        if sectionOverrides.isEmpty { UserDefaults.standard.removeObject(forKey: Self.sectionsKey) }
        else { UserDefaults.standard.set(sectionOverrides, forKey: Self.sectionsKey) }
    }

    /// Every command and section back on its default key, ProPresenter's where it has one.
    func resetAll() {
        overrides = [:]
        save()
        sectionOverrides = [:]
        UserDefaults.standard.removeObject(forKey: Self.sectionsKey)
    }

    /// How many keys differ from the defaults, menu commands and sections together.
    var changedCount: Int { overrides.count + sectionOverrides.count }

    private func save() {
        if overrides.isEmpty { UserDefaults.standard.removeObject(forKey: Self.defaultsKey) }
        else if let d = try? JSONEncoder().encode(overrides) { UserDefaults.standard.set(d, forKey: Self.defaultsKey) }
        DispatchQueue.main.async { MainActor.assumeIsolated { Self.refreshMenus() } }
    }

    /// The menu bar takes a changed key at once, not only the next time each menu is opened: the new key works
    /// straight away from the keyboard.
    static func refreshMenus() {
        func update(_ menu: NSMenu) {
            menu.delegate?.menuNeedsUpdate?(menu)
            menu.update()
            for item in menu.items { if let sub = item.submenu { update(sub) } }
        }
        if let main = NSApp.mainMenu { update(main) }
    }
}
