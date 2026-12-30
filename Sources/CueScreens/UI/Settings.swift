import SwiftUI
import AppKit
import AVFoundation

/// Settings is the one home for everything set up per Mac: screens and their ports, video inputs, audio, MIDI and
/// network control, what the app follows, connections, the library and general choices, in a sidebar like the Mac's
/// System Settings. Setup's pages (Video out, Video in, Audio, MIDI, Network, Sync) are these pages now, and the
/// toolbar's Screens button, the Window menu and older links all open them here. Macros, timers, messages and
/// props are each made and changed in one place in Edit mode, so their rows here are links there.
struct SettingsView: View {
    enum Page: String, CaseIterable, Identifiable {
        // Raw values are the ones saved before, so a saved page still opens. Looks and themes live in Edit mode's
        // Design area, macros, timers, messages and props in their own Edit tabs; a saved "looks", "macros" or
        // "items" page opens on the first page.
        case video, cameras, audio, automation, sync, connections, texts, library, general, shortcuts
        var id: String { rawValue }
        var title: String {
            switch self {
            case .video: "Screens"
            case .cameras: "Video inputs"
            case .audio: "Audio"
            case .automation: "Control"
            case .sync: "Sync and timecode"
            case .connections: "Connections"
            case .texts: "Texts"
            case .library: "Library and backups"
            case .general: "General"
            case .shortcuts: "Shortcuts"
            }
        }
        var icon: String {
            switch self {
            case .video: "display.2"
            case .cameras: "video"
            case .audio: "hifispeaker.2"
            case .automation: "dot.radiowaves.left.and.right"
            case .sync: "timer"
            case .connections: "link"
            case .texts: "message"
            case .library: "externaldrive"
            case .general: "gearshape"
            case .shortcuts: "keyboard"
            }
        }
        /// The tabs a page splits into, first the one it opens on.
        var tabs: [String] {
            switch self {
            case .video: ["Screens", "Ports"]
            case .automation: ["MIDI", "Network"]
            default: []
            }
        }
        /// A page by a word a command or the connector uses: its title, its raw value, or an older name.
        static func named(_ s: String) -> (page: Page, tab: String?)? {
            let w = s.lowercased().trimmingCharacters(in: .whitespaces)
            switch w {
            case "screens", "screen", "outputs", "video out", "video outputs", "screen setup", "video": return (.video, "Screens")
            case "ports", "patch": return (.video, "Ports")
            case "inputs", "video in", "video inputs", "cameras", "camera": return (.cameras, nil)
            case "audio", "sound": return (.audio, nil)
            case "control", "automation", "automation and control", "midi": return (.automation, "MIDI")
            case "network", "remote", "remotes", "companion", "stream deck": return (.automation, "Network")
            case "sync", "sync and timecode", "timecode", "follow": return (.sync, nil)
            case "connections", "accounts": return (.connections, nil)
            case "texts", "text", "text ask claude", "imessage", "messages app": return (.texts, nil)
            case "library", "library and backups", "backups", "recordings": return (.library, nil)
            case "general": return (.general, nil)
            case "shortcuts", "shortcut", "keys", "keyboard", "keyboard shortcuts", "key map": return (.shortcuts, nil)
            default: return nil
            }
        }
        static let system: [Page] = [.video, .cameras, .audio, .automation, .sync, .connections, .texts, .library, .general, .shortcuts]
    }

    /// Where each of Setup's old pages lives in Settings.
    static func home(of p: UIState.EngineerPage) -> (page: Page, tab: String?) {
        switch p {
        case .videoOut: (.video, "Ports")
        case .videoIn: (.cameras, nil)
        case .audio: (.audio, nil)
        case .midi: (.automation, "MIDI")
        case .network: (.automation, "Network")
        case .sync: (.sync, nil)
        }
    }
    static func tabKey(_ p: Page) -> String { "settingsTab.\(p.rawValue)" }

    /// Opens on the page last shown (Screens at first), or the one a "Change in Settings" link asks
    /// for; the window says Settings whatever the page.
    @AppStorage("settingsPage") private var pageName = Page.video.rawValue
    @AppStorage("settingsTab.video") private var screensTab = "Screens"
    @AppStorage("settingsTab.automation") private var controlTab = "MIDI"
    private var page: Page {
        get { Page(rawValue: pageName) ?? .video }
        nonmutating set { pageName = newValue.rawValue }
    }

