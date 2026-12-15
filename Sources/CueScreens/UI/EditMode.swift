import SwiftUI

// Edit mode, rebuilt around what the AI sets up and a person checks: Slides (the words and what each
// slide does when it goes live), Macros (steps in words), and the old Screens and tools column (the
// Automation tab, later the Timeline, retired in). Every tab shows today's Changes, Claude's
// and the operator's, each one able to be taken back.

/// Edit's right column on every tab: the inspector for what is picked, full height. Today's changes are in the
/// tab bar's Changes today button.
struct EditRail<Top: View>: View {
    @ViewBuilder var top: Top
    var body: some View {
        ScrollView { top.padding(14).frame(maxWidth: .infinity, alignment: .leading) }
            .frame(maxHeight: .infinity)
            .background(Signal.surface)
    }
}

// MARK: - Slides

extension UIState {
    var libraryPresentations: [Presentation] {
        let all = Store.shared.presentations
        let query = search.trimmingCharacters(in: .whitespaces)
        guard !query.isEmpty else { return all }
        return all.filter {
            $0.name.localizedCaseInsensitiveContains(query) ||
            $0.groups.contains { group in group.slides.contains { $0.plainText.localizedCaseInsensitiveContains(query) } }
        }
    }

    func selectDefaultEditPresentation() {
        let store = Store.shared
        if store.presentation(presentationID) != nil {
            fitEditSlideSelection()
            return
        }
        if sidebar == .playlists, let playlist = store.playlist(playlistID) ?? store.currentPlaylist {
            for (index, item) in playlist.items.enumerated() {
                if case .presentation(let id) = item.kind, store.presentation(id) != nil {
                    selectPresentation(id, playlist: playlist.id, item: index)
                    return
                }
            }
        }
        let library = libraryPresentations
        let first = PresentationKind.allCases.lazy.compactMap { kind in library.first { $0.kind == kind } }.first
        selectPresentation(first?.id, item: nil)
    }

    func selectSidebarPlaylist(_ id: UUID?) {
        playlistID = id
        itemIndex = nil
        if !showMode {
            presentationID = nil
            selectDefaultEditPresentation()
        } else if let id = presentationID, Live.shared.itemIndex(of: id, in: playlistID, near: nil) == nil {
            presentationID = nil
        }
    }

    func selectPresentation(_ id: UUID?, playlist: UUID? = nil, item: Int?, slide: UUID? = nil) {
        if let playlist { playlistID = playlist }
        presentationID = id
        itemIndex = item
        if let slide { selectedSlideID = slide }
        if !showMode { fitEditSlideSelection() }
    }

    func fitEditSlideSelection() {
        let groups = Store.shared.presentation(presentationID)?.groups ?? []
        if let selectedSlideID, groups.contains(where: { $0.slides.contains { $0.id == selectedSlideID } }) { return }
        selectedSlideID = groups.lazy.compactMap { $0.slides.first?.id }.first
    }

    /// Open the canvas on the requested slide, switching to Edit from Show.
    func editPresentation(_ id: UUID, item: Int?, slide: UUID? = nil) {
        let fromShow = showMode
        selectPresentation(id, item: item, slide: slide)
        if fromShow { mode = .program } else { editTab = .slides }
    }

    /// The editor's Done: back to Show with the edited presentation still selected, so its slides are the ones in
    /// view, wherever the editor was opened from. Edit's Slides tab has no slide browser to fall back to, and
    /// selecting in Show never fires a slide.
    func finishSlideEditing() {
        mode = .operate
    }

    func stepEditSlide(by offset: Int) {
        guard editing, let p = Store.shared.presentation(presentationID) else { return }
        let slides = p.groups.flatMap(\.slides)
        guard let i = slides.firstIndex(where: { $0.id == selectedSlideID }),
              let target = slides[safe: i + offset] else { return }
        selectedSlideID = target.id
    }

