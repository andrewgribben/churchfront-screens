import SwiftUI

// Edit's component tabs: Macros, Timers, Messages and Props. One pattern for each: no service column, the list
// (or a prop's canvas) fills the middle, and the picked one's inspector is the right column. Running them is Show
// mode's job; here they are made and set up.

/// Macros, Timers, Messages or Props: the middle and the inspector.
struct EditComponentArea: View {
    var ui = UIState.shared

    var body: some View {
        HStack(spacing: 0) {
            Group {
                switch ui.editTab {
                case .macros: MacrosPage()
                case .timers: TimersPage()
                case .messages: MessagesPage()
                case .props: PropsPage()
                case .cameras: CamerasPage()
                case .slides, .design: EmptyView()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(Signal.bg)
            Hairline(vertical: true)
            ProgrammerInspector()
                .frame(width: Columns.clampRight(ui.rightColumnWidth))
                .frame(maxHeight: .infinity)
        }
    }
}

/// The top of a component page: its name, a filter when it has one, a find field and New.
struct ComponentHeader<Filter: View, New: View>: View {
    var title: String
    var find: Binding<String>
    var findPrompt: String
    @ViewBuilder var filter: Filter
    @ViewBuilder var new: New
    var body: some View {
        HStack(spacing: 14) {
            Text(title).font(Signal.sans(24, .semibold)).fixedSize()
            filter
            Spacer(minLength: 12)
            TextField(findPrompt, text: find).textFieldStyle(.roundedBorder).frame(maxWidth: 240)
            new
        }
        .padding(.horizontal, 24).padding(.top, 18).padding(.bottom, 12)
    }
}

/// A small segmented filter: All, Audience, Stage; All and a prop collection.
struct FilterPills<T: Hashable>: View {
    var items: [(T, String)]
    @Binding var selection: T
    var body: some View {
        HStack(spacing: 0) {
            ForEach(items, id: \.0) { item in
                let on = selection == item.0
                Button { selection = item.0 } label: {
                    Text(item.1).font(Signal.sans(12, on ? .semibold : .regular))
                        .foregroundStyle(on ? Signal.accent : Signal.inkMuted)
                        .padding(.horizontal, 12).frame(height: 26)
                        .background(RoundedRectangle(cornerRadius: Signal.rSM).fill(on ? Signal.accentSoft : .clear))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .padding(2)
        .background(RoundedRectangle(cornerRadius: Signal.rSM + 2).stroke(Signal.line))
    }
}

/// A row in a component list: lit with the accent when it is the one picked.
struct ComponentRow<Content: View>: View {
    var selected: Bool
    var action: () -> Void
    @ViewBuilder var content: Content
    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) { content }
                .padding(.horizontal, 16).padding(.vertical, 11)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: Signal.rMD).fill(selected ? Signal.accentSoft : Signal.surface))
                .overlay(RoundedRectangle(cornerRadius: Signal.rMD).stroke(selected ? Signal.accent : Signal.line, lineWidth: selected ? 1.5 : 1))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// A section's name over a group of rows.
private struct GroupLabel: View {
    var text: String
    var body: some View {
        Caps(text).padding(.top, 8).padding(.bottom, 2)
    }
}

// MARK: - Macros

/// Edit, Macros: every macro in the one order Show mode lists them, which also gives the first ten their number keys.
/// Drag a row to move it (or Move Up and Move Down on its right-click); the picked one's settings are on the right.
struct MacrosPage: View {
    @Bindable var ui = UIState.shared
    var store = Store.shared
    @State private var find = ""
    @State private var dropTarget: Int?

    /// What a dragged row carries: the macro's id.
    static let dragPrefix = "macro-order:"

    var body: some View {
        let macros = store.show.macros
        let keys = MacroKeys.assignments(macros)
        let shown = find.isEmpty ? macros : macros.filter { $0.name.localizedCaseInsensitiveContains(find) }
        VStack(spacing: 0) {
            ComponentHeader(title: "Macros", find: $find, findPrompt: "Find a macro") { EmptyView() } new: {
                Button { newMacro() } label: { Label("New macro", systemImage: "plus") }
                    .buttonStyle(.signalQuiet).font(Signal.sans(13, .semibold))
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 8) {
                    if macros.isEmpty { EmptyNote(text: "No macros yet.") }
                    else if shown.isEmpty { EmptyNote(text: "No macro matches.") }
                    ForEach(shown) { m in
                        let i = macros.firstIndex { $0.id == m.id } ?? 0
                        row(m, at: i, of: macros.count, key: keys[m.id])
                            .overlay(alignment: .top) { insertion(i) }
                            .onDrop(of: [.plainText], isTargeted: targeted(i)) { drop($0, at: i) }
                    }
                    // Below the last row: a drop here moves a macro to the end.
                    if find.isEmpty, !macros.isEmpty {
                        Color.clear.frame(height: 28).contentShape(Rectangle())
                            .overlay(alignment: .top) { insertion(macros.count) }
                            .onDrop(of: [.plainText], isTargeted: targeted(macros.count)) { drop($0, at: macros.count) }
                    }
                }
                .padding(.horizontal, 24).padding(.bottom, 24)
            }
        }
        .onAppear { if ui.macroToEdit.flatMap({ id in store.show.macros.first { $0.id == id } }) == nil { ui.macroToEdit = store.show.macros.first?.id } }
    }

    private func row(_ m: Macro, at i: Int, of count: Int, key: String?) -> some View {
        ComponentRow(selected: ui.macroToEdit == m.id, action: { ui.macroToEdit = m.id }) {
            Image(systemName: "line.3.horizontal").font(.system(size: 11)).foregroundStyle(Signal.inkSubtle)
                .opacity(find.isEmpty ? 1 : 0.3)
            Image(systemName: m.icon ?? MacroIcons.fallback).font(.system(size: 15)).foregroundStyle(m.color.color).frame(width: 20)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(m.name).font(Signal.sans(14, .semibold)).foregroundStyle(Signal.ink).lineLimit(1)
                    if m.stepsBy == "ai" { Image(systemName: "sparkles").font(.system(size: 10)).foregroundStyle(Signal.inkSubtle) }
                }
                Text(MacroRow.summary(m)).font(Signal.sans(12)).foregroundStyle(Signal.inkSubtle).lineLimit(1)
            }
            Spacer(minLength: 8)
            if let key { KeyBadge(key: key) }
        }
        .onDrag { NSItemProvider(object: (Self.dragPrefix + m.id.uuidString) as NSString) }
        .contextMenu {
            Button("Run Now") { Live.shared.perform(.macro(m.id)) }
            Divider()
            Button("Move Up") { move(m.id, to: i - 1) }.disabled(i == 0)
            Button("Move Down") { move(m.id, to: i + 2) }.disabled(i >= count - 1)
            Divider()
            Button("Duplicate") { duplicate(m, at: i) }
            Button("Delete", role: .destructive) { delete(m.id) }
        }
        .accessibilityActions {
            if i > 0 { Button("Move up") { move(m.id, to: i - 1) } }
            if i < count - 1 { Button("Move down") { move(m.id, to: i + 2) } }
        }
    }

