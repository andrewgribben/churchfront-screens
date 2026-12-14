import SwiftUI

// Transitions have one home: Design › Transitions, with the show's words and media transitions,
// each screen's own, and every presentation and slide that sets its own. The slides' foot bar
// carries a quick picker for the show's (or one screen's) Cut or Fade and time, in Show and Edit.
// A presentation's and a slide's own stay in the slide editor, next to what they belong to.

/// Who sets their own transition instead of following the show's, for the Design page and the connector.
enum TransitionOverrides {
    struct Entry: Identifiable, Equatable {
        var id: UUID
        var name: String
        var words: Transition?
        var media: Transition?
        /// Slides with their own words or media transition.
        var slides: Int
    }

    /// Presentations with their own transitions, or with slides that have their own, by name.
    static func presentations(_ ps: [Presentation]) -> [Entry] {
        ps.compactMap { p in
            let slides = p.groups.reduce(0) { n, g in n + g.slides.filter { $0.transition != nil || $0.mediaTransition != nil }.count }
            guard p.slideTransition != nil || p.mediaTransition != nil || slides > 0 else { return nil }
            return Entry(id: p.id, name: p.name, words: p.slideTransition, media: p.mediaTransition, slides: slides)
        }
        .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    /// The presentation and every slide in it back to following the show's (a screen's own still wins).
    static func followShow(_ p: inout Presentation) {
        p.slideTransition = nil; p.mediaTransition = nil
        for g in p.groups.indices {
            for s in p.groups[g].slides.indices {
                p.groups[g].slides[s].transition = nil
                p.groups[g].slides[s].mediaTransition = nil
            }
        }
    }

    /// Audience screens that have their own words or media transition.
    static func screens(_ show: ShowConfig) -> [ScreenConfig] {
        show.screens.filter { $0.role != .stage && ($0.slideTransition != nil || $0.mediaTransition != nil) }
    }

    /// One line for everything that differs from the show's, or nil when nothing does.
    static func note(_ show: ShowConfig, _ ps: [Presentation]) -> String? {
        let s = screens(show).count, p = presentations(ps).count
        var parts: [String] = []
        if s > 0 { parts.append(s == 1 ? "1 screen" : "\(s) screens") }
        if p > 0 { parts.append(p == 1 ? "1 presentation" : "\(p) presentations") }
        return parts.isEmpty ? nil : parts.joined(separator: " and ") + " set their own"
    }
}

// MARK: - Design › Transitions

/// The one home for transitions.
struct TransitionsPage: View {
    var store = Store.shared
    var ui = UIState.shared

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Transitions").font(Signal.sans(17, .semibold))
                    Text("Who wins: a screen's own, then a slide's, then its presentation's, then the show's.")
                        .font(Signal.sans(12)).foregroundStyle(Signal.inkMuted)
                }

                section("The show") {
                    HStack(alignment: .top, spacing: 28) {
                        layer("Words (lyrics, text)", ScreenTransitions.showBinding(.slide), opaque: false)
                        layer("Media (backgrounds, video)", ScreenTransitions.showBinding(.media), opaque: true)
                    }
                }

                section("By screen") {
                    if ScreenTransitionsTable.screens(store.show).isEmpty {
                        Text("No audience screens yet.").font(Signal.sans(12)).foregroundStyle(Signal.inkSubtle)
                    } else {
                        ScreenTransitionsTable()
                    }
                }

                section("Presentations and slides with their own") {
                    let entries = TransitionOverrides.presentations(store.presentations)
                    if entries.isEmpty {
                        Text("None: every presentation follows the show's. Give one its own from Transitions in the slide editor.")
                            .font(Signal.sans(12)).foregroundStyle(Signal.inkSubtle)
                    } else {
                        VStack(alignment: .leading, spacing: 0) {
                            ForEach(entries) { e in
                                row(e)
                                if e.id != entries.last?.id { Hairline() }
                            }
                        }
                    }
                }
            }
            .padding(24)
            .frame(maxWidth: 980, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(Signal.bg)
    }

    private func section<C: View>(_ title: String, @ViewBuilder _ content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title).font(Signal.sans(13, .semibold))
            content()
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: Signal.rSM).fill(Signal.surface))
        .overlay(RoundedRectangle(cornerRadius: Signal.rSM).stroke(Signal.line))
    }

    private func layer(_ title: String, _ t: Binding<Transition>, opaque: Bool) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(Signal.sans(12)).foregroundStyle(Signal.inkMuted)
            TransitionEditor(transition: t, opaque: opaque)
        }
    }

    private func row(_ e: TransitionOverrides.Entry) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(e.name).font(Signal.sans(12, .semibold)).lineLimit(1)
                Text(Self.describe(e)).font(Signal.sans(11)).foregroundStyle(Signal.inkSubtle).lineLimit(2)
            }
            Spacer()
            Button("Open") {
                ui.mode = .program; ui.editTab = .slides; ui.presentationID = e.id
            }
            .help("Open \(e.name) in the slide editor, where its own transitions are set")
            Button("Follow the show") {
                guard var p = store.presentation(e.id) else { return }
                TransitionOverrides.followShow(&p)
                store.update(p)
            }
            .help("Clear \(e.name)'s own transitions and its slides' own, so they use the show's")
        }
        .padding(.vertical, 8)
    }

    /// "Words Push left 0.8 s, media show's, 3 slides with their own".
    static func describe(_ e: TransitionOverrides.Entry) -> String {
        var parts = ["words \(e.words?.summary ?? "the show's")", "media \(e.media?.summary ?? "the show's")"]
        if e.slides > 0 { parts.append(e.slides == 1 ? "1 slide with its own" : "\(e.slides) slides with their own") }
        let s = parts.joined(separator: ", ")
        return s.prefix(1).uppercased() + s.dropFirst()
    }
}

