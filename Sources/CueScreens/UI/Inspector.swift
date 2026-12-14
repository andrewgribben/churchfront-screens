import SwiftUI
import AppKit

/// The operator window's right column, one view in Show and Edit so its width holds across modes. Show mode and
/// Edit's Timers and messages show the output previews, what is timed on the outputs, the mixer when open, then the
/// tabs (Messages, Timers, Stage, Props, Macros, Sync), with each item's editor in place in Edit. Edit's Slides and
/// Design give the whole column to the slide inspector, and Macros to the macro editor, as Edit always has.
struct RightColumn: View {
    var ui = UIState.shared
    @AppStorage("mixerOpen") private var mixerOpen = false
    /// Room kept under the previews however far they are dragged down.
    static let belowKeeps: CGFloat = 400

    /// Edit's inspector takes the full height: editing a slide or a macro, not running the service.
    static func fullHeightInspector(_ ui: UIState) -> Bool {
        ui.mode == .program && !ui.customizingShow && ui.inspector != .tools
    }

    var body: some View {
        Group {
            if Self.fullHeightInspector(ui) {
                ProgrammerInspector()
            } else {
                GeometryReader { geo in
                    VStack(spacing: 0) {
                        OutputPreviews(most: max(UIState.outputsMin, Double(geo.size.height - Self.belowKeeps)))
                        PlayheadStrip()     // what is timed on the outputs, under the previews and above the mixer
                        if mixerOpen { MixerPanel(); Hairline() }
                        ShowOperatorPanel()
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Signal.surface)
    }
}

/// The Outputs previews: any set of screens, picked from the menu and kept between launches; one picked shows
/// large, several share a grid. The meter stands beside them with the mixer button, and a divider under them sets
/// their height (also kept). The same view in Show and Edit.
struct OutputPreviews: View {
    /// The tallest the previews may be now, so what is under them keeps its room.
    var most: Double = 900
    @Bindable var ui = UIState.shared
    var store = Store.shared
    var live = Live.shared
    /// Classic scroll bars (a mouse plugged in, or "Always" in System Settings) take width; overlay ones do not.
    @State private var scrollerStyle = NSScroller.preferredScrollerStyle
    private var scrollerGutter: CGFloat {
        scrollerStyle == .legacy ? NSScroller.scrollerWidth(for: .regular, scrollerStyle: .legacy) : 0
    }
    /// Screens left out of the previews, by id: Show mode's old strip's setting, so its choice carries over.
    @AppStorage(OutputPreviews.hiddenKey) private var hiddenRaw = ""
    static let hiddenKey = "multiviewHidden"

    private var hidden: Set<String> { Set(hiddenRaw.split(separator: ",").map(String.init)) }
    /// How tall the pictures are at this width: the area stops there, so a grid that fills less than the height
    /// dragged to leaves its room to what is below instead of an empty band.
    @State private var contentHeight: CGFloat = .infinity

    /// The screens the previews show, in the screen order.
    @MainActor static func shown(hiddenRaw: String = UserDefaults.standard.string(forKey: hiddenKey) ?? "") -> [ScreenConfig] {
        let hidden = Set(hiddenRaw.split(separator: ",").map(String.init))
        return Store.shared.show.screens.filter { $0.enabled && !hidden.contains($0.id.uuidString) }
    }

    var body: some View {
        let height = min(min(ui.outputsHeight, max(UIState.outputsMin, most)), max(UIState.outputsMin, Double(contentHeight)))
        VStack(spacing: 0) {
            PanelHeader(title: "Outputs")   // the meter stands beside the previews now
            // The previews' height drags, so a wide column can show them big.
            if ui.shows(.outputPreviews) {
                // The grid's width is fixed from the space outside the scroll view, with room
                // kept for a classic scroll bar. Letting the bar's coming and going narrow the
                // previews made them shorter, which hid the bar, which made them taller again:
                // a layout loop AppKit aborts on at some heights (173 crashed at launch).
                HStack(spacing: 0) {
                    GeometryReader { geo in
                        ScrollView {
                            outputs.padding(.leading, 16).padding(.trailing, max(4, 16 - scrollerGutter)).padding(.bottom, 8)
                                .frame(width: max(0, geo.size.width - scrollerGutter))
                                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { contentHeight = $0 }
                        }
                    }
                }
                    .frame(height: CGFloat(height))
                    .onReceive(NotificationCenter.default.publisher(for: NSScroller.preferredScrollerStyleDidChangeNotification)) { _ in
                        scrollerStyle = NSScroller.preferredScrollerStyle
                    }
                    .showGate(.outputPreviews)
                // It drags from the height shown, so a window made shorter since doesn't leave a dead stretch.
                ResizeHandle(value: Binding(get: { height }, set: { ui.outputsHeight = $0 }),
                             range: UIState.outputsMin...max(UIState.outputsMin, min(900, most)),
                             reset: UIState.outputsDefault, growsDown: true)
                    .accessibilityLabel("Outputs height")
            }
        }
    }

    // MARK: Outputs

    private var outputs: some View {
        let screens = store.show.screens.filter(\.enabled)
        let shown = screens.filter { !hidden.contains($0.id.uuidString) }
        return VStack(alignment: .leading, spacing: 8) {
            if screens.count > 1 { outputsPicker(screens, shown: shown) }
            // The meter stands right beside the pictures, as tall as they are, with even gaps.
            Group {
            if shown.count > 1 {
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)], spacing: 8) {
                    // Drag a preview onto another to reorder the screens; right-click to move one.
                    ForEach(shown) { s in
                        preview(s, uniform: true)
                            .draggable("screen:" + s.id.uuidString)
                            .dropDestination(for: String.self) { items, _ in
                                guard let raw = items.first, raw.hasPrefix("screen:"), let id = UUID(uuidString: String(raw.dropFirst(7))), id != s.id else { return false }
                                ScreenOrder.move(id, before: s.id)
                                return true
                            }
                            .contextMenu {
                                Button("Leave out of Outputs") { toggle(s) }
                                Divider()
                                ScreenOrder.menu(s.id)
                            }
                            .help("\(s.name). Drag onto another screen to reorder them, or right-click to move it.")
                    }
                }
            } else if let s = shown.first {
                preview(s)
            } else {
                Text("Every screen is left out. Pick screens from the menu above.")
                    .font(Signal.sans(11)).foregroundStyle(Signal.inkSubtle)
                    .frame(maxWidth: .infinity, minHeight: 60, alignment: .leading)
            }
            }
            // The pictures take the width left of a fixed meter column, which sits under the
            // picker and is exactly as tall as the pictures, with one screen or several.
            .frame(maxWidth: .infinity, alignment: .topLeading)
            .padding(.trailing, 34)
            .overlay(alignment: .topTrailing) { MeterColumn().frame(width: 24) }
        }
    }

