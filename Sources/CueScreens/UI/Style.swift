import SwiftUI

/// Churchfront Signal: every colour, type size, radius and control height the app's own screens use, in one place.
/// Slide themes, stage layouts and graphics keep their own colours; these tokens are only for the app around them.
///
/// The rules the tokens carry:
/// - Darks are true neutral greys, and areas are told apart by a lightness step, so content colour reads true.
/// - Colour marks where you are and what state a thing is in: Refresh blue for the selection and the one primary
///   fill per view, red for on air, teal for next up and a good connection, amber for a warning.
/// - One primary control per view, filled. Everything else is the secondary outline or a quiet text button.
/// - One type scale, in sentence case, without letter spacing. Monospaced type is for numbers and timecode only.
enum Signal {
    static func hex(_ s: String) -> Color { (RGBA(hex: s) ?? .black).color }

    // Surfaces, darkest to lightest
    static let surfaceSunken = hex("#0A0A0A")   // wells: video, meters
    static let bg = hex("#121212")              // ground: the slide grid, the darkest area
    static let surface = hex("#1C1C1C")         // panels: sidebars, inspector, monitors, dock
    static let chrome = hex("#232323")          // the toolbar along the top
    static let surfaceHeader = hex("#262626")   // tab bars and section headers inside panels
    static let surfaceRaised = hex("#2E2E2E")   // menus, inputs, hovered rows
    static let line = hex("#333333")            // hairlines, decorative
    static let lineStrong = hex("#6B6B6B")      // control borders, 3:1

    // Text
    static let ink = hex("#E6E7E8")             // Grey, primary text
    static let inkMuted = hex("#ABABAB")        // secondary text
    static let inkSubtle = hex("#8A8A8A")       // metadata, placeholders

    // Where you are
    static let accent = hex("#CAE7F9")          // Refresh: the selection, the current tab, an on toggle
    static let accentStrong = hex("#7CC2EE")
    static let accentSoft = hex("#2B3A45")      // selected rows, active chips
    static let focus = hex("#7CC2EE")

    // The one primary fill per view
    static let action = hex("#CAE7F9")
    static let actionHover = hex("#A6D6F4")
    static let onAction = hex("#121212")

    // Tally
    static let program = hex("#EF4136")         // on air: a screen, the program monitor, recording
    static let programSoft = hex("#3A1412")
    static let onProgram = hex("#FFFFFF")
    static let preview = hex("#4FD8C4")         // next up
    static let live = hex("#3DBE63")            // the Go live button while the stream is live
    static let glow = Color(.sRGB, red: 239 / 255, green: 65 / 255, blue: 54 / 255, opacity: 0.28)

    // Status
    static let success = hex("#4FD8C4")
    static let successSoft = hex("#0A2B28")
    static let warning = hex("#F2B84B")
    static let warningSoft = hex("#2E2208")
    static let onWarning = hex("#121212")
    static let danger = hex("#FF6B5E")
    static let dangerSoft = hex("#34120F")
    static let onDanger = hex("#121212")

    // One radius per size of thing, one border weight
    static let rXS: CGFloat = 2, rSM: CGFloat = 4, rMD: CGFloat = 6, rLG: CGFloat = 10
    static let border: CGFloat = 1
    static let controlSM: CGFloat = 28, controlMD: CGFloat = 36, controlLG: CGFloat = 44

    // Type: Figtree (bundled, see BundledFonts), one scale of six steps. Any size asked for lands on the nearest
    // step, so a view can't start a seventh; bold comes out semibold. Sizes of 40 and up are output-screen
    // signs (the identify number), not app type, and pass through.
    static let scale: [CGFloat] = [10, 11, 12, 13, 15, 20]
    static func step(_ size: CGFloat) -> CGFloat {
        size >= 40 ? size : scale.min { abs($0 - size) < abs($1 - size) }!
    }
    static func weight(_ w: Font.Weight) -> Font.Weight {
        w == .bold || w == .heavy || w == .black ? .semibold : w
    }
    static func sans(_ size: CGFloat, _ weight: Font.Weight = .regular) -> Font {
        .custom("Figtree", size: step(size)).weight(Self.weight(weight))
    }
    static let title = sans(20, .semibold)      // a page or window's name
    static let heading = sans(15, .semibold)    // a section or inspector's name
    static let body = sans(13)
    static let bodySm = sans(12)
    static let label = sans(12, .medium)        // a field's name beside its control
    static let caption = sans(11)               // metadata, help under a control
    /// Numbers and timecode only: counts, clocks, durations, sizes, channel and port numbers. Never words.
    static func mono(_ size: CGFloat = 13, _ weight: Font.Weight = .regular) -> Font {
        .system(size: step(size), weight: Self.weight(weight), design: .monospaced).monospacedDigit()
    }
    static let readout = Font.system(size: 32, weight: .medium, design: .monospaced).monospacedDigit()
}

/// Figtree ships in the app (Resources/Fonts, SIL OFL 1.1) and is registered for this process only,
/// so the UI, themes and graphics don't fall back to the system font on a Mac without it.
enum BundledFonts {
    static func register() {
        var dir = Bundle.main.url(forResource: "Fonts", withExtension: nil)
        #if DEBUG
        if dir == nil {
            // A development build runs from .build, next to the project's Resources (as Bible does).
            dir = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
                .deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Resources/Fonts")
        }
        #endif
        guard let dir, let files = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) else { return }
        for url in files where url.pathExtension == "ttf" {
            CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
        }
    }
}

/// A group's name above its controls: sentence case, small and muted. The name is kept from when it was set in caps.
struct Caps: View {
    var text: String
    var color: Color = Signal.inkSubtle
    init(_ text: String, color: Color = Signal.inkSubtle) { self.text = text; self.color = color }
    var body: some View {
        Text(Self.sentence(text)).font(Signal.sans(12, .semibold)).foregroundStyle(color)
    }
    /// The first letter capitalised and the rest left alone, for names kept in lower case ("song", "announcement").
    static func sentence(_ s: String) -> String { s.prefix(1).uppercased() + s.dropFirst() }
}

/// A short label on a button, tab or field: sentence case, medium weight.
struct LabelText: View {
    var text: String
    var size: CGFloat = 12
    init(_ text: String, size: CGFloat = 12) { self.text = text; self.size = size }
    var body: some View {
        Text(text).font(Signal.sans(size, .medium)).lineLimit(1)
    }
}

struct Hairline: View {
    var vertical = false
    var body: some View {
        Rectangle().fill(Signal.line).frame(width: vertical ? 1 : nil, height: vertical ? nil : 1)
    }
}

