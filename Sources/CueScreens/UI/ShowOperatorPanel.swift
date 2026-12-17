import SwiftUI
import AppKit

/// Show mode's operator tabs in the right column: Messages (with the stage message in its Stage card), Timers,
/// Props, Macros, Cameras (while camera control is on) and Sync, one at a time, under the output previews, in the operator's order (drag a tab to move
/// it). A nursery call, a countdown, a note to the band or a logo goes up from here; each is made and changed in its
/// own Edit tab. The church's Show profile locks a tab (greyed, with a lock and one line saying why); it never hides
/// one but Sync, which Show mode hides unless the church opens it. Next, Clear all and the F-keys work whatever is
/// locked.
struct ShowOperatorPanel: View {
    @Bindable var ui = UIState.shared
    var store = Store.shared
    var live = Live.shared

    var body: some View {
        VStack(spacing: 0) {
            Hairline()
            ShowTabBar(selection: $ui.showTab)
                .padding(.horizontal, 12).padding(.top, 10).padding(.bottom, 8)
            GateChips(gates: UIState.ShowTab.allCases.map(\.gate) + [.stage])
            // A tab that has left the row (Cameras, once camera control is off; Sync, once hidden) shows the first
            // tab in the row.
            let tab = ui.showTab.available ? ui.showTab : (UIState.ShowTab.visible.first ?? .messages)
            let locked = ui.gate(tab.gate) != .open
            Group {
                if tab == .cameras {
                    // The cameras scroll themselves, with Stop all camera movement held at the bottom.
                    ShowCamerasTab(locked: locked)
                } else if tab == .macros {
                    // The macros panel scrolls itself, with its search above the list.
                    VStack(spacing: 0) {
                        if locked { LockedNote(tab: tab).padding(.horizontal, 12).padding(.bottom, 4) }
                        OperatorPanel().disabled(locked).opacity(locked ? 0.55 : 1)
                    }
                } else {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 10) {
                            if locked { LockedNote(tab: tab) }
                            Group {
                                switch tab {
                                case .messages:
                                    ShowMessagesTab(locked: locked)
                                    // The stage message and layout, under the messages. The Show profile's Stage gate
                                    // locks or hides this card on its own.
                                    if ui.shows(.stage) {
                                        let stageLocked = ui.gate(.stage) != .open
                                        if stageLocked { LockedNote(gate: .stage) }
                                        ShowStageTab().disabled(stageLocked).opacity(stageLocked ? 0.55 : 1)
                                    }
                                case .timers: ShowTimersTab(locked: locked)
                                case .props: ShowPropsTab(locked: locked)
                                case .sync: SyncTool().disabled(locked)
                                case .macros, .cameras: EmptyView()
                                }
                            }
                        }
                        .padding(.horizontal, 12).padding(.bottom, 16)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .scrollIndicators(.visible)
                }
            }
            .frame(maxHeight: .infinity, alignment: .top)
        }
        .background(Signal.surface)
    }

    /// True while something from this tab is on the screens: its tab carries a red dot.
    @MainActor static func onAir(_ tab: UIState.ShowTab) -> Bool {
        let live = Live.shared
        switch tab {
        case .messages: return live.message != nil || live.stageMessage != nil
        case .timers: return live.timers.values.contains { $0.running }
        case .props: return !live.props.isEmpty
        case .macros, .sync: return false
        // A camera on air is the video input's, not this tab's: a dot here would be red all service.
        case .cameras: return false
        }
    }

    /// The audience screens whose live look shows this layer, by name: where a message or prop goes.
    @MainActor static func screens(showing layer: Layer) -> [String] {
        let store = Store.shared
        return store.show.screens.filter { s in
            s.enabled && s.role == .audience && store.liveLook(for: s.id).layers.contains(layer)
        }.map(\.name)
    }

    /// "Front Screens and Stream", "Front Screens, Stream and Lobby".
    static func joined(_ names: [String]) -> String {
        guard names.count > 1 else { return names.first ?? "" }
        return names.dropLast().joined(separator: ", ") + " and " + names.last!
    }
}

