import SwiftUI

/// The operator window, laid out like an editor:
///
///   toolbar:   mark · look · outputs ........ ◀ NEXT ▶ ........ clock · settings
///   left:      Ask / Playlists / Library
///   center:    Next and Program monitors, then the slide browser
///   bottom:    the service order, and the media bin
///   right:     the inspector: outputs, layers, timers, messages, props, macros, stage
struct MainView: View {
    /// The operator window's smallest width: the top bar keeps both ends whole down to here, in every mode.
    static let minWidth: CGFloat = 1180
    @Bindable var ui = UIState.shared
    var store = Store.shared
    @Environment(\.openWindow) private var openWindow
    @Environment(\.openSettings) private var openSettings

    /// The window's width, which decides whether the Stream panel sits beside the right column or over it.
    @State private var windowWidth: CGFloat = 0

    var body: some View {
        VStack(spacing: 0) {
            Toolbar()
            Hairline()
            // One row under the top bar in every mode (Edit's workspaces, Show's service and Customize), so the
            // columns start at the same height whichever mode is on and the top bar itself never changes.
            if !ui.customizingShow {
                if ui.mode == .program { EditWorkspaceBar() } else { ShowModeBar() }
                Hairline()
            }
            // A scheduled go-live counting down (or one that couldn't happen), in every mode.
            GoLiveWarning()
            // Outputs off (Command 1 or the Outputs switch) blanks every screen: say so across the window.
            OutputsOffBanner()
            // Once per Mac: the clear keys moved to ProPresenter 7's layout, so F5 and F6 do new things.
            ClearKeysNotice()
            // What runs by itself, in reach in every mode.
            if !ui.customizingShow { ClockStrip() }
            CustomizeShowBanner()
            let beside = ui.streamPanelShown && Columns.streamBeside(windowWidth: windowWidth)
            HStack(spacing: 0) {
                Group {
                    if ui.mode == .program && ui.editTab == .design && !ui.customizingShow {
                        // Looks, themes, stage layouts, lower thirds and canvases, with their own source list and
                        // inspectors at the widths the service and inspector columns have in Show and Edit.
                        DesignTab().environment(\.columnWidths, ColumnWidths(left: Columns.clampLeft(ui.leftColumnWidth),
                                                                             right: Columns.clampRight(ui.rightColumnWidth)))
                    } else {
                        columns
                    }
                }
                // With room, the Stream panel is a column of its own beside the right one, so the inspector or the
                // operator panel stays in use while the stream runs.
                if beside {
                    Hairline(vertical: true)
                    StreamPanel().transition(.move(edge: .trailing))
                }
            }
            // The panel beside the columns must not hold the window wide: narrowing the window below the room it
            // needs moves the panel over the right column instead of stopping the window.
            .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
            .clipped()
            // On a narrow window the Stream panel opens over the right column instead, so the slides stay in view.
            .overlay(alignment: .trailing) {
                if ui.streamPanelShown && !beside {
                    StreamPanel().transition(.move(edge: .trailing))
                }
            }
            .animation(.easeOut(duration: 0.18), value: ui.streamPanel)
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { windowWidth = $0 }
        .background(Signal.bg)
        .foregroundStyle(Signal.ink)
        .font(Signal.body)
        .tint(Signal.accent)
        .onChange(of: store.show.screens) { OutputWindows.shared.sync() }
        .onAppear { SidebarWidth.openNarrow(); DesignWindow.shared.opener = openWindow }
        // Settings and Help, asked for by a command, a menu or a link anywhere in the app.
        .onChange(of: ui.settingsRequest) { openSettings() }
        .onChange(of: ui.helpRequest) { openWindow(id: "help") }
        // Back from Design, the service and inspector columns open at the widths left before.
        .onChange(of: ui.editTab) { old, new in if old == .design && new != .design { SidebarWidth.openNarrow() } }
        // Show and Edit put different things in the right column; its width stays where it was left.
        .onChange(of: ui.mode) { SidebarWidth.openNarrow() }
        // The Stream panel beside the right column takes its room from the centre.
        .onChange(of: ui.streamPanel) { SidebarWidth.openNarrow() }
        .sheet(isPresented: $ui.showLyricPaste) { NewSongSheet(startOnWords: ui.newSongOnWords) }
        .sheet(isPresented: $ui.showImport) { ImportSheet() }
        .sheet(isPresented: $ui.showTiming) { if let id = ui.presentationID { TimingEditor(presentationID: id) } }
        .sheet(isPresented: $ui.showBible) { BibleSheet() }
        .sheet(item: $ui.newSlideAfter) { NewSlideSheet(request: $0) }
    }

    /// Design takes the split view's place; while it goes, its columns' passing widths are not the ones to keep.
    private var inDesign: Bool { ui.mode == .program && ui.editTab == .design && !ui.customizingShow }

    /// Left, centre and right, the same three columns in Show and Edit. The right column is one view whatever it
    /// shows, so the split view keeps its width when the mode or the workspace changes.
    private var columns: some View {
        // Both side columns drag out as far as the center's minimum allows,
        // half the window and more.
        HSplitView {
            Sidebar().frame(minWidth: Columns.leftMin, idealWidth: Columns.leftOpening, maxWidth: .infinity)
                .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { if !inDesign { ui.leftColumnWidth = $0 } }
                .layoutPriority(0)
            GeometryReader { geo in
                let total = Double(geo.size.height)
                let dock = !ui.browserVisible ? 0 : min(ui.dockHeight, max(UIState.dockMin, total - ui.monitorHeight - 140))
                let monitors = !ui.monitorsVisible ? 0 : min(ui.monitorHeight, max(UIState.monitorMin, total - dock - 140))
                VStack(spacing: 0) {
                    if ui.monitorsVisible {
                        Monitors().frame(height: CGFloat(monitors)).showGate(.monitors)
                        // The monitors' bottom edge drags too: down for bigger monitors, up for more slides.
                        ResizeHandle(value: $ui.monitorHeight, range: UIState.monitorMin...max(UIState.monitorMin, total - dock - 140),
                                     reset: UIState.monitorDefault, growsDown: true)
                    }
                    GateChips(gates: [.fireSlides, .editSlides])
                    SlideArea().frame(maxWidth: .infinity, maxHeight: .infinity)
                    // The service order is its own strip under the slides, apart from the media and audio browser.
                    if ui.serviceVisible { Hairline(); ServiceStrip() }
                    if ui.browserVisible {   // Show mode hides the media and audio browser unless the church opens it
                        ResizeHandle(value: $ui.dockHeight, range: UIState.dockMin...max(UIState.dockMin, total - monitors - 140),
                                     reset: UIState.dockDefault, growsDown: false)
                        BottomDock().frame(height: CGFloat(dock)).showGate(.bottomDock)
                    }
                }
            }
            .frame(minWidth: Columns.centreMin, maxWidth: .infinity)
            .layoutPriority(1)
            RightColumn().frame(minWidth: Columns.rightMin, idealWidth: Columns.rightOpening, maxWidth: .infinity)
                .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { if !inDesign { ui.rightColumnWidth = $0 } }
                .layoutPriority(0)
        }
    }
}

// MARK: - Toolbar

struct Toolbar: View {
    var store = Store.shared
    var live = Live.shared
    var ui = UIState.shared
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        // The widest layout that fits: every clear labelled, then icons with their keys, then the ends made
        // compact (the look's name without its caption, the Outputs switch without its word, no clock), and
        // last the clears in a menu, where the middle gives way and is cut on the right so the broadcast
        // button and Settings always show.
        ViewThatFits(in: .horizontal) {
            bar(.labels, compact: false)
            bar(.icons, compact: false)
            bar(.icons, compact: true)
            bar(.menu, compact: true)
        }
        .frame(height: 48)
        .background { ZStack { Signal.chrome; TitleBarArea() } }    // drag to move, double click to zoom
    }

