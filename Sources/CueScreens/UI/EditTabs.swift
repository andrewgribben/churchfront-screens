import SwiftUI
import AppKit

// The tab rows: Edit's tabs under the toolbar (Slides, Design, Macros, Timers, Messages, Props) and Show's operator
// tabs in the right column. Both can be dragged into the operator's own order, kept between launches, with Reset tab
// order on their context menu. Keys and commands find a tab by its name, never by its place, so a new order never
// changes what a key does.

/// A tab row's order, kept in the defaults by the tabs' names.
enum TabOrder {
    static let editKey = "editTabOrder"
    static let showKey = "showTabOrder"
    static let lowerKey = "lowerTabOrder"

    /// The saved order: names it no longer knows are dropped, tabs it doesn't name go at the end in their own order.
    static func load<T: RawRepresentable & CaseIterable & Equatable>(_: T.Type, key: String) -> [T] where T.RawValue == String {
        let saved = (UserDefaults.standard.stringArray(forKey: key) ?? []).compactMap(T.init(rawValue:))
        return merged(saved)
    }

    static func merged<T: CaseIterable & Equatable>(_ saved: [T]) -> [T] {
        var out: [T] = []
        for t in saved where !out.contains(t) { out.append(t) }
        for t in T.allCases where !out.contains(t) { out.append(t) }
        return out
    }

    static func save<T: RawRepresentable>(_ order: [T], key: String) where T.RawValue == String {
        UserDefaults.standard.set(order.map(\.rawValue), forKey: key)
    }

    /// `order` with `moving` put where `target` is (before it when moving left, after it when moving right).
    static func move<T: Equatable>(_ moving: T, onto target: T, in order: [T]) -> [T] {
        guard moving != target, let from = order.firstIndex(of: moving), let to = order.firstIndex(of: target) else { return order }
        var o = order
        o.remove(at: from)
        o.insert(moving, at: to)
        return o
    }

    /// One place left (-1) or right (+1), for the context menu and the keyboard.
    static func step<T: Equatable>(_ t: T, by d: Int, in order: [T]) -> [T] {
        guard let i = order.firstIndex(of: t), order.indices.contains(i + d) else { return order }
        var o = order
        o.swapAt(i, i + d)
        return o
    }

    /// One place left or right among the tabs shown, when some of `order` is hidden: past the hidden ones to the
    /// next shown tab, so the move is never spent on a tab nobody sees. Hidden tabs keep their places otherwise.
    static func step<T: Equatable>(_ t: T, by d: Int, in order: [T], shown: [T]) -> [T] {
        guard let i = shown.firstIndex(of: t), shown.indices.contains(i + d) else { return order }
        return move(t, onto: shown[i + d], in: order)
    }

    /// Reads a list of tab names ("slides, macros, timers") into an order: the named ones first, the rest after.
    static func parse<T: CaseIterable & Equatable>(_ words: String, named: (String) -> T?) -> [T]? {
        let picked = words.split(whereSeparator: { $0 == "," || $0 == ";" }).compactMap { named(String($0).trimmingCharacters(in: .whitespaces)) }
        return picked.isEmpty ? nil : merged(picked)
    }
}

/// One tab row. `.document`: Edit's tabs under the toolbar, each an icon and a name, the picked one a raised
/// sheet with an accent edge. `.segmented`: Show's operator tabs, in a sunken track. Drag a tab onto another to
/// reorder them; right-click for Move left, Move right and Reset tab order.
struct TabStrip<T: Hashable & Identifiable>: View {
    enum Style { case document, segmented }
    var style: Style
    var tabs: [T]
    @Binding var selection: T
    var title: (T) -> String
    var icon: ((T) -> String)? = nil
    /// A lock while the Show profile locks the tab.
    var locked: (T) -> Bool = { _ in false }
    /// A red dot while something from the tab is on air.
    var onAir: (T) -> Bool = { _ in false }
    var help: (T) -> String = { _ in "" }
    /// The drag payload's prefix, so a tab dropped from the other row is ignored.
    var dragKind: String
    var reorder: (_ moving: T, _ onto: T) -> Void
    var step: (_ tab: T, _ by: Int) -> Void
    var reset: () -> Void

    @State private var dropTarget: T?

    var body: some View {
        HStack(spacing: style == .document ? 2 : 2) {
            ForEach(tabs) { t in tab(t) }
        }
        .padding(style == .segmented ? 3 : 0)
        .background {
            if style == .segmented { RoundedRectangle(cornerRadius: Signal.rSM + 2).fill(Signal.surfaceSunken) }
        }
    }