    @ViewBuilder private func insertion(_ i: Int) -> some View {
        if dropTarget == i { Rectangle().fill(Signal.accent).frame(height: 2).offset(y: -5) }
    }

    private func targeted(_ i: Int) -> Binding<Bool> {
        Binding(get: { dropTarget == i }, set: { dropTarget = $0 ? i : (dropTarget == i ? nil : dropTarget) })
    }

    /// A row dropped before row `i` (or after the last when `i` is the count). Only the whole list reorders: a
    /// filtered list would hide where it lands.
    private func drop(_ items: [NSItemProvider], at i: Int) -> Bool {
        guard find.isEmpty, let item = items.first else { return false }
        _ = item.loadObject(ofClass: NSString.self) { obj, _ in
            guard let s = obj as? String, s.hasPrefix(Self.dragPrefix), let id = UUID(uuidString: String(s.dropFirst(Self.dragPrefix.count))) else { return }
            DispatchQueue.main.async { move(id, to: i); dropTarget = nil }
        }
        return true
    }

    private func move(_ id: UUID, to target: Int) {
        store.editShow { $0.moveMacro(id, to: target) }
    }

    private func newMacro() {
        let m = Macro(name: ShowCreate.unique("New macro", store.show.macros.map(\.name)))
        store.editShow { $0.macros.append(m) }
        ui.macroToEdit = m.id
    }