    private func bar(_ clears: ClearBar.Fit, compact: Bool) -> some View {
        HStack(spacing: 0) {
            HStack(spacing: 12) {
                HStack(spacing: 7) {
                    CueScreensLogo().frame(width: 18, height: 19)
                    Text("Screens").font(Signal.sans(13, .semibold))   // the logo says Churchfront
                }
                .padding(.leading, 14)
                if TestCopy.isMarked { TestCopyBadge() }
                Hairline(vertical: true).frame(height: 16)
                ModeSwitch()                    // always here, so it never moves
                lookMenu(caption: !compact).showGate(.lookMenu, compact: true, keepsPlace: true)
            }
            .fixedSize()
            Spacer(minLength: 16)
            transport(clears)
                .frame(minWidth: 0, alignment: .leading)
                .clipped()
                .layoutPriority(-1)
            Spacer(minLength: 16)
            HStack(spacing: 12) {
                paneButtons
                Hairline(vertical: true).frame(height: 16)
                // Whether Companion or a Stream Deck is there, and what it last sent.
                RemoteIndicator(compact: compact)
                monitorsButton.showGate(.monitors, compact: true, keepsPlace: true)
                screensButton.showGate(.screensButton, compact: true, keepsPlace: true)
                outputs(label: !compact).showGate(.outputsSwitch, compact: true, keepsPlace: true)
                SettingsLink { Image(systemName: "slider.horizontal.3").foregroundStyle(Signal.inkMuted) }
                    .buttonStyle(.plain).help("Settings (Command Comma)")
                if !compact {
                    Text(StageItemView.clock("h:mm:ss").string(from: live.now)).font(Signal.mono(13, .semibold))
                        .foregroundStyle(Signal.inkMuted).frame(width: 74, alignment: .trailing)
                }
                // The stream, last at the right end in every mode, directly above the Stream panel it opens or
                // closes: GO LIVE, green with the stream's state while live.
                // Show mode's Record gate: locked, it still opens the panel to watch (the panel's buttons are off);
                // hidden, it keeps its place so the top bar doesn't move between modes. The gate keeps 9 points at its
                // right for the lock in every state, so the button still ends 14 in from the window's edge.
                GoLiveControl()
                    .showGate(.record, disables: false, compact: true, keepsPlace: true)
                    .padding(.trailing, 5)
            }
            .fixedSize()
        }
    }

    private func lookMenu(caption: Bool) -> some View {
        Menu {
            ForEach(store.show.looks) { l in
                Button(l.name) { live.perform(.setLook(l.id)) }
            }
            Divider()
            Button("Edit looks in Design…") { DesignWindow.open(.look(nil)) }
        } label: {
            HStack(spacing: 5) {
                if caption { Caps("Look") }
                Text(store.currentLook.name).font(Signal.sans(13, .semibold))
                Image(systemName: "chevron.down").font(.system(size: 8, weight: .bold)).foregroundStyle(Signal.inkMuted)
            }
        }
        .menuStyle(.button).buttonStyle(.plain).fixedSize()
        .help("Choose the look: what every screen shows right now")
    }

    /// Show or hide the service rail and the media and audio browser from the top bar.
    private var paneButtons: some View {
        HStack(spacing: 2) {
            Self.paneButton("list.bullet.rectangle", on: ui.serviceVisible, help: (ui.serviceOff ? "Show" : "Hide") + " the service (\(KeyMap.shortcut(.service).keys))") { ui.serviceOff.toggle() }
            // Hidden in Show mode, the browser buttons keep their place, so nothing in the top bar moves between modes.
            // Edit's own drawers (macros, schedule) sit in its workspace row.
            Group {
                Self.paneButton("photo.on.rectangle", on: ui.browserVisible && ui.bottom == .media, help: "Media browser (\(KeyMap.shortcut(.mediaBrowser).keys))") { ui.toggleBrowser(.media) }
                Self.paneButton("music.note.list", on: ui.browserVisible && ui.bottom == .audio, help: "Audio browser (\(KeyMap.shortcut(.audioBrowser).keys))") { ui.toggleBrowser(.audio) }
            }
            .opacity(ui.shows(.bottomDock) ? 1 : 0)
            .allowsHitTesting(ui.shows(.bottomDock))
            .accessibilityHidden(!ui.shows(.bottomDock))
        }
    }