    var body: some View {
        HStack(spacing: 0) {
            sidebar
            Rectangle().fill(Signal.line).frame(width: 1)
            VStack(spacing: 0) {
                // Every page has the same header row, so the pages start at the same height: its tabs when it
                // has them (Screens and Ports; MIDI and Network), else empty (the page names itself below).
                tabBar; Hairline()
                Group {
                    switch page {
                    case .video: if screensTab == "Ports" { VideoOutPage() } else { ScreenSetupView() }
                    case .cameras: VideoInPage()
                    case .audio: AudioPage()
                    case .automation: if controlTab == "Network" { NetworkPage() } else { MIDIPage() }
                    case .sync: SyncPage()
                    case .connections: ConnectionsSettings()
                    case .texts: TextsSettings()
                    case .library: LibrarySettings()
                    case .general: GeneralSettings()
                    case .shortcuts: ShortcutsSettings()
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
            // The page takes what's left beside the sidebar and never pushes it off the window.
            .frame(minWidth: 0, maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(Signal.bg)
            .clipped()
            .layoutPriority(1)
        }
        .font(Signal.sans(13))
        .background(Signal.bg)
        .background(WindowTitle(title: "\(AppIdentity.name) Settings", tick: page.rawValue))
    }

    /// A page's header row: its tabs (Screens and Ports; MIDI and Network), or empty when it has none. The
    /// operator window's mode row has the same height and gutter (Columns).
    private var tabBar: some View {
        let selected = Binding(get: { page == .video ? screensTab : controlTab },
                               set: { v in if page == .video { screensTab = v } else { controlTab = v } })
        return HStack(spacing: 4) {
            ForEach(page.tabs, id: \.self) { t in
                let on = selected.wrappedValue == t || (!page.tabs.contains(selected.wrappedValue) && t == page.tabs.first)
                Button { selected.wrappedValue = t } label: {
                    Text(t).font(Signal.sans(12, on ? .semibold : .regular))
                        .foregroundStyle(on ? Signal.ink : Signal.inkMuted)
                        .padding(.horizontal, 12).frame(height: 26)
                        .background(RoundedRectangle(cornerRadius: Signal.rSM).fill(on ? Signal.accentSoft : .clear))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            Spacer()
            if page == .automation {
                Button("Remote commands…") { UIState.shared.openHelp(.remote) }.buttonStyle(.signalLink).font(Signal.sans(12))
                    .help("Every command Companion, a Stream Deck or a script can send, and how to connect")
            }
        }
        .padding(.horizontal, Columns.gutter).frame(height: Columns.rowHeight)
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 2) {
            Caps("This Mac").padding(.horizontal, 12).padding(.top, 18).padding(.bottom, 6)
            ForEach(Page.system) { row($0) }
            Caps("Show").padding(.horizontal, 12).padding(.top, 20).padding(.bottom, 6)
            // Made and changed in Edit mode, each in one place; these rows take the operator there.
            ForEach(ShowLink.allCases) { link in
                Button {
                    link.open()
                    NSApp.windows.first { $0.title == TestCopy.mainWindowTitle }?.makeKeyAndOrderFront(nil)
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: link.icon).font(.system(size: 13)).frame(width: 18).foregroundStyle(Signal.inkMuted)
                        Text(link.rawValue).font(Signal.sans(13)).foregroundStyle(Signal.inkMuted)
                        Spacer(minLength: 0)
                        Image(systemName: "arrow.up.right").font(.system(size: 10, weight: .semibold)).foregroundStyle(Signal.inkSubtle)
                    }
                    .padding(.horizontal, 10).padding(.vertical, 6).frame(minHeight: 30)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(link.help)
            }
            Spacer()
        }
        .padding(.horizontal, 8)
        .frame(width: Columns.leftOpening)   // the operator window's service column width
        .background(Signal.surface)
    }

    /// What the Show section links to in Edit mode.
    enum ShowLink: String, CaseIterable, Identifiable {
        case timers = "Timers", messages = "Messages", props = "Props", macros = "Macros"
        var id: String { rawValue }
        var icon: String {
            switch self {
            case .timers: "timer"
            case .messages: "text.bubble"
            case .props: "square.on.square"
            case .macros: "bolt"
            }
        }
        var help: String { "\(rawValue) are made and changed in Edit mode, \(rawValue)" }
        @MainActor func open() {
            let ui = UIState.shared
            switch self {
            case .timers: ui.editTimer(nil)
            case .messages: ui.editMessage(nil)
            case .props: ui.editProp(nil)
            case .macros: ui.editMacro(nil)
            }
        }
    }

    private func row(_ p: Page) -> some View {
        let on = page == p
        return Button { page = p } label: {
            HStack(spacing: 10) {
                Image(systemName: p.icon).font(.system(size: 13)).frame(width: 18)
                    .foregroundStyle(on ? Signal.accent : Signal.inkMuted)
                // A long title wraps to a second line instead of being cut off.
                Text(p.title).font(Signal.sans(13, on ? .semibold : .regular)).lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                    .foregroundStyle(on ? Signal.ink : Signal.inkMuted)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 10).padding(.vertical, 6).frame(minHeight: 30)
            .background(RoundedRectangle(cornerRadius: Signal.rSM).fill(on ? Signal.accentSoft : .clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// A small link that opens Settings on one page, for a tool whose setup lives there.
struct OpenSettingsButton: View {
    var title: String
    var page: SettingsView.Page
    var tab: String? = nil
    var body: some View {
        Button(title) { UIState.shared.openSettings(page, tab: tab) }
        .buttonStyle(.signalLink).font(Signal.sans(11))
    }
}

/// The Audio page. Where the sound goes out, and the inputs: the guide track the
/// Sync tool follows, and the sound the Record tool records and streams.
struct AudioSettings: View {
    var out = AudioOutput.shared
    var store = Store.shared
    var guide = GuideInput.shared
    var broadcast = Broadcast.shared
    @State private var inputs: [AudioInputs.Device] = []
    @State private var captureDevices: [AVCaptureDevice] = []
    @Environment(\.embeddedPage) private var embedded
    /// One part on its own, for a Setup page's inspector.
    enum Piece { case output, guide, vocal, record }
    var piece: Piece? = nil

    private func editGuide(_ body: @escaping (inout ControlSettings) -> Void) {
        store.editShow { body(&$0.control) }
        GuideInput.shared.apply()
    }

    private func row<Content: View>(_ label: String, @ViewBuilder _ content: () -> Content) -> some View {
        let c = content()
        // Side by side where there's room, stacked in Setup's narrower inspector.
        return ViewThatFits(in: .horizontal) {
            HStack(spacing: 10) {
                Text(label).font(Signal.label).foregroundStyle(Signal.inkMuted)
                    .frame(width: 110, alignment: .leading)
                c
                Spacer(minLength: 0)
            }
            VStack(alignment: .leading, spacing: 6) {
                Text(label).font(Signal.label).foregroundStyle(Signal.inkMuted)
                HStack(spacing: 8) { c }
            }
        }
    }

    private var inputsSection: some View {
        let c = store.show.control
        return VStack(alignment: .leading, spacing: 14) {
            Caps("Inputs")
            guideCard(c)

            vocalCard(c)

            recordCard
        }
        .onAppear { inputs = AudioInputs.inputs(); captureDevices = Broadcast.audioDevices }
    }


    private var outputCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Caps("Output")
            HStack(spacing: 12) {
                Text("Music, slide audio and video sound play through").foregroundStyle(Signal.inkMuted)
                Picker("", selection: Binding(get: { out.resolvedUID ?? (out.chosenName.isEmpty ? "" : "missing") },
                                              set: { v in if v != "missing" { out.choose(v.isEmpty ? nil : out.devices.first { $0.uid == v }) } })) {
                    Text("Mac default (\(out.defaultName))").tag("")
                    if out.missing { Text("\(out.chosenName) (not connected)").tag("missing") }
                    ForEach(out.devices) { d in
                        Text(d.channels == 2 ? d.name : "\(d.name) (\(d.channels) channels)").tag(d.uid)
                    }
                }.labelsHidden().fixedSize()
            }
            if out.missing {
                Notice(tone: .warning, title: "\(out.chosenName) isn't connected",
                       text: "The sound is playing through the Mac's default output. It moves back on its own when the device returns.")
            } else {
                Text("Dante Virtual Soundcard's channels 1 and 2 are left and right.")
                    .font(Signal.bodySm).foregroundStyle(Signal.inkSubtle)
            }
        }
    }

    /// The inputs one at a time, for Setup's Audio inspector.
    private func guideCard(_ c: ControlSettings) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Text("Guide track").font(Signal.sans(14, .semibold))
                Badge(text: c.guideEnabled ? "Following" : "Off", tone: c.guideEnabled ? .success : .neutral)
                Spacer()
                Toggle("Follow the guide track", isOn: Binding(get: { c.guideEnabled }, set: { v in editGuide { $0.guideEnabled = v } }))
                    .toggleStyle(.switch).controlSize(.small)
            }
            Text("A track app's guide (cue) output, routed into this Mac. \(AppIdentity.name) hears the section calls and puts up each section of the open song. When a section starts is set in Sync and Timecode.")
                .font(Signal.bodySm).foregroundStyle(Signal.inkSubtle).fixedSize(horizontal: false, vertical: true)
            row("Input") {
                Picker("", selection: Binding(get: { c.guideDevice }, set: { v in editGuide { $0.guideDevice = v } })) {
                    Text("Mac default input").tag("")
                    if !c.guideDevice.isEmpty && !inputs.contains(where: { $0.uid == c.guideDevice }) {
                        Text("Not connected").tag(c.guideDevice)
                    }
                    ForEach(inputs) { d in Text(d.channels == 2 ? d.name : "\(d.name) (\(d.channels) channels)").tag(d.uid) }
                }.labelsHidden().fixedSize()
                Picker("", selection: Binding(get: { c.guideChannel }, set: { v in editGuide { $0.guideChannel = v } })) {
                    Text("All channels").tag(0)
                    let n = inputs.first { $0.uid == c.guideDevice }?.channels ?? 2
                    ForEach(1...max(1, n), id: \.self) { Text("Channel \($0)").tag($0) }
                }.labelsHidden().fixedSize()
            }
            if c.guideEnabled {
                Text(guide.status).font(Signal.sans(11)).foregroundStyle(Signal.inkSubtle)
            }
        }
        .padding(16)
        .background(RoundedRectangle(cornerRadius: Signal.rMD).fill(Signal.surface))
        .overlay(RoundedRectangle(cornerRadius: Signal.rMD).stroke(Signal.line))
    }

    private var recordCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Text("Record and stream").font(Signal.sans(14, .semibold))
                if broadcast.recording || broadcast.streaming { Badge(text: broadcast.streaming ? "Live" : "Recording", tone: .danger, dot: true) }
                Spacer()
            }
            Text("The sound that goes with the picture when the Record tool records or streams.")
                .font(Signal.bodySm).foregroundStyle(Signal.inkSubtle)
            row("Input") {
                Picker("", selection: Binding(get: { broadcast.audioDeviceID }, set: { broadcast.audioDeviceID = $0 })) {
                    Text("No sound").tag(String?.none)
                    ForEach(captureDevices, id: \.uniqueID) { Text($0.localizedName).tag(Optional($0.uniqueID)) }
                }.labelsHidden().fixedSize()
                .disabled(broadcast.recording || broadcast.streaming)
                if broadcast.recording || broadcast.streaming {
                    Text("Stop first to change it").font(Signal.sans(11)).foregroundStyle(Signal.inkSubtle)
                }
            }
            if let id = broadcast.audioDeviceID {
                row("Channels") { AudioChannelPicker(deviceID: id) }
            }
            if broadcast.audioDeviceID != nil && (broadcast.recording || broadcast.streaming) {
                LevelMeter(levels: broadcast.inputLevels).frame(width: 240, height: 12)
            }
        }
        .padding(16)
        .background(RoundedRectangle(cornerRadius: Signal.rMD).fill(Signal.surface))
        .overlay(RoundedRectangle(cornerRadius: Signal.rMD).stroke(Signal.line))
    }

    /// Follow the singer on an isolated vocal mic.
    private func vocalCard(_ c: ControlSettings) -> some View {
        let vocal = VocalFollow.shared
        func edit(_ body: @escaping (inout ControlSettings) -> Void) { store.editShow { body(&$0.control) }; VocalFollow.shared.apply() }
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Text("Follow the singer").font(Signal.sans(14, .semibold))
                Badge(text: c.vocalEnabled ? (vocal.running ? "Listening" : "Starting") : "Off", tone: c.vocalEnabled && vocal.running ? .success : .neutral)
                Spacer()
                Toggle("Follow the singer", isOn: Binding(get: { c.vocalEnabled }, set: { v in edit { $0.vocalEnabled = v } }))
                    .toggleStyle(.switch).controlSize(.small)
            }
            Text("An isolated vocal mic (lead vocal, before effects), routed into this Mac. When a song is up, \(AppIdentity.name) hears where the singer is and puts up the next slide as they reach the end of this one; before a blank or instrumental slide it waits until the singing stops. Clicking a slide always wins. Speech recognition runs on this Mac.")
                .font(Signal.bodySm).foregroundStyle(Signal.inkSubtle).fixedSize(horizontal: false, vertical: true)
            row("Input") {
                Picker("", selection: Binding(get: { c.vocalDevice }, set: { v in edit { $0.vocalDevice = v } })) {
                    Text("Mac default input").tag("")
                    if !c.vocalDevice.isEmpty && !inputs.contains(where: { $0.uid == c.vocalDevice }) { Text("Not connected").tag(c.vocalDevice) }
                    ForEach(inputs) { d in Text(d.channels == 2 ? d.name : "\(d.name) (\(d.channels) channels)").tag(d.uid) }
                }.labelsHidden().fixedSize()
                Picker("", selection: Binding(get: { c.vocalChannel }, set: { v in edit { $0.vocalChannel = v } })) {
                    Text("All channels").tag(0)
                    let n = inputs.first { $0.uid == c.vocalDevice }?.channels ?? 2
                    ForEach(1...max(1, n), id: \.self) { Text("Channel \($0)").tag($0) }
                }.labelsHidden().fixedSize()
            }
            row("Next slide") {
                Picker("", selection: Binding(get: { c.vocalFlipWords }, set: { v in edit { $0.vocalFlipWords = v } })) {
                    Text("At the last word").tag(1)
                    Text("At the second to last word").tag(2)
                    Text("At the third to last word").tag(3)
                }.labelsHidden().fixedSize()
            }
            if c.vocalEnabled {
                Text(vocal.status).font(Signal.sans(11)).foregroundStyle(Signal.inkSubtle)
                if !vocal.state.isEmpty { Text(vocal.state).font(Signal.sans(11)).foregroundStyle(Signal.ink) }
                if !vocal.heardWords.isEmpty {
                    Text("Heard: " + vocal.heardWords.joined(separator: " ")).font(Signal.sans(11)).foregroundStyle(Signal.inkMuted)
                        .lineLimit(2).truncationMode(.head)
                }
                if !vocal.lastMove.isEmpty { Text(vocal.lastMove).font(Signal.sans(11)).foregroundStyle(Signal.accent) }
            }
        }
        .padding(16)
        .background(RoundedRectangle(cornerRadius: Signal.rMD).fill(Signal.surface))
        .overlay(RoundedRectangle(cornerRadius: Signal.rMD).stroke(Signal.line))
    }

    var body: some View {
        if let piece {
            Group {
                switch piece {
                case .output: outputCard
                case .guide: guideCard(store.show.control)
                case .vocal: vocalCard(store.show.control)
                case .record: recordCard
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .foregroundStyle(Signal.ink)
            .onAppear { inputs = AudioInputs.inputs(); captureDevices = Broadcast.audioDevices }
        } else {
            full
        }
    }

    private var full: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                if !embedded {
                    VStack(alignment: .leading, spacing: 4) {
                        Caps("System", color: Signal.accent)
                        Text("Audio").font(Signal.title)
                    }
                }
                outputCard
                inputsSection
            }
            .padding(embedded ? 20 : 32)
            .frame(maxWidth: 980, alignment: .leading)
        }
        .background(Signal.bg)
        .foregroundStyle(Signal.ink)
    }
}

