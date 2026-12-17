import SwiftUI

/// The Ask Claude button in the top bar, with its panel hanging from it, in Edit and in Show at the same place, so the
/// bar never moves between modes and GO LIVE stays at the right end. Command K (KeyMap.askClaude) opens it too.
/// Hidden (keeping its place) only while Show's layout is being customised.
struct AskClaudeButton: View {
    @Bindable var ask = AskClaude.shared
    var ui = UIState.shared

    var body: some View {
        let shown = !ui.customizingShow
        Button { ask.toggle() } label: {
            HStack(spacing: 6) {
                if ask.busy {
                    ProgressView().controlSize(.mini).frame(width: 12, height: 12)
                } else {
                    Image(systemName: "text.bubble").font(.system(size: 12))
                }
                LabelText("Ask Claude", size: 11)
            }
            .foregroundStyle(ask.isOpen ? Signal.accent : Signal.inkMuted)
            .padding(.horizontal, 8).frame(height: 24)
            .background(RoundedRectangle(cornerRadius: Signal.rSM).fill(ask.isOpen ? Signal.accentSoft : .clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("Ask Claude to change this library (\(KeyMap.shortcut(.askClaude).keys))")
        .accessibilityLabel(ask.busy ? "Ask Claude, working" : "Ask Claude")
        .popover(isPresented: Binding(get: { ask.isOpen && shown }, set: { if !$0 { ask.closed() } }), arrowEdge: .bottom) {
            AskClaudePanel()
        }
        .opacity(shown ? 1 : 0)
        .allowsHitTesting(shown)
        .accessibilityHidden(!shown)
        .onChange(of: ui.customizingShow) { if ui.customizingShow { ask.closed() } }
    }
}

/// The panel: the request, then Claude's steps, a question when the confirm gate asks one, and what changed.
struct AskClaudePanel: View {
    @Bindable var ask = AskClaude.shared
    @FocusState private var fieldFocused: Bool

    /// Words on the panel's raised surface: inkMuted holds 4.5:1 there (inkSubtle doesn't).
    static let meta = Signal.inkMuted

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Ask Claude").font(Signal.sans(13, .semibold))
                Spacer()
                Text(AskClaudePanel.modelName(AssistantPrefs.askModel)).font(Signal.sans(11)).foregroundStyle(Self.meta)
            }
            switch ask.phase {
            case .idle: typing
            case .noKey: noKey
            case .working, .asking: working
            case .done: done
            case .failed: failed
            }
        }
        .padding(14)
        .frame(width: 420)
        .background(Signal.surfaceRaised)
    }

    /// "claude-sonnet-5-5" as "Claude Sonnet 5.5"; anything else as typed.
    static func modelName(_ id: String) -> String {
        let parts = id.split(separator: "-")
        guard parts.count >= 3, parts[0] == "claude", parts[2...].allSatisfy({ $0.allSatisfy(\.isNumber) }) else { return id }
        return "Claude " + parts[1].capitalized + " " + parts[2...].joined(separator: ".")
    }

    // MARK: States

    private var typing: some View {
        VStack(alignment: .leading, spacing: 10) {
            if !ask.context.isEmpty {
                HStack(spacing: 6) {
                    Text("Working in").font(Signal.sans(11)).foregroundStyle(Self.meta)
                    Text(ask.context).font(Signal.sans(11, .medium)).foregroundStyle(Signal.ink).lineLimit(1)
                }
            }
            field(placeholder: "Add a slide with the Christmas Day details", minHeight: 64)
            Text("Return sends. Shift Return starts a new line.").font(Signal.sans(11)).foregroundStyle(Self.meta)
            Text("Claude works only in this library. Changing what is on air, deleting, going live, streaming and sending to other devices ask you first.")
                .font(Signal.sans(11)).foregroundStyle(Self.meta).fixedSize(horizontal: false, vertical: true)
        }
    }

    private var asked: some View {
        Text(ask.request).font(Signal.sans(12)).foregroundStyle(Self.meta).lineLimit(3)
            .frame(maxWidth: .infinity, alignment: .leading)
            .fixedSize(horizontal: false, vertical: true)
    }