// MARK: - Tabs

/// The tabs as one segmented row, in the operator's order: a red dot while something from a tab is on air, a lock
/// when the Show profile locks it. Drag a tab onto another to move it; right-click for Reset tab order.
struct ShowTabBar: View {
    @Binding var selection: UIState.ShowTab
    @Bindable var ui = UIState.shared

    var body: some View {
        TabStrip(style: .segmented, tabs: UIState.ShowTab.visible, selection: $selection, title: \.rawValue,
                 locked: { ui.gate($0.gate) != .open }, onAir: { ShowOperatorPanel.onAir($0) },
                 help: { t in t.rawValue + (ui.gate(t.gate) != .open ? ": locked by the Show profile" : "")
                     + (ShowOperatorPanel.onAir(t) ? ". Something here is on air." : "") + ". Drag to reorder." },
                 dragKind: "showtab",
                 reorder: { m, t in ui.showTabOrder = TabOrder.move(m, onto: t, in: ui.showTabOrder) },
                 step: { t, d in
                     // Steps over a hidden Sync tab, so Move left and right always move it among those on show.
                     let shown = UIState.ShowTab.visible
                     guard let i = shown.firstIndex(of: t), shown.indices.contains(i + d) else { return }
                     ui.showTabOrder = TabOrder.move(t, onto: shown[i + d], in: ui.showTabOrder)
                 },
                 reset: { ui.showTabOrder = UIState.ShowTab.allCases })
    }
}

/// One line at the top of a locked tab saying why, and what still works.
struct LockedNote: View {
    var gate: ShowGate
    init(tab: UIState.ShowTab) { gate = tab.gate }
    init(gate: ShowGate) { self.gate = gate }

    static func reason(_ tab: UIState.ShowTab) -> String { reason(gate: tab.gate) }
    static func reason(gate: ShowGate) -> String {
        switch gate {
        case .messages: "A message on air stays up, and F6 still clears it."
        case .timers: "Running timers keep running."
        case .stage: "A stage message stays up until Edit mode clears it."
        case .overlays: "Props on air stay up, and F4 still clears them."
        case .macros: "Their keys still run them."
        case .cameras: "Stop all camera movement and Command-period still work, and slides still move the cameras."
        case .sync: "Slides keep following what Sync is set to follow."
        default: "What is on air stays up."
        }
    }

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "lock.fill").font(.system(size: 10)).foregroundStyle(Signal.inkMuted).padding(.top, 2)
            (Text(gate == .stage ? "Stage is locked by the Show profile. " : "Locked by the Show profile. ").font(Signal.sans(12, .semibold)) + Text(Self.reason(gate: gate)).font(Signal.sans(12)))
                .foregroundStyle(Signal.ink).fixedSize(horizontal: false, vertical: true)
        }
        .padding(10).frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: Signal.rMD).fill(Signal.surfaceRaised))
        .accessibilityElement(children: .combine)
    }
}

/// A card in the operator panel; a red edge while it is on air.
private struct PanelCard<Content: View>: View {
    var onAir = false
    @ViewBuilder var content: Content
    var body: some View {
        VStack(alignment: .leading, spacing: 8) { content }
            .padding(12).frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: Signal.rMD).fill(Signal.surfaceRaised.opacity(0.7)))
            .overlay(RoundedRectangle(cornerRadius: Signal.rMD).stroke(onAir ? Signal.program : .clear, lineWidth: 1.5))
    }
}

/// A quiet link that switches to Edit mode on the tab where this kind of thing is changed.
private struct EditLink: View {
    var title: String
    var help: String
    var open: @MainActor () -> Void
    var body: some View {
        Button(title) {
            Live.shared.perform(.showMode(false), source: "operator")
            open()
        }
        .buttonStyle(.plain).font(Signal.sans(12)).foregroundStyle(Signal.inkMuted)
        .help(help)
    }
}