    /// The expanded service timeline and the collapsed service strip share the same selection action.
    func openServicePresentation(_ id: UUID, in playlist: Playlist, item: Int, slide: PlaySlide? = nil, trigger: Bool = false) {
        selectPresentation(id, playlist: playlist.id, item: item, slide: slide?.slide.id)
        playlistScroll = playlist.items[safe: item]?.id
        if showMode && trigger && allows(.fireSlides) {
            Live.shared.perform(.triggerPlaylistItem(playlist: playlist.id, item: item, slide: slide?.index ?? 0))
        }
    }
}

struct SlidePanel: View {
    var ui = UIState.shared
    var store = Store.shared
    var live = Live.shared

    /// The slide selected on the canvas, including groups outside the active arrangement.
    private var target: (Presentation, PlaySlide)? {
        guard let p = store.presentation(ui.presentationID),
              let at = ui.selectedSlideID.flatMap({ SlideClipboard.locate($0, in: p) }) else { return nil }
        let group = p.groups[at.group]
        let index = p.groups.prefix(at.group).reduce(at.slide) { $0 + $1.slides.count }
        return (p, PlaySlide(index: index, groupIndex: at.group, slideIndex: at.slide, group: group, slide: group.slides[at.slide]))
    }

    var body: some View {
        if let (p, ps) = target {
            let sid = ps.slide.id
            VStack(alignment: .leading, spacing: 16) {
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Slide \(ps.index + 1) · \(ps.group.name)").font(Signal.sans(12, .semibold)).foregroundStyle(Signal.accent)
                        Text(p.name).font(Signal.sans(13)).foregroundStyle(Signal.inkMuted).lineLimit(1)
                    }
                    Spacer()
                    let cue = p.kind == .announcement ? live.announcement : live.slide
                    if cue?.presentationID == p.id, live.playSlide(cue)?.slide.id == sid {
                        Text("On air").font(Signal.sans(11, .semibold)).foregroundStyle(Signal.program)
                    }
                }
                words(p, ps)
                themeRow(p)
                if p.kind != .announcement {
                    Picker("Audience look", selection: Binding(
                        get: { ps.slide.audienceLookID },
                        set: { id in store.editSlide(sid, in: p.id) { $0.audienceLookID = id } })) {
                        Text("Follow the show").tag(nil as UUID?)
                        ForEach(store.show.looks) { Text($0.name).tag(Optional($0.id)) }
                    }
                    .font(Signal.sans(12))
                    .help("Use this look on its configured audience screens while this slide is live")
                }
                SlideBackgroundRow(presentationID: p.id, slide: ps.slide)
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Caps("Actions")
                        Spacer()
                        ByBadge(by: ps.slide.actions.isEmpty ? nil : ps.slide.cuesBy)
                        RunMacroMenu(presentationID: p.id, slideID: sid)
                    }
                    StepList(actions: Binding(get: { store.presentation(p.id).flatMap { slide(sid, in: $0) }?.actions ?? [] },
                                              set: { new in store.editSlide(sid, in: p.id) { $0.actions = new } }),
                             numbered: false, empty: "None")
                }
                timed(p, ps)
            }
            .id(sid)
        } else {
            Text("Open a song or presentation and click a slide to see what it does.")
                .font(Signal.sans(13)).foregroundStyle(Signal.inkSubtle)
        }
    }

    private func slide(_ id: UUID, in p: Presentation) -> Slide? { p.groups.flatMap(\.slides).first { $0.id == id } }

    /// The theme the words use, with a link that opens it in Design.
    private func themeRow(_ p: Presentation) -> some View {
        let theme = store.theme(for: p)
        return HStack(spacing: 8) {
            Caps("Theme")
            Spacer()
            Text(theme.name).font(Signal.sans(12)).lineLimit(1)
            Button("Edit theme") { DesignWindow.open(.themes(theme.id), from: p.id) }
                .buttonStyle(.signalLink).font(Signal.sans(12))
                .help("Open the \(theme.name) theme in Design")
        }
    }

    @ViewBuilder private func words(_ p: Presentation, _ ps: PlaySlide) -> some View {
        let sid = ps.slide.id
        if let ei = ps.slide.elements.firstIndex(where: { $0.kind == .text }) {
            VStack(alignment: .leading, spacing: 6) {
                Caps("Words")
                TextEditor(text: Binding(get: { store.presentation(p.id).flatMap { slide(sid, in: $0) }?.elements[safe: ei]?.text ?? "" },
                                         set: { t in store.editSlide(sid, in: p.id) { if $0.elements.indices.contains(ei) { $0.elements[ei].text = t } } }))
                    .font(Signal.sans(14)).scrollContentBackground(.hidden)
                    .padding(6).frame(minHeight: 70, maxHeight: 130)
                    .background(RoundedRectangle(cornerRadius: Signal.rSM).fill(Signal.surfaceRaised))
                    .overlay(RoundedRectangle(cornerRadius: Signal.rSM).stroke(Signal.lineStrong))
                Text(ps.slide.elements.filter { $0.kind == .text }.count > 1
                     ? "This slide has more text boxes; the canvas has them all."
                     : "Changes every place this slide is used.")
                    .font(Signal.sans(11)).foregroundStyle(Signal.inkSubtle)
            }
        }
    }

    /// The slide's own timed things: its background, its sound, and moving on by itself.
    @ViewBuilder private func timed(_ p: Presentation, _ ps: PlaySlide) -> some View {
        let sid = ps.slide.id
        VStack(alignment: .leading, spacing: 8) {
            Caps("Timing")
            if let m = ps.slide.media { fact("film", "Media layer plays \(m.name)" + (m.loop ? ", looping" : "")) }
            if let a = ps.slide.audio { fact("music.note", "Plays the sound \(a.name)") }
            HStack(spacing: 8) {
                Image(systemName: "timer").font(.system(size: 11)).foregroundStyle(Signal.inkMuted).frame(width: 16)
                Toggle("Auto-advance after", isOn: Binding(
                    get: { ps.slide.autoAdvance != nil },
                    set: { on in store.editSlide(sid, in: p.id) {
                        $0.autoAdvance = on ? ($0.autoAdvance ?? 10) : nil
                        if on { $0.advanceOnTimerID = nil }
                    } }))
                    .toggleStyle(.checkbox).font(Signal.sans(12))
                if let t = ps.slide.autoAdvance {
                    TextField("", value: Binding(get: { t }, set: { v in store.editSlide(sid, in: p.id) { $0.autoAdvance = max(0.5, v) } }),
                              format: .number.precision(.fractionLength(0...1)))
                        .textFieldStyle(.roundedBorder).frame(width: 52).font(Signal.mono(12))
                    Text("s").font(Signal.sans(12)).foregroundStyle(Signal.inkMuted)
                }
            }
            .help("The slide after it goes up on its own, as in an announcement loop")
            countdown(p, ps)
        }
    }

    /// A countdown slide (its words name a timer): Start timer when shown, with what it will start.
    @ViewBuilder private func countdown(_ p: Presentation, _ ps: PlaySlide) -> some View {
        let named = TimerPlaces.named(in: ps.slide, timers: store.show.timers)
        if !named.isEmpty {
            let sid = ps.slide.id
            let starts = named.filter(TimerPlaces.startsFromSlide)
            HStack(spacing: 8) {
                Image(systemName: "play.circle").font(.system(size: 11)).foregroundStyle(Signal.inkMuted).frame(width: 16)
                Toggle("Start timer when shown", isOn: Binding(
                    get: { ps.slide.startsTimer == true },
                    set: { on in store.editSlide(sid, in: p.id) { $0.startsTimer = on } }))
                    .toggleStyle(.checkbox).font(Signal.sans(12))
                    .disabled(starts.isEmpty)
            }
            .help("Going live starts the timer unless it is already running, so coming back to the slide never resets it")
            Text(starts.isEmpty
                 ? "\(named.map(\.name).joined(separator: ", ")) counts to a time of day, so it runs to its clock and the slide never starts it."
                 : "Starts \(starts.map(\.name).joined(separator: ", ")) if it is not already running. Coming back to the slide never resets it, and clearing the slide leaves it running.")
                .font(Signal.sans(11)).foregroundStyle(Signal.inkSubtle).fixedSize(horizontal: false, vertical: true)
            let countdowns = named.filter { $0.kind == .countdown }
            if p.kind != .announcement && (!countdowns.isEmpty || ps.slide.advanceOnTimerID != nil) {
                Picker("Advance at zero", selection: Binding(
                    get: { ps.slide.advanceOnTimerID },
                    set: { id in store.editSlide(sid, in: p.id) {
                        $0.advanceOnTimerID = id
                        if id != nil { $0.autoAdvance = nil }
                    } })) {
                    Text("Off").tag(nil as UUID?)
                    ForEach(countdowns) { Text($0.name).tag(Optional($0.id)) }
                }
                .font(Signal.sans(12))
                .help("When the running countdown reaches zero, show the next slide in this presentation")
            }
        }
    }

    private func fact(_ icon: String, _ text: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: icon).font(.system(size: 11)).foregroundStyle(Signal.inkMuted).frame(width: 16)
            Text(text).font(Signal.sans(12)).lineLimit(2)
        }
    }
}