    private var stepList: some View {
        VStack(alignment: .leading, spacing: 7) {
            ForEach(ask.steps) { s in
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Group {
                        switch s.state {
                        case .done: Image(systemName: "checkmark").font(.system(size: 9, weight: .bold)).foregroundStyle(Signal.inkMuted)
                        case .doing: ProgressView().controlSize(.mini)
                        case .refused: Image(systemName: "nosign").font(.system(size: 9, weight: .bold)).foregroundStyle(Signal.warning)
                        }
                    }
                    .frame(width: 12)
                    Text(s.text).font(Signal.sans(12)).foregroundStyle(s.state == .doing ? Signal.ink : Signal.inkMuted)
                        .lineLimit(2).fixedSize(horizontal: false, vertical: true)
                }
            }
            if ask.question != nil {
                HStack(spacing: 8) {
                    Image(systemName: "pause.fill").font(.system(size: 8)).foregroundStyle(Signal.warning).frame(width: 12)
                    Text("Waiting for you").font(Signal.sans(12)).foregroundStyle(Signal.ink)
                }
            }
        }
    }

    private var working: some View {
        VStack(alignment: .leading, spacing: 10) {
            asked
            Hairline()
            if ask.steps.isEmpty && ask.question == nil {
                HStack(spacing: 8) { ProgressView().controlSize(.mini).frame(width: 12); Text("Thinking\u{2026}").font(Signal.sans(12)) }
            }
            stepList
            if let q = ask.question {
                QuestionBox(question: q)
            } else {
                HStack {
                    Text("This request is one undo step.").font(Signal.sans(11)).foregroundStyle(Self.meta)
                    Spacer()
                    Text("Command Period").font(Signal.sans(11)).foregroundStyle(Self.meta)
                    // This panel has Command-period while Claude works, before the Cameras menu could. The key stops
                    // Claude and, with camera control on, every camera too (Claude may be moving one); a click on
                    // Stop stops Claude only.
                    PillButton(title: "Stop") { ask.stop() }
                        .help(Store.shared.show.cameraSettings.enabled ? "Stop Claude. Command-period also stops every camera." : "Stop Claude")
                    Button("") { CameraStopAll.withClaude() }
                        .keyboardShortcut(".", modifiers: .command)
                        .frame(width: 0, height: 0).opacity(0).accessibilityHidden(true)
                }
            }
        }
    }

    private var done: some View {
        VStack(alignment: .leading, spacing: 10) {
            asked
            Hairline()
            Text(ask.reply).font(Signal.sans(13)).fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
            if !ask.changes.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    Caps(ask.undone ? "Undone" : (ask.changes.count == 1 ? "1 change" : "\(ask.changes.count) changes"), color: Self.meta)
                    ForEach(ask.changes) { c in
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Image(systemName: "pencil").font(.system(size: 10)).foregroundStyle(Signal.inkMuted).frame(width: 12)
                            Text(c.text).font(Signal.sans(12, .medium))
                                .foregroundStyle(ask.undone ? Signal.inkMuted : Signal.ink)
                                .strikethrough(ask.undone)
                                .fixedSize(horizontal: false, vertical: true)
                            Spacer(minLength: 8)
                            if c.presentationID != nil && !ask.undone {
                                Button("Open") { ask.open(c) }.buttonStyle(.signalLink).font(Signal.sans(11, .medium))
                            }
                        }
                    }
                }
            }
            HStack(spacing: 8) {
                if !ask.changes.isEmpty && !ask.undone {
                    Button { ask.undoAll() } label: { Label("Undo all", systemImage: "arrow.uturn.backward") }
                        .buttonStyle(.signalSecondary)
                        .help("Put the library back as it was before this request")
                }
                Spacer()
                PrimaryButton(title: "Done", height: Signal.controlSM) { ask.finish() }
            }
            field(placeholder: "Ask a follow-up", minHeight: 20)
        }
    }

    private var failed: some View {
        VStack(alignment: .leading, spacing: 10) {
            asked
            Hairline()
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Image(systemName: "exclamationmark.triangle.fill").font(.system(size: 11)).foregroundStyle(Signal.warning)
                VStack(alignment: .leading, spacing: 3) {
                    Text(ask.error ?? "Something went wrong.").font(Signal.sans(12, .semibold)).fixedSize(horizontal: false, vertical: true)
                    Text(ask.changes.isEmpty ? "Nothing was changed. Your request is kept." : "The changes made before it stopped are kept; Undo all takes them back.")
                        .font(Signal.sans(11)).foregroundStyle(Self.meta).fixedSize(horizontal: false, vertical: true)
                }
            }
            HStack(spacing: 8) {
                if !ask.changes.isEmpty && !ask.undone {
                    Button { ask.undoAll() } label: { Label("Undo all", systemImage: "arrow.uturn.backward") }.buttonStyle(.signalSecondary)
                }
                Spacer()
                PillButton(title: "Edit request") { ask.phase = .idle }
                PrimaryButton(title: "Try again", height: Signal.controlSM) { ask.send() }
            }
        }
    }

    private var noKey: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Add the church's Claude API key").font(Signal.sans(13, .semibold))
            Text("Ask Claude uses the same key as Slides from audio, billed to the church's Anthropic account. It is also in Settings, Connections.")
                .font(Signal.sans(12)).foregroundStyle(Self.meta).fixedSize(horizontal: false, vertical: true)
            ClaudeKeyCard { ask.keySaved() }
        }
    }

    // MARK: The field

    private func field(placeholder: String, minHeight: CGFloat) -> some View {
        let empty = ask.draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        return ZStack(alignment: .bottomTrailing) {
            TextField(placeholder, text: $ask.draft, axis: .vertical)
                .textFieldStyle(.plain)
                .font(Signal.sans(13))
                .lineLimit(1...8)
                .focused($fieldFocused)
                .frame(maxWidth: .infinity, minHeight: minHeight, alignment: .topLeading)
                .padding(.leading, 10).padding(.top, 8).padding(.trailing, 44).padding(.bottom, 8)
                .onKeyPress(keys: [.return]) { press in
                    if press.modifiers.contains(.shift) || press.modifiers.contains(.option) { ask.draft += "\n"; return .handled }
                    ask.send()
                    return .handled
                }
                .accessibilityLabel("Request for Claude")
            Button { ask.send() } label: {
                Image(systemName: "arrow.up")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(empty ? Signal.inkSubtle : Signal.onAction)
                    .frame(width: 26, height: 26)
                    .background(Circle().fill(empty ? Signal.surface : Signal.action))
            }
            .buttonStyle(.plain)
            .disabled(empty)
            .padding(7)
            .accessibilityLabel("Send")
        }
        .background(RoundedRectangle(cornerRadius: Signal.rMD).fill(Signal.surfaceSunken))
        .overlay(RoundedRectangle(cornerRadius: Signal.rMD).strokeBorder(fieldFocused ? Signal.focus : Signal.lineStrong, lineWidth: 1))
        .onAppear { fieldFocused = true }
    }
}