/// What the operator has selected. Not saved.
@MainActor
@Observable
final class UIState {
    static let shared = UIState()
    enum SidebarMode: String, CaseIterable {
        // Playlists first, then Library (the Ask tab went in). The first is the
        // playlist being run, so it is "Service"; every
        // playlist is listed in the Library.
        // Looks and Canvases moved into Edit's Design workspace.
        case playlists = "Service", library = "Library"
        /// The tabs Show mode leaves.
        @MainActor static var visible: [SidebarMode] { allCases.filter { UIState.shared.shows($0.gate) } }
        var gate: ShowGate {
            switch self {
            case .playlists: .serviceTab
            case .library: .libraryTab
            }
        }
    }
    enum Tool: String, CaseIterable {
        case timers = "Timers", messages = "Messages", props = "Props", macros = "Macros", stage = "Stage", sync = "Sync", record = "Record"
        /// The tools Show mode leaves.
        @MainActor static var visible: [Tool] { allCases.filter { UIState.shared.shows($0.gate) } }
        var gate: ShowGate {
            switch self {
            case .timers: .timers
            case .messages: .messages
            case .props: .overlays
            case .macros: .macros
            case .stage: .stage
            case .sync: .sync
            case .record: .record
            }
        }
        var icon: String {
            switch self {
            case .timers: "timer"
            case .messages: "text.bubble"
            case .props: "square.on.square"
            case .macros: "square.grid.2x2"
            case .stage: "display"
            case .sync: "arrow.triangle.2.circlepath"
            case .record: "record.circle"
            }
        }
    }

    var sidebar: SidebarMode = .playlists          // opens on the playlist
    var presentationID: UUID? {
        didSet {
            Live.shared.focusPresentationID = presentationID
            // Keep the playlist spot honest when a song is opened some other way.
            if let id = presentationID, let i = itemIndex,
               Live.shared.itemIndex(of: id, in: playlistID, near: i) != i {
                itemIndex = Live.shared.itemIndex(of: id, in: playlistID, near: nil)
            }
        }
    }
    var playlistID: UUID? { didSet { Live.shared.focusPlaylistID = playlistID } }
    var itemIndex: Int? { didSet { Live.shared.focusItemIndex = itemIndex } }
    var editing: Bool { mode == .program && editTab == .slides && presentationID != nil }
    /// Customizing Show mode: every part shows with a badge to change it.
    var customizingShow = false { didSet { if !customizingShow { fitToShowMode() } } }
    /// Edit mode when Customize Show Mode began: Done goes back to it.
    var customizeFromEdit = false

    /// Moves off a tab or tool that Show mode hides.
    func fitToShowMode() {
        let tabs = SidebarMode.visible
        if !tabs.contains(sidebar), let first = tabs.first { sidebar = first }
        let tabs2 = ShowTab.visible
        if !tabs2.contains(showTab), let first = tabs2.first { showTab = first }
    }
    /// The app's modes. Operator (Show) runs Sunday (Show mode's gates still apply) and Programmer (Edit) builds the
    /// show (slides, macros, looks, canvases). Broadcast (Stream) and Engineer (Setup) are kept as names only, so old
    /// settings, commands and keys still find the Stream panel and Settings. Kept between launches; an older
    /// "showMode" setting picks Operator or Programmer.
    enum Mode: String, CaseIterable, Identifiable {
        // Named for what you're doing, in this order: Show, Edit, Stream, Setup.
        case operate = "Show", program = "Edit", broadcast = "Stream", engineer = "Setup"
        /// Older mode names, still read from settings and commands.
        static func named(_ s: String) -> Mode? {
            switch s.lowercased() {
            case "show", "operator", "operate": .operate
            case "edit", "programmer", "program": .program
            case "stream", "broadcast": .broadcast
            case "setup", "engineer": .engineer
            default: nil
            }
        }
        /// Control-Command and this number: 1 Show, 2 Edit, 3 opens or closes the Stream panel, 4 opens Setup's pages in
        /// Settings. Show and Edit also have ProPresenter's Control-S and Control-E (KeyMap).
        var number: Int { switch self { case .operate: 1; case .program: 2; case .broadcast: 3; case .engineer: 4 } }
        var id: String { rawValue }
        /// The two working modes, Show and Edit. Stream is a panel over either of them and Setup's pages are Settings
        /// pages: asking for either by its old mode name opens the panel or Settings and leaves the mode alone.
        static var visible: [Mode] { [.operate, .program] }
        var icon: String {
            switch self {
            case .operate: "play.rectangle"
            case .program: "rectangle.on.rectangle"
            case .engineer: "cable.connector"
            case .broadcast: "dot.radiowaves.left.and.right"
            }
        }
        var help: String {
            switch self {
            case .operate: "Show: run the service (Control-S)"
            case .program: "Edit: slides, macros, looks and canvases (Control-E)"
            case .broadcast: "Stream: the live stream from this Mac, in a panel over Show or Edit (Control-Command-3)"
            case .engineer: "Setup: video, audio, MIDI and network, in Settings (Control-Command-4)"
            }
        }
    }
    var mode: Mode = UIState.savedMode {
        didSet {
            // Setup's pages live in Settings: asking for the mode opens Settings there and leaves the window as it was.
            if mode == .engineer { mode = oldValue; openSetup(engineerPage); return }
            // Stream is a panel over Show or Edit: asking for the mode opens it and leaves the mode as it was.
            if mode == .broadcast { mode = oldValue; streamPanel = true; return }
            UserDefaults.standard.set(mode.rawValue, forKey: "uiMode")
            UserDefaults.standard.set(mode == .operate, forKey: "showMode")
            if mode != .operate { customizingShow = false }
            if oldValue == .operate && mode == .program {
                editTab = .slides
                selectDefaultEditPresentation()
            }
            if !Bottom.visible(in: .operate).contains(bottom) { bottom = .media }
            fitToShowMode()
        }
    }
    /// The mode saved last time. A saved Setup, from before Setup moved into Settings, opens in Edit. A saved Stream,
    /// from before Stream became a panel, opens in Show with the Stream panel open.
    static var savedMode: Mode {
        let m = Mode.named(UserDefaults.standard.string(forKey: "uiMode") ?? "")
            ?? (UserDefaults.standard.bool(forKey: "showMode") ? .operate : .program)
        switch m {
        case .engineer: return .program
        case .broadcast: return .operate
        default: return m
        }
    }
    /// The Stream panel: the live stream's controls, recording and setup, over the right column of Show or Edit.
    /// Opens and closes from the GO LIVE button at the top right, Control-Command-3 (View > Stream) and the stream command. It starts
    /// open when the window was last left in the old Stream mode.
    var streamPanel = Mode.named(UserDefaults.standard.string(forKey: "uiMode") ?? "") == .broadcast
    /// Opens the Stream panel, on a page when one is named.
    func openStream(_ page: BroadcastPage? = nil) {
        if let page { broadcastPage = page }
        streamPanel = true
    }
    /// Whether the Stream panel is drawn: open, and not hidden by Show mode's Record gate. Hidden in Show mode it stays
    /// open underneath, so it is back on switching to Edit.
    var streamPanelShown: Bool { streamPanel && shows(.record) }
    /// The operator opening or closing the Stream panel (the GO LIVE button, View > Stream). Show mode with Record
    /// hidden refuses with a beep and a line in the log; locked, the panel opens to watch with its buttons off.
    func toggleStreamPanel() {
        if streamPanelShown { streamPanel = false; return }
        guard shows(.record) else {
            NSSound.beep()
            Live.shared.log("\(ShowGate.record.title) is hidden in Show mode")
            return
        }
        streamPanel = true
    }
    /// The operator window's side columns as drawn now, so the Design area's source list and inspectors take
    /// the same widths (Columns).
    var leftColumnWidth: CGFloat = Columns.leftOpening
    var rightColumnWidth: CGFloat = Columns.rightOpening
    /// Show mode is Operator now. Kept as a switch so commands, menus and gates still work:
    /// on is Operator, off is Programmer.
    var showMode: Bool {
        get { mode == .operate }
        set { mode = newValue ? .operate : .program }
    }
    /// What Edit's right column shows, by its older names: the picked slide, the macro, or the tools (now the
    /// Timers, Messages and Props tabs, each with its own inspector).
    enum InspectorFocus: String, CaseIterable { case slide = "Slide", macro = "Macro", tools = "Tools" }
    /// Follows the Edit tab: Slides and Design the slide, Macros the macro, Timers, Messages and Props the tools.
    var inspector: InspectorFocus {
        get {
            switch editTab {
            case .macros: .macro
            case .timers, .messages, .props, .cameras: .tools
            case .slides, .design: .slide
            }
        }
        set {
            switch newValue {
            case .slide: editTab = .slides
            case .macro: editTab = .macros
            case .tools: if !editTab.isTool { editTab = .timers }
            }
        }
    }
    /// The Stream panel's two pages.
    enum BroadcastPage: String, CaseIterable { case live = "Live", setup = "Setup" }
    var broadcastPage: BroadcastPage = .live
    /// Setup's I/O pages, now pages of Settings. Kept by name, so "setup midi" and older links still find theirs.
    enum EngineerPage: String, CaseIterable, Identifiable {
        case videoOut = "Video out", videoIn = "Video in", audio = "Audio", midi = "MIDI", network = "Network", sync = "Sync and timecode"
        var id: String { rawValue }
        var icon: String {
            switch self {
            case .videoOut: "display"
            case .videoIn: "video"
            case .audio: "hifispeaker"
            case .midi: "pianokeys"
            case .network: "network"
            case .sync: "timer"
            }
        }
    }
    var engineerPage: EngineerPage = EngineerPage(rawValue: UserDefaults.standard.string(forKey: "engineerPage") ?? "") ?? .videoOut {
        didSet { UserDefaults.standard.set(engineerPage.rawValue, forKey: "engineerPage") }
    }