    static func paneButton(_ icon: String, on: Bool, help: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon).font(.system(size: 12))
                .foregroundStyle(on ? Signal.accent : Signal.inkSubtle)
                .frame(width: 28, height: 24)
                .background(RoundedRectangle(cornerRadius: Signal.rSM).fill(on ? Signal.accentSoft : .clear))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain).help(help).accessibilityLabel(help)
    }

    /// Shows or hides the Program and Next monitors above the slides.
    private var monitorsButton: some View {
        Button { ui.monitorsOff.toggle() } label: {
            Image(systemName: ui.monitorsOff ? "rectangle.split.2x1.slash" : "rectangle.split.2x1")
                .font(.system(size: 12))
                .foregroundStyle(ui.monitorsOff ? Signal.inkSubtle : Signal.inkMuted)
                .frame(width: 24, height: 24).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(ui.monitorsOff ? "Show the Program and Next monitors (Command Option P)" : "Hide the Program and Next monitors (Command Option P)")
        .accessibilityLabel(ui.monitorsOff ? "Show monitors" : "Hide monitors")
    }

    private var screensButton: some View {
        Button { ui.openSettings(.video, tab: "Screens") } label: {
            HStack(spacing: 6) {
                Image(systemName: "display.2").font(.system(size: 12))
                LabelText("Screens", size: 11)
                if !hasPresentationScreen || DisplayCheck.needsLook { Circle().fill(Signal.warning).frame(width: 6, height: 6) }
            }
            .foregroundStyle(Signal.inkMuted)
        }
        .buttonStyle(.plain)
        .help(!hasPresentationScreen ? "Choose your presentation screen"
              : !DisplayCheck.missing.isEmpty ? "Not connected: \(DisplayCheck.missing.map(\.name).joined(separator: ", ")). Click for Settings, Screens."
              : !DisplayCheck.swappable.isEmpty ? "Two identical displays: check they haven't swapped. Click for Settings, Screens."
              : "Screens, in Settings")
    }

    private var hasPresentationScreen: Bool {
        store.show.screens.contains { $0.role == .audience && $0.enabled && $0.output != .none }
    }

    private func transport(_ clears: ClearBar.Fit) -> some View {
        HStack(spacing: 4) {
            transportButton("backward.end.fill", "Previous slide") { live.perform(.previous) }
            PrimaryButton(title: "Next", icon: "play.fill", height: Signal.controlSM) { live.perform(.next) }
                // Says that announcement loops are stepped over, which surprised a tester.
                .help("Next slide (Space)")
                .accessibilityLabel("Next slide")
            transportButton("forward.end.fill", "Next playlist item") { live.perform(.nextItem) }
            Hairline(vertical: true).frame(height: 16).padding(.horizontal, 8)
            ClearBar(fit: clears)
        }
        .fixedSize()
    }

    private func transportButton(_ icon: String, _ help: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon).font(.system(size: 10)).foregroundStyle(Signal.inkMuted)
                .frame(width: 28, height: 28).contentShape(Rectangle())
        }
        .buttonStyle(.plain).help(help)
    }

    private func outputs(label: Bool) -> some View {
        SignalSwitch(label: label ? "Outputs" : "", isOn: Binding(get: { live.showScreens }, set: { v in
            live.showScreens = v
            OutputWindows.shared.sync()
        }))
        .help("Outputs: show or hide every output (Command 1)")
        .accessibilityLabel("Outputs")
    }
}

/// A red strip across the operator window while every output is hidden, so blank screens are never a mystery.
/// Its button turns them back on, unless Show mode locks the Outputs switch.
struct OutputsOffBanner: View {
    var live = Live.shared
    var ui = UIState.shared

    var body: some View {
        if !live.showScreens {
            HStack(spacing: 10) {
                Image(systemName: "eye.slash.fill").font(.system(size: 13, weight: .bold))
                Text("Outputs off").font(Signal.sans(13, .bold))
                Text("No screen shows anything. Command 1 turns them back on.").font(Signal.sans(12))
                    .lineLimit(1)
                Spacer(minLength: 8)
                if ui.gate(.outputsSwitch) == .open {
                    PillButton(title: "Turn outputs on", prominent: true) {
                        live.showScreens = true
                        OutputWindows.shared.sync()
                    }
                }
            }
            .foregroundStyle(Signal.onProgram)
            .padding(.horizontal, 16).frame(height: 34)
            .background(Signal.program)
            .accessibilityElement(children: .combine)
            .accessibilityLabel("Outputs off. No screen shows anything.")
        }
    }
}

/// A one-time strip saying the clear keys follow ProPresenter 7 now. Before, F5 cleared messages and F6 went to
/// the logo; an operator with the old keys in their fingers would take the room to the logo when dropping a
/// nursery call. "Every key" lists them all (the Live menu and the keycaps on the clear buttons say the same);
/// Got it hides the strip on this Mac for good.
struct ClearKeysNotice: View {
    static let seenKey = "clearKeysNoticeSeen"
    @AppStorage(ClearKeysNotice.seenKey) private var seen = false
    @State private var showKeys = false

    /// What changed, in one line.
    static let headline = "The clear keys now match ProPresenter 7."
    static let detail = "F5 clears audio, F6 clears messages (it used to go to the logo), F7 announcements, F12 the logo."

    var body: some View {
        if !seen {
            HStack(spacing: 10) {
                Image(systemName: "keyboard").font(.system(size: 13, weight: .semibold)).foregroundStyle(Signal.accent)
                Text(Self.headline).font(Signal.sans(12, .semibold))
                Text(Self.detail).font(Signal.sans(12)).foregroundStyle(Signal.inkMuted).lineLimit(1).truncationMode(.tail)
                Spacer(minLength: 8)
                PillButton(title: "Every key", quiet: true) { showKeys.toggle() }
                    .popover(isPresented: $showKeys, arrowEdge: .bottom) { ClearKeysList().padding(14) }
                PillButton(title: "Got it", prominent: true) { seen = true }
                    .help("Hide this on this Mac. The keys are on the clear buttons and in the Live menu.")
            }
            .padding(.horizontal, 16).frame(height: 34)
            .background(Signal.accentSoft)
            .overlay(alignment: .bottom) { Hairline() }
            .accessibilityElement(children: .contain)
            .accessibilityLabel(Self.headline + " " + Self.detail)
        }
    }
}

/// Every clear key and what it does, from the one key map the app uses (KeyControl.clearKeyMap).
struct ClearKeysList: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Clear keys, as in ProPresenter 7").font(Signal.sans(13, .semibold))
            ForEach(KeyControl.clearKeyMap, id: \.code) { k in
                HStack(spacing: 8) {
                    Text(k.key).font(Signal.sans(12, .semibold)).frame(width: 34, alignment: .leading)
                    Text(k.title + (k.action == .clearAll ? " (the video input stays up)" : "")).font(Signal.sans(12))
                }
            }
            Text("They work from any window, even while typing.").font(Signal.sans(11)).foregroundStyle(Signal.inkSubtle)
        }
        .fixedSize()
    }
}

/// Edit mode's workspaces, in a row under the toolbar: Slides, Design, Macros, and Timers and messages.
/// On Design, its right end moves the area to a window of its own (Option Shift Command 1).
struct EditWorkspaceBar: View {
    @Bindable var ui = UIState.shared
    var design = DesignWindow.shared
    var store = Store.shared

    /// Claude's changes through the connector today, counted at a glance; each is in the Changes list to take back.
    static func aiChangesToday(_ changes: [ChangeEntry], now: Date = Date()) -> Int {
        changes.filter { $0.who == .ai && Calendar.current.isDate($0.at, inSameDayAs: now) }.count
    }