/// The confirm gate's question, amber. Going live or streaming takes a second, explicit step: Allow, then
/// "Go live now", which wakes a moment after it appears. Return answers neither; Esc (closing the panel) is a no.
struct QuestionBox: View {
    var question: AskClaude.Question
    var ask = AskClaude.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if question.stage == 1 {
                if let live = question.live {
                    // What is on air now, from the app's own state: red, the app's on-air colour, used only here.
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text("ON AIR").font(Signal.sans(10, .semibold)).tracking(0.6)
                            .foregroundStyle(Signal.onProgram)
                            .padding(.horizontal, 5).padding(.vertical, 1)
                            .background(RoundedRectangle(cornerRadius: Signal.rXS).fill(Signal.program))
                        Text(live).font(Signal.sans(12)).foregroundStyle(Signal.ink).fixedSize(horizontal: false, vertical: true)
                    }
                    .accessibilityElement(children: .combine)
                    .accessibilityLabel("On air: \(live)")
                }
                Text(question.text).font(Signal.sans(12, .semibold)).fixedSize(horizontal: false, vertical: true)
                if question.onAir {
                    Text("This would put the church on air. Allow, then confirm once more.")
                        .font(Signal.sans(11)).foregroundStyle(Signal.inkMuted).fixedSize(horizontal: false, vertical: true)
                }
                HStack(spacing: 8) {
                    Spacer()
                    PillButton(title: "Don't allow") { ask.answer(false) }
                    PillButton(title: "Allow") { ask.answer(true) }
                }
            } else {
                HStack(spacing: 6) {
                    Image(systemName: "dot.radiowaves.left.and.right").font(.system(size: 11, weight: .semibold)).foregroundStyle(Signal.warning)
                    Text("Go live from Ask Claude?").font(Signal.sans(12, .semibold))
                }
                Text("The stream starts as soon as you press Go live now. Cancel keeps everything off air.")
                    .font(Signal.sans(11)).foregroundStyle(Signal.inkMuted).fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 8) {
                    Spacer()
                    PillButton(title: "Cancel") { ask.answer(false) }
                    Button { ask.answer(true) } label: {
                        Text("Go live now").font(Signal.sans(12, .semibold))
                            .foregroundStyle(question.armed ? Signal.warning : Signal.inkSubtle)
                            .padding(.horizontal, 12).frame(height: Signal.controlSM)
                            .background(RoundedRectangle(cornerRadius: Signal.rSM).fill(question.armed ? Signal.warningSoft : Signal.surface))
                            .overlay(RoundedRectangle(cornerRadius: Signal.rSM).strokeBorder(question.armed ? Signal.warning : Signal.line))
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .disabled(!question.armed)
                    .accessibilityLabel("Go live now")
                }
            }
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: Signal.rMD).fill(Signal.warningSoft))
        .overlay(RoundedRectangle(cornerRadius: Signal.rMD).strokeBorder(Signal.warning.opacity(0.5)))
        .accessibilityElement(children: .contain)
    }
}