    // MARK: One home per setting

    /// Bumped to ask the operator window, which holds SwiftUI's openSettings action, to open the Settings window.
    /// Commands, menus and links anywhere set the page first, then bump this.
    var settingsRequest = 0
    /// Opens Settings on a page, and on one of its tabs (Screens: screens or ports; Control: midi or network).
    func openSettings(_ page: SettingsView.Page, tab: String? = nil) {
        UserDefaults.standard.set(page.rawValue, forKey: "settingsPage")
        if let tab { UserDefaults.standard.set(tab, forKey: SettingsView.tabKey(page)) }
        settingsRequest &+= 1
    }
    /// Setup's old pages, each opened where it lives now.
    func openSetup(_ p: EngineerPage) {
        engineerPage = p
        let home = SettingsView.home(of: p)
        openSettings(home.page, tab: home.tab)
    }
    /// Bumped to open the Help window, on `helpTab`.
    var helpRequest = 0
    var helpTab: HelpView.Tab = .keys
    func openHelp(_ tab: HelpView.Tab) { helpTab = tab; helpRequest &+= 1 }
    /// The one macro editor: Edit mode's Macros workspace, on this macro (the first, with none given).
    func editMacro(_ id: UUID?) {
        mode = .program
        editTab = .macros
        if let id { macroToEdit = id } else if macroToEdit.flatMap({ m in Store.shared.show.macros.first { $0.id == m } }) == nil {
            macroToEdit = Store.shared.show.macros.first?.id
        }
    }
    /// The timer and the message picked in Edit mode's Timers and Messages tabs.
    var timerToEdit: UUID?
    var messageToEdit: UUID?
    /// Edit's Messages tab has the stage quick phrases picked (in place of a message) in its inspector.
    var stagePhrasesPicked = false
    /// Edit's Messages tab on the stage quick phrases.
    func editStagePhrases() {
        mode = .program
        editTab = .messages
        if messageFilter == .audience { messageFilter = .all }
        stagePhrasesPicked = true
    }
    /// Timers are made and changed in one place: Edit mode's Timers tab, on this timer
    /// (nil: the one picked last, else the first).
    func editTimer(_ id: UUID?) {
        mode = .program
        editTab = .timers
        timerToEdit = id ?? (timerToEdit.flatMap { t in Store.shared.show.timers.first { $0.id == t }?.id } ?? Store.shared.show.timers.first?.id)
    }
    /// Messages are made and changed in Edit mode's Messages tab, on this message (nil: the one picked last).
    func editMessage(_ id: UUID?) {
        mode = .program
        editTab = .messages
        stagePhrasesPicked = false
        messageToEdit = id ?? (messageToEdit.flatMap { m in Store.shared.show.messages.first { $0.id == m }?.id } ?? Store.shared.show.messages.first?.id)
    }
    /// Props are made and changed in Edit mode's Props tab, on this prop (nil: the one picked last, else the first).
    /// `canvas` opens its drawing in the middle.
    func editProp(_ id: UUID?, canvas: Bool = false) {
        mode = .program
        editTab = .props
        propToEdit = id ?? (propToEdit.flatMap { p in Store.shared.show.props.first { $0.id == p }?.id } ?? Store.shared.show.props.first?.id)
        propCanvasOpen = canvas && propToEdit != nil
    }
    /// The prop picked in Edit's Props tab, and whether its canvas fills the middle in place of the grid.
    var propToEdit: UUID?
    var propCanvasOpen = false
    /// The objects picked on the open prop's canvas; one picked is inspected in the right column.
    var propSelection: Set<UUID> = [] 
    /// Edit's Messages tab: every message, or only those for the audience or the stage screens.
    var messageFilter: MessageFilter = .all
    enum MessageFilter: String, CaseIterable { case all = "All", audience = "Audience", stage = "Stage" }
    /// Where the words for Settings' old Timers, messages and props page go now: "settings timers" and older
    /// links open the editor in Edit mode. False for a word that isn't one of them.
    @discardableResult
    func openShowItems(_ word: String) -> Bool {
        switch word.lowercased().trimmingCharacters(in: .whitespaces) {
        case "items", "timers", "timer", "timers and messages", "timers, messages, props", "timers, messages and props": editTimer(nil)
        case "messages", "message": editMessage(nil)
        case "stage", "stage messages", "stage message": messageFilter = .stage; editMessage(nil)
        case "props", "prop", "overlays", "overlay": editProp(nil)
        default: return false
        }
        return true
    }
    /// The By the clock panel, opened from the clock strip.
    var clockPanel = false
    /// The screen picked on Programmer's Canvases page, and the look and screen picked on its Looks page.
    var canvasScreenID: UUID?
    var canvasID: UUID?
    var lookCell: LookCell?
    struct LookCell: Hashable { var look: UUID; var screen: UUID }
    /// Edit mode's tabs, in the row under the toolbar: one per component, each its list (or canvas) in the middle
    /// and its inspector on the right. Design keeps its own area (looks, themes, stage layouts, lower thirds,
    /// canvases). The order is the operator's (`editTabOrder`); commands and keys find a tab by its name.
    enum EditTab: String, CaseIterable, Identifiable {
        case slides = "Slides", design = "Design", macros = "Macros", timers = "Timers", messages = "Messages", props = "Props"
        case cameras = "Cameras"
        var id: String { rawValue }
        var icon: String {
            switch self {
            case .cameras: "video"
            case .slides: "rectangle.on.rectangle"
            case .design: "paintpalette"
            case .macros: "square.grid.2x2"
            case .timers: "timer"
            case .messages: "text.bubble"
            case .props: "square.on.square"
            }
        }
        /// The tabs that were the Timers and messages workspace (the tools column), with Props.
        var isTool: Bool { self == .timers || self == .messages || self == .props }
        /// The tabs without the service column: a list (or a canvas) in the middle and its inspector on the right.
        var isComponent: Bool { self == .macros || self == .cameras || isTool }
        /// Whether the tab is in the row now: Cameras only while camera control is on.
        @MainActor var available: Bool { self != .cameras || Store.shared.show.cameraSettings.enabled }
        /// Edit's tabs in the operator's order, without those not available now.
        @MainActor static var visible: [EditTab] { UIState.shared.editTabOrder.filter(\.available) }
        /// A tab by the word a command or connector uses. The old workspace's words land on Timers.
        static func named(_ s: String) -> EditTab? {
            switch s.lowercased().trimmingCharacters(in: .whitespaces) {
            case "slides", "slide", "service", "library": .slides
            case "design", "looks", "look", "themes", "theme", "stage layouts", "stage layout", "lower thirds", "lower third", "canvases", "canvas", "transitions", "transition", "fades": .design
            case "macros", "macro": .macros
            case "tools", "screens", "timers", "timer", "timers and messages": .timers
            case "messages", "message", "stage", "stage messages", "stage message": .messages
            case "props", "prop", "overlays", "overlay": .props
            case "cameras", "ptz", "ptz cameras": .cameras
            default: nil
            }
        }
        /// A tab saved by an older version: the Timers and messages workspace opens on Timers.
        static func saved(_ raw: String) -> EditTab? { EditTab(rawValue: raw) ?? named(raw) }
    }
    var editTab: EditTab = EditTab.saved(UserDefaults.standard.string(forKey: "editTab") ?? "") ?? .slides {
        didSet {
            UserDefaults.standard.set(editTab.rawValue, forKey: "editTab")
            guard editTab != oldValue else { return }
            if editTab != .props { propCanvasOpen = false }
        }
    }
    /// Edit's tabs in the operator's order, kept between launches. Tabs missing from the saved order (a newer
    /// version's) go at the end, in their own order.
    var editTabOrder: [EditTab] = TabOrder.load(EditTab.self, key: TabOrder.editKey) {
        didSet { TabOrder.save(editTabOrder, key: TabOrder.editKey) }
    }
    /// Show's operator tabs in the operator's order, kept between launches.
    var showTabOrder: [ShowTab] = TabOrder.load(ShowTab.self, key: TabOrder.showKey) {
        didSet { TabOrder.save(showTabOrder, key: TabOrder.showKey) }
    }
    /// Show mode's operator panel: one tab at a time. Messages first: a nursery call is the commonest interruption.
    /// Messages holds the stage message too (its Stage card), so Stage is no longer a tab of its own. Cameras is
    /// there only while camera control is on.
    enum ShowTab: String, CaseIterable, Identifiable {
        case messages = "Messages", timers = "Timers", props = "Props", macros = "Macros", cameras = "Cameras", sync = "Sync"
        var id: String { rawValue }
        /// The tabs on show, in the operator's order: the first four always (a Show profile locks them, never hides
        /// them), Cameras while camera control is on, and Sync unless the Show profile hides it, as it does by
        /// default in Show mode.
        @MainActor static var visible: [ShowTab] {
            UIState.shared.showTabOrder.filter(\.available)
        }
        /// Whether the tab is in the row now.
        @MainActor var available: Bool {
            switch self {
            case .sync: UIState.shared.shows(.sync)
            case .cameras: Store.shared.show.cameraSettings.enabled
            default: true
            }
        }
        var gate: ShowGate {
            switch self {
            case .messages: .messages
            case .timers: .timers
            case .props: .overlays
            case .macros: .macros
            case .cameras: .cameras
            case .sync: .sync
            }
        }
        /// A tab by its word. The old Stage tab's words land on Messages, where its card is.
        static func named(_ s: String) -> ShowTab? {
            let w = s.lowercased().trimmingCharacters(in: .whitespaces)
            if w == "overlays" || w == "overlay" || w == "prop" { return .props }
            if w == "message" || w == "stage" || w == "stage message" || w == "stage messages" { return .messages }
            if w == "timer" { return .timers }
            if w == "macro" { return .macros }
            if w == "camera" || w == "ptz" || w == "ptz cameras" { return .cameras }
            return allCases.first { $0.rawValue.lowercased() == w }
        }
        /// Where the tab last picked is kept between launches, by its name, so it follows the tab wherever the
        /// operator drags it.
        static let savedKey = "showTab"
        /// The tab to open on at launch: the one saved, if it is in the row now, else the first in the row.
        static func restored(_ saved: String?, visible: [ShowTab]) -> ShowTab? {
            if let t = saved.flatMap(ShowTab.init(rawValue:)), visible.contains(t) { return t }
            return visible.first
        }
    }
    /// Show's operator tab now. Kept between launches; `restoreShowTab()` checks it is still in the row once the
    /// library has loaded.
    var showTab: ShowTab = ShowTab(rawValue: UserDefaults.standard.string(forKey: ShowTab.savedKey) ?? "") ?? .messages {
        didSet { UserDefaults.standard.set(showTab.rawValue, forKey: ShowTab.savedKey) }
    }
    /// At launch: Show's tab as the operator left it, or the first in the row when that one is not there now
    /// (Cameras with camera control off, Sync hidden by the Show profile).
    func restoreShowTab() {
        if let t = ShowTab.restored(UserDefaults.standard.string(forKey: ShowTab.savedKey), visible: ShowTab.visible), t != showTab {
            showTab = t
        }
    }
    /// What the operator typed into each message's blanks, by message: kept while the app runs.
    var messageValues: [UUID: [String: String]] = [:]
    /// The macro open in Edit mode's Macros tab.
    var macroToEdit: UUID? = UserDefaults.standard.string(forKey: "macroToEdit").flatMap(UUID.init) {
        didSet { UserDefaults.standard.set(macroToEdit?.uuidString ?? "", forKey: "macroToEdit") }
    }
    /// The CueStack panel in the left column. Kept between launches.
    var cueStackPanel: Bool = UserDefaults.standard.bool(forKey: "cueStackPanel") {
        didSet { UserDefaults.standard.set(cueStackPanel, forKey: "cueStackPanel") }
    }
    /// A playlist item the slide area should scroll to, set when one is
    /// picked in the sidebar or the service timeline; cleared once done.
    /// Every request bumps `playlistScrollTick`, so picking the same item
    /// again still scrolls even if an earlier request was never taken (the
    /// playlist view wasn't on screen, say from the editor).
    var playlistScroll: UUID? {
        didSet { if playlistScroll != nil { playlistScrollTick &+= 1 } }
    }
    var playlistScrollTick = 0
    /// The slide last clicked in the grid: what Copy, Paste and New slide work from.
    var selectedSlideID: UUID?
    /// Set to show the New slide sheet, after this slide (nil: at the end).
    var newSlideAfter: NewSlideRequest?
    var search = ""
    /// Bumped by Edit > Find in Library: the library's search box takes the cursor.
    var focusSearch = 0
    /// The slide size, set at the foot of the slides and kept between launches.
    var thumbSize: Double = UserDefaults.standard.object(forKey: "thumbSize") as? Double ?? 220 {
        didSet { UserDefaults.standard.set(thumbSize, forKey: "thumbSize") }
    }
    /// Presentations whose settings row is open above their slides (closed by default).
    var openSettings: Set<UUID> = []
    /// The bottom dock's height, kept between launches.
    var dockHeight: Double = max(UIState.dockMin, UserDefaults.standard.object(forKey: "dockHeight") as? Double ?? UIState.dockDefault) {
        didSet { UserDefaults.standard.set(dockHeight, forKey: "dockHeight") }
    }
    static let dockDefault = 270.0   // the media and audio browser wants room; the service has its own strip
    static let dockMin = 180.0
    /// The Program and Next monitors' height, kept between launches.
    var monitorHeight: Double = UserDefaults.standard.object(forKey: "monitorHeight") as? Double ?? UIState.monitorDefault {
        didSet { UserDefaults.standard.set(monitorHeight, forKey: "monitorHeight") }
    }
    static let monitorDefault = 236.0
    /// The operator's own choice to hide the Program and Next monitors,
    /// kept between launches. Separate from Show mode's gate, which can also hide them.
    var monitorsOff: Bool = UserDefaults.standard.object(forKey: "monitorsOff") as? Bool ?? false {   // on by default: operators cue with Program and Next in view
        didSet { UserDefaults.standard.set(monitorsOff, forKey: "monitorsOff") }
    }
    /// Show mode only: Edit has no Program and Next monitors (the tab bar's On air line says what is up).
    var monitorsVisible: Bool { !monitorsOff && shows(.monitors) && mode != .program }
    /// The operator's choice to hide the service rail or the media and audio browser, kept between launches.
    var serviceOff: Bool = UserDefaults.standard.object(forKey: "serviceOff") as? Bool ?? true {   // off by default
        didSet { UserDefaults.standard.set(serviceOff, forKey: "serviceOff") }
    }
    var browserOff: Bool = UserDefaults.standard.object(forKey: "browserOff") as? Bool ?? true {   // off by default
        didSet { UserDefaults.standard.set(browserOff, forKey: "browserOff") }
    }
    var serviceVisible: Bool { !serviceOff }
    /// The playlists bin under the service header, open or closed, kept between launches.
    var playlistBinOpen: Bool = UserDefaults.standard.bool(forKey: "playlistBinOpen") {
        didSet { UserDefaults.standard.set(playlistBinOpen, forKey: "playlistBinOpen") }
    }
    /// The lower panel is drawn: in Show mode the media and audio browser, unless closed or hidden by the Show
    /// profile; in Edit only under the slides, and only when its Macros or Schedule drawer is opened.
    var browserVisible: Bool {
        mode == .program ? !editDrawerOff && editTab == .slides : !browserOff && shows(.bottomDock)
    }
    /// What the lower panel shows now: Show's Media or Audio, or Edit's Macros or Schedule drawer.
    var dockShows: Bottom { mode == .program ? editDrawer : bottom }
    /// Edit's drawer under the slides, apart from Show's browser so neither mode opens the other's. Closed by default.
    var editDrawer: Bottom = Bottom(rawValue: UserDefaults.standard.string(forKey: "editDrawer") ?? "") == .clock ? .clock : .macros {
        didSet { UserDefaults.standard.set(editDrawer.rawValue, forKey: "editDrawer") }
    }
    var editDrawerOff: Bool = UserDefaults.standard.object(forKey: "editDrawerOff") as? Bool ?? true {
        didSet { UserDefaults.standard.set(editDrawerOff, forKey: "editDrawerOff") }
    }
    /// A browser or drawer key, menu item or command: opens the lower panel on that tab, or closes the panel when
    /// it's already showing it. Media, Audio, Bibles and YouTube are Show's lower panel, Macros and Schedule Edit's
    /// drawer under the slides.
    func toggleBrowser(_ b: Bottom) {
        switch b {
        case .media, .audio, .bibles, .youtube:
            if !browserOff && bottom == b { browserOff = true } else { bottom = b; browserOff = false }
        case .macros, .clock:
            if !editDrawerOff && editDrawer == b { editDrawerOff = true } else { editDrawer = b; editDrawerOff = false }
        }
    }
    static let monitorMin = 110.0
    /// The inspector's screen previews, above its tools.
    var outputsHeight: Double = UserDefaults.standard.object(forKey: "outputsHeight") as? Double ?? UIState.outputsDefault {
        didSet { UserDefaults.standard.set(outputsHeight, forKey: "outputsHeight") }
    }
    static let outputsDefault = 310.0   // the default layout
    static let outputsMin = 60.0
    /// Library sections the operator has folded away, by name.
    var collapsed: Set<String> = Set(UserDefaults.standard.stringArray(forKey: "libraryCollapsed") ?? []) {
        didSet { UserDefaults.standard.set(Array(collapsed), forKey: "libraryCollapsed") }
    }
    /// The tools column's tab by its older name. Show and Edit share one tab bar now (showTab); Record moved to the
    /// Stream panel, so asking for it opens the panel.
    var tool: Tool {
        get { Tool(rawValue: showTab.rawValue) ?? .messages }
        set {
            if newValue == .record { openStream(); return }
            if let t = ShowTab.named(newValue.rawValue) { showTab = t }
        }
    }
    /// Show's lower panel's tab, kept between launches with whether the panel is open (browserOff).
    var bottom: Bottom = Bottom(rawValue: UserDefaults.standard.string(forKey: "lowerTab") ?? "").flatMap { Bottom.showSet.contains($0) ? $0 : nil } ?? .media {
        didSet { if Bottom.showSet.contains(bottom) { UserDefaults.standard.set(bottom.rawValue, forKey: "lowerTab") } }
    }
    /// The top bar's one lower panel button: opens Show's lower panel on its last tab, or closes it.
    func toggleLowerPanel() { browserOff.toggle() }
    /// The order of Show's lower panel tabs, dragged by the operator and kept between launches.
    var lowerTabOrder: [Bottom] = Bottom.loadOrder() {
        didSet { TabOrder.save(lowerTabOrder, key: TabOrder.lowerKey) }
    }
    /// The lower panel under the slides. Show mode: Media and Audio, as tabs. Edit's Slides: the macros (drag one
    /// onto a slide) and the Schedule (everything timed), opened from the tab bar; media reach a slide through its
    /// inspector's Background, or dropped from Finder.
    enum Bottom: String, CaseIterable, Identifiable {
        case macros = "Macros", clock = "Schedule", media = "Media", audio = "Audio", bibles = "Bibles", youtube = "YouTube"
        var id: String { rawValue }
        /// Show's lower panel tabs, in their first order.
        static let showSet: [Bottom] = [.media, .audio, .bibles, .youtube]
        @MainActor static var visible: [Bottom] { visible(in: UIState.shared.mode) }
        @MainActor static func visible(in mode: Mode) -> [Bottom] { mode == .program ? [.macros, .clock] : UIState.shared.lowerTabOrder }
        /// The saved order of Show's lower tabs: unknown names dropped, tabs it doesn't name after, in showSet's order.
        static func loadOrder() -> [Bottom] {
            ordered((UserDefaults.standard.stringArray(forKey: TabOrder.lowerKey) ?? []).compactMap(Bottom.init(rawValue:)))
        }
        static func ordered(_ picked: [Bottom]) -> [Bottom] {
            var out: [Bottom] = []
            for b in picked + showSet where showSet.contains(b) && !out.contains(b) { out.append(b) }
            return out
        }
        /// A lower tab by the words a remote or the connector might use.
        static func named(_ w: String) -> Bottom? {
            switch w.lowercased().trimmingCharacters(in: .whitespaces) {
            case "media", "media browser", "media bin": .media
            case "audio", "audio browser", "music": .audio
            case "bibles", "bible", "scripture": .bibles
            case "youtube", "you tube", "metube", "video download", "videos": .youtube
            default: nil
            }
        }
    }
    var showImport = false
    var showTiming = false
    var showBible = false
    var showLyricPaste = false
    /// The New Song sheet opens on its words step (pasting lyrics) instead of search.
    var newSongOnWords = false
}