    var body: some View {
        HStack(spacing: 4) {
            ForEach(UIState.EditTab.allCases) { t in
                let on = ui.editTab == t
                Button { ui.editTab = t } label: {
                    Text(t.rawValue).font(Signal.sans(13, on ? .semibold : .regular))
                        .foregroundStyle(on ? Signal.ink : Signal.inkMuted)
                        .padding(.horizontal, 10).frame(height: 26)
                        .background(RoundedRectangle(cornerRadius: Signal.rSM).fill(on ? Signal.surfaceRaised : .clear))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(t.rawValue)
                .accessibilityAddTraits(on ? .isSelected : [])
                .help(Self.help(t))
            }
            Spacer(minLength: 12)
            let ai = Self.aiChangesToday(store.changes)
            if ai > 0 {
                // Opens the slide inspector, whose Changes list has each one with Undo.
                Button { ui.editTab = .slides } label: {
                    Label("\(ai) AI change\(ai == 1 ? "" : "s") today", systemImage: "sparkles")
                        .font(Signal.sans(11, .semibold)).foregroundStyle(Signal.inkMuted)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Claude's changes through the connector. Each one is in the Changes list, where it can be taken back.")
                .accessibilityLabel("\(ai) AI change\(ai == 1 ? "" : "s") today")
                Hairline(vertical: true).frame(height: 16)
            }
            // Edit's drawers under the slides: macros to drag onto slides, and the schedule.
            if ui.editTab != .design {
                HStack(spacing: 2) {
                    Toolbar.paneButton("square.grid.2x2", on: ui.browserVisible && ui.bottom == .macros, help: "Macros: drag one onto a slide") { ui.toggleBrowser(.macros) }
                    Toolbar.paneButton("clock", on: ui.browserVisible && ui.bottom == .clock, help: "Schedule: everything that runs by itself") { ui.toggleBrowser(.clock) }
                }
            }
            if ui.editTab == .design {
                if design.poppedOut {
                    Text("In its own window").font(Signal.sans(12)).foregroundStyle(Signal.inkMuted)
                } else {
                    Button { DesignWindow.popOut() } label: {
                        HStack(spacing: 6) {
                            Text("Open in separate window").font(Signal.sans(12))
                            Text("⌥⇧⌘1").font(Signal.sans(10)).foregroundStyle(Signal.inkSubtle)
                        }
                        .foregroundStyle(Signal.inkMuted)
                    }
                    .buttonStyle(.plain)
                    .help("Move Design to a window of its own, for a second display (\(KeyMap.shortcut(.designWindow).keys))")
                }
            }
        }
        .padding(.horizontal, 12).frame(height: 38)
        .background(Signal.chrome)
    }

    static func help(_ t: UIState.EditTab) -> String {
        switch t {
        case .slides: "The service's slides and what each one does"
        case .design: "Looks, themes, stage layouts, lower thirds and canvases"
        case .macros: "Macros: their steps, and the buttons they make in Show mode"
        case .tools: "Timers, messages, props, stage and sync (recording is in the Stream panel, from GO LIVE)"
        }
    }
}

// MARK: - Monitors

struct Monitors: View {
    var store = Store.shared
    var live = Live.shared

    var body: some View {
        GeometryReader { geo in
            // Two 16:9 monitors side by side, as large as the space allows.
            let w = max(120, min((geo.size.width - 32 - 14) / 2, (geo.size.height - 24 - 22) * 16 / 9))
            HStack(spacing: 14) {
                pair.frame(width: w * 2 + 14)
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
        .background(Signal.surface)
    }

    private var pair: some View {
        HStack(spacing: 14) {
            // Program on the left, Next on the right: volunteers read left to right, now then next.
            monitor(title: "Program", detail: programDetail, isProgram: true) {
                if let main = store.show.screens.first(where: { $0.role == .audience && $0.enabled }) {
                    ScreenComposite(screenID: main.id)
                } else {
                    Signal.surfaceSunken
                }
            }
            monitor(title: "Next", detail: nextDetail, isProgram: false) {
                if let ps = live.slide == nil ? firstFocused : live.nextSlide, let p = presentationForNext {
                    CanvasFit(transparent: true) { SlideCanvas(slide: ps.slide, theme: store.theme(for: p)) }
                } else {
                    Signal.surfaceSunken
                }
            }
        }
    }

    private var onAir: Bool { live.slide != nil || live.media != nil || live.announcement != nil }

    private var firstFocused: PlaySlide? {
        store.presentation(live.focusPresentationID)?.ordered().first { $0.slide.enabled }
    }
    private var presentationForNext: Presentation? {
        if live.slide == nil { return store.presentation(live.focusPresentationID) }
        // Next can be the first slide of the next playlist item.
        if let next = live.step(from: live.slide, by: 1, crossItems: true) { return store.presentation(next.presentationID) }
        return live.presentation(for: live.slide)
    }
    private var nextDetail: String {
        guard let ps = live.slide == nil ? firstFocused : live.nextSlide else { return "Nothing next" }
        return "\(ps.group.name) · \(ps.index + 1)"
    }
    private var programDetail: String {
        guard let p = live.presentation(for: live.slide), let s = live.currentSlide else {
            // An announcement on its own layer is on the screens too.
            if let a = live.presentation(for: live.announcement), let c = live.announcement {
                return "\(a.name) · \(c.index + 1)/\(a.ordered().count)"
            }
            return live.media != nil ? "Media" : live.videoInput != nil ? "Video input" : "Clear"
        }
        return "\(p.name) · \(s.group.name) · \(s.index + 1)/\(p.ordered().count)"
    }

    private func monitor<V: View>(title: String, detail: String, isProgram: Bool, @ViewBuilder content: () -> V) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Tally(state: isProgram ? (onAir ? .program : .off) : .preview, label: title)
                Text(detail).font(Signal.bodySm).foregroundStyle(Signal.inkMuted).lineLimit(1)
                Spacer()
            }
            content()
                .aspectRatio(16 / 9, contentMode: .fit)
                .clipShape(RoundedRectangle(cornerRadius: 4))
                .overlay(RoundedRectangle(cornerRadius: Signal.rSM)
                    .stroke(isProgram ? (onAir ? Signal.program : Signal.line) : Signal.line, lineWidth: isProgram && onAir ? 1.5 : 1))
        }
        .frame(maxWidth: .infinity)
    }
}

// MARK: - Bottom dock

/// A drag handle along a section's edge: drag to resize, double-click
/// to put it back. `growsDown`: the section above the handle (dragging down makes
/// it bigger); otherwise the section below it.
struct ResizeHandle: View {
    @Binding var value: Double
    var range: ClosedRange<Double>
    var reset: Double
    var growsDown: Bool
    @State private var start: Double?
    @State private var hovering = false