    /// A copy just after it, without its key: two macros never share one.
    private func duplicate(_ m: Macro, at i: Int) {
        var c = m; c.id = UUID(); c.key = nil; c.name = ShowCreate.unique(m.name, store.show.macros.map(\.name))
        store.editShow { $0.macros.insert(c, at: min(i + 1, $0.macros.count)) }
        ui.macroToEdit = c.id
    }

    private func delete(_ id: UUID) {
        store.editShow { s in s.macros.removeAll { $0.id == id } }
        if ui.macroToEdit == id { ui.macroToEdit = store.show.macros.first?.id }
    }
}

// MARK: - Timers

struct TimersPage: View {
    @Bindable var ui = UIState.shared
    var store = Store.shared
    var live = Live.shared
    @State private var find = ""

    private var timers: [TimerDef] {
        find.isEmpty ? store.show.timers : store.show.timers.filter { $0.name.localizedCaseInsensitiveContains(find) }
    }

    var body: some View {
        VStack(spacing: 0) {
            ComponentHeader(title: "Timers", find: $find, findPrompt: "Find a timer") { EmptyView() } new: {
                Button { if let t = ShowCreate.timer(name: "", kind: .countdown) { ui.timerToEdit = t.id } } label: { Label("New timer", systemImage: "plus") }
                    .buttonStyle(.signalQuiet).font(Signal.sans(13, .semibold))
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 8) {
                    if store.show.timers.isEmpty { EmptyNote(text: "No timers yet. Make one with New timer.") }
                    else if timers.isEmpty { EmptyNote(text: "No timer matches.") }
                    ForEach(timers) { row($0) }
                }
                .padding(.horizontal, 24).padding(.bottom, 24)
            }
        }
        .onAppear { if ui.timerToEdit.flatMap({ id in store.show.timers.first { $0.id == id } }) == nil { ui.timerToEdit = store.show.timers.first?.id } }
    }

    static func summary(_ t: TimerDef) -> String {
        let kind = switch t.kind {
        case .countdown: "Countdown, " + Live.format(seconds: t.duration)
        case .countdownToTime: "Counts to " + t.target.formatted(date: .omitted, time: .shortened)
        case .elapsed: "Elapsed"
        case .toNextService: "Counts to the next service time"
        }
        return kind + (t.cues.isEmpty ? "" : " · \(t.cues.count) cue\(t.cues.count == 1 ? "" : "s")")
    }

    private func row(_ t: TimerDef) -> some View {
        let run = live.timers[t.id]
        let running = run?.running ?? false
        return ComponentRow(selected: ui.timerToEdit == t.id, action: { ui.timerToEdit = t.id }) {
            Image(systemName: "timer").font(.system(size: 15)).foregroundStyle(Signal.inkMuted)
            VStack(alignment: .leading, spacing: 2) {
                Text(t.name).font(Signal.sans(14, .semibold)).foregroundStyle(Signal.ink).lineLimit(1)
                Text(Self.summary(t)).font(Signal.sans(12)).foregroundStyle(Signal.inkSubtle).lineLimit(1)
            }
            Spacer(minLength: 8)
            VStack(alignment: .trailing, spacing: 2) {
                Text(Live.format(seconds: live.timerValue(t.id))).font(Signal.mono(15)).foregroundStyle(Signal.ink)
                Text(running ? "running" : (run?.banked ?? 0) != 0 ? "paused" : "ready")
                    .font(Signal.sans(11)).foregroundStyle(running ? Signal.success : Signal.inkSubtle)
            }
        }
        .contextMenu {
            Button("Duplicate") {
                var c = t; c.id = UUID(); c.name = ShowCreate.unique(t.name, store.show.timers.map(\.name))
                store.editShow { $0.timers.append(c) }
                ui.timerToEdit = c.id
            }
            Button("Delete", role: .destructive) { EditDelete.timer(t.id) }
        }
        .slideCommand(SlideCommand(title: "Start \(t.name)", actions: [.startTimer(t.id)]))
    }
}

// MARK: - Messages

struct MessagesPage: View {
    @Bindable var ui = UIState.shared
    var store = Store.shared
    var live = Live.shared
    @State private var find = ""