extension Store {
    func binding(_ id: UUID) -> Binding<Presentation> {
        Binding(get: { self.presentation(id) ?? Presentation(id: id, name: "") },
                // An edit to one that has since been removed must not bring back a blank copy.
                set: { if self.presentation(id) != nil { self.update($0) } })
    }

    var showBinding: Binding<ShowConfig> {
        Binding(get: { self.show }, set: { self.show = $0; self.showChanged() })
    }
}

struct PanelHeader: View {
    var title: String
    var trailing: AnyView? = nil
    var body: some View {
        HStack(spacing: 8) {
            Caps(title, color: Signal.inkMuted)
            Spacer()
            if let trailing { trailing }
        }
        .padding(.horizontal, 16).frame(height: 32)
        .background(Signal.surfaceHeader)
    }
}

// MARK: Buttons
// Three kinds and no more: the primary (Refresh fill, at most one per view), the secondary (an outline, the
// default for every other action) and the quiet one (text only, for a minor or repeated action). All are
// sentence case on the same radius. A plain Button("…") anywhere in the app's windows takes the secondary
// look, because the windows set it as their button style.

/// The look of the one primary action in a view.
struct PrimaryButtonStyle: ButtonStyle {
    var height: CGFloat = Signal.controlSM
    func makeBody(configuration: Configuration) -> some View { Styled(configuration: configuration, height: height) }
    private struct Styled: View {
        let configuration: Configuration
        let height: CGFloat
        @Environment(\.isEnabled) private var enabled
        @State private var hovering = false
        var body: some View {
            configuration.label
                .font(Signal.sans(height >= Signal.controlMD ? 13 : 12, .semibold))
                .lineLimit(1)
                .foregroundStyle(Signal.onAction)
                .padding(.horizontal, height >= Signal.controlMD ? 16 : 12)
                .frame(height: height)
                .background(RoundedRectangle(cornerRadius: Signal.rMD)
                    .fill(hovering && enabled ? Signal.actionHover : Signal.action))
                .opacity(enabled ? (configuration.isPressed ? 0.8 : 1) : 0.4)
                .contentShape(RoundedRectangle(cornerRadius: Signal.rMD))
                .onHover { hovering = $0 }
                .animation(.easeOut(duration: 0.12), value: hovering)
        }
    }
}