    @ViewBuilder private func tab(_ t: T) -> some View {
        let on = selection == t
        let name = title(t)
        Button { selection = t } label: { label(t, on: on) }
            .buttonStyle(.plain)
            .help(help(t))
            .accessibilityLabel(name + (locked(t) ? ", locked" : ""))
            .accessibilityAddTraits(on ? .isSelected : [])
            .draggable(dragKind + ":" + name) { label(t, on: true).opacity(0.85) }
            .dropDestination(for: String.self) { items, _ in
                dropTarget = nil
                guard let raw = items.first, raw.hasPrefix(dragKind + ":"),
                      let moving = tabs.first(where: { title($0) == String(raw.dropFirst(dragKind.count + 1)) }) else { return false }
                reorder(moving, t)
                return true
            } isTargeted: { dropTarget = $0 ? t : (dropTarget == t ? nil : dropTarget) }
            .overlay(alignment: .leading) {
                if dropTarget == t { Rectangle().fill(Signal.accent).frame(width: 2).padding(.vertical, 4) }
            }
            .contextMenu {
                Button("Move left") { step(t, -1) }.disabled(tabs.first == t)
                Button("Move right") { step(t, 1) }.disabled(tabs.last == t)
                Divider()
                Button("Reset tab order") { reset() }
            }
    }

    @ViewBuilder private func label(_ t: T, on: Bool) -> some View {
        let name = title(t)
        switch style {
        case .document:
            HStack(spacing: 7) {
                if let icon { Image(systemName: icon(t)).font(.system(size: 11)) }
                Text(name).font(Signal.sans(13, on ? .semibold : .regular)).lineLimit(1).fixedSize()
                if onAir(t) { Circle().fill(Signal.program).frame(width: 6, height: 6) }
            }
            .foregroundStyle(on ? Signal.accent : Signal.inkMuted)
            .padding(.horizontal, 14).frame(height: 32)
            .background {
                if on {
                    UnevenRoundedRectangle(topLeadingRadius: Signal.rSM + 2, topTrailingRadius: Signal.rSM + 2)
                        .fill(Signal.bg)
                        .overlay(alignment: .top) { Rectangle().fill(Signal.accent).frame(height: 2).clipShape(UnevenRoundedRectangle(topLeadingRadius: Signal.rSM + 2, topTrailingRadius: Signal.rSM + 2)) }
                }
            }
            .contentShape(Rectangle())
        case .segmented:
            HStack(spacing: 4) {
                if locked(t) { Image(systemName: "lock.fill").font(.system(size: 8)).foregroundStyle(Signal.inkSubtle) }
                Text(name).font(Signal.sans(11.5, on ? .semibold : .regular)).lineLimit(1).minimumScaleFactor(0.75)
            }
            .foregroundStyle(on ? Signal.accent : Signal.inkMuted)
            .frame(maxWidth: .infinity).frame(height: 26)
            .background(RoundedRectangle(cornerRadius: Signal.rSM).fill(on ? Signal.accentSoft : .clear))
            .overlay(alignment: .topTrailing) {
                if onAir(t) { Circle().fill(Signal.program).frame(width: 6, height: 6).padding(.top, 3).padding(.trailing, 5) }
            }
            .contentShape(Rectangle())
        }
    }
}

// MARK: - Edit's tab bar

/// Edit mode's tabs under the toolbar, then at the right what is on air (one line, click to open that slide),
/// Changes today (a popover with Undo on each), and on Slides the drawer buttons, on Design its window button.
struct EditWorkspaceBar: View {
    @Bindable var ui = UIState.shared
    var design = DesignWindow.shared
    var store = Store.shared
    @State private var changesOpen = false

    /// Claude's changes through the connector today, counted at a glance; each is in the Changes list to take back.
    static func aiChangesToday(_ changes: [ChangeEntry], now: Date = Date()) -> Int {
        changes.filter { $0.who == .ai && Calendar.current.isDate($0.at, inSameDayAs: now) }.count
    }
    static func changesToday(_ changes: [ChangeEntry], now: Date = Date()) -> Int {
        changes.filter { Calendar.current.isDate($0.at, inSameDayAs: now) }.count
    }