    private func matching(_ dest: (MessageDestination) -> Bool) -> [MessageDef] {
        store.show.messages.filter { dest($0.shows) && (find.isEmpty || $0.name.localizedCaseInsensitiveContains(find) || $0.template.localizedCaseInsensitiveContains(find)) }
    }

    var body: some View {
        VStack(spacing: 0) {
            ComponentHeader(title: "Messages", find: $find, findPrompt: "Find a message") {
                FilterPills(items: UIState.MessageFilter.allCases.map { ($0, $0.rawValue) }, selection: $ui.messageFilter)
            } new: {
                Menu {
                    Button("Audience message") { new(.audience) }
                    Button("Stage message") { new(.stage) }
                    Button("For both") { new(.both) }
                } label: { Label("New", systemImage: "plus").font(Signal.sans(13, .semibold)) }
                    .menuStyle(.borderlessButton).fixedSize()
                    .help("A new message for the audience screens, the stage screens, or both")
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 8) {
                    if store.show.messages.isEmpty { EmptyNote(text: "No messages yet. Make one with New.") }
                    if ui.messageFilter != .stage {
                        let audience = matching(\.toAudience)
                        GroupLabel(text: "Audience screens")
                        if audience.isEmpty { EmptyNote(text: "None for the audience screens.") }
                        ForEach(audience) { row($0) }
                    }
                    if ui.messageFilter != .audience {
                        let stage = matching(\.toStage)
                        GroupLabel(text: "Stage screens")
                        phrasesRow
                        if stage.isEmpty {
                            EmptyNote(text: "No stage messages yet. Set a message's Shows on to Stage or Both, or make one with New, Stage message. The quick phrases and words typed in Show's Stage card go up too.")
                        }
                        ForEach(stage) { row($0) }
                    }
                }
                .padding(.horizontal, 24).padding(.bottom, 24)
            }
        }
        .onAppear { if ui.messageToEdit.flatMap({ id in store.show.messages.first { $0.id == id } }) == nil { ui.messageToEdit = store.show.messages.first?.id } }
    }

    private func new(_ d: MessageDestination) {
        guard var m = ShowCreate.message(name: "", text: d == .stage ? "{Message}" : "{Name}") else { return }
        if d != .audience {
            m.destination = d
            store.editShow { s in if let i = s.messages.firstIndex(where: { $0.id == m.id }) { s.messages[i].destination = d } }
        }
        ui.messageToEdit = m.id; ui.stagePhrasesPicked = false
    }

    /// The stage message's quick phrases, one tap each in Show's Stage card.
    private var phrasesRow: some View {
        ComponentRow(selected: ui.stagePhrasesPicked, action: { ui.stagePhrasesPicked = true }) {
            Image(systemName: "text.bubble.fill").font(.system(size: 15)).foregroundStyle(Signal.inkMuted).frame(width: 20)
            VStack(alignment: .leading, spacing: 2) {
                Text("Quick phrases").font(Signal.sans(14, .semibold)).foregroundStyle(Signal.ink)
                Text(store.show.stagePhrases.isEmpty ? "None" : store.show.stagePhrases.joined(separator: " · "))
                    .font(Signal.sans(12)).foregroundStyle(Signal.inkSubtle).lineLimit(1)
            }
            Spacer(minLength: 8)
            Text("Show's Stage card").font(Signal.sans(12)).foregroundStyle(Signal.inkSubtle)
        }
        .accessibilityLabel("Quick phrases")
    }

    private func row(_ m: MessageDef) -> some View {
        let up = live.message?.id == m.id || live.stageMessageID == m.id
        return ComponentRow(selected: !ui.stagePhrasesPicked && ui.messageToEdit == m.id, action: { ui.messageToEdit = m.id; ui.stagePhrasesPicked = false }) {
            Image(systemName: m.shows == .stage ? "music.mic" : "text.bubble").font(.system(size: 15)).foregroundStyle(Signal.inkMuted).frame(width: 20)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(m.name).font(Signal.sans(14, .semibold)).foregroundStyle(Signal.ink).lineLimit(1)
                    if up { Text("On air").font(Signal.sans(11, .semibold)).foregroundStyle(Signal.program) }
                }
                Text(m.template).font(Signal.sans(12)).foregroundStyle(Signal.inkSubtle).lineLimit(1)
            }
            Spacer(minLength: 8)
            VStack(alignment: .trailing, spacing: 2) {
                Text(m.shows == .both ? "Audience and stage" : m.shows.title).font(Signal.sans(12)).foregroundStyle(Signal.inkSubtle)
                if m.shows.toAudience { Text(store.show.messageStyle(for: m).name).font(Signal.sans(11)).foregroundStyle(Signal.inkSubtle).lineLimit(1) }
            }
        }
        .contextMenu {
            Button("Duplicate") {
                var c = m; c.id = UUID(); c.name = ShowCreate.unique(m.name, store.show.messages.map(\.name))
                store.editShow { $0.messages.append(c) }
                ui.messageToEdit = c.id; ui.stagePhrasesPicked = false
            }
            Button("Delete", role: .destructive) { EditDelete.message(m.id) }
        }
        .slideCommand(SlideCommand(title: "Show \(m.name)", actions: [.showMessage(m.id, [:])]))
    }
}