/// The look of every other action: an outline that fills a step lighter under the pointer. `active` marks a
/// picked choice in a row of them, with the accent wash rather than a second primary.
struct SecondaryButtonStyle: ButtonStyle {
    var height: CGFloat = Signal.controlSM
    var active = false
    var fill = false
    /// An on toggle drawn in the strong selection colour (filled), not the soft wash.
    var strong = false
    func makeBody(configuration: Configuration) -> some View { Styled(configuration: configuration, height: height, active: active, fill: fill, strong: strong) }
    private struct Styled: View {
        let configuration: Configuration
        let height: CGFloat
        let active: Bool
        let fill: Bool
        let strong: Bool
        @Environment(\.isEnabled) private var enabled
        @Environment(\.controlSize) private var controlSize
        @State private var hovering = false
        var body: some View {
            let h = controlSize == .small || controlSize == .mini ? min(height, 22) : height
            configuration.label
                .font(Signal.sans(h < Signal.controlSM ? 11 : 12, .medium))
                .lineLimit(1)
                .foregroundStyle(active ? (strong ? Signal.onAction : Signal.accent) : Signal.ink)
                .padding(.horizontal, h < Signal.controlSM ? 8 : 12)
                .frame(minHeight: h)
                .frame(minWidth: 28, maxWidth: fill ? .infinity : nil)
                .background(RoundedRectangle(cornerRadius: Signal.rMD)
                    .fill(active ? (strong ? Signal.accentStrong : Signal.accentSoft) : (hovering && enabled ? Signal.surfaceRaised : .clear)))
                .overlay(RoundedRectangle(cornerRadius: Signal.rMD)
                    .strokeBorder(active ? .clear : (hovering && enabled ? Signal.inkSubtle : Signal.lineStrong), lineWidth: Signal.border))
                .opacity(enabled ? (configuration.isPressed ? 0.75 : 1) : 0.4)
                .contentShape(RoundedRectangle(cornerRadius: Signal.rMD))
                .onHover { hovering = $0 }
                .animation(.easeOut(duration: 0.12), value: hovering)
        }
    }
}