// MARK: Messages

/// Each message as a card: its template, a box per blank, the full text as it will read, and one press
/// of Show to put it up. While it's on air the card is red, says where it is showing, and offers Hide (F6)
/// and Update text.
struct ShowMessagesTab: View {
    var locked = false
    var store = Store.shared
    var live = Live.shared
    @Bindable var ui = UIState.shared
    /// What was typed, kept in UI state so it survives switching tabs and modes.
    private var values: [UUID: [String: String]] {
        get { ui.messageValues }
        nonmutating set { ui.messageValues = newValue }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if store.show.messages.isEmpty {
                EmptyNote(text: "No messages yet. Make one below.").padding(-14)
            }
            ForEach(store.show.messages) { m in card(m) }
            if !locked { NewMessageCard() }
            EditLink(title: "Words, where it shows and style in Edit mode…", help: "Opens Edit mode's Messages tab, where messages are changed") {
                UIState.shared.editMessage(nil)
            }
            .padding(.top, 2)
        }
    }

    private func value(_ m: MessageDef, _ tok: String) -> String { values[m.id]?[tok] ?? m.start(tok) }
    private func filled(_ m: MessageDef) -> [String: String] {
        Dictionary(uniqueKeysWithValues: m.tokens.map { ($0, value(m, $0)) })
    }

    private func card(_ m: MessageDef) -> some View {
        let showing = live.message?.id == m.id || live.stageMessageID == m.id
        let missing = m.tokens.filter { value(m, $0).trimmingCharacters(in: .whitespaces).isEmpty }
        let whereTo = (m.shows.toAudience ? ShowOperatorPanel.screens(showing: .messages) : [])
            + (m.shows.toStage ? Store.shared.show.screens.filter { $0.enabled && $0.role == .stage }.map(\.name) : [])
        return PanelCard(onAir: showing) {
            HStack(spacing: 6) {
                Text(m.name).font(Signal.sans(13, .semibold)).lineLimit(1)
                if m.shows != .audience {
                    Text(m.shows == .stage ? "Stage" : "Audience and stage").font(Signal.sans(10, .medium)).foregroundStyle(Signal.inkSubtle)
                }
            }
            if showing {
                HStack(spacing: 4) {
                    Circle().fill(Signal.program).frame(width: 6, height: 6)
                    Text("On air" + (whereTo.isEmpty ? "" : " · " + whereTo.joined(separator: ", ")))
                        .font(Signal.sans(11, .semibold)).foregroundStyle(Signal.program).lineLimit(2)
                }
            }
            Text(m.template.replacingOccurrences(of: #"=[^}]*\}"#, with: "}", options: .regularExpression))
                .font(Signal.sans(11)).foregroundStyle(Signal.inkSubtle).lineLimit(2)
            ForEach(m.tokens, id: \.self) { tok in
                VStack(alignment: .leading, spacing: 4) {
                    Text(tok).font(Signal.sans(11)).foregroundStyle(Signal.inkMuted)
                    TextField(tok == "Child" ? "Check-in number or name" : tok,
                              text: Binding(get: { value(m, tok) }, set: { values[m.id, default: [:]][tok] = $0 }))
                        .textFieldStyle(.roundedBorder)
                        .onSubmit { if missing.isEmpty { live.perform(.showMessage(m.id, filled(m))) } }
                        .accessibilityLabel("\(m.name), \(tok)")
                }
            }
            // The whole message as it will read: typed words bold, blanks still to fill in blue.
            Text(MessagePreview.text(m, filled(m))).font(Signal.sans(12)).lineLimit(3)
                .padding(8).frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: Signal.rSM).fill(Signal.surfaceSunken))
                .accessibilityLabel("Preview: \(m.render(filled(m)))")
            HStack(spacing: 8) {
                if showing {
                    keyed("Hide", "F6") { live.perform(.hideMessage) }
                        .help("Take this message off the screens (F6)")
                    keyed("Update text", nil, primary: false) { live.perform(.showMessage(m.id, filled(m))) }
                        .help("Put the text above on the screens in place of what's showing")
                } else {
                    keyed("Show", nil, primary: missing.isEmpty) { live.perform(.showMessage(m.id, filled(m))) }
                        .disabled(!missing.isEmpty)
                        .help(missing.isEmpty ? "Show this message on the screens now" : "Fill in \(missing.joined(separator: ", ")) first")
                    Text(!missing.isEmpty ? "Type \(missing.count == 1 && missing[0] == "Child" ? "a check-in number" : missing.joined(separator: ", ").lowercased())"
                         : whereTo.isEmpty ? "No screen shows messages in this look" : "Goes to " + ShowOperatorPanel.joined(whereTo))
                        .font(Signal.sans(11)).foregroundStyle(Signal.inkSubtle).lineLimit(1)
                }
            }
        }
        .slideCommand(SlideCommand(title: "Show \(m.name)", actions: [.showMessage(m.id, values[m.id] ?? [:])]))
    }

    /// A rounded button with an optional key printed on it; white when it's the one thing to press.
    private func keyed(_ title: String, _ key: String?, primary: Bool = true, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Text(title).font(Signal.sans(12, .semibold))
                if let key { KeyCap(key) }
            }
            .foregroundStyle(primary ? Signal.onAction : Signal.inkMuted)
            .padding(.horizontal, 12).frame(height: 26)
            .background(Capsule().fill(primary ? Signal.action : Signal.surfaceRaised))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }
}