// MARK: - Macros

struct MacroDetail: View {
    @Binding var macro: Macro
    var store = Store.shared
    var recorder = ShortcutRecorder.shared
    @State private var confirmDelete = false

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Macro").font(Signal.sans(12, .semibold)).foregroundStyle(Signal.accent)
                    TextField("Name", text: $macro.name).textFieldStyle(.plain).font(Signal.title)
                    Text(MacroRow.summary(macro)).font(Signal.sans(12)).foregroundStyle(Signal.inkSubtle).lineLimit(2)
                }
                Spacer()
                ByBadge(by: macro.actions.isEmpty ? nil : macro.stepsBy)
                Button("Run now (goes live)") { Live.shared.perform(.macro(macro.id)) }
                    .help("Runs every step on the screens now, as its Show mode button does")
            }
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Caps("Actions")
                    Spacer()
                    Text("Drag the handle to reorder").font(Signal.sans(11)).foregroundStyle(Signal.inkSubtle)
                }
                StepList(actions: $macro.actions, empty: "No actions yet. Add what this button does, in order.", excludeMacro: macro.id)
                    .padding(12)
                    .background(RoundedRectangle(cornerRadius: Signal.rMD).fill(Signal.surface))
                    .overlay(RoundedRectangle(cornerRadius: Signal.rMD).stroke(Signal.line))
            }
            HStack(alignment: .top, spacing: 16) {
                VStack(alignment: .leading, spacing: 10) {
                    Caps("Its Show mode button")
                    HStack(spacing: 8) {
                        Image(systemName: macro.icon ?? "bolt.fill").font(.system(size: 14)).foregroundStyle(macro.color.color).frame(width: 20)
                        Text(macro.name).font(Signal.sans(13, .semibold)).lineLimit(1)
                        Spacer(minLength: 0)
                        if let k = MacroKeys.assignments(store.show.macros)[macro.id] { KeyBadge(key: k) }
                    }
                    .padding(.horizontal, 10).frame(width: 240, height: 46)
                    .background(RoundedRectangle(cornerRadius: Signal.rMD).fill(Signal.surfaceRaised))
                    HStack(spacing: 12) {
                        ColorPicker("Color", selection: Binding(get: { macro.color.color }, set: { macro.color = RGBA($0) })).fixedSize()
                        Menu {
                            // The default (nil) first, so a chosen icon can always be taken back.
                            ForEach(Array(MacroIcons.choices.enumerated()), id: \.offset) { n, i in
                                Button { macro.icon = i } label: { Label(MacroIcons.title(i), systemImage: i ?? MacroIcons.fallback) }
                                if n == 0 { Divider() }
                            }
                        } label: { Label("Icon", systemImage: macro.icon ?? MacroIcons.fallback) }
                        .fixedSize().help("The icon on its button in Show mode")
                    }
                    Toggle("Stays lit while active", isOn: $macro.moment).toggleStyle(.checkbox)
                        .help("Worship, Sermon, Walk-out: its button stays lit in Show mode until another moment runs")
                    keyRow
                }
                .font(Signal.sans(12))
                Spacer(minLength: 0)
            }
            Button("Delete this macro…", role: .destructive) { confirmDelete = true }
                .buttonStyle(.signalQuiet).font(Signal.sans(12))
                .confirmationDialog("Delete \(macro.name)?", isPresented: $confirmDelete) {
                    Button("Delete", role: .destructive) {
                        let id = macro.id
                        store.editShow { s in s.macros.removeAll { $0.id == id } }
                        UIState.shared.macroToEdit = store.show.macros.first?.id
                    }
                } message: { Text("Slides and buttons that run it will do nothing in its place. Changes can take it back today.") }
        }
    }

    /// Its own key in Show mode: click, then press the key. Without one, its number by position (if any) shows.
    private var keyRow: some View {
        let target = ShortcutRecorder.Target.macro(macro.id)
        let recording = recorder.recording == target
        let warning = recorder.warning?.target == target ? recorder.warning?.text : nil
        let shown = MacroKeys.assignments(store.show.macros)[macro.id]
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Text("Key")
                Button { recording ? recorder.stop() : recorder.start(target) } label: {
                    Text(recording ? "Type a key…" : macro.key.map(MacroKeys.title) ?? "None")
                        .font(Signal.sans(12, .medium))
                        .foregroundStyle(recording ? Signal.accent : macro.key == nil ? Signal.inkSubtle : Signal.ink)
                        .frame(minWidth: 90).padding(.vertical, 4).padding(.horizontal, 8)
                        .background(RoundedRectangle(cornerRadius: Signal.rSM).fill(recording ? Signal.accentSoft : Signal.surfaceSunken))
                        .overlay(RoundedRectangle(cornerRadius: Signal.rSM).stroke(recording ? Signal.accent : Signal.line))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(recording ? "Press the key; Escape stops" : "Click, then press a key to run this macro in Show mode")
                .accessibilityLabel(recording ? "Key, recording: press a key" : "Key, \(macro.key.map(MacroKeys.title) ?? "none")")
                Button("Clear") { recorder.stop(); recorder.clearWarning(); macro.key = nil }
                    .buttonStyle(.signalQuiet).disabled(macro.key == nil)
                    .accessibilityLabel("Clear the key")
                if macro.key == nil, let n = shown { Text("\(n) by position").foregroundStyle(Signal.inkSubtle) }
            }
            if let warning {
                Label(warning, systemImage: "exclamationmark.triangle.fill")
                    .font(Signal.sans(11)).foregroundStyle(Signal.warning)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .onDisappear { if recording { recorder.stop() } }
    }
}