/// The look of a minor action: muted text that brightens under the pointer, no outline.
struct QuietButtonStyle: ButtonStyle {
    var height: CGFloat = 22
    func makeBody(configuration: Configuration) -> some View { Styled(configuration: configuration, height: height) }
    private struct Styled: View {
        let configuration: Configuration
        let height: CGFloat
        @Environment(\.isEnabled) private var enabled
        @State private var hovering = false
        var body: some View {
            configuration.label
                .font(Signal.sans(12, .medium))
                .lineLimit(1)
                .foregroundStyle(hovering && enabled ? Signal.ink : Signal.inkMuted)
                .padding(.horizontal, 6)
                .frame(minHeight: height)
                .background(RoundedRectangle(cornerRadius: Signal.rMD).fill(hovering && enabled ? Signal.surfaceRaised : .clear))
                .opacity(enabled ? (configuration.isPressed ? 0.75 : 1) : 0.4)
                .contentShape(RoundedRectangle(cornerRadius: Signal.rMD))
                .onHover { hovering = $0 }
        }
    }
}

/// The look of a link: accent text that underlines under the pointer. For going somewhere (another page,
/// a file in Finder, a help topic), not for changing something.
struct LinkStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { Styled(configuration: configuration) }
    private struct Styled: View {
        let configuration: Configuration
        @Environment(\.isEnabled) private var enabled
        @State private var hovering = false
        var body: some View {
            configuration.label
                .foregroundStyle(enabled ? Signal.accent : Signal.inkSubtle)
                .underline(hovering && enabled)
                .opacity(configuration.isPressed ? 0.7 : 1)
                .contentShape(Rectangle())
                .onHover { hovering = $0 }
        }
    }
}