    var body: some View {
        ZStack {
            Rectangle().fill(hovering || start != nil ? Signal.accent.opacity(0.5) : Signal.line).frame(height: hovering || start != nil ? 2 : 1)
            Capsule().fill(hovering || start != nil ? Signal.accent : Signal.line).frame(width: 36, height: 4)
        }
        .frame(height: 9)
        .frame(maxWidth: .infinity)
        .contentShape(Rectangle())
        .onHover { h in
            hovering = h
            if h { NSCursor.resizeUpDown.push() } else { NSCursor.pop() }
        }
        .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .global)
            .onChanged { v in
                if start == nil { start = value }
                let moved = Double(v.translation.height) * (growsDown ? 1 : -1)
                value = min(range.upperBound, max(range.lowerBound, (start ?? value) + moved))
            }
            .onEnded { _ in start = nil })
        .onTapGesture(count: 2) { value = reset }
        .help("Drag to resize. Double-click to reset.")
    }
}

/// The bottom dock: the media and audio browser.
struct BottomDock: View {
    @Bindable var ui = UIState.shared
    var body: some View {
        VStack(spacing: 0) {
            // Programmer's drawer has tabs (Macros, By the clock, Media, Audio), drawn like the sidebar's.
            if ui.mode == .program {
                Segments(items: UIState.Bottom.visible.map { ($0, $0.rawValue) }, selection: $ui.bottom, spacing: 18)
                    .padding(.horizontal, 16)
                    .background(Signal.surfaceHeader)
            }
            MediaBrowser()
                .frame(maxHeight: .infinity, alignment: .top)
        }
        .background(Signal.surface)
    }
}

/// The service order as one slim rail of pills under the slides: section names as quiet
/// dividers, the live item red with its slide number and progress, the next one green. Click an
/// item to open it in the center; double-click to fire its first slide. Shown or hidden from the
/// toolbar's Service button.
struct ServiceStrip: View {
    @Bindable var ui = UIState.shared
    var store = Store.shared
    var live = Live.shared

    var body: some View {
        let pl = store.playlist(ui.playlistID) ?? store.currentPlaylist
        HStack(spacing: 0) {
            Text(pl?.name ?? "No service").font(Signal.sans(11, .semibold)).foregroundStyle(Signal.inkMuted)
                .lineLimit(1).frame(maxWidth: 150, alignment: .leading).padding(.leading, 12)
                .help("The service shown here. Choose another under Service on the left.")
            Rectangle().fill(Signal.line).frame(width: 1, height: 18).padding(.horizontal, 10)
            if let pl {
                ScrollViewReader { proxy in
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            ForEach(Array(pl.items.enumerated()), id: \.element.id) { i, item in
                                pill(pl, i, item).id(item.id)
                            }
                        }
                        .padding(.trailing, 12).padding(.vertical, 6)
                    }
                    .onChange(of: live.slide?.itemIndex) { _, i in
                        if let i, pl.items.indices.contains(i) { withAnimation { proxy.scrollTo(pl.items[i].id, anchor: .center) } }
                    }
                }
            } else {
                Text("No service yet. Make one under Service on the left.").font(Signal.sans(11)).foregroundStyle(Signal.inkSubtle)
                Spacer()
            }
        }
        .frame(height: 40)
        .background(Signal.surface)
    }

    private func liveIndex(_ pl: Playlist) -> Int? { live.slide?.playlistID == pl.id ? live.slide?.itemIndex : nil }

    private func nextIndex(_ pl: Playlist) -> Int? {
        guard let l = liveIndex(pl) else { return nil }
        return pl.items.indices.first { j in
            guard j > l, case .presentation = pl.items[j].kind else { return false }
            return true
        }
    }

    @ViewBuilder private func pill(_ pl: Playlist, _ i: Int, _ item: PlaylistItem) -> some View {
        switch item.kind {
        case .header(let name):
            HStack(spacing: 6) {
                if i > 0 { Rectangle().fill(Signal.line).frame(width: 1, height: 18).padding(.trailing, 4) }
                if let c = item.color { Circle().fill(c.color).frame(width: 6, height: 6) }
                Text(name).font(Signal.sans(11, .medium)).foregroundStyle(Signal.inkSubtle).lineLimit(1)
            }
            .padding(.leading, i > 0 ? 4 : 0)
        case .presentation(let pid):
            if let p = store.presentation(pid) { presentationPill(pl, i, p) }
        case .placeholder(let name):
            Text(name).font(Signal.sans(12).italic()).foregroundStyle(Signal.inkSubtle).lineLimit(1)
                .padding(.horizontal, 10).frame(height: 26)
                .overlay(RoundedRectangle(cornerRadius: Signal.rSM).strokeBorder(Signal.lineStrong, style: StrokeStyle(lineWidth: 1, dash: [4, 3])))
                .help("A placeholder. Fill it under Service by dropping a presentation on it.")
        case .media(let m):
            HStack(spacing: 6) {
                Image(systemName: m.kind == .audio ? "waveform" : "film").font(.system(size: 10)).foregroundStyle(Signal.inkSubtle)
                Text(m.name).font(Signal.sans(12)).lineLimit(1)
            }
            .foregroundStyle(Signal.inkMuted)
            .padding(.horizontal, 10).frame(height: 26)
            .background(RoundedRectangle(cornerRadius: Signal.rSM).fill(Signal.surfaceRaised))
            .contentShape(Rectangle())
            .onTapGesture { live.perform(.playMedia(m)) }
            .help("Click to play")
        }
    }

    private func presentationPill(_ pl: Playlist, _ i: Int, _ p: Presentation) -> some View {
        let count = p.ordered().count
        let isLive = liveIndex(pl) == i
        let isNext = nextIndex(pl) == i
        let selected = ui.playlistID == pl.id && ui.itemIndex == i
        let n = isLive ? (live.slide?.index ?? 0) : 0
        return HStack(spacing: 6) {
            if isLive { Circle().fill(Signal.program).frame(width: 6, height: 6) }
            Text(p.name).font(Signal.sans(12, isLive || selected ? .semibold : .regular)).lineLimit(1)
            if isLive { Text("\(n + 1)/\(count)").font(Signal.mono(10)).foregroundStyle(Signal.inkMuted) }
            else if count > 1 { Text("\(count)").font(Signal.mono(10)).foregroundStyle(Signal.inkSubtle) }
        }
        .foregroundStyle(isLive || isNext || selected ? Signal.ink : Signal.inkMuted)
        .padding(.horizontal, 10).frame(height: 26)
        .background(RoundedRectangle(cornerRadius: Signal.rSM).fill(isLive ? Signal.program.opacity(0.18) : isNext ? Signal.preview.opacity(0.12) : Signal.surfaceRaised))
        .overlay(alignment: .bottomLeading) {
            if isLive, count > 0 {
                GeometryReader { g in
                    Rectangle().fill(Signal.program).frame(width: g.size.width * CGFloat(n + 1) / CGFloat(count), height: 2)
                        .frame(maxHeight: .infinity, alignment: .bottom)
                }
                .clipShape(RoundedRectangle(cornerRadius: Signal.rSM))
            }
        }
        .overlay(RoundedRectangle(cornerRadius: Signal.rSM)
            .stroke(isLive ? Signal.program : isNext ? Signal.preview.opacity(0.6) : selected ? Signal.accent : .clear, lineWidth: 1))
        .contentShape(Rectangle())
        .onTapGesture(count: 2) {
            open(pl, i, p)
            live.perform(.triggerPlaylistItem(playlist: pl.id, item: i, slide: 0))
        }
        .onTapGesture { open(pl, i, p) }
        .help(isLive ? "Live: slide \(n + 1) of \(count)" : isNext ? "Up next. Double-click to start it." : "Click to open. Double-click to start it.")
    }

    private func open(_ pl: Playlist, _ i: Int, _ p: Presentation) {
        ui.presentationID = p.id; ui.playlistID = pl.id; ui.itemIndex = i; ui.editing = false; ui.playlistScroll = pl.items[i].id
    }
}