/// A message's text with what was typed in bold and blanks left as {Name} in the link colour.
enum MessagePreview {
    private static let field = try! NSRegularExpression(pattern: "\\{([^}]+)\\}")

    @MainActor static func text(_ m: MessageDef, _ values: [String: String]) -> AttributedString {
        var out = AttributedString()
        let s = m.template as NSString
        var at = 0
        for match in field.matches(in: m.template, range: NSRange(location: 0, length: s.length)) {
            if match.range.location > at { out += AttributedString(s.substring(with: NSRange(location: at, length: match.range.location - at))) }
            let raw = s.substring(with: match.range(at: 1))
            let name = raw.split(separator: "=", maxSplits: 1).first.map(String.init) ?? raw
            if m.tokens.contains(name) {
                let v = values[name] ?? ""
                if v.trimmingCharacters(in: .whitespaces).isEmpty {
                    var a = AttributedString("{\(name)}"); a.foregroundColor = Signal.accent; out += a
                } else {
                    var a = AttributedString(v); a.font = Signal.sans(12, .bold); out += a
                }
            } else {
                // A live token ({time}, {timer:Name}) reads as it will on the screens.
                out += AttributedString(MessageDef(name: "", template: "{\(raw)}").render([:]))
            }
            at = match.range.location + match.range.length
        }
        if at < s.length { out += AttributedString(s.substring(from: at)) }
        return out
    }
}

// MARK: Timers