/// Keeps a window's title, which a settings TabView otherwise sets to the selected tab's name.
struct WindowTitle: NSViewRepresentable {
    var title: String
    var tick: String
    func makeNSView(context: Context) -> NSView { NSView() }
    func updateNSView(_ v: NSView, context: Context) {
        let t = title
        DispatchQueue.main.async { v.window?.title = t }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { v.window?.title = t }
    }
}

/// A list on the left, an editor on the right.
// MARK: - Text styles

struct TextStyleEditor: View {
    @Binding var style: TextStyle
    /// One control a row, for a narrow column (a message's editor in the tools column).
    var compact = false
    static let families = NSFontManager.shared.availableFontFamilies
    /// The family a new text style starts with.
    static let defaultFamily = TextStyle().font

    /// The families a Font menu lists: the Mac's, plus the style's own when the Mac doesn't have it (the
    /// default face, or a font from another Mac), so the menu always names the font in use and never shows blank.
    static func choices(for current: String, families: [String] = families) -> [String] {
        families.contains(current) ? families : [current] + families
    }

    /// A family's name in a Font menu: "Figtree (default)", or "(not on this Mac)" for one that isn't installed.
    static func label(_ family: String, families: [String] = families) -> String {
        family == defaultFamily ? "\(family) (default)" : families.contains(family) ? family : "\(family) (not on this Mac)"
    }