/// The service order as clips on a track. Each clip is a presentation, as
/// wide as its slide count, striped with its groups' colors. The live slide
/// carries the playhead.
struct ServiceTimeline: View {
    @Bindable var ui = UIState.shared
    var store = Store.shared
    var live = Live.shared

    var body: some View {
        if let pl = store.playlist(ui.playlistID) ?? store.currentPlaylist {
            ScrollViewReader { proxy in
                ScrollView(.horizontal) {
                    HStack(alignment: .top, spacing: 4) {
                        ForEach(Array(pl.items.enumerated()), id: \.element.id) { i, item in
                            clip(pl, i, item).id(item.id)
                        }
                    }
                    .padding(.horizontal, 14).padding(.vertical, 7)
                }
                .onChange(of: live.slide?.itemIndex) { _, i in
                    if let i, pl.items.indices.contains(i) { withAnimation { proxy.scrollTo(pl.items[i].id, anchor: .center) } }
                }
            }
        } else {
            Text("No playlist yet. Ask for this Sunday's service, or make one under Service.")
                .font(Signal.sans(12)).foregroundStyle(Signal.inkMuted).frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    @ViewBuilder private func clip(_ pl: Playlist, _ i: Int, _ item: PlaylistItem) -> some View {
        switch item.kind {
        case .header(let name):
            VStack(alignment: .leading, spacing: 4) {
                Caps(name, color: item.color?.color ?? Signal.inkMuted)
                Rectangle().fill(item.color?.color ?? Signal.inkSubtle).frame(width: item.color == nil ? 1 : 2, height: 34)
            }
            .frame(minWidth: 70, alignment: .leading)
            .padding(.leading, i == 0 ? 0 : 10)
        case .presentation(let pid):
            if let p = store.presentation(pid) {
                presentationClip(pl, i, p)
            }
        case .placeholder(let name):
            VStack(alignment: .leading, spacing: 4) {
                Text(name).font(Signal.sans(11).italic()).foregroundStyle(Signal.inkMuted).lineLimit(1)
                RoundedRectangle(cornerRadius: 3)
                    .strokeBorder(Signal.lineStrong, style: StrokeStyle(lineWidth: 1, dash: [4, 3])).frame(height: 22)
            }
            .frame(width: 110)
            .help("A placeholder. Fill it under Service by dropping a presentation on it.")
        case .media(let m):
            VStack(alignment: .leading, spacing: 4) {
                Text(m.name).font(Signal.sans(11, .semibold)).lineLimit(1)
                RoundedRectangle(cornerRadius: 3).fill(Signal.surfaceRaised).frame(height: 22)
                    .overlay(Image(systemName: m.kind == .audio ? "waveform" : "film").font(.system(size: 10)).foregroundStyle(Signal.inkMuted))
            }
            .frame(width: 110)
            .onTapGesture { live.perform(.playMedia(m)) }
            .help("Click to play")
        }
    }

    private func presentationClip(_ pl: Playlist, _ i: Int, _ p: Presentation) -> some View {
        let slides = p.ordered()
        let isLiveItem = live.slide?.playlistID == pl.id && live.slide?.itemIndex == i
        let selected = ui.playlistID == pl.id && ui.itemIndex == i
        let unit: CGFloat = 13
        let width = max(96, CGFloat(slides.count) * unit)
        return VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 5) {
                if isLiveItem { Circle().fill(Signal.program).frame(width: 6, height: 6) }
                Text(p.name).font(Signal.sans(11.5, .semibold)).lineLimit(1)
                    .foregroundStyle(selected || isLiveItem ? Signal.ink : Signal.inkMuted)
                Spacer(minLength: 0)
                Text("\(slides.count)").font(Signal.mono(10, .medium)).foregroundStyle(Signal.inkSubtle)
            }
            ZStack(alignment: .leading) {
                HStack(spacing: 1) {
                    ForEach(slides) { ps in
                        Rectangle().fill(ps.group.color.color.opacity(ps.slide.enabled ? 0.9 : 0.3))
                            .contentShape(Rectangle())
                            .onTapGesture {
                                // Firing from the service also opens it in the center.
                                ui.presentationID = p.id; ui.playlistID = pl.id; ui.itemIndex = i; ui.editing = false; ui.playlistScroll = pl.items[i].id
                                live.perform(.triggerPlaylistItem(playlist: pl.id, item: i, slide: ps.index))
                            }
                            .help("\(ps.group.name) · \(ps.index + 1)")
                    }
                }
                .frame(height: 22)
                .clipShape(RoundedRectangle(cornerRadius: 3))
                if isLiveItem, let idx = live.slide?.index, slides.count > 0 {
                    let x = (width / CGFloat(slides.count)) * (CGFloat(idx) + 0.5)
                    Rectangle().fill(Signal.program).frame(width: 2, height: 32).offset(x: x - 1)
                }
            }
            .frame(width: width)
        }
        .frame(width: width)
        .padding(6)
        .background(RoundedRectangle(cornerRadius: Signal.rSM).fill(selected ? Signal.accentSoft : Signal.surfaceRaised))
        .overlay(RoundedRectangle(cornerRadius: Signal.rSM).stroke(isLiveItem ? Signal.program : .clear))
        .onTapGesture {
            ui.presentationID = p.id; ui.playlistID = pl.id; ui.itemIndex = i; ui.editing = false; ui.playlistScroll = pl.items[i].id
        }
        .help("Click to open it. Click a colored slide to put that slide live.")
    }
}

