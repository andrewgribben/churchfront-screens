import SwiftUI

// Edit's inspectors for the stage quick phrases (Messages tab) and for where a timer shows (Timers tab).

/// The stage message's quick phrases, in the order Show's Stage card offers them: change the words, add, remove,
/// move, or go back to the five the app starts with.
struct StagePhrasesEditor: View {
    var store = Store.shared
    var live = Live.shared
    @State private var adding = ""

    private func edit(_ body: (inout [String]) -> Void) { store.editShow { body(&$0.stagePhrases) } }

    var body: some View {
        let phrases = store.show.stagePhrases
        VStack(alignment: .leading, spacing: 12) {
            InspectorTitle(eyebrow: "Stage message", title: "Quick phrases")
            Text("One tap each in Show's Stage card sends it to the stage screens, in each stage layout's message box. Drag one from there onto a slide to send it when the slide goes live.")
                .font(Signal.sans(11)).foregroundStyle(Signal.inkSubtle).fixedSize(horizontal: false, vertical: true)
            if phrases.isEmpty {
                Text("None. The Stage card shows only its text box.").font(Signal.bodySm).foregroundStyle(Signal.inkMuted)
            }
            ForEach(Array(phrases.enumerated()), id: \.offset) { i, q in
                HStack(spacing: 6) {
                    TextField("Phrase", text: Binding(get: { q }, set: { v in edit { if $0.indices.contains(i) { $0[i] = v } } }))
                        .textFieldStyle(.roundedBorder).accessibilityLabel("Phrase \(i + 1)")
                    Button { edit { $0.swapAt(i, i - 1) } } label: { Image(systemName: "chevron.up") }
                        .buttonStyle(.signalQuiet).disabled(i == 0).help("Earlier in the Stage card")
                    Button { edit { $0.swapAt(i, i + 1) } } label: { Image(systemName: "chevron.down") }
                        .buttonStyle(.signalQuiet).disabled(i == phrases.count - 1).help("Later in the Stage card")
                    Button(role: .destructive) { edit { if $0.indices.contains(i) { $0.remove(at: i) } } } label: { Image(systemName: "minus.circle") }
                        .buttonStyle(.signalQuiet).help("Remove \(q)")
                }
            }
            HStack(spacing: 6) {
                TextField("New phrase", text: $adding).textFieldStyle(.roundedBorder).onSubmit(add)
                    .accessibilityLabel("New phrase")
                PillButton(title: "Add") { add() }.disabled(adding.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            if phrases != ShowConfig.defaultStagePhrases {
                Button("Back to the first five") { edit { $0 = ShowConfig.defaultStagePhrases } }
                    .buttonStyle(.signalQuiet).font(Signal.sans(12))
                    .help(ShowConfig.defaultStagePhrases.joined(separator: ", "))
            }
            if let up = live.stageMessage {
                Text("On stage now: \(up)").font(Signal.sans(11)).foregroundStyle(Signal.inkMuted)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func add() {
        let t = adding.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return }
        edit { $0.append(t) }
        adding = ""
    }
}

/// Where a timer shows, each place with a link to where its look is set, and Make a countdown slide.
struct TimerWhereItShows: View {
    var timer: TimerDef
    var store = Store.shared
    @State private var made: String?

    var body: some View {
        let places = TimerPlaces.of(timer, store: store)
        VStack(alignment: .leading, spacing: 8) {
            Caps("Where it shows")
            if places.isEmpty {
                Text("Nowhere yet. A stage layout's timer box, or {timer:\(timer.name)} in a slide, message or prop, shows it there. Themes, lower thirds and stage slide boxes show it by drawing a slide that names it.")
                    .font(Signal.sans(11)).foregroundStyle(Signal.inkSubtle).fixedSize(horizontal: false, vertical: true)
            }
            ForEach(places, id: \.self) { p in
                HStack(spacing: 8) {
                    Badge(text: p.kindTitle, tone: p.kind == .stage ? .success : .neutral).fixedSize()
                    Text(p.title).font(Signal.sans(12)).lineLimit(2)
                    Spacer(minLength: 4)
                    Button { Self.open(p) } label: {
                        Label(Self.linkTitle(p), systemImage: "chevron.right").labelStyle(TrailingIconLabel()).font(Signal.sans(12))
                    }
                    .buttonStyle(.signalLink)
                    .help("Open \(p.title)")
                }
            }
            Text("A timer has no look of its own: each place draws it in its own style.")
                .font(Signal.sans(11)).foregroundStyle(Signal.inkSubtle).fixedSize(horizontal: false, vertical: true)
            PillButton(title: "Make a countdown slide") {
                TimerPlaces.makeCountdownSlide(timer, store: store)
                made = "Added to \(TimerPlaces.countdownsName)."
            }
            .help("Add a slide showing this timer to the \(TimerPlaces.countdownsName) presentation")
            Text((made.map { $0 + " " } ?? "") + (TimerPlaces.startsFromSlide(timer)
                 ? "Adds a slide to \(TimerPlaces.countdownsName), an announcement, with this timer in the Announcements theme. Showing it starts the timer unless it is already running (the slide's Start timer when shown)."
                 : "Adds a slide to \(TimerPlaces.countdownsName), an announcement, with this timer in the Announcements theme. This timer counts to a time of day, so it runs to its clock and the slide never starts it."))
                .font(Signal.sans(11)).foregroundStyle(Signal.inkSubtle).fixedSize(horizontal: false, vertical: true)
        }
        .onChange(of: timer.id) { _, _ in made = nil }
    }

    static func linkTitle(_ p: TimerPlace) -> String {
        switch p.kind {
        case .stage: "Design"
        case .slide: "Slides"
        case .theme, .lowerThird: "Design"
        case .message: "Messages"
        case .prop: "Props"
        }
    }

    /// Opens the place where this timer is drawn, where its look is set.
    @MainActor static func open(_ p: TimerPlace) {
        let ui = UIState.shared
        switch p.kind {
        case .stage: DesignWindow.open(.stage(p.ownerID))
        case .slide:
            ui.mode = .program
            ui.editTab = .slides
            ui.presentationID = p.ownerID
            ui.selectedSlideID = p.slideID
        case .theme: DesignWindow.open(.themes(p.ownerID))
        case .lowerThird: DesignWindow.open(.lowerThird(p.ownerID))
        case .message: ui.editMessage(p.ownerID)
        case .prop: ui.editProp(p.ownerID, canvas: true)
        }
    }
}