    var body: some View {
        if compact { compactBody } else { wideBody }
    }

    private var fontPicker: some View {
        Picker("Font", selection: $style.font) {
            ForEach(Self.choices(for: style.font), id: \.self) { Text(Self.label($0)).tag($0) }
        }
    }
    private var weightPicker: some View {
        Picker("Weight", selection: $style.weight) {
            ForEach([300, 400, 500, 600, 700, 800, 900], id: \.self) { Text("\($0)").tag($0) }
        }
    }

    private var compactBody: some View {
        VStack(alignment: .leading, spacing: 8) {
            fontPicker
            HStack { weightPicker.frame(width: 130); Toggle("Italic", isOn: $style.italic) }
            HStack {
                Text("Size")
                TextField("", value: $style.size, format: .number).frame(width: 50)
                Slider(value: $style.size, in: 20...200)
            }
            ColorPicker("Color", selection: Binding(get: { style.color.color }, set: { style.color = RGBA($0) }))
            Picker("Across", selection: $style.hAlign) {
                Text("Left").tag(HAlign.leading); Text("Center").tag(HAlign.center); Text("Right").tag(HAlign.trailing)
            }.pickerStyle(.segmented).fixedSize()
            Picker("Down", selection: $style.vAlign) {
                Text("Top").tag(VAlign.top); Text("Middle").tag(VAlign.middle); Text("Bottom").tag(VAlign.bottom)
            }.pickerStyle(.segmented).fixedSize()
            HStack { Toggle("All caps", isOn: $style.uppercase); Toggle("Shadow", isOn: $style.shadow) }
            Toggle("Shrink to fit", isOn: $style.shrinkToFit)
            HStack {
                Text("Line spacing")
                TextField("", value: $style.lineSpacing, format: .number).frame(width: 50)
            }
            HStack {
                Text("Outline")
                TextField("", value: $style.outline, format: .number).frame(width: 50)
                ColorPicker("", selection: Binding(get: { style.outlineColor.color }, set: { style.outlineColor = RGBA($0) })).labelsHidden()
            }
        }
        .toggleStyle(.checkbox)
    }