/// The clear commands, along the top. Each one lights
/// while its layer has something on it. Labels give way to icons when the
/// window is narrow; the help text names each one either way.
struct ClearBar: View {
    /// How much room the layer clears get: the toolbar picks the widest that fits its window.
    enum Fit { case labels, icons, menu }
    var fit: Fit = .labels
    var live = Live.shared
    @State private var noLogo = false

    struct Item: Identifiable {
        var id: String { title }
        var title: String, icon: String, action: Action, on: Bool
        var key: String? { KeyControl.key(for: action) }
    }

    private var items: [Item] {
        [
            // In ProPresenter 7's order, each with its F-key (KeyControl.clearKeyMap); the video input has no key.
            Item(title: "Slide", icon: "text.alignleft", action: .clear(.slide), on: live.currentSlide != nil),
            Item(title: "Media", icon: "film", action: .clear(.media), on: live.media != nil),
            Item(title: "Props", icon: "square.on.square", action: .clear(.props), on: !live.props.isEmpty),
            Item(title: "Audio", icon: "speaker.wave.2", action: .stopAudio, on: live.audio != nil),
            Item(title: "Messages", icon: "text.bubble", action: .clear(.messages), on: live.message != nil),
            Item(title: "Announcements", icon: "megaphone", action: .clear(.announcements), on: live.announcement != nil),
            Item(title: "Video input", icon: "video", action: .clear(.videoInput), on: live.videoInput != nil),
            Item(title: "To logo", icon: "seal", action: .clearToLogo, on: live.logo),
        ]
    }

    private var anythingLive: Bool {
        live.currentSlide != nil || live.media != nil || live.audio != nil || !live.props.isEmpty || live.message != nil || live.announcement != nil
    }