/// Each timer as a card: its time large, how far a countdown has gone, Start or Pause, Reset, +1 min on a
/// countdown, and which screens show it.
struct ShowTimersTab: View {
    var locked = false
    var store = Store.shared
    var live = Live.shared
    @Bindable var ui = UIState.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if store.show.timers.isEmpty {
                EmptyNote(text: "No timers yet. Make one below.").padding(-14)
            }
            ForEach(store.show.timers) { card($0) }
            if !locked { NewTimerCard() }
            EditLink(title: "Cues and overrun in Edit mode…", help: "Opens Edit mode's Timers tab, where timers are changed") {
                UIState.shared.editTimer(nil)
            }
            .padding(.top, 2)
        }
    }

    private func kindText(_ t: TimerDef) -> String {
        switch t.kind {
        case .countdown: "Countdown · " + Live.format(seconds: t.duration)
        case .countdownToTime: "Counts to " + t.target.formatted(date: .omitted, time: .shortened)
        case .elapsed: "Counts up"
        case .toNextService: "Counts to the next service"
        }
    }

    private func card(_ t: TimerDef) -> some View {
        let v = live.timerValue(t.id)
        let run = live.timers[t.id]
        let running = run?.running ?? false
        let started = running || (run?.banked ?? 0) != 0
        let shownOn = ShowTimersTab.screens(showing: t.id)
        return PanelCard {
            HStack(alignment: .firstTextBaseline) {
                Text(t.name).font(Signal.sans(13, .semibold)).lineLimit(1)
                Spacer()
                Text(kindText(t)).font(Signal.sans(11)).foregroundStyle(Signal.inkSubtle).lineLimit(1)
            }
            if t.kind == .countdown, t.duration > 0 {
                GeometryReader { g in
                    ZStack(alignment: .leading) {
                        Capsule().fill(Signal.surfaceSunken)
                        Capsule().fill(Signal.preview).frame(width: g.size.width * CGFloat(min(1, max(0, 1 - v / t.duration))))
                    }
                }
                .frame(height: 3)
            }
            HStack(alignment: .firstTextBaseline) {
                Text(Live.format(seconds: v)).font(Signal.sans(28, .semibold).monospacedDigit())
                    .foregroundStyle(v < 0 ? Signal.program : Signal.ink)
                Spacer()
                Text(running ? "Running" + (shownOn.isEmpty ? "" : " · on " + ShowOperatorPanel.joined(shownOn))
                     : started ? "Paused" : "Ready")
                    .font(Signal.sans(11)).foregroundStyle(Signal.inkMuted).lineLimit(1)
            }
            HStack(spacing: 6) {
                PillButton(title: running ? "Pause" : "Start", prominent: !running) {
                    live.perform(running ? .stopTimer(t.id) : .startTimer(t.id))
                }
                .help(running ? "Pause this timer" : "Start this timer")
                PillButton(title: "Reset") { live.perform(.resetTimer(t.id)) }
                    .help("Put this timer back to its starting time")
                if t.kind == .countdown {
                    PillButton(title: "+1 min") { Live.shared.addTime(to: t.id, minutes: 1) }
                        .help("One more minute on this countdown")
                }
            }
            if !shownOn.isEmpty {
                HStack(spacing: 6) {
                    Text("Shown on").font(Signal.sans(11)).foregroundStyle(Signal.inkSubtle)
                    ForEach(shownOn, id: \.self) { n in
                        Text(n).font(Signal.sans(11)).foregroundStyle(Signal.accent)
                            .padding(.horizontal, 7).frame(height: 20)
                            .background(Capsule().fill(Signal.accentSoft))
                    }
                }
            }
        }
        .slideCommand(SlideCommand(title: "Start \(t.name)", actions: [.startTimer(t.id)]))
    }

    /// Stage screens whose layout shows this timer (a timer item with no timer picked shows the first).
    @MainActor static func screens(showing id: UUID) -> [String] {
        let store = Store.shared
        let first = store.show.timers.first?.id
        return store.show.screens.filter { s in
            guard s.enabled, s.role == .stage, let l = store.stageLayout(store.stageLayoutID(for: s)) else { return false }
            return l.items.contains { $0.kind == .timer && ($0.timerID ?? first) == id }
        }.map(\.name)
    }
}

// MARK: New message and timer