// MARK: - Props

struct PropsPage: View {
    @Bindable var ui = UIState.shared
    var store = Store.shared
    var live = Live.shared
    @State private var find = ""
    @State private var collection: UUID?
    @State private var dropping = false

    var body: some View {
        if ui.propCanvasOpen, let id = ui.propToEdit, let i = store.show.props.firstIndex(where: { $0.id == id }) {
            canvas(i)
        } else {
            grid
        }
    }

    private var props: [Prop] {
        let inSet = CollectionBar.visible(store.show.props, in: store.show.propCollections.first { $0.id == collection })
        return find.isEmpty ? inSet : inSet.filter { $0.name.localizedCaseInsensitiveContains(find) }
    }

    private var grid: some View {
        VStack(spacing: 0) {
            ComponentHeader(title: "Props", find: $find, findPrompt: "Find a prop") {
                if !store.show.propCollections.isEmpty {
                    FilterPills(items: [(UUID?.none, "All")] + store.show.propCollections.map { (Optional($0.id), $0.name) }, selection: $collection)
                }
            } new: {
                Button { newProp() } label: { Label("New prop", systemImage: "plus") }
                    .buttonStyle(.signalQuiet).font(Signal.sans(13, .semibold))
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    if store.show.props.isEmpty { EmptyNote(text: "No props yet. Make one with New prop, or drop a picture or video below.") }
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 220), spacing: 14)], spacing: 14) {
                        ForEach(props) { card($0) }
                    }
                    Text("Drop a picture or video here to make it a prop.")
                        .font(Signal.sans(12)).foregroundStyle(dropping ? Signal.ink : Signal.inkSubtle)
                        .frame(maxWidth: .infinity, minHeight: 48)
                        .overlay(RoundedRectangle(cornerRadius: 6).stroke(dropping ? Signal.accent : Signal.line, style: StrokeStyle(lineWidth: dropping ? 2 : 1, dash: [4])))
                        .dropDestination(for: SlideCommand.self) { items, _ in makeProps(items) } isTargeted: { dropping = $0 }
                }
                .padding(.horizontal, 24).padding(.bottom, 24)
            }
        }
        .onAppear { if ui.propToEdit.flatMap({ id in store.show.props.first { $0.id == id } }) == nil { ui.propToEdit = store.show.props.first?.id } }
    }

    /// A drawing of the prop, as the screens draw it.
    static func picture(_ p: Prop) -> some View {
        CanvasFit(background: .black) {
            ZStack(alignment: .topLeading) {
                ForEach(p.elements) { ElementView(element: $0, theme: Store.shared.defaultTheme, useThemeBox: false) }
            }
            .frame(width: canvasSize.width, height: canvasSize.height, alignment: .topLeading)
        }
        .aspectRatio(16 / 9, contentMode: .fit)
        .clipShape(RoundedRectangle(cornerRadius: 4))
    }

    static func summary(_ p: Prop) -> String {
        let objects = p.elements.isEmpty ? "Empty" : "\(p.elements.count) object\(p.elements.count == 1 ? "" : "s")"
        return objects + " · " + (p.autoClear.map { "clears after \(Int($0)) s" } ?? "stays up")
    }

    private func card(_ p: Prop) -> some View {
        let selected = ui.propToEdit == p.id
        let on = live.props.contains(p.id)
        return VStack(alignment: .leading, spacing: 8) {
            Self.picture(p)
            HStack(spacing: 6) {
                Text(p.name).font(Signal.sans(14, .semibold)).lineLimit(1)
                if on { Text("On air").font(Signal.sans(11, .semibold)).foregroundStyle(Signal.program) }
            }
            Text(Self.summary(p)).font(Signal.sans(12)).foregroundStyle(Signal.inkSubtle).lineLimit(1)
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: Signal.rMD).fill(selected ? Signal.accentSoft : Signal.surface))
        .overlay(RoundedRectangle(cornerRadius: Signal.rMD).stroke(selected ? Signal.accent : Signal.line, lineWidth: selected ? 1.5 : 1))
        .contentShape(Rectangle())
        .onTapGesture(count: 2) { ui.editProp(p.id, canvas: true) }
        .onTapGesture { ui.propToEdit = p.id }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
        .help("Click to pick it, double-click to open it in the editor")
        .contextMenu {
            Button("Open in editor") { ui.editProp(p.id, canvas: true) }
            Button("Duplicate") {
                var c = p; c.id = UUID(); c.name = ShowCreate.unique(p.name, store.show.props.map(\.name))
                store.editShow { $0.props.append(c) }
                ui.propToEdit = c.id
            }
            CollectionMembership(path: \.propCollections, itemID: p.id)
            Divider()
            Button("Delete", role: .destructive) { EditDelete.prop(p.id) }
        }
        .slideCommand(SlideCommand(title: p.name, actions: [.toggleProp(p.id)]))
    }

    /// The prop's canvas in the middle, with Back to the grid; its objects are inspected on the right.
    private func canvas(_ i: Int) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 12) {
                Button { ui.propCanvasOpen = false } label: { Label("All props", systemImage: "chevron.left").font(Signal.sans(13)) }
                    .buttonStyle(.signalLink).help("Back to the props")
                Text(store.show.props[i].name).font(Signal.sans(20, .semibold)).lineLimit(1)
                Spacer()
            }
            .padding(.horizontal, 24).padding(.top, 16).padding(.bottom, 10)
            ScrollView {
                PropCanvasEditor(prop: store.showBinding.props[i], selection: $ui.propSelection)
                    .padding(.horizontal, 24).padding(.bottom, 24)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private func newProp() {
        let p = Prop(name: ShowCreate.unique("New Prop", store.show.props.map(\.name)))
        store.editShow { $0.props.append(p) }
        if let c = collection { store.editShow { s in if let j = s.propCollections.firstIndex(where: { $0.id == c }) { s.propCollections[j].items.append(p.id) } } }
        ui.editProp(p.id, canvas: true)
    }

    /// Pictures and videos dropped from the media browser or Finder become props, in the collection on show.
    private func makeProps(_ items: [SlideCommand]) -> Bool {
        let media = items.compactMap(\.media).filter(MediaProps.canMake)
        guard !media.isEmpty else { return false }
        let into = collection
        Task { for m in media { await MediaProps.make(from: m, collection: into) } }
        return true
    }
}