extension ButtonStyle where Self == LinkStyle {
    static var signalLink: LinkStyle { LinkStyle() }
}
extension ButtonStyle where Self == PrimaryButtonStyle {
    static var signalPrimary: PrimaryButtonStyle { PrimaryButtonStyle() }
    static func signalPrimary(height: CGFloat) -> PrimaryButtonStyle { PrimaryButtonStyle(height: height) }
}
extension ButtonStyle where Self == SecondaryButtonStyle {
    static var signalSecondary: SecondaryButtonStyle { SecondaryButtonStyle() }
    static func signalSecondary(height: CGFloat = Signal.controlSM, active: Bool = false, fill: Bool = false) -> SecondaryButtonStyle {
        SecondaryButtonStyle(height: height, active: active, fill: fill)
    }
    /// A toggle that stays lit while on, in the strong selection colour.
    static func signalToggle(height: CGFloat = Signal.controlSM, on: Bool, fill: Bool = false) -> SecondaryButtonStyle {
        SecondaryButtonStyle(height: height, active: on, fill: fill, strong: true)
    }
}
extension ButtonStyle where Self == QuietButtonStyle {
    static var signalQuiet: QuietButtonStyle { QuietButtonStyle() }
}

/// The primary action, at most once per view.
struct PrimaryButton: View {
    var title: String
    var icon: String? = nil
    var height: CGFloat = Signal.controlMD
    var action: () -> Void
    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                if let icon { Image(systemName: icon).font(.system(size: 10, weight: .semibold)) }
                Text(title)
            }
        }
        .buttonStyle(PrimaryButtonStyle(height: height))
        .accessibilityLabel(title)
    }
}

/// Secondary (the default) and quiet buttons, as a view. `active` marks a picked choice with the accent
/// wash, not a second primary. `prominent` is kept for older call sites and looks the same as secondary.
struct PillButton: View {
    var title: String
    var active = false
    var prominent = false
    var quiet = false
    var height: CGFloat = Signal.controlSM
    var fill = false               // take the full width of a grid cell
    var action: () -> Void
    var body: some View {
        Group {
            if quiet && !active {
                Button(title, action: action).buttonStyle(QuietButtonStyle(height: height))
            } else {
                Button(title, action: action).buttonStyle(SecondaryButtonStyle(height: height, active: active, fill: fill))
            }
        }
        .accessibilityLabel(title)
    }
}

/// Tabs: sentence case, the current one in accent with a 2px underline.
struct Segments<T: Hashable>: View {
    var items: [(T, String)]
    @Binding var selection: T
    var spacing: CGFloat = 20
    var size: CGFloat = 12
    var body: some View {
        HStack(spacing: spacing) {
            ForEach(items, id: \.0) { item in
                let on = selection == item.0
                Button { selection = item.0 } label: {
                    Text(item.1).font(Signal.sans(size, on ? .semibold : .medium))
                        .lineLimit(1).fixedSize()
                        .foregroundStyle(on ? Signal.accent : Signal.inkSubtle)
                        .frame(height: 36)
                        .overlay(alignment: .bottom) { Rectangle().fill(on ? Signal.accent : .clear).frame(height: 2) }
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            Spacer(minLength: 0)
        }
        .overlay(alignment: .bottom) { Hairline() }
    }
}

/// The broadcast tally: program is on air, preview is next up.
struct Tally: View {
    enum State { case program, preview, off }
    var state: State
    var label: String
    var body: some View {
        HStack(spacing: 6) {
            Circle().fill(state == .program ? Signal.onDanger : (state == .preview ? Signal.preview : Signal.inkSubtle)).frame(width: 7, height: 7)
            Text(label).font(Signal.sans(11, .semibold))
        }
        .foregroundStyle(state == .program ? Signal.onDanger : (state == .preview ? Signal.preview : Signal.inkSubtle))
        .padding(.leading, 7).padding(.trailing, 10).frame(height: 20)
        .background(Capsule().fill(state == .program ? Signal.program : Signal.surfaceSunken))
        .overlay(Capsule().stroke(state == .preview ? Signal.preview : (state == .off ? Signal.line : .clear), lineWidth: 1))
        .background(Capsule().stroke(state == .program ? Signal.glow : .clear, lineWidth: 6))
    }
}

/// A short status word on its own wash.
struct Badge: View {
    enum Tone { case neutral, accent, success, warning, danger }
    var text: String
    var tone: Tone = .neutral
    var dot = false
    var body: some View {
        let (fg, bg): (Color, Color) = {
            switch tone {
            case .neutral: (Signal.inkMuted, Signal.surfaceRaised)
            case .accent: (Signal.accent, Signal.accentSoft)
            case .success: (Signal.success, Signal.successSoft)
            case .warning: (Signal.warning, Signal.warningSoft)
            case .danger: (Signal.danger, Signal.dangerSoft)
            }
        }()
        HStack(spacing: 4) {
            if dot { Circle().fill(fg).frame(width: 6, height: 6) }
            Text(text).font(Signal.sans(11, .medium))
        }
        .foregroundStyle(fg)
        .padding(.horizontal, 7).frame(height: 20)
        .background(RoundedRectangle(cornerRadius: Signal.rSM).fill(bg))
        .overlay(RoundedRectangle(cornerRadius: Signal.rSM).stroke(tone == .neutral ? Signal.line : .clear))
    }
}

/// The Switch: an instant on and off setting.
struct SignalSwitch: View {
    var label: String
    @Binding var isOn: Bool
    var body: some View {
        Button { isOn.toggle() } label: {
            HStack(spacing: 8) {
                ZStack(alignment: isOn ? .trailing : .leading) {
                    // Circular ends: the default capsule's continuous ends draw as thin vertical lines beside the
                    // switch through AppKit's drawing path (pictures of the window); these look the same and draw clean.
                    Capsule(style: .circular).fill(isOn ? Signal.accent : Signal.surfaceSunken)
                        .overlay(Capsule(style: .circular).strokeBorder(isOn ? Signal.accent : Signal.lineStrong))
                    Circle().fill(isOn ? Signal.bg : Signal.inkSubtle).frame(width: 14, height: 14).padding(2)
                }
                .frame(width: 36, height: 20)
                Text(label).font(Signal.bodySm).foregroundStyle(Signal.ink)
            }
        }
        .buttonStyle(.plain)
        .animation(.easeOut(duration: 0.14), value: isOn)
    }
}

/// The CueScreens mark: the Churchfront icon's top piece (from the brand
/// kit EPS) and a copy spun 180 degrees below it, the copy's upturned end
/// level with the top piece's lower end. Same as Tools/make_logo.swift "twin".
struct CueScreensMark: Shape {
    enum Part { case whole, upper, lower }
    var part: Part = .whole

    static let cgPath: CGPath = {
        let top = CGMutablePath()
        func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x, y: y) }
        top.move(to: pt(452.738, 0.155932))
        top.addLine(to: pt(424.208, 128.126))
        top.addLine(to: pt(180.694, 128.126))
        top.addCurve(to: pt(139.939, 145.041), control1: pt(164.8, 128.126), control2: pt(150.332, 134.648))
        top.addCurve(to: pt(123.026, 185.797), control1: pt(129.343, 155.434), control2: pt(123.026, 169.901))
        top.addCurve(to: pt(176.008, 243.263), control1: pt(123.026, 215.955), control2: pt(146.256, 240.815))
        top.addLine(to: pt(149.517, 367.768))
        top.addCurve(to: pt(0.148132, 185.797), control1: pt(64.3384, 351.06), control2: pt(0.148132, 275.865))
        top.addCurve(to: pt(185.789, 0.155932), control1: pt(0.148132, 83.2961), control2: pt(83.2896, 0.155932))
        top.closeSubpath()
        var spin = CGAffineTransform(a: -1, b: 0, c: 0, d: -1, tx: 452.886, ty: 243.669 + 367.768)
        let p = CGMutablePath()
        p.addPath(top)
        p.addPath(top.copy(using: &spin)!)
        return p
    }()
    /// The two pieces on their own, in the same frame as the whole.
    static let upperPath: CGPath = { var parts = cgPath.componentsSeparated(); return parts.removeFirst() }()
    static let lowerPath: CGPath = { cgPath.componentsSeparated().last! }()