    private func toggle(_ s: ScreenConfig) {
        var h = hidden
        let id = s.id.uuidString
        if h.contains(id) { h.remove(id) } else { h.insert(id) }
        hiddenRaw = h.sorted().joined(separator: ",")
    }

    /// Picks any set of screens: tick each one in or out, or show them all. Kept between launches.
    private func outputsPicker(_ screens: [ScreenConfig], shown: [ScreenConfig]) -> some View {
        HStack(spacing: 8) {
            // A menu rather than a row of buttons: the column is narrow, and a fourth or fifth
            // screen's name ran off the edge.
            Menu {
                Section("Show in Outputs") {
                    ForEach(screens) { s in
                        Toggle(s.name, isOn: Binding(get: { !hidden.contains(s.id.uuidString) }, set: { _ in toggle(s) }))
                    }
                }
                Divider()
                Button("Show every screen") { hiddenRaw = "" }
                if let only = shown.first, shown.count > 1 {
                    Button("Only \(only.name)") { hiddenRaw = screens.filter { $0.id != only.id }.map(\.id.uuidString).sorted().joined(separator: ",") }
                }
            } label: {
                HStack(spacing: 4) {
                    Text(shown.count == screens.count ? "All screens" : shown.count == 1 ? shown[0].name
                         : shown.isEmpty ? "No screens" : "\(shown.count) screens")
                        .font(Signal.sans(12, .semibold)).lineLimit(1)
                    Image(systemName: "chevron.down").font(.system(size: 9, weight: .bold))
                    Spacer(minLength: 0)
                }
                .foregroundStyle(Signal.ink)
                .padding(.horizontal, 8).frame(height: 22)
                .background(RoundedRectangle(cornerRadius: 4).fill(Signal.surfaceRaised))
                .contentShape(Rectangle())
            }
            .menuStyle(.borderlessButton).menuIndicator(.hidden)
            .help("Which screens to preview: pick any of them")
            .accessibilityLabel("Screens in Outputs")
            let on = screens.filter { $0.output != .none && live.showScreens }.count
            Text(live.showScreens ? "\(on) on" : "Outputs off").font(Signal.sans(11))
                .foregroundStyle(live.showScreens ? Signal.inkSubtle : Signal.program).fixedSize()
        }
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

    private func preview(_ s: ScreenConfig, uniform: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            // In the grid every tile is the same 16:9 cell, so a wide LED does not make a row uneven.
            Group {
                if uniform {
                    Color.black.aspectRatio(16 / 9, contentMode: .fit)
                        .overlay(ScreenComposite(screenID: s.id).aspectRatio(s.previewAspect, contentMode: .fit))
                } else {
                    ScreenComposite(screenID: s.id).aspectRatio(s.previewAspect, contentMode: .fit)
                }
            }
                .clipShape(RoundedRectangle(cornerRadius: 3))
                // A red edge while the screen puts something out.
                .overlay {
                    let onAir = OutputPreviews.showsSomething(s)
                    RoundedRectangle(cornerRadius: 3).stroke(onAir ? Signal.program : Signal.line, lineWidth: onAir ? 2 : 1)
                }
            HStack(spacing: 4) {
                Circle().fill(s.output == .none || !live.showScreens ? Signal.inkSubtle : Signal.success).frame(width: 6, height: 6)
                Text(s.name).font(Signal.sans(12, .semibold)).lineLimit(1)
                Spacer(minLength: 0)
                Text(outputName(s)).font(Signal.sans(10)).foregroundStyle(Signal.inkSubtle).lineLimit(1)
            }
        }
    }

