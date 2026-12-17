import Foundation

/// The operator window's own switches by name, for remotes (TCP, UDP, OSC, HTTP, RossTalk) and the connector's
/// live tool: the same switches as the View and Screens menus and the top bar's buttons, so everything an operator
/// can show, hide or open from a menu can be driven without the mouse.
///
///     view monitors|service|playlists|media|audio|bibles|youtube|panel|mixer [on|off|toggle]
///                                              (no state toggles, as the menu does; panel is Show's lower panel on
///                                              its last tab, the others open it on theirs)
///     view panel tabs <names in order> | view panel reset tabs   (the order of the lower panel's tabs)
///     view design <section> [open|fold|toggle] (a Design sidebar section: looks, themes, stage layouts, ...)
///     customize show [done]                    (View > Customize Show Mode, and Done)
///     screens identify | screens reopen        (Screens > Identify Displays, Reopen Output Windows)
///     key <command>                            (any command in Settings, Shortcuts, by its name: key monitors)
@MainActor
enum ViewCommands {
    /// The parts `view` shows and hides.
    enum Part: String, CaseIterable {
        case monitors, service, playlists, media, audio, bibles, youtube, panel, mixer

        /// The part a word names, with the menu's own words too ("program and next", "media browser").
        static func named(_ w: String) -> Part? {
            switch w {
            case "monitors", "monitor", "program and next", "program", "next monitors": .monitors
            case "service", "service strip", "service rail": .service
            case "playlists", "playlist", "playlists bin", "playlist bin": .playlists
            case "media", "media browser": .media
            case "audio", "audio browser": .audio
            case "bibles", "bible", "bible tab", "scripture": .bibles
            case "youtube", "you tube", "youtube tab", "metube": .youtube
            case "panel", "lower panel", "bottom panel", "browser", "browsers": .panel
            case "mixer", "mix", "the mixer": .mixer
            default: nil
            }
        }
    }

    /// The mixer's switch, kept where the right column's mixer button keeps it.
    static let mixerKey = "mixerOpen"

    static func isOn(_ p: Part) -> Bool {
        let ui = UIState.shared
        switch p {
        case .monitors: return !ui.monitorsOff
        case .service: return !ui.serviceOff
        case .playlists: return ui.playlistBinOpen
        case .media: return !ui.browserOff && ui.bottom == .media
        case .audio: return !ui.browserOff && ui.bottom == .audio
        case .bibles: return !ui.browserOff && ui.bottom == .bibles
        case .youtube: return !ui.browserOff && ui.bottom == .youtube
        case .panel: return !ui.browserOff
        case .mixer: return UserDefaults.standard.bool(forKey: mixerKey)
        }
    }

    /// Shows (true), hides (false) or flips (nil) one part. The operator's choice is kept between launches, as when
    /// it is clicked; Show mode's gates still decide whether a gated part (the monitors, the browsers) is drawn.
    static func set(_ p: Part, _ on: Bool?) {
        let ui = UIState.shared
        let want = on ?? !isOn(p)
        switch p {
        case .monitors: ui.monitorsOff = !want
        case .service: ui.serviceOff = !want
        case .playlists: ui.playlistBinOpen = want
        case .panel: ui.browserOff = !want
        case .media, .audio, .bibles, .youtube:
            let b: UIState.Bottom = p == .media ? .media : p == .audio ? .audio : p == .bibles ? .bibles : .youtube
            if want { ui.bottom = b; ui.browserOff = false } else if ui.bottom == b { ui.browserOff = true }
        case .mixer: UserDefaults.standard.set(want, forKey: mixerKey)
        }
    }

    /// The state of every part, for the connector's get_now.
    static func state() -> [String: Any] {
        var d: [String: Any] = [:]
        for p in Part.allCases { d[p.rawValue] = isOn(p) }
        d["customizing_show"] = UIState.shared.customizingShow
        d["panel_tab"] = UIState.shared.bottom.rawValue.lowercased()
        d["panel_tabs"] = UIState.shared.lowerTabOrder.map { $0.rawValue.lowercased() }
        d["edit_tab"] = UIState.shared.editTab.rawValue.lowercased()
        d["edit_tabs"] = UIState.shared.editTabOrder.map { $0.rawValue.lowercased() }
        d["show_tab"] = UIState.shared.showTab.rawValue.lowercased()
        d["show_tabs"] = UIState.shared.showTabOrder.map { $0.rawValue.lowercased() }
        d["design_folded"] = DesignSection.allCases.filter { !DesignSection.isOpen($0) }.map(\.rawValue)
        return d
    }

    /// on, off, toggle (or nothing), with the words a button might send. nil when the word isn't one of them.
    static func state(_ w: String) -> Bool?? {
        switch w {
        case "", "toggle": return .some(nil)
        case "on", "show", "open", "expand", "1", "true", "yes": return .some(true)
        case "off", "hide", "close", "fold", "collapse", "0", "false", "no": return .some(false)
        default: return nil
        }
    }