    var body: some View {
        HStack(spacing: 6) {
            // Clear all glows red while anything is up.
            Button { live.perform(.clearAll) } label: {
                HStack(spacing: 5) {
                    Text("Clear all").font(Signal.sans(12, .semibold))
                    KeyCap("F1")
                }
                    .lineLimit(1).fixedSize()
                    .foregroundStyle(anythingLive ? Signal.ink : Signal.inkMuted)
                    .padding(.horizontal, 12).frame(height: 28)
                    .background(RoundedRectangle(cornerRadius: Signal.rSM).fill(anythingLive ? Signal.program.opacity(0.2) : .clear))
                    .overlay(RoundedRectangle(cornerRadius: Signal.rSM).stroke(anythingLive ? Signal.program : Signal.lineStrong, lineWidth: anythingLive ? 1.5 : 1))
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Clear every layer except the video input (F1). Drag onto a slide to clear everything there.")
                .slideCommand(SlideCommand(title: "Clear all", actions: [.clearAll]))
            Group {
                switch fit {
                case .labels: row(labels: true)
                case .icons: row(labels: false)
                case .menu: layersMenu
                }
            }
            .showGate(.layerClears, compact: true)
        }
    }

    private func glows(_ item: Item) -> Bool { item.action != .clearToLogo }

    /// Every layer clear in one menu, for a window too narrow for the row; red while any layer is up.
    private var layersMenu: some View {
        Menu {
            ForEach(items) { item in
                Button {
                    live.perform(item.action)
                    if item.action == .clearToLogo, Store.shared.show.logo == nil { noLogo = true }
                } label: {
                    Label((item.title == "To logo" ? "Clear to logo" : "Clear \(item.title.lowercased())") + (item.key.map { " (\($0))" } ?? "")
                          + (item.on ? " (showing)" : ""),
                          systemImage: item.icon)
                }
            }
        } label: {
            Image(systemName: "square.3.layers.3d").font(.system(size: 11))
                .foregroundStyle(anythingLive ? Signal.program : Signal.inkSubtle)
        }
        .menuStyle(.borderlessButton).menuIndicator(.visible)
        .fixedSize()
        .help("Clear one layer")
        .accessibilityLabel("Clear one layer")
        .popover(isPresented: $noLogo, arrowEdge: .bottom) {
            Text("No logo is set, so the screens were cleared to black. Choose a logo in Settings, General.")
                .font(Signal.sans(12)).frame(width: 260).padding(12)
        }
    }

    private func row(labels: Bool) -> some View {
        HStack(spacing: 2) {
            ForEach(items) { item in
                Button {
                    live.perform(item.action)
                    // To logo with no logo set only clears: say so, and where to set one.
                    if item.action == .clearToLogo, Store.shared.show.logo == nil { noLogo = true }
                } label: {
                    Group {
                        if labels {
                            HStack(spacing: 5) {
                                Image(systemName: item.icon).font(.system(size: 10))
                                Text(item.title).font(Signal.sans(11, .semibold)).lineLimit(1).fixedSize()
                                if let key = item.key { KeyCap(key) }
                            }
                        } else {
                            // Narrower: the key sits under the icon, so it stays printed without taking width.
                            VStack(spacing: 1) {
                                Image(systemName: item.icon).font(.system(size: 10))
                                Text(item.key ?? " ").font(Signal.sans(8)).foregroundStyle(Signal.inkSubtle).fixedSize()
                            }
                        }
                    }
                    // A layer that's showing glows red; click it to clear it. To logo isn't a layer, so it keeps the accent underline.
                    .foregroundStyle(item.on ? Signal.ink : Signal.inkSubtle)
                    .padding(.horizontal, labels ? 8 : 7).frame(height: 26)
                    .background(RoundedRectangle(cornerRadius: Signal.rSM).fill(item.on ? (glows(item) ? Signal.program.opacity(0.2) : Signal.surfaceRaised) : .clear))
                    .overlay(RoundedRectangle(cornerRadius: Signal.rSM).stroke(item.on && glows(item) ? Signal.program : .clear, lineWidth: 1))
                    .overlay(alignment: .bottom) {
                        if item.on && !glows(item) { Rectangle().fill(Signal.accent).frame(height: 2).padding(.horizontal, 6) }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(item.title == "To logo" ? "Clear to logo" : "Clear \(item.title.lowercased())")
                .popover(isPresented: Binding(get: { noLogo && item.action == .clearToLogo }, set: { if !$0 { noLogo = false } }),
                         arrowEdge: .bottom) {
                    Text("No logo is set, so the screens were cleared to black. Choose a logo in Settings, General.")
                        .font(Signal.sans(12)).frame(width: 260).padding(12)
                }
                .help("Clear \(item.title == "To logo" ? "to the logo" : item.title.lowercased())" + (item.key.map { " (\($0))" } ?? "")
                      + ". Drag onto a slide to clear it there.")
                // Drag a clear onto a slide, as the Layers rows allowed in older versions.
                .slideCommand(SlideCommand(title: item.title == "To logo" ? "Clear to logo" : "Clear \(item.title.lowercased())", actions: [item.action]))
            }
        }
        .fixedSize()
    }
}

/// A key's name printed small on a button, as on a keycap: "F2".
struct KeyCap: View {
    let key: String
    init(_ key: String) { self.key = key }
    var body: some View {
        Text(key).font(Signal.sans(9)).foregroundStyle(Signal.inkSubtle)
            .padding(.horizontal, 3).frame(height: 14)
            .overlay(RoundedRectangle(cornerRadius: 3).stroke(Signal.line))
            .fixedSize()
            .accessibilityHidden(true)
    }
}

/// Show mode or Edit mode, as in CueStack, always in the toolbar; click to
/// switch (Control S and Control E, as in ProPresenter). Show mode hides what CueStack runs.
struct ShowModeButton: View {
    var ui = UIState.shared
    @State private var hovering = false
    var body: some View {
        Button { Live.shared.perform(.showMode(!ui.showMode), source: "operator") } label: {
            HStack(spacing: 6) {
                Image(systemName: ui.showMode ? "play.rectangle.fill" : "slider.horizontal.below.rectangle").font(.system(size: 11))
                LabelText(ui.showMode ? "Show mode" : "Edit mode", size: 11)
            }
            .foregroundStyle(ui.showMode ? Signal.accent : Signal.inkMuted)
            .frame(width: 128, height: 24)          // the same size in both modes
            .background(Capsule().fill(ui.showMode ? Signal.accentSoft : (hovering ? Signal.surfaceRaised : .clear)))
            .overlay(Capsule().stroke(ui.showMode ? .clear : Signal.line))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help(ui.showMode
              ? "Show mode: slides, messages, stage messages and clears. Click for Edit mode (Control E)."
              : "Edit mode: everything. Click for Show mode (Control S).")
    }
}

/// Opens the Show mode customizer.
struct CustomizeShowButton: View {
    var ui = UIState.shared
    /// With its word beside the icon, as in Show mode's row.
    var label = false
    var body: some View {
        Button {
            if ui.customizingShow { ui.finishCustomizing() } else { ui.customizeShowMode() }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: "slider.horizontal.below.square.and.square")
                    .font(.system(size: 12))
                if label { Text("Customize").font(Signal.sans(12)) }
            }
            .foregroundStyle(ui.customizingShow ? Signal.warning : Signal.inkMuted)
            .frame(minWidth: 26).frame(height: 24).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("Customize Show mode: choose what stays open, locked or hidden while presenting")
    }
}

/// The side columns open where the operator left them (by default the service 300 wide and the inspector 340,
/// Columns), and keep those widths when the mode or the workspace changes. HSplitView keeps no divider positions,
/// so the split view is found after layout, set, and watched for drags.
@MainActor
enum SidebarWidth {
    static let minimum: CGFloat = Columns.leftMin
    static let opening: CGFloat = Columns.leftOpening
    static let inspectorDefault: CGFloat = Columns.rightOpening
    private static var observer: Any?
    private static weak var observed: NSSplitView?

    static var sidebar: CGFloat { CGFloat(UserDefaults.standard.object(forKey: "sidebarWidth") as? Double ?? Double(opening)) }
    static var inspector: CGFloat { CGFloat(UserDefaults.standard.object(forKey: "inspectorWidth") as? Double ?? Double(inspectorDefault)) }

    /// Puts the dividers back at the widths last dragged to. Called at launch, and again whenever the split view
    /// is built afresh (back from Design) or its right column changes (Show and Edit).
    static func openNarrow() {
        // After the first layout and the first-launch window fit.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
            guard let w = NSApp.windows.first(where: { $0.title == TestCopy.mainWindowTitle }),
                  let content = w.contentView, let split = splitView(in: content) else { return }
            let total = split.bounds.width, d = split.dividerThickness
            let left = max(minimum, sidebar)
            let right = min(max(Columns.rightMin, inspector), total - left - Columns.centreMin - 2 * d)
            // The side columns hold their widths; the centre gives and takes when the window resizes or the Stream
            // panel opens beside the right column.
            // SwiftUI's split view belongs to a split view controller, which owns the priorities (setting them on the
            // split view itself throws).
            if let c = split.delegate as? NSSplitViewController, c.splitViewItems.count >= 3 {
                c.splitViewItems[0].holdingPriority = NSLayoutConstraint.Priority(260)
                c.splitViewItems[1].holdingPriority = NSLayoutConstraint.Priority(250)
                c.splitViewItems[2].holdingPriority = NSLayoutConstraint.Priority(260)
            }
            split.setPosition(left, ofDividerAt: 0)
            split.setPosition(total - right - d, ofDividerAt: 1)
            // A split view built afresh (after Design) is watched in place of the old one.
            if observed !== split {
                if let observer { NotificationCenter.default.removeObserver(observer) }
                observed = split
                observer = NotificationCenter.default.addObserver(forName: NSSplitView.didResizeSubviewsNotification, object: split, queue: .main) { n in
                    guard let s = n.object as? NSSplitView, s.arrangedSubviews.count >= 3,
                          n.userInfo?["NSSplitViewDividerIndex"] != nil else { return }   // a drag, not a window resize
                    UserDefaults.standard.set(Double(s.arrangedSubviews[0].frame.width), forKey: "sidebarWidth")
                    UserDefaults.standard.set(Double(s.arrangedSubviews[2].frame.width), forKey: "inspectorWidth")
                }
            }
        }
    }

    private static func splitView(in v: NSView) -> NSSplitView? {
        if let s = v as? NSSplitView, s.arrangedSubviews.count >= 3 { return s }
        for sub in v.subviews { if let s = splitView(in: sub) { return s } }
        return nil
    }
}

/// In a test copy's top bar: says it is not the church's app and streams only to this Mac.
struct TestCopyBadge: View {
    var body: some View {
        HStack(spacing: 5) {
            Image(systemName: "flask.fill").font(.system(size: 10))
            Text("Test copy · streams only to this Mac").font(Signal.sans(11, .semibold))
        }
        .foregroundStyle(Color.black.opacity(0.85))       // dark on amber, as the warning colour needs
        .padding(.horizontal, 9).frame(height: 22)
        .background(Capsule().fill(Signal.warning))
        .help("A copy of Churchfront Screens for testing: its own library and settings, never the saved stream keys, and it goes live only to an address on this Mac.")
    }
}