/// Making a message or a timer from Show mode, so a nursery call nobody planned for doesn't mean leaving Show
/// mode. The rest (a message's look and place, a timer's cues) stays in Edit mode, with the defaults Edit uses.
enum ShowCreate {
    /// A new message from its text; words in {braces} are the blanks typed in when it goes up. Nil without text.
    @MainActor @discardableResult
    static func message(name: String, text: String) -> MessageDef? {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return nil }
        let n = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let m = MessageDef(name: n.isEmpty ? unique("Message", Store.shared.show.messages.map(\.name)) : n, template: t,
                           styleID: Store.shared.show.newMessageStyleID)
        Store.shared.editShow { $0.messages.append(m) }
        return m
    }

    /// A new timer: a countdown of `minutes`, one that counts to `at` (today's time of day), or one that counts up.
    @MainActor @discardableResult
    static func timer(name: String, kind: TimerKind, minutes: Double = 5, at: Date = Date()) -> TimerDef? {
        guard kind != .countdown || minutes > 0 else { return nil }
        let n = name.trimmingCharacters(in: .whitespacesAndNewlines)
        var t = TimerDef(name: n.isEmpty ? unique("Timer", Store.shared.show.timers.map(\.name)) : n, kind: kind)
        if kind == .countdown { t.duration = (minutes * 60).rounded() }
        if kind == .countdownToTime { t.target = at }
        Store.shared.editShow { $0.timers.append(t) }
        return t
    }

    /// "Message", or "Message 2" and on when that name is taken.
    static func unique(_ base: String, _ taken: [String]) -> String {
        let used = Set(taken.map { $0.lowercased() })
        if !used.contains(base.lowercased()) { return base }
        var i = 2
        while used.contains("\(base) \(i)".lowercased()) { i += 1 }
        return "\(base) \(i)"
    }
}

/// "New message" at the foot of the Messages tab, opening into a name and the text, then Add.
struct NewMessageCard: View {
    @State private var open = false
    @State private var name = ""
    @State private var text = ""

    var body: some View {
        if !open {
            PillButton(title: "New message") { open = true }
                .help("Make a message here, without leaving Show mode")
        } else {
            PanelCard {
                Text("New message").font(Signal.sans(13, .semibold))
                TextField("Name, such as Nursery", text: $name).textFieldStyle(.roundedBorder)
                    .accessibilityLabel("New message name")
                TextField("{Child}, please come to the nursery", text: $text, axis: .vertical)
                    .lineLimit(1...3).textFieldStyle(.roundedBorder)
                    .onSubmit(add)
                    .accessibilityLabel("New message text")
                Text("Words in {braces} are blanks you fill in when it goes up.")
                    .font(Signal.sans(11)).foregroundStyle(Signal.inkSubtle)
                HStack(spacing: 6) {
                    PillButton(title: "Add", prominent: true, action: add)
                        .disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    PillButton(title: "Cancel", quiet: true) { reset() }
                }
            }
        }
    }

    private func add() {
        guard ShowCreate.message(name: name, text: text) != nil else { return }
        reset()
    }
    private func reset() { open = false; name = ""; text = "" }
}

/// "New timer" at the foot of the Timers tab: a name, a countdown's minutes or the time to count to, then Add.
struct NewTimerCard: View {
    enum Kind: String, CaseIterable { case countdown = "Countdown", toTime = "To a time", up = "Count up" }
    @State private var open = false
    @State private var name = ""
    @State private var kind = Kind.countdown
    @State private var minutes = 5
    @State private var at = Date().addingTimeInterval(600)