/// Everywhere a macro runs from: slides, other macros, timers, MIDI and other triggers.
struct MacroUses: View {
    var id: UUID?
    var store = Store.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Caps("Runs from")
            let uses = id.map(uses(of:)) ?? []
            if uses.isEmpty {
                Text("Only its Show mode button, or a person running it here.").font(Signal.sans(12)).foregroundStyle(Signal.inkSubtle)
            }
            ForEach(Array(uses.enumerated()), id: \.offset) { _, u in
                HStack(spacing: 8) {
                    Image(systemName: u.icon).font(.system(size: 11)).foregroundStyle(Signal.inkMuted).frame(width: 16)
                    Text(u.text).font(Signal.sans(12)).lineLimit(2)
                }
            }
        }
    }

    private func uses(of id: UUID) -> [(icon: String, text: String)] {
        var out: [(String, String)] = []
        let runs: ([Action]) -> Bool = { $0.contains(.macro(id)) }
        for p in store.presentations {
            for (i, ps) in p.ordered().enumerated() where runs(ps.slide.actions) {
                out.append(("rectangle.on.rectangle", "\(p.name), slide \(i + 1)"))
            }
        }
        for m in store.show.macros where m.id != id && runs(m.actions) { out.append(("square.grid.2x2", "The \(m.name) macro")) }
        for t in store.show.timers {
            for c in t.cues where runs(c.actions) { out.append(("timer", "\(t.name) at \(TimelineMath.clock(c.at))")) }
        }
        for m in store.show.mappings where m.action == .macro(id) { out.append(("pianokeys", "Trigger: \(m.trigger)")) }
        return Array(out.prefix(30))
    }
}