// MARK: - The quick picker

/// The slides' foot bar: the words and media transitions now, and a popover to set Cut or Fade and the time
/// for every screen or one, in Show and Edit. Everything else is in Design › Transitions.
struct TransitionQuickPicker: View {
    var store = Store.shared
    @State private var open = false

    var body: some View {
        Button { open.toggle() } label: {
            HStack(spacing: 6) {
                Image(systemName: "rectangle.righthalf.inset.filled.arrow.right").font(.system(size: 11))
                Text("Words").foregroundStyle(Signal.inkSubtle)
                Text(store.show.slideTransition.summary).font(Signal.sans(11).monospacedDigit())
                Text("Media").foregroundStyle(Signal.inkSubtle)
                Text(store.show.mediaTransition.summary).font(Signal.sans(11).monospacedDigit())
                if !TransitionOverrides.screens(store.show).isEmpty {
                    Circle().fill(Signal.accent).frame(width: 5, height: 5)
                        .help("A screen has its own transitions")
                }
            }
            .font(Signal.sans(11))
            .foregroundStyle(open ? Signal.accent : Signal.ink)
            .padding(.horizontal, 7).padding(.vertical, 2)
            .background(RoundedRectangle(cornerRadius: Signal.rSM).fill(open ? Signal.accentSoft : Signal.surfaceRaised))
            .fixedSize()
        }
        .buttonStyle(.plain)
        .help("Transitions: Cut or Fade and how long, for the words and the media")
        .accessibilityLabel("Transitions")
        .popover(isPresented: $open, arrowEdge: .top) { TransitionQuickControls { open = false }.padding(14) }
        .showGate(.transitions, compact: true)
    }
}

/// The quick picker's popover: Cut or Fade and the time for the words and the media, for every screen or one.
struct TransitionQuickControls: View {
    var done: () -> Void = {}
    var store = Store.shared
    @AppStorage("transitionBarScreen") private var screenKey = ""      // "" is the show's (every screen)

    private var screens: [ScreenConfig] { ScreenTransitionsTable.screens(store.show) }
    private var screen: ScreenConfig? { screens.first { $0.id.uuidString == screenKey } }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Transitions").font(Signal.sans(13, .semibold))
                Spacer()
                Menu {
                    Button("All screens") { screenKey = "" }
                    if !screens.isEmpty { Divider() }
                    ForEach(screens) { s in Button(s.name) { screenKey = s.id.uuidString } }
                } label: { Text(screen?.name ?? "All screens").font(Signal.sans(12)) }
                .menuStyle(.borderlessButton).fixedSize()
                .help("Which screen these change")
            }
            LayerTransitionControl(title: "Words", transition: binding(.slide))
            LayerTransitionControl(title: "Media", transition: binding(.media))
            if let s = screen {
                if s.slideTransition != nil || s.mediaTransition != nil {
                    Button("\(s.name): follow the show's") {
                        ScreenTransitions.binding(s.id, .slide).wrappedValue = nil
                        ScreenTransitions.binding(s.id, .media).wrappedValue = nil
                    }
                    .help("Clear this screen's own transitions")
                } else {
                    Text("A change here gives \(s.name) its own.").font(Signal.sans(11)).foregroundStyle(Signal.inkSubtle)
                }
            } else if let note = TransitionOverrides.note(store.show, store.presentations) {
                Text(note + ", and theirs win.").font(Signal.sans(11)).foregroundStyle(Signal.inkSubtle)
            }
            Button("All transitions in Design…") { done(); DesignWindow.open(.transitions) }
                .buttonStyle(.signalLink).font(Signal.sans(11))
                .help("Push, wipe and the other kinds, each screen's own, and presentations with their own")
        }
        .fixedSize()
    }

    /// The show's transition, or the picked screen's own (its first change copies the show's).
    private func binding(_ layer: Layer) -> Binding<Transition> {
        guard let s = screen else { return ScreenTransitions.showBinding(layer) }
        let own = ScreenTransitions.binding(s.id, layer), show = ScreenTransitions.showBinding(layer)
        return Binding(get: { own.wrappedValue ?? show.wrappedValue }, set: { own.wrappedValue = $0 })
    }
}