    var body: some View {
        if !open {
            PillButton(title: "New timer") { open = true }
                .help("Make a timer here, without leaving Show mode")
        } else {
            PanelCard {
                Text("New timer").font(Signal.sans(13, .semibold))
                TextField("Name, such as Service start", text: $name).textFieldStyle(.roundedBorder)
                    .accessibilityLabel("New timer name")
                Picker("Kind", selection: $kind) {
                    ForEach(Kind.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented).labelsHidden()
                switch kind {
                case .countdown:
                    Stepper(value: $minutes, in: 1...180) {
                        Text("\(minutes) min").font(Signal.sans(12).monospacedDigit())
                    }
                    .accessibilityLabel("Minutes")
                case .toTime:
                    DatePicker("Counts to", selection: $at, displayedComponents: .hourAndMinute)
                        .font(Signal.sans(12))
                case .up:
                    Text("Counts up from when it starts.").font(Signal.sans(11)).foregroundStyle(Signal.inkSubtle)
                }
                HStack(spacing: 6) {
                    PillButton(title: "Add", prominent: true, action: add)
                    PillButton(title: "Cancel", quiet: true) { reset() }
                }
            }
        }
    }

    private func add() {
        let k: TimerKind = switch kind { case .countdown: .countdown; case .toTime: .countdownToTime; case .up: .elapsed }
        guard ShowCreate.timer(name: name, kind: k, minutes: Double(minutes), at: at) != nil else { return }
        reset()
    }
    private func reset() { open = false; name = ""; kind = .countdown; minutes = 5 }
}

// MARK: Stage

/// A note to the band and speaker on the stage screens, and the stage layout up now.
struct ShowStageTab: View {
    var store = Store.shared
    var live = Live.shared
    @State private var text = ""

    var body: some View {
        // One Stage card: the stage layout in its header (a menu per stage screen when there are several), then the
        // message to the band and speaker.
        let stages = store.show.screens.filter { $0.enabled && $0.role == .stage }
        let layouts = !stages.isEmpty && !store.show.stageLayouts.isEmpty
        PanelCard(onAir: live.stageMessage != nil) {
            HStack(spacing: 8) {
                Text("Stage").font(Signal.sans(13, .semibold))
                if let up = live.stageMessage {
                    Text("On air").font(Signal.sans(11, .semibold)).foregroundStyle(Signal.program)
                        .help("Showing: \(up)")
                }
                Spacer()
                if layouts, stages.count == 1 { layoutMenu(stages[0]) }
            }
            if layouts, stages.count > 1 {
                ForEach(stages) { s in
                    HStack {
                        Text(s.name).font(Signal.sans(12)).foregroundStyle(Signal.inkMuted).lineLimit(1)
                        Spacer()
                        layoutMenu(s)
                    }
                }
            }
            TextField("Message to the band and speaker", text: $text, axis: .vertical)
                .textFieldStyle(.roundedBorder).lineLimit(2...4)
                .onSubmit { send() }
            HStack(spacing: 6) {
                PillButton(title: "Send to Stage", prominent: true) { send() }
                    .disabled(text.trimmingCharacters(in: .whitespaces).isEmpty)
                    .help("Show this message on the stage screens")
                PillButton(title: "Clear") { live.perform(.hideStageMessage) }
                    .disabled(live.stageMessage == nil)
                    .help("Take the message off the stage screens")
            }
            FlowRow(spacing: 6) {
                // The library's quick phrases (Edit, Messages, Quick phrases).
                ForEach(Array(store.show.stagePhrases.enumerated()), id: \.offset) { _, q in
                    Button(q) { text = q; live.perform(.stageMessage(q)) }
                        .buttonStyle(.plain).font(Signal.sans(11)).foregroundStyle(Signal.accent)
                        .padding(.horizontal, 8).frame(height: 22)
                        .background(Capsule().fill(Signal.accentSoft))
                        .help("Send “\(q)” to the stage screens")
                        .slideCommand(SlideCommand(title: "Stage: \(q)", actions: [.stageMessage(q)]))
                }
            }
        }
    }

    /// "Layout: Band ⌄": puts another stage layout on a stage screen until the next look.
    private func layoutMenu(_ s: ScreenConfig) -> some View {
        let current = store.stageLayout(store.stageLayoutID(for: s))
        let shows = current.map { ". Shows " + $0.items.map(\.kind.title).uniqued().prefix(5).joined(separator: ", ") } ?? ""
        return Menu {
            ForEach(store.show.stageLayouts) { l in
                Button(l.name) { live.perform(.setStageLayout(screen: s.id, layout: l.id)) }
            }
        } label: {
            Text("Layout: \(current?.name ?? "None")").font(Signal.sans(12))
        }
        .menuStyle(.borderlessButton).fixedSize()
        .help("Put another stage layout on \(s.name) until the next look" + shows)
    }