// MARK: - Clock text

enum TimelineMath {
    static func clock(_ t: Double) -> String {
        let s = max(0, Int(t.rounded()))
        return s >= 3600 ? String(format: "%d:%02d:%02d", s / 3600, s / 60 % 60, s % 60) : String(format: "%d:%02d", s / 60, s % 60)
    }
}

// MARK: - Changes

struct ChangesPanel: View {
    var store = Store.shared
    @State private var confirm: ChangeEntry?
    @State private var conflicts: [String] = []

    var body: some View {
        let today = store.changes.filter { Calendar.current.isDateInToday($0.at) }.reversed()
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Caps("Changes today")
                Spacer()
                Text("\(today.count)").font(Signal.mono(11)).foregroundStyle(Signal.inkSubtle)
            }
            .padding(.horizontal, 14).padding(.vertical, 10)
            if today.isEmpty {
                Text("Nothing changed yet today. Claude's changes and yours show here, and any one can be taken back.")
                    .font(Signal.sans(12)).foregroundStyle(Signal.inkSubtle).padding(.horizontal, 14)
                Spacer()
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(Array(today.prefix(60))) { row($0) }
                    }
                }
            }
        }
        .alert("Take back \"\(confirm?.name ?? "")\"?", isPresented: Binding(get: { confirm != nil }, set: { if !$0 { confirm = nil } })) {
            Button("Take it back", role: .destructive) { if let c = confirm { store.revert(c) }; confirm = nil }
            Button("Cancel", role: .cancel) { confirm = nil }
        } message: {
            Text("Later changes also touched \(conflicts.joined(separator: ", ")). Taking this back puts those back as they were before it too. Command-Z undoes this.")
        }
    }

    private func row(_ e: ChangeEntry) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Text(e.who.rawValue).font(Signal.sans(10, .medium))
                .foregroundStyle(e.who == .ai ? Signal.accent : Signal.inkMuted)
                .frame(width: 30, height: 18)
                .background(RoundedRectangle(cornerRadius: Signal.rXS).fill(e.who == .ai ? Signal.accentSoft : Signal.surfaceRaised))
            VStack(alignment: .leading, spacing: 1) {
                Text(e.name).font(Signal.sans(12)).foregroundStyle(e.undone ? Signal.inkSubtle : Signal.ink).strikethrough(e.undone).lineLimit(3)
                Text(e.at.formatted(date: .omitted, time: .shortened)).font(Signal.mono(10)).foregroundStyle(Signal.inkSubtle)
            }
            Spacer(minLength: 4)
            if e.undone {
                Text("Taken back").font(Signal.sans(10)).foregroundStyle(Signal.inkSubtle)
            } else {
                Button("Undo") {
                    let c = store.laterChanges(over: e)
                    if c.isEmpty { store.revert(e) } else { conflicts = c; confirm = e }
                }
                .buttonStyle(.signalQuiet).font(Signal.sans(11, .semibold))
                .help("Take back just this change. The rest stays as it is.")
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 7)
        .overlay(alignment: .bottom) { Rectangle().fill(Signal.line).frame(height: 1) }
    }
}