    var body: some View {
        HStack(alignment: .bottom, spacing: 4) {
            TabStrip(style: .document, tabs: UIState.EditTab.visible, selection: $ui.editTab,
                     title: \.rawValue, icon: \.icon, help: Self.help, dragKind: "edittab",
                     reorder: { m, t in ui.editTabOrder = TabOrder.move(m, onto: t, in: ui.editTabOrder) },
                     step: { t, d in ui.editTabOrder = TabOrder.step(t, by: d, in: ui.editTabOrder, shown: UIState.EditTab.visible) },
                     reset: { ui.editTabOrder = UIState.EditTab.allCases })
            Spacer(minLength: 12)
            HStack(spacing: 10) {
                OnAirLine()
                changesButton
                // Edit's drawers under the slides: macros (drag one onto a slide to add it as an action), and the schedule.
                if ui.editTab == .slides {
                    Hairline(vertical: true).frame(height: 16)
                    HStack(spacing: 2) {
                        Toolbar.paneButton("square.grid.2x2", on: ui.browserVisible && ui.editDrawer == .macros, help: "Macros") { ui.toggleBrowser(.macros) }
                        Toolbar.paneButton("clock", on: ui.browserVisible && ui.editDrawer == .clock, help: "Schedule: everything that runs by itself") { ui.toggleBrowser(.clock) }
                    }
                }
                if ui.editTab == .design {
                    Hairline(vertical: true).frame(height: 16)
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
            .frame(height: 32)
            .padding(.bottom, 3)
        }
        .padding(.horizontal, 12).frame(height: Columns.rowHeight, alignment: .bottom)   // as tall as Show's bar, so the columns don't move between modes
        .background(Signal.chrome)
        // Cameras leaves the row when camera control is turned off; the tab that was open goes back to Slides.
        .onAppear { if !ui.editTab.available { ui.editTab = .slides } }
        .onChange(of: store.show.cameraSettings.enabled) { _, _ in if !ui.editTab.available { ui.editTab = .slides } }
    }

    /// Changes today · N: every change made today, Claude's and the operator's, each with Undo, in a popover.
    private var changesButton: some View {
        let n = Self.changesToday(store.changes)
        let ai = Self.aiChangesToday(store.changes)
        return Button { changesOpen.toggle() } label: {
            HStack(spacing: 5) {
                if ai > 0 { Image(systemName: "sparkles").font(.system(size: 10)) }
                Text("Changes today · \(n)").font(Signal.sans(12, .medium))
            }
            .foregroundStyle(Signal.inkMuted)
            .padding(.horizontal, 10).frame(height: 24)
            .overlay(Capsule().stroke(Signal.line))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .help(ai > 0 ? "\(ai) of them by Claude through the connector. Each one can be taken back." : "Every change made today. Each one can be taken back.")
        .accessibilityLabel("Changes today, \(n)" + (ai > 0 ? ", \(ai) by Claude" : ""))
        .popover(isPresented: $changesOpen, arrowEdge: .bottom) {
            ChangesPanel().frame(width: 360, height: 420)
        }
    }

    static func help(_ t: UIState.EditTab) -> String {
        let key: String? = switch t {
        case .timers: KeyMap.shortcut(.timers).keys
        case .messages: KeyMap.shortcut(.messages).keys
        case .props: KeyMap.shortcut(.props).keys
        case .design: KeyMap.shortcut(.design).keys
        default: nil
        }
        let what = switch t {
        case .slides: "The service's slides and what each one does"
        case .design: "Looks, themes, stage layouts, lower thirds and canvases"
        case .macros: "Macros: their steps, and the buttons they make in Show mode"
        case .timers: "Timers: kind, length, overrun and cues"
        case .messages: "Messages for the audience and stage screens"
        case .props: "Props: graphics put up over everything"
        case .cameras: "Cameras: their pictures, moving them, and setting each one up"
        }
        return what + (key.map { " (\($0))" } ?? "") + ". Drag to reorder."
    }
}

/// What the room sees, in one line at the right of Edit's tab bar: a red dot, the presentation and the slide.
/// Click to open that slide in Slides. Nothing on the slide layer: what else is up, or Clear.
struct OnAirLine: View {
    var live = Live.shared
    var store = Store.shared
    var ui = UIState.shared

    /// The words of the line: "Welcome", "2 of 3", or nil with nothing on air.
    @MainActor static func text() -> (name: String, detail: String)? {
        let live = Live.shared
        if let p = live.presentation(for: live.slide), let s = live.slide {
            return (p.name, "\(s.index + 1) of \(p.ordered().count)")
        }
        if let a = live.presentation(for: live.announcement), let c = live.announcement {
            return (a.name, "\(c.index + 1) of \(a.ordered().count)")
        }
        if let m = live.media { return (m.name, "Media") }
        if live.videoInput != nil { return ("Video input", "") }
        return nil
    }

    var body: some View {
        let t = Self.text()
        Button {
            let cue = live.slide ?? live.announcement
            guard let c = cue, store.presentation(c.presentationID) != nil else { return }
            ui.editTab = .slides
            ui.selectPresentation(c.presentationID, playlist: c.playlistID, item: c.itemIndex,
                                  slide: live.playSlide(c)?.slide.id)
        } label: {
            HStack(spacing: 5) {
                Circle().fill(t == nil ? Signal.inkSubtle : Signal.program).frame(width: 7, height: 7)
                Text("On air").font(Signal.sans(12)).foregroundStyle(Signal.inkMuted)
                if let t {
                    Text(t.name).font(Signal.sans(12, .semibold)).foregroundStyle(Signal.ink).lineLimit(1)
                    if !t.detail.isEmpty { Text(t.detail).font(Signal.sans(12)).foregroundStyle(Signal.inkMuted) }
                } else {
                    Text("Nothing").font(Signal.sans(12)).foregroundStyle(Signal.inkSubtle)
                }
            }
            .frame(maxWidth: 280, alignment: .trailing)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(t == nil ? "Nothing is on the screens" : "On the screens now. Click to open that slide.")
        .accessibilityLabel(t.map { "On air: \($0.name) \($0.detail)" } ?? "Nothing on air")
    }
}