    private func outputName(_ s: ScreenConfig) -> String {
        switch s.output {
        case .none: "off"
        case .window: "window"
        case .display: "display"
        case .decklink(_, _, let key): key ? "fill + key" : "SDI"
        case .decklinkFillKey: "fill + key"
        case .decklinkGroup(let t): "SDI × \(t.count)"
        case .ndi(_, let alpha): alpha ? "NDI + alpha" : "NDI"
        }
    }
}


/// The screens' order, which the Outputs previews, the screen pickers and get_show follow. Set by
/// dragging previews in the All screens grid, their Move menu, or set_object's position.
@MainActor
enum ScreenOrder {
    static func move(_ id: UUID, before target: UUID) {
        Store.shared.editShow { s in
            guard let from = s.screens.firstIndex(where: { $0.id == id }) else { return }
            let sc = s.screens.remove(at: from)
            let to = s.screens.firstIndex(where: { $0.id == target }) ?? s.screens.count
            // Dragging forward drops it after the target, as a list does.
            s.screens.insert(sc, at: from <= to ? min(to + 1, s.screens.count) : to)
        }
    }

    static func move(_ id: UUID, to index: Int) {
        Store.shared.editShow { s in
            guard let from = s.screens.firstIndex(where: { $0.id == id }) else { return }
            let sc = s.screens.remove(at: from)
            s.screens.insert(sc, at: max(0, min(index, s.screens.count)))
        }
    }

    @ViewBuilder static func menu(_ id: UUID) -> some View {
        let screens = Store.shared.show.screens
        let i = screens.firstIndex { $0.id == id } ?? 0
        Button("Move to first") { move(id, to: 0) }.disabled(i == 0)
        Button("Move earlier") { move(id, to: i - 1) }.disabled(i == 0)
        Button("Move later") { move(id, to: i + 1) }.disabled(i >= screens.count - 1)
        Button("Move to last") { move(id, to: screens.count - 1) }.disabled(i >= screens.count - 1)
    }
}