    private var wideBody: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Picker("Font", selection: $style.font) {
                    ForEach(Self.choices(for: style.font), id: \.self) { Text(Self.label($0)).tag($0) }
                }.frame(maxWidth: 260)
                Picker("Weight", selection: $style.weight) {
                    ForEach([300, 400, 500, 600, 700, 800, 900], id: \.self) { Text("\($0)").tag($0) }
                }.frame(width: 130)
                Toggle("Italic", isOn: $style.italic)
            }
            HStack {
                Text("Size")
                TextField("", value: $style.size, format: .number).frame(width: 60)
                Slider(value: $style.size, in: 20...200).frame(width: 160)
                ColorPicker("Color", selection: Binding(get: { style.color.color }, set: { style.color = RGBA($0) }))
            }
            HStack {
                Picker("Across", selection: $style.hAlign) {
                    Text("Left").tag(HAlign.leading); Text("Center").tag(HAlign.center); Text("Right").tag(HAlign.trailing)
                }.pickerStyle(.segmented).fixedSize()   // a fixed width left the label no room, so it broke letter by letter
                Picker("Down", selection: $style.vAlign) {
                    Text("Top").tag(VAlign.top); Text("Middle").tag(VAlign.middle); Text("Bottom").tag(VAlign.bottom)
                }.pickerStyle(.segmented).fixedSize()
            }
            HStack {
                Toggle("All caps", isOn: $style.uppercase)
                Toggle("Shadow", isOn: $style.shadow)
                Toggle("Shrink to fit", isOn: $style.shrinkToFit)
                Text("Line spacing")
                TextField("", value: $style.lineSpacing, format: .number).frame(width: 50)
            }
            HStack {
                Text("Outline")
                TextField("", value: $style.outline, format: .number).frame(width: 50)
                ColorPicker("", selection: Binding(get: { style.outlineColor.color }, set: { style.outlineColor = RGBA($0) })).labelsHidden()
            }
        }
    }
}