    private func send() {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return }
        live.perform(.stageMessage(t))
    }
}

private extension Array where Element: Hashable {
    func uniqued() -> [Element] { var seen = Set<Element>(); return filter { seen.insert($0).inserted } }
}

// MARK: Props

/// Each prop as a row: a picture of it, its name, On air while it's up, and Show or Hide. Clear props (F4)
/// under them takes every one down, and works even when the tab is locked.
struct ShowPropsTab: View {
    var locked = false
    var store = Store.shared
    var live = Live.shared
    var ui = UIState.shared
    @State private var collection: UUID?
    @State private var dropping = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if store.show.props.isEmpty {
                EmptyNote(text: "No props yet. Make them in Edit mode's Props tab.").padding(-14)
            }
            Group {
                if !store.show.propCollections.isEmpty {
                    CollectionBar(noun: "props", path: \.propCollections, selected: $collection)
                }
                let current = store.show.propCollections.first { $0.id == collection }
                ForEach(CollectionBar.visible(store.show.props, in: current)) { row($0) }
            }
            .disabled(locked).opacity(locked ? 0.55 : 1)
            if !store.show.props.isEmpty {
                Button { live.perform(.clear(.props)) } label: {
                    HStack(spacing: 5) {
                        Text("Clear props").font(Signal.sans(12, .semibold))
                        KeyCap("F4")
                    }
                    .foregroundStyle(live.props.isEmpty ? Signal.inkMuted : Signal.ink)
                    .padding(.horizontal, 12).frame(height: 26)
                    .background(Capsule().fill(Signal.surfaceRaised))
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .help("Take every prop off the screens (F4)")
            }
            EditLink(title: "Make and change props in Edit mode…", help: "Opens Edit mode's Props tab, where props are made and drawn") {
                UIState.shared.editProp(nil)
            }
            .padding(.top, 2)
        }
    }

    private func row(_ p: Prop) -> some View {
        let on = live.props.contains(p.id)
        return HStack(spacing: 10) {
            CanvasFit(background: .black) {
                ZStack(alignment: .topLeading) {
                    ForEach(p.elements) { ElementView(element: $0, theme: store.defaultTheme, useThemeBox: false) }
                }
                .frame(width: canvasSize.width, height: canvasSize.height, alignment: .topLeading)
            }
            .aspectRatio(16 / 9, contentMode: .fit)
            .frame(width: 64)
            .clipShape(RoundedRectangle(cornerRadius: 3))
            VStack(alignment: .leading, spacing: 2) {
                Text(p.name).font(Signal.sans(13, .semibold)).lineLimit(1)
                if on {
                    HStack(spacing: 4) {
                        Circle().fill(Signal.program).frame(width: 6, height: 6)
                        Text("On air").font(Signal.sans(11, .semibold)).foregroundStyle(Signal.program)
                    }
                } else if let a = p.autoClear {
                    Text("Takes itself down after \(Int(a)) s").font(Signal.sans(11)).foregroundStyle(Signal.inkSubtle)
                }
            }
            Spacer(minLength: 4)
            PillButton(title: on ? "Hide" : "Show", prominent: !on) { live.perform(.toggleProp(p.id)) }
                .fixedSize()
                .help(on ? "Take \(p.name) off the screens" : "Put \(p.name) on the screens")
        }
        .padding(8)
        .background(RoundedRectangle(cornerRadius: Signal.rMD).fill(Signal.surfaceRaised.opacity(0.7)))
        .overlay(RoundedRectangle(cornerRadius: Signal.rMD).stroke(on ? Signal.program : .clear, lineWidth: 1.5))
        .contextMenu { CollectionMembership(path: \.propCollections, itemID: p.id) }
        .slideCommand(SlideCommand(title: p.name, actions: [.toggleProp(p.id)]))
    }
}