// MARK: - Deleting

/// Deleting a timer, message or prop from Edit: off the screens first if it is up, then out of the library.
@MainActor
enum EditDelete {
    static func timer(_ id: UUID) {
        let live = Live.shared, ui = UIState.shared, store = Store.shared
        if live.timers[id]?.running == true { live.perform(.stopTimer(id)) }
        store.editShow { $0.timers.removeAll { $0.id == id } }
        if ui.timerToEdit == id { ui.timerToEdit = store.show.timers.first?.id }
    }
    static func message(_ id: UUID) {
        let live = Live.shared, ui = UIState.shared, store = Store.shared
        if live.message?.id == id || live.stageMessageID == id { live.perform(.hideMessage) }
        store.editShow { $0.messages.removeAll { $0.id == id } }
        if ui.messageToEdit == id { ui.messageToEdit = store.show.messages.first?.id }
    }
    static func prop(_ id: UUID) {
        let live = Live.shared, ui = UIState.shared, store = Store.shared
        if live.props.contains(id) { live.perform(.toggleProp(id)) }
        store.editShow { s in
            s.props.removeAll { $0.id == id }
            for i in s.propCollections.indices { s.propCollections[i].items.removeAll { $0 == id } }
        }
        if ui.propToEdit == id { ui.propToEdit = store.show.props.first?.id; ui.propCanvasOpen = false }
    }
}