/// The slide's background: what plays on the media layer with it. Choose… opens a picker over the media bin;
/// a picture or video dragged from Finder or the bin onto the slide still sets it too.
struct SlideBackgroundRow: View {
    var presentationID: UUID
    var slide: Slide
    var store = Store.shared
    @State private var picking = false

    var body: some View {
        HStack(spacing: 8) {
            Caps("Background")
            Spacer()
            Text(slide.media?.name ?? "None").font(Signal.sans(12)).lineLimit(1)
                .foregroundStyle(slide.media == nil ? Signal.inkSubtle : Signal.ink)
            Button("Choose…") { picking = true }
                .buttonStyle(.signalLink).font(Signal.sans(12))
                .help("Pick a picture or video from the media bin to play behind this slide")
                .popover(isPresented: $picking, arrowEdge: .leading) {
                    MediaPickerPopover(current: slide.media) { m in
                        SlideBackgroundRow.set(m, slide: slide.id, in: presentationID)
                        picking = false
                    }
                }
            if slide.media != nil {
                Button { SlideBackgroundRow.set(nil, slide: slide.id, in: presentationID) } label: { Image(systemName: "xmark.circle.fill") }
                    .buttonStyle(.plain).foregroundStyle(Signal.inkSubtle).help("No background on this slide")
            }
        }
    }