struct StagePreview: View {
    var layout: StageLayout
    var body: some View {
        CanvasFit(canvas: layout.size, background: layout.background.color) {
            ZStack(alignment: .topLeading) {
                layout.background.color
                ForEach(layout.items) { item in
                    StageItemView(item: item)
                        .overlay(Rectangle().stroke(Color.gray.opacity(0.4), style: StrokeStyle(lineWidth: 2, dash: [8])))
                        .overlay(alignment: .topLeading) { Text(item.kind.title).font(.system(size: 22)).foregroundStyle(.gray).padding(4) }
                        .frame(width: item.box.w, height: item.box.h)
                        .position(x: item.box.x + item.box.w / 2, y: item.box.y + item.box.h / 2)
                }
            }
        }
    }
}

// MARK: - Macros

/// The icons a macro's Show mode button can carry (Edit, Macros).
enum MacroIcons {
    static let all = ["bolt.fill", "timer", "megaphone", "music.note", "music.mic", "text.book.closed", "film", "hands.sparkles",
                      "drop", "cup.and.saucer", "door.left.hand.open", "moon", "lightbulb", "figure.wave", "person.wave.2", "exclamationmark.triangle",
                      "heart", "sparkles", "camera", "rectangle.on.rectangle"]
    /// A macro with no icon of its own (icon nil) shows this one.
    static let fallback = "bolt.fill"
    /// The icon menu, top to bottom: the default first (nil, so a chosen icon can always be taken back), then each icon.
    static let choices: [String?] = [nil] + all.map { Optional($0) }
    static func title(_ icon: String?) -> String { icon ?? "Default (bolt)" }
}