// MARK: - Inspectors

/// The picked timer's settings: name, kind, length, overrun and cues.
struct TimerInspector: View {
    var ui = UIState.shared
    var store = Store.shared
    var body: some View {
        if let id = ui.timerToEdit, let i = store.show.timers.firstIndex(where: { $0.id == id }) {
            VStack(alignment: .leading, spacing: 14) {
                InspectorTitle(eyebrow: "Timer", title: store.show.timers[i].name)
                TimerEditor(timer: store.showBinding.timers[i])
                Hairline()
                TimerWhereItShows(timer: store.show.timers[i])
                DeleteButton(noun: "timer", name: store.show.timers[i].name) { EditDelete.timer(id) }
            }
            .id(id)
        } else {
            EmptyNote(text: "Pick a timer to change it, or make one with New timer.").padding(-14)
        }
    }
}

/// The picked message's settings: name, text and blanks, where it shows, and the style it picks.
struct MessageInspector: View {
    var ui = UIState.shared
    var store = Store.shared
    var body: some View {
        if ui.stagePhrasesPicked {
            StagePhrasesEditor()
        } else if let id = ui.messageToEdit, let i = store.show.messages.firstIndex(where: { $0.id == id }) {
            let m = store.show.messages[i]
            VStack(alignment: .leading, spacing: 14) {
                InspectorTitle(eyebrow: m.shows == .stage ? "Stage message" : m.shows == .both ? "Audience and stage message" : "Audience message", title: m.name)
                VStack(alignment: .leading, spacing: 6) {
                    Text("Shows on").font(Signal.sans(11)).foregroundStyle(Signal.inkMuted)
                    FilterPills(items: MessageDestination.allCases.map { ($0, $0.title) },
                                selection: Binding(get: { m.shows }, set: { d in
                                    store.editShow { s in if let j = s.messages.firstIndex(where: { $0.id == id }) { s.messages[j].destination = d == .audience ? nil : d } }
                                }))
                    Text(m.shows == .audience ? "The messages layer of the audience screens whose look shows messages."
                         : m.shows == .stage ? "The stage screens, as the stage message, in each stage layout's message box."
                         : "The audience screens' messages layer and the stage screens' message box.")
                        .font(Signal.sans(11)).foregroundStyle(Signal.inkSubtle).fixedSize(horizontal: false, vertical: true)
                }
                MessageEditor(message: store.showBinding.messages[i])
                DeleteButton(noun: "message", name: m.name) { EditDelete.message(id) }
            }
            .id(id)
        } else {
            EmptyNote(text: "Pick a message to change it, or make one with New.").padding(-14)
        }
    }
}

/// The picked prop's settings, or with its canvas open, the object picked on it.
struct PropInspector: View {
    @Bindable var ui = UIState.shared
    var store = Store.shared
    var body: some View {
        if let id = ui.propToEdit, let i = store.show.props.firstIndex(where: { $0.id == id }) {
            let p = store.show.props[i]
            if ui.propCanvasOpen, ui.propSelection.count == 1, let e = p.elements.firstIndex(where: { ui.propSelection.contains($0.id) }) {
                let eid = p.elements[e].id
                VStack(alignment: .leading, spacing: 14) {
                    InspectorTitle(eyebrow: "Object on \(p.name)", title: p.elements[e].kind.title)
                    ObjectInspector(element: store.showBinding.props[i].elements[e], theme: store.defaultTheme,
                                    onDelete: { store.editShow { s in if let j = s.props.firstIndex(where: { $0.id == id }) { s.props[j].elements.removeAll { $0.id == eid } } }; ui.propSelection = [] },
                                    onEditMedia: {}, previewBuild: {})
                }
                .id(eid)
            } else {
                settings(p, i)
            }
        } else {
            EmptyNote(text: "Pick a prop to change it, or make one with New prop.").padding(-14)
        }
    }