    /// Sets (or clears, with nil) a slide's background, as a drop from the media bin does: a copy with its own id.
    static func set(_ m: MediaRef?, slide id: UUID, in pid: UUID) {
        guard UIState.shared.allows(.editSlides) else { return }
        if let m { Store.shared.editSlide(id, in: pid) { SlideCommand(title: m.name, media: m).apply(to: &$0) } }
        else { Store.shared.editSlide(id, in: pid) { $0.media = nil } }
    }
}

/// The media bin's pictures and videos as a grid to pick from, with a search box and a file from this Mac.
struct MediaPickerPopover: View {
    var current: MediaRef?
    var pick: (MediaRef) -> Void
    var store = Store.shared
    var library = MediaLibrary.shared
    @State private var find = ""

    private var items: [MediaRef] {
        store.show.media.filter { $0.kind != .audio && (find.isEmpty || $0.name.localizedCaseInsensitiveContains(find)) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Background").font(Signal.sans(13, .semibold))
                Spacer()
                Button("From this Mac…") {
                    if let path = pickFile(), let m = MediaRef.from(url: URL(fileURLWithPath: path)), m.kind != .audio { pick(m) }
                }
                .buttonStyle(.signalLink).font(Signal.sans(12))
            }
            TextField("Find in the media bin", text: $find).textFieldStyle(.roundedBorder)
            if items.isEmpty {
                Text(store.show.media.isEmpty ? "The media bin is empty. Add pictures and videos in Show mode's Media tab, or choose a file from this Mac."
                                              : "Nothing in the media bin matches.")
                    .font(Signal.bodySm).foregroundStyle(Signal.inkSubtle)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            } else {
                ScrollView {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 120), spacing: 10)], spacing: 10) {
                        ForEach(items) { m in
                            Button { pick(m) } label: { tile(m) }.buttonStyle(.plain).help(m.path)
                        }
                    }
                }
            }
        }
        .padding(14)
        .frame(width: 440, height: 380)
    }

    private func tile(_ m: MediaRef) -> some View {
        let on = current?.path == m.path
        return VStack(alignment: .leading, spacing: 4) {
            ZStack {
                Color.black
                if let img = library.thumb(m) { Image(nsImage: img).resizable().aspectRatio(contentMode: .fill) }
                else { Image(systemName: m.kind == .image ? "photo" : "film").font(.system(size: 18)).foregroundStyle(Signal.inkSubtle) }
            }
            .frame(height: 68).frame(maxWidth: .infinity).clipped()
            .clipShape(RoundedRectangle(cornerRadius: 4))
            .overlay(RoundedRectangle(cornerRadius: 5).stroke(on ? Signal.accent : Signal.line, lineWidth: on ? 2 : 1).padding(-1))
            Text(m.name).font(Signal.sans(11)).lineLimit(1).foregroundStyle(on ? Signal.accent : Signal.inkMuted)
        }
        .contentShape(Rectangle())
    }
}

/// Run a macro ⌄ beside the slide's actions: adds a macro to what the slide fires when it goes live.
struct RunMacroMenu: View {
    var presentationID: UUID
    var slideID: UUID
    var store = Store.shared

    var body: some View {
        Menu {
            if store.show.macros.isEmpty { Text("No macros yet. Make them in the Macros tab.") }
            ForEach(store.show.macros) { m in
                Button { RunMacroMenu.add(m.id, slide: slideID, in: presentationID) } label: { Label(m.name, systemImage: m.icon ?? MacroIcons.fallback) }
            }
        } label: { Text("Run a macro").font(Signal.sans(12)) }
        .menuStyle(.borderlessButton).fixedSize()
        .help("Fire a macro when this slide goes live")
    }

    static func add(_ macro: UUID, slide id: UUID, in pid: UUID) {
        guard UIState.shared.allows(.editSlides) else { return }
        Store.shared.editSlide(id, in: pid) { SlideCommand(title: "", actions: [.macro(macro)]).apply(to: &$0) }
    }
}