    func path(in rect: CGRect) -> Path {
        let box = Self.cgPath.boundingBoxOfPath
        let scale = min(rect.width / box.maxX, rect.height / box.maxY)
        let piece = part == .upper ? Self.upperPath : part == .lower ? Self.lowerPath : Self.cgPath
        return Path(piece).applying(CGAffineTransform(scaleX: scale, y: scale)
            .concatenating(CGAffineTransform(translationX: rect.midX - box.maxX * scale / 2, y: rect.midY - box.maxY * scale / 2)))
    }
}

/// The S in two tones: Refresh above, the CueStack mark's middle blue below.
/// The toolbar mark: CueScreens's, a screen showing a stack of cues on its stand (the Cue family artwork).
/// Drawn from the app icon's shapes (Tools/make_icons.swift), in the artwork's units, fitted to the frame.
struct CueScreensLogo: View {
    static let light = Signal.hex("#DAEDFA"), mid = Signal.hex("#5CA2D9"), dark = Signal.hex("#2F5F87")
    var body: some View {
        Canvas { ctx, size in
            // The artwork spans x 108...557, y 112...520.
            let s = min(size.width / 449, size.height / 408)
            let ox = (size.width - 449 * s) / 2, oy = (size.height - 408 * s) / 2
            func P(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: ox + (x - 108) * s, y: oy + (y - 112) * s) }
            func bar(_ x0: CGFloat, _ y0: CGFloat, _ x1: CGFloat, _ y1: CGFloat, _ c: Color) {
                let h = y1 - y0, r = h / 2
                var p = Path()
                p.move(to: P(x0 + r, y0)); p.addLine(to: P(x1, y0)); p.addLine(to: P(x1 - h * 0.2, y1)); p.addLine(to: P(x0 + r, y1))
                p.addArc(center: P(x0 + r, y0 + r), radius: r * s, startAngle: .degrees(90), endAngle: .degrees(270), clockwise: false)
                ctx.fill(p, with: .color(c))
            }
            func frame(_ x0: CGFloat, _ y0: CGFloat, _ x1: CGFloat, _ y1: CGFloat, _ r: CGFloat) -> Path {
                var p = Path()
                p.move(to: P(x0 + r, y0)); p.addLine(to: P(x1, y0)); p.addLine(to: P(x1 - (y1 - y0) * 0.124, y1)); p.addLine(to: P(x0 + r, y1))
                p.addArc(center: P(x0 + r, y1 - r), radius: r * s, startAngle: .degrees(90), endAngle: .degrees(180), clockwise: false)
                p.addLine(to: P(x0, y0 + r))
                p.addArc(center: P(x0 + r, y0 + r), radius: r * s, startAngle: .degrees(180), endAngle: .degrees(270), clockwise: false)
                return p
            }
            var neck = Path()
            neck.move(to: P(292, 405)); neck.addLine(to: P(360, 405)); neck.addLine(to: P(352, 458)); neck.addLine(to: P(284, 458))
            ctx.fill(neck, with: .color(Self.dark))
            bar(177, 452, 465, 520, Self.dark)
            ctx.fill(frame(108, 112, 557, 413, 46), with: .color(Self.light))
            ctx.fill(frame(130, 133, 531, 391, 28), with: .color(Signal.chrome))
            bar(177, 184, 465, 247, Self.mid)
            bar(165, 274, 385, 338, Self.dark)
        }
    }
}

/// Tabs as an icon over a short name, sharing the width evenly, for a narrow
/// panel with many tools. Names give way to icons alone before they would be
/// cut short; the help text names each tab either way.
struct IconTabs<T: Hashable>: View {
    var items: [(T, String, String)]       // value, name, SF Symbol
    @Binding var selection: T

    var body: some View {
        ViewThatFits(in: .horizontal) {
            row(labels: true)
            row(labels: false)
        }
        .overlay(alignment: .bottom) { Hairline() }
    }

    private func row(labels: Bool) -> some View {
        HStack(spacing: 0) {
            ForEach(items, id: \.0) { item in
                let on = selection == item.0
                Button { selection = item.0 } label: {
                    VStack(spacing: 3) {
                        Image(systemName: item.2).font(.system(size: 13))
                        if labels { Text(item.1).font(Signal.sans(10, .semibold)).lineLimit(1).fixedSize() }
                    }
                    .foregroundStyle(on ? Signal.accent : Signal.inkMuted)
                    .padding(.horizontal, 4)
                    .frame(maxWidth: .infinity).frame(height: labels ? 44 : 36)
                    .background(on ? Signal.accentSoft : .clear)
                    .overlay(alignment: .bottom) { Rectangle().fill(on ? Signal.accent : .clear).frame(height: 2) }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(item.1)
            }
        }
    }
}