    private func settings(_ p: Prop, _ i: Int) -> some View {
        let prop = store.showBinding.props[i]
        return VStack(alignment: .leading, spacing: 14) {
            InspectorTitle(eyebrow: "Prop", title: p.name)
            VStack(alignment: .leading, spacing: 4) {
                Text("Name").font(Signal.sans(11)).foregroundStyle(Signal.inkMuted)
                TextField("Name", text: prop.name).textFieldStyle(.roundedBorder).accessibilityLabel("Prop name")
            }
            HStack(spacing: 6) {
                Toggle("Clears itself after", isOn: Binding(get: { p.autoClear != nil }, set: { prop.wrappedValue.autoClear = $0 ? 15 : nil }))
                    .toggleStyle(.checkbox)
                if p.autoClear != nil {
                    TextField("", value: Binding(get: { p.autoClear ?? 15 }, set: { prop.wrappedValue.autoClear = max(1, $0) }), format: .number)
                        .textFieldStyle(.roundedBorder).frame(width: 50).accessibilityLabel("Seconds")
                    Text("s").foregroundStyle(Signal.inkMuted)
                }
            }
            .font(Signal.sans(12))
            if !store.show.propCollections.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Collections").font(Signal.sans(11)).foregroundStyle(Signal.inkMuted)
                    FlowRow(spacing: 6) {
                        ForEach(store.show.propCollections) { c in
                            let on = c.items.contains(p.id)
                            Button {
                                store.editShow { s in
                                    guard let j = s.propCollections.firstIndex(where: { $0.id == c.id }) else { return }
                                    if on { s.propCollections[j].items.removeAll { $0 == p.id } } else { s.propCollections[j].items.append(p.id) }
                                }
                            } label: {
                                Text(c.name).font(Signal.sans(11, .semibold)).foregroundStyle(on ? Signal.accent : Signal.inkMuted)
                                    .padding(.horizontal, 10).frame(height: 22)
                                    .background(Capsule().fill(on ? Signal.accentSoft : Signal.surfaceRaised))
                            }
                            .buttonStyle(.plain)
                            .help(on ? "Take it out of \(c.name)" : "Put it in \(c.name)")
                        }
                    }
                }
            }
            if ui.propCanvasOpen {
                Button("Back to all props") { ui.propCanvasOpen = false }
            } else {
                Button("Open in editor") { ui.editProp(p.id, canvas: true) }
                    .help("Draw this prop: its canvas takes the middle")
            }
            VStack(alignment: .leading, spacing: 6) {
                Caps("Objects")
                if p.elements.isEmpty { Text("None yet. Open it in the editor to add some.").font(Signal.sans(12)).foregroundStyle(Signal.inkSubtle) }
                ForEach(p.elements) { e in
                    HStack(spacing: 8) {
                        Image(systemName: e.kind.icon).font(.system(size: 11)).foregroundStyle(Signal.inkMuted).frame(width: 16)
                        Text(e.kind == .text && !e.text.isEmpty ? e.text : e.kind.title).font(Signal.sans(12)).lineLimit(1)
                    }
                }
            }
            HStack(spacing: 4) {
                Text("Shows on screens whose look has Props on.").font(Signal.sans(11)).foregroundStyle(Signal.inkSubtle)
                Button("Looks in Design") { DesignWindow.open(.look(nil)) }.buttonStyle(.signalLink).font(Signal.sans(11))
            }
            DeleteButton(noun: "prop", name: p.name) { EditDelete.prop(p.id) }
        }
        .id(p.id)
    }
}

/// Delete…, asked first, at the foot of an inspector.
struct DeleteButton: View {
    var noun: String
    var name: String
    var action: () -> Void
    @State private var asking = false
    var body: some View {
        Button("Delete this \(noun)…", role: .destructive) { asking = true }
            .buttonStyle(.signalQuiet).font(Signal.sans(12))
            .padding(.top, 6)
            .confirmationDialog("Delete \(name)?", isPresented: $asking) {
                Button("Delete", role: .destructive, action: action)
            } message: { Text("Slides and macros that use this \(noun) skip it. Changes can take it back today.") }
    }
}

extension ElementKind {
    /// The kind of object, as an inspector names it.
    var title: String {
        switch self {
        case .text: "Text"
        case .image: "Picture"
        case .shape: "Shape"
        case .media: "Media"
        }
    }
    var icon: String {
        switch self {
        case .text: "textformat"
        case .image: "photo"
        case .shape: "square.on.circle"
        case .media: "film"
        }
    }
}