    /// What a line asks for.
    enum Op: Equatable {
        case view(Part, Bool?)          // nil toggles
        case designSection(DesignSection, Bool?)   // true opens, nil toggles
        case customize(Bool)            // true starts, false is Done
        case identify, reopen
        case key(KeyMap.Command)
        case panelTabs([UIState.Bottom])   // the lower panel's tab order
    }

    /// The op a line names. nil: the line isn't one of these (the parser goes on); .some(nil): it is, but the rest
    /// isn't understood (unknown command).
    static func resolve(head: String, rest lower: String) -> Op?? {
        let words = lower.split(whereSeparator: \.isWhitespace).map(String.init)
        switch head {
        case "view":
            if lower.hasPrefix("customize") || lower.hasPrefix("customise") {
                return resolve(head: "customize", rest: String(lower.dropFirst("customize".count)).trimmingCharacters(in: .whitespaces))
            }
            // view panel tabs <names in order> | view panel reset tabs: the order of Show's lower panel tabs.
            for p in ["panel ", "lower panel "] where lower.hasPrefix(p) {
                let more = String(lower.dropFirst(p.count)).trimmingCharacters(in: .whitespaces)
                if ["reset tabs", "reset tab order", "tabs reset"].contains(more) { return .some(.panelTabs(UIState.Bottom.showSet)) }
                if more.hasPrefix("tabs ") {
                    let picked = String(more.dropFirst(5)).split(whereSeparator: { $0 == "," || $0 == ";" })
                        .compactMap { UIState.Bottom.named(String($0)) }
                    return .some(picked.isEmpty ? nil : .panelTabs(UIState.Bottom.ordered(picked)))
                }
            }
            // The part is every word but a last on/off/toggle, so two-word names ("media browser") work.
            var name = lower, s: Bool? = nil
            if let last = words.last, words.count > 1, let st = state(last) { s = st; name = words.dropLast().joined(separator: " ") }
            // view design <section> [open|fold|toggle]: a Design sidebar section, as its header's chevron does.
            if name.hasPrefix("design ") {
                let section = String(name.dropFirst("design ".count)).trimmingCharacters(in: .whitespaces)
                return .some(DesignSection.named(section).map { .designSection($0, s) })
            }
            return .some(Part.named(name).map { .view($0, s) })
        case "customize", "customise":
            // customize show [mode] [done]
            var w = words
            if w.first == "show" { w.removeFirst() }
            if w.first == "mode" { w.removeFirst() }
            switch w.joined(separator: " ") {
            case "", "on", "start": return .some(.customize(true))
            case "done", "off", "stop", "finish": return .some(.customize(false))
            default: return .some(nil)
            }
        case "screens", "displays":
            switch lower {
            case "identify", "identify displays": return .some(.identify)
            case "reopen", "reopen output windows", "reopen windows": return .some(.reopen)
            default: return nil
            }
        case "identify":
            return ["", "displays", "screens"].contains(lower) ? .some(.identify) : nil
        case "reopen":
            return ["", "output windows", "outputs", "screens", "windows"].contains(lower) ? .some(.reopen) : nil
        case "key", "menu":
            // key <command>: any command Settings, Shortcuts lists, by its name or its menu title.
            return .some(command(lower).map { .key($0) })
        default:
            return nil
        }
    }

    static func run(_ op: Op) {
        let ui = UIState.shared
        switch op {
        case .view(let p, let on): set(p, on)
        case .designSection(let section, let open): DesignSection.set(section, open: open)
        case .customize(true): ui.customizeShowMode()
        case .customize(false): if ui.customizingShow { ui.finishCustomizing() }
        case .identify: OutputWindows.shared.identify()
        case .reopen: OutputWindows.shared.sync(force: true)
        case .key(let c): KeyMap.perform(c)
        case .panelTabs(let order): ui.lowerTabOrder = order
        }
    }

    /// The actions for a line, or nil when it isn't one of these. Runs on the main queue after the reply, as the
    /// other window commands do, and answers with a step that does nothing so the reply isn't "unknown command".
    static func parse(head: String, rest lower: String) -> [Action]? {
        guard let resolved = resolve(head: head, rest: lower) else { return nil }
        guard let op = resolved else { return [] }
        DispatchQueue.main.async { MainActor.assumeIsolated { run(op) } }
        return [.wait(0)]
    }

    /// A key map command by its name (showLivePresentation, "show live presentation") or its menu title.
    static func command(_ s: String) -> KeyMap.Command? {
        let squashed = s.replacingOccurrences(of: " ", with: "").replacingOccurrences(of: "-", with: "").lowercased()
        guard !squashed.isEmpty else { return nil }
        if let c = KeyMap.Command.allCases.first(where: { $0.rawValue.lowercased() == squashed }) { return c }
        return KeyMap.defaults.first { $0.menu.replacingOccurrences(of: " ", with: "").lowercased() == squashed }?.command
    }
}