// MARK: - General

struct GeneralSettings: View {
    var store = Store.shared
    var body: some View {
        Form {
            Section("Service times") { ServiceTimesEditor() }
            Section("Transitions") {
                // One home: Design, Transitions. This line says what is set and links there.
                LabeledContent("Words \(store.show.slideTransition.summary), media \(store.show.mediaTransition.summary)") {
                    Button("Edit in Design…") { DesignWindow.open(.transitions) }.buttonStyle(.signalLink)
                        .help("Transitions live in Edit mode's Design area, with each screen's own and presentations with their own")
                }
            }
            // One home: Design, Brand. This line says which logo is set and links there.
            LabeledContent("Logo: \(store.show.logo?.name ?? "none")") {
                Button("Edit in Design…") { DesignWindow.open(.logo) }.buttonStyle(.signalLink)
                    .help("The logo lives in Edit mode's Design area, under Brand, with the brand's colours and fonts")
            }
            LabeledContent("Library folder") {
                Button(store.root.path) { NSWorkspace.shared.activateFileViewerSelecting([store.root]) }.buttonStyle(.signalLink)
            }
            Text("Backups and missing media: Library and Backups.").font(.caption).foregroundStyle(.secondary)
            PlanningCenterSettings()
            MeTubeSettings()
            PraiseChartsSettings()
            Section("About") {
                Text(Notices.text).font(Signal.sans(11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                // The license and notices travel inside the app (Apache 2.0, section 4).
                HStack(spacing: 16) {
                    ForEach(["LICENSE", "NOTICE"], id: \.self) { f in
                        if let url = Bundle.main.url(forResource: f, withExtension: "txt") {
                            Button(f == "LICENSE" ? "License (Apache 2.0)" : "Notices") { NSWorkspace.shared.open(url) }.buttonStyle(.signalLink)
                        }
                    }
                }
            }
            Section("Keys") {
                Button("Shortcuts…") { UserDefaults.standard.set(SettingsView.Page.shortcuts.rawValue, forKey: "settingsPage") }
                    .buttonStyle(.signalLink)
                    .help("Every key, and the menu keys this Mac can change: Settings, Shortcuts")
            }
        }
        .formStyle(.grouped)
    }
}

/// When the church meets, for countdowns to the next service.
struct ServiceTimesEditor: View {
    var store = Store.shared
    var body: some View {
        ForEach(store.show.serviceTimes) { t in
            HStack {
                Picker("", selection: Binding(get: { t.weekday }, set: { v in edit(t.id) { $0.weekday = v } })) {
                    ForEach(1...7, id: \.self) { d in Text(Calendar.current.weekdaySymbols[d - 1]).tag(d) }
                }
                .labelsHidden().frame(width: 140)
                DatePicker("", selection: Binding(get: { date(t) }, set: { v in
                    let c = Calendar.current.dateComponents([.hour, .minute], from: v)
                    edit(t.id) { $0.hour = c.hour ?? 10; $0.minute = c.minute ?? 30 }
                }), displayedComponents: .hourAndMinute).labelsHidden()
                Spacer()
                Button(role: .destructive) { store.editShow { $0.serviceTimes.removeAll { $0.id == t.id } } } label: { Image(systemName: "minus.circle") }
                    .buttonStyle(.signalQuiet)
            }
        }
        Button("Add a service time") { store.editShow { $0.serviceTimes.append(ServiceTime()) } }
        Text("A timer set to count down to the next service counts to the nearest of these.").foregroundStyle(.secondary)
    }

    private func date(_ t: ServiceTime) -> Date {
        Calendar.current.date(bySettingHour: t.hour, minute: t.minute, second: 0, of: Date()) ?? Date()
    }

    private func edit(_ id: UUID, _ body: (inout ServiceTime) -> Void) {
        store.editShow { s in if let i = s.serviceTimes.firstIndex(where: { $0.id == id }) { body(&s.serviceTimes[i]) } }
    }
}

/// Planning Center: a Personal Access Token, kept in the keychain.
struct PlanningCenterSettings: View {
    @State private var appID = ""
    @State private var secret = ""
    @State private var status = PlanningCenter.signedIn ? "Connected" : "Not connected"
    @State private var working = false

    var body: some View {
        Section("Planning Center") {
            Text("Make a Personal Access Token at api.planningcenteronline.com/oauth/applications, then paste its Application ID and Secret here. They stay in this Mac's keychain.")
                .font(Signal.sans(12)).foregroundStyle(.secondary)
            TextField("Application ID", text: $appID)
            SecureField("Secret", text: $secret)
            HStack {
                Button("Save and test") {
                    PlanningCenter.save(appID: appID, secret: secret)
                    appID = ""; secret = ""
                    test()
                }
                .disabled(appID.isEmpty || secret.isEmpty)
                if PlanningCenter.signedIn { Button("Test") { test() } }
                Spacer()
                Text(working ? "Checking…" : status).foregroundStyle(.secondary)
            }
        }
    }

    private func test() {
        working = true
        Task { @MainActor in
            do {
                let types = try await PlanningCenter.serviceTypes()
                status = "Connected: " + types.map(\.name).joined(separator: ", ")
            } catch { status = error.localizedDescription }
            working = false
        }
    }
}

/// MeTube: the address of the church's own server, kept in this Mac's settings.
struct MeTubeSettings: View {
    @AppStorage(MeTube.addressKey) private var address = ""
    @State private var status = ""
    @State private var working = false

    var body: some View {
        Section("MeTube") {
            Text("Download videos from a link through your own MeTube server: Media, +, Video from a link, or ask Claude. Leave empty to turn it off. Only download videos you have the right to use.")
                .font(Signal.sans(12)).foregroundStyle(.secondary)
            TextField("Address", text: $address, prompt: Text("https://metube.example.org"))
            HStack {
                Button("Test") {
                    working = true
                    Task { @MainActor in
                        do { status = "Connected: MeTube \(try await MeTube.version())" } catch { status = error.localizedDescription }
                        working = false
                    }
                }
                .disabled(MeTube.parse(address) == nil || working)   // reads the field, so the button follows typing
                Spacer()
                Text(working ? "Checking…" : status).foregroundStyle(.secondary)
            }
        }
    }
}

/// PraiseCharts: Churchfront's consumer key and secret, then the church signs in once in the browser.
struct PraiseChartsSettings: View {
    @State private var key = ""
    @State private var secret = ""
    @State private var status = PraiseCharts.signedIn ? "Signed in" : "Not signed in"
    @State private var working = false
    @State private var hasConsumer = PraiseCharts.hasConsumer
    @State private var signedIn = PraiseCharts.signedIn

    var body: some View {
        Section("PraiseCharts") {
            Text("Search PraiseCharts, make songs from its lyrics, and put the chords from charts in your PraiseCharts library on your songs. Sign in once; it stays in this Mac's keychain.")
                .font(Signal.sans(12)).foregroundStyle(.secondary)
            if !hasConsumer {
                TextField("Consumer key", text: $key)
                SecureField("Consumer secret", text: $secret)
                Button("Save") {
                    PraiseCharts.saveConsumer(key: key.trimmingCharacters(in: .whitespacesAndNewlines), secret: secret.trimmingCharacters(in: .whitespacesAndNewlines))
                    key = ""; secret = ""; hasConsumer = PraiseCharts.hasConsumer
                }
                .disabled(key.isEmpty || secret.isEmpty)
            }
            HStack {
                Button(signedIn ? "Sign in again" : "Sign in to PraiseCharts") { signIn() }.disabled(!hasConsumer || working)
                if signedIn {
                    Button("Test") { test() }.disabled(working)
                    Button("Sign out") { PraiseCharts.signOut(); signedIn = false; status = "Not signed in" }.disabled(working)
                }
                Spacer()
                Text(working ? "Waiting for PraiseCharts…" : status).foregroundStyle(.secondary)
            }
        }
    }

    private func signIn() {
        working = true
        Task { @MainActor in
            do { status = "Signed in: " + (try await PraiseCharts.signIn()); signedIn = true }
            catch { status = error.localizedDescription }
            working = false
        }
    }

    private func test() {
        working = true
        Task { @MainActor in
            do { status = "Signed in: " + (try await PraiseCharts.accountName()) } catch { status = error.localizedDescription }
            working = false
        }
    }
}

/// Trademark notices, shown in Settings, General.
enum Notices {
    static let text = """
        \(AppIdentity.name) is an independent project by Churchfront. It isn't affiliated with, endorsed by or sponsored by \
        Renewed Vision. ProPresenter is a registered trademark of Renewed Vision, LLC; \(AppIdentity.name) reads its files \
        only so churches can bring their own songs over. NDI is a registered trademark of Vizrt NDI AB. Planning Center, \
        PraiseCharts, MultiTracks, SongSelect and CCLI, YouTube, Facebook, Resi and Blackmagic Design are trademarks of their owners, \
        named here only to say what \(AppIdentity.name) works with. The King James Version text is in the public domain \
        in most countries; in the United Kingdom the Crown holds rights in it.
        """
}
