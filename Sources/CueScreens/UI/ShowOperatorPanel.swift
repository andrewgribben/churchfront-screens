import SwiftUI
import AppKit

/// Show mode's right column: the screens in a short strip across the top, the sound meter, then the
/// operator panel, one tab at a time: Messages, Timers, Stage, Props and Macros. A nursery call, a
/// countdown, a note to the band or a logo goes up without leaving Show mode. The church's Show profile
/// locks a tab in place (greyed, with a lock and one line saying why); it never hides one, so a volunteer
/// always finds the same five tabs. Next, Clear all and the F-keys work whatever is locked.
struct ShowOperatorPanel: View {
    @Bindable var ui = UIState.shared
    var store = Store.shared
    var live = Live.shared
    @AppStorage("mixerOpen") private var mixerOpen = false

    var body: some View {
        VStack(spacing: 0) {
            OutputStrip()
            Hairline()
            ShowMeterBar(mixerOpen: $mixerOpen)
            if mixerOpen { Hairline(); MixerPanel() }
            Hairline()
            ShowTabBar(selection: $ui.showTab)
                .padding(.horizontal, 12).padding(.top, 10).padding(.bottom, 8)
            GateChips(gates: UIState.ShowTab.allCases.map(\.gate))
            let tab = ui.showTab
            let locked = ui.gate(tab.gate) != .open
            Group {
                if tab == .macros {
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
                                case .messages: ShowMessagesTab(locked: locked)
                                case .timers: ShowTimersTab(locked: locked)
                                case .stage: ShowStageTab()
                                case .props: ShowPropsTab(locked: locked)
                                case .macros: EmptyView()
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
        case .messages: return live.message != nil
        case .timers: return live.timers.values.contains { $0.running }
        case .stage: return live.stageMessage != nil
        case .props: return !live.props.isEmpty
        case .macros: return false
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

// MARK: - Outputs

/// Every screen as a small tile in one row, in the screen order, each at its own shape, with a red
/// edge while it puts something out. A screen can be left out from the menu; more than fit scroll.
struct OutputStrip: View {
    var store = Store.shared
    var live = Live.shared
    /// Screens left out, by id (shared with the older stacked multiview's setting).
    @AppStorage("multiviewHidden") private var hiddenRaw = ""

    private var hidden: Set<String> { Set(hiddenRaw.split(separator: ",").map(String.init)) }
    private var screens: [ScreenConfig] { store.show.screens.filter(\.enabled) }
    private var shown: [ScreenConfig] { screens.filter { !hidden.contains($0.id.uuidString) } }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Text("Outputs").font(Signal.sans(13, .semibold))
                Spacer()
                let on = screens.filter { $0.output != .none && live.showScreens }.count
                Text(live.showScreens ? "\(on) on" : "Outputs off").font(Signal.sans(12))
                    .foregroundStyle(live.showScreens ? Signal.inkMuted : Signal.program)
                screenPicker
            }
            GeometryReader { g in
                let n = CGFloat(max(1, shown.count))
                let tile = max(110, (g.size.width - 8 * (n - 1)) / n)
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(alignment: .top, spacing: 8) {
                        ForEach(shown) { s in self.tile(s).frame(width: tile) }
                        if shown.isEmpty {
                            Text("Every screen is left out. Pick screens from the menu.")
                                .font(Signal.sans(11)).foregroundStyle(Signal.inkSubtle)
                        }
                    }
                }
            }
            .frame(height: 82)
        }
        .padding(.horizontal, 14).padding(.top, 12).padding(.bottom, 10)
    }

    private func tile(_ s: ScreenConfig) -> some View {
        let onAir = Self.showsSomething(s)
        return VStack(alignment: .leading, spacing: 4) {
            Color.black
                .overlay(ScreenComposite(screenID: s.id).aspectRatio(s.previewAspect, contentMode: .fit))
                .frame(height: 60)
                .clipShape(RoundedRectangle(cornerRadius: 3))
                .overlay(RoundedRectangle(cornerRadius: 3).stroke(onAir ? Signal.program : Signal.line, lineWidth: onAir ? 1.5 : 1))
            HStack(spacing: 4) {
                Text(s.name).font(Signal.sans(11, .semibold)).lineLimit(1)
                Spacer(minLength: 2)
                Text(s.output == .none ? "Off" : (live.showScreens ? "On" : "Off")).font(Signal.sans(10))
                    .foregroundStyle(Signal.inkSubtle)
            }
        }
        .help("\(s.name)" + (onAir ? ": on air" : ""))
        .contextMenu {
            Button("Leave out of Outputs") { toggle(s) }
            Divider()
            ScreenOrder.menu(s.id)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(s.name) output" + (onAir ? ", on air" : ""))
    }

    /// On air only when this screen puts something out: one of the layers its look shows has something
    /// up (a lower-third look ignores an empty slide), or for a stage screen, a slide is live.
    @MainActor static func showsSomething(_ s: ScreenConfig) -> Bool {
        let store = Store.shared, live = Live.shared
        guard live.showScreens, s.output != .none else { return false }
        if s.role == .stage { return live.currentSlide != nil }
        let look = store.liveLook(for: s.id)
        let l = look.layers
        if l.contains(.media) {
            if live.media != nil || (live.logo && store.show.logo != nil) { return true }
            if let c = store.mediaCanvas(forScreen: s.id), live.canvasMedia[c.id] != nil { return true }
        }
        if live.bottomPicture(forScreen: s.id) != nil { return true }
        if ShownSlide.live(look: look) != nil { return true }
        if l.contains(.announcements), live.announcement != nil { return true }
        if l.contains(.props), !live.props.isEmpty { return true }
        if l.contains(.messages), live.message != nil { return true }
        return false
    }

    private var screenPicker: some View {
        Menu {
            Section("Show in Outputs") {
                ForEach(screens) { s in
                    Toggle(s.name, isOn: Binding(get: { !hidden.contains(s.id.uuidString) }, set: { _ in toggle(s) }))
                }
            }
            Divider()
            Button("Show every screen") { hiddenRaw = "" }
        } label: {
            Image(systemName: "rectangle.stack").font(.system(size: 11, weight: .semibold)).foregroundStyle(Signal.inkMuted)
        }
        .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
        .help("Which screens show here, in the screen order")
    }

    private func toggle(_ s: ScreenConfig) {
        var h = hidden
        let id = s.id.uuidString
        if h.contains(id) { h.remove(id) } else { h.insert(id) }
        hiddenRaw = h.sorted().joined(separator: ",")
    }
}

/// The sound going out, as one slim meter, with the mixer behind its button.
struct ShowMeterBar: View {
    @Binding var mixerOpen: Bool
    var deck = AudioDeck.shared

    var body: some View {
        let lv: (Float, Float) = deck.mainMuted ? (-80, -80) : deck.levels
        HStack(spacing: 8) {
            Text("Out").font(Signal.sans(10, .semibold)).foregroundStyle(Signal.inkSubtle)
            HMeter(levels: lv)
            Button { withAnimation(.easeOut(duration: 0.15)) { mixerOpen.toggle() } } label: {
                Image(systemName: "slider.vertical.3").font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(mixerOpen ? Signal.accent : Signal.inkMuted).frame(width: 22, height: 22).contentShape(Rectangle())
            }
            .buttonStyle(.plain).help(mixerOpen ? "Hide the mixer" : "Show the mixer")
        }
        .padding(.horizontal, 14).frame(height: 30)
        .onAppear { deck.startMeter() }
        .help("Sound going out: music, slide audio and videos")
    }
}

// MARK: - Tabs

/// The five tabs as one segmented row: a red dot while something from a tab is on air, a lock when
/// the Show profile locks it.
struct ShowTabBar: View {
    @Binding var selection: UIState.ShowTab
    var ui = UIState.shared
    var live = Live.shared

    var body: some View {
        HStack(spacing: 2) {
            ForEach(UIState.ShowTab.allCases) { t in
                let on = selection == t
                let locked = ui.gate(t.gate) != .open
                Button { selection = t } label: {
                    HStack(spacing: 4) {
                        if locked { Image(systemName: "lock.fill").font(.system(size: 8)).foregroundStyle(Signal.inkSubtle) }
                        Text(t.rawValue).font(Signal.sans(11.5, on ? .semibold : .regular)).lineLimit(1).minimumScaleFactor(0.75)
                    }
                    .foregroundStyle(on ? Signal.ink : Signal.inkMuted)
                    .frame(maxWidth: .infinity).frame(height: 26)
                    .background(RoundedRectangle(cornerRadius: Signal.rSM).fill(on ? Signal.surfaceRaised : .clear))
                    .overlay(alignment: .topTrailing) {
                        if ShowOperatorPanel.onAir(t) {
                            Circle().fill(Signal.program).frame(width: 6, height: 6).padding(.top, 3).padding(.trailing, 5)
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(t.rawValue + (locked ? ": locked by the Show profile" : "") + (ShowOperatorPanel.onAir(t) ? ". Something here is on air." : ""))
                .accessibilityLabel(t.rawValue + (locked ? ", locked" : ""))
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .padding(3)
        .background(RoundedRectangle(cornerRadius: Signal.rSM + 2).fill(Signal.surfaceSunken))
    }
}

/// One line at the top of a locked tab saying why, and what still works.
struct LockedNote: View {
    var tab: UIState.ShowTab

    static func reason(_ tab: UIState.ShowTab) -> String {
        switch tab {
        case .messages: "A message on air stays up, and F6 still clears it."
        case .timers: "Running timers keep running."
        case .stage: "A stage message stays up until Edit mode clears it."
        case .props: "Props on air stay up, and F4 still clears them."
        case .macros: "Number keys 1 to 9 still run them."
        }
    }

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "lock.fill").font(.system(size: 10)).foregroundStyle(Signal.inkMuted).padding(.top, 2)
            (Text("Locked by the Show profile. ").font(Signal.sans(12, .semibold)) + Text(Self.reason(tab)).font(Signal.sans(12)))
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

/// A quiet link that switches to Edit mode where this kind of thing is changed: a timer or message in the
/// Timers and messages workspace, a prop in Design.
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
            EditLink(title: "Style and position in Edit mode…", help: "Opens Edit mode, Timers and messages, where messages are changed") {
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
        let showing = live.message?.id == m.id
        let missing = m.tokens.filter { value(m, $0).trimmingCharacters(in: .whitespaces).isEmpty }
        let whereTo = ShowOperatorPanel.screens(showing: .messages)
        return PanelCard(onAir: showing) {
            Text(m.name).font(Signal.sans(13, .semibold)).lineLimit(1)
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

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if store.show.timers.isEmpty {
                EmptyNote(text: "No timers yet. Make one below.").padding(-14)
            }
            ForEach(store.show.timers) { card($0) }
            if !locked { NewTimerCard() }
            EditLink(title: "Cues and overrun in Edit mode…", help: "Opens Edit mode, Timers and messages, where timers are changed") {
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
        let m = MessageDef(name: n.isEmpty ? unique("Message", Store.shared.show.messages.map(\.name)) : n, template: t)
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
        VStack(alignment: .leading, spacing: 10) {
            PanelCard(onAir: live.stageMessage != nil) {
                HStack {
                    Text("Stage message").font(Signal.sans(13, .semibold))
                    Spacer()
                    if let up = live.stageMessage {
                        Text("On air").font(Signal.sans(11, .semibold)).foregroundStyle(Signal.program)
                            .help("Showing: \(up)")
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
                    ForEach(["Wrap it up", "Two minutes", "Go to chorus", "Stretch", "Watch me"], id: \.self) { q in
                        Button(q) { text = q; live.perform(.stageMessage(q)) }
                            .buttonStyle(.plain).font(Signal.sans(11)).foregroundStyle(Signal.accent)
                            .padding(.horizontal, 8).frame(height: 22)
                            .background(Capsule().fill(Signal.accentSoft))
                            .help("Send “\(q)” to the stage screens")
                            .slideCommand(SlideCommand(title: "Stage: \(q)", actions: [.stageMessage(q)]))
                    }
                }
            }
            let stages = store.show.screens.filter { $0.enabled && $0.role == .stage }
            if !stages.isEmpty, !store.show.stageLayouts.isEmpty {
                PanelCard {
                    ForEach(stages) { s in
                        let current = store.stageLayout(store.stageLayoutID(for: s))
                        HStack {
                            Text("Layout on \(s.name)").font(Signal.sans(13, .semibold)).lineLimit(1)
                            Spacer()
                            Menu {
                                ForEach(store.show.stageLayouts) { l in
                                    Button(l.name) { live.perform(.setStageLayout(screen: s.id, layout: l.id)) }
                                }
                            } label: {
                                Text(current?.name ?? "None").font(Signal.sans(12))
                            }
                            .menuStyle(.borderlessButton).fixedSize()
                            .help("Put another stage layout on \(s.name) until the next look")
                        }
                        if let current {
                            Text(current.items.map(\.kind.title).uniqued().prefix(5).joined(separator: ", "))
                                .font(Signal.sans(11)).foregroundStyle(Signal.inkSubtle).lineLimit(2)
                        }
                    }
                }
            }
        }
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
    @State private var collection: UUID?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if store.show.props.isEmpty {
                EmptyNote(text: "No props yet. Make them in Edit mode's Design, under Props.").padding(-14)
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
            EditLink(title: "Make and change props in Design…", help: "Opens Edit mode, Design, where props are drawn") {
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
