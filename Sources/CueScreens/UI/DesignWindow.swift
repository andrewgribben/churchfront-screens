import AppKit
import SwiftUI

/// Edit mode's Design workspace: looks, themes, stage layouts, lower thirds and canvases in one source
/// list, with the picked one's editor beside it. The same view can move to a window of its own for a
/// second display (Option Shift Command 1); the Edit tab then says where it went, and either side brings it back.
@MainActor
@Observable
final class DesignWindow {
    static let shared = DesignWindow()

    enum Pick: Hashable {
        case look(UUID?)
        case themes(UUID?)
        case stage(UUID?)
        case lowerThird(UUID?)
        case messageStyle(UUID?)
        case prop(UUID?)
        case canvas(UUID?)
        case transitions
        case brand                       // the brand's colours and fonts
        case logo
    }
    var pick: Pick = .look(nil)
    /// The sample the theme preview draws, by presentation type.
    var sample: PresentationKind = .song
    /// When Preview was pressed: the theme preview plays its build from then.
    var previewStart: Date? = nil
    /// The presentation a theme link came from, for "Back to" it.
    var backTo: UUID? = nil
    /// True while the Design area is in its own window instead of Edit's tab.
    var poppedOut = false
    @ObservationIgnored var opener: OpenWindowAction?
    /// The area's one name, used for its tab, its window's title, the View menu and every link to it.
    nonisolated static let title = "Design"

    /// Shows one thing in Design: Edit mode on its Design tab (and the separate window to the front
    /// when Design is in it). `from`: the presentation a theme link was followed from.
    static func open(_ pick: Pick? = nil, from presentation: UUID? = nil) {
        // Props have their own Edit tab now; links and commands that named Design's Props land there.
        if case .prop(let id) = pick { UIState.shared.editProp(id); return }
        let d = shared
        if let pick { d.pick = pick.resolved }
        d.backTo = presentation
        let ui = UIState.shared
        if ui.mode != .program { ui.mode = .program }
        ui.editTab = .design
        if d.poppedOut { d.opener?(id: "design") }
    }

    /// Moves Design to its own window, for a second display.
    static func popOut() {
        shared.poppedOut = true
        shared.opener?(id: "design")
    }

    /// Puts Design back in Edit's tab and closes its window.
    static func bringBack() {
        shared.poppedOut = false
        for w in NSApp.windows where w.identifier?.rawValue.hasPrefix("design") == true { w.close() }
        let ui = UIState.shared
        if ui.mode != .program { ui.mode = .program }
        ui.editTab = .design
    }

    /// Back to the presentation a theme link came from, in the Slides workspace.
    static func goBack() {
        let ui = UIState.shared
        if let id = shared.backTo, Store.shared.presentation(id) != nil { ui.presentationID = id }
        shared.backTo = nil
        ui.editTab = .slides
    }
}

extension DesignWindow.Pick {
    /// A pick with no id lands on the first of its kind.
    @MainActor var resolved: Self {
        let s = Store.shared.show
        switch self {
        case .look(nil): return .look(Store.shared.currentLook.id)
        case .themes(nil): return .themes(s.themes.first?.id)
        case .stage(nil): return .stage(s.stageLayouts.first?.id)
        case .lowerThird(nil): return .lowerThird(s.lowerThirds.first?.id)
        case .messageStyle(nil): return .messageStyle(s.messageStyles.first?.id)
        case .prop(nil): return .prop(s.props.first?.id)
        case .canvas(nil): return .canvas(s.canvases.first?.id)
        default: return self
        }
    }

    /// The source list's section, by the word a command uses.
    static func named(_ s: String) -> Self? {
        switch s.lowercased() {
        case "looks", "look": .look(nil)
        case "themes", "theme": .themes(nil)
        case "stage", "stage layouts", "stage layout": .stage(nil)
        case "lower thirds", "lower third": .lowerThird(nil)
        case "message styles", "message style", "messagestyles", "messages look", "message look": .messageStyle(nil)
        case "props", "prop", "overlays", "overlay": .prop(nil)
        case "canvases", "canvas": .canvas(nil)
        case "transitions", "transition", "fades", "fade": .transitions
        case "brand", "colours", "colors", "fonts", "brand colours", "brand colors", "colours and fonts", "colors and fonts", "brand fonts": .brand
        case "logo", "brand logo": .logo
        default: nil
        }
    }
}

/// Edit's Design tab: the area itself, or a note saying it is in its own window.
struct DesignTab: View {
    var design = DesignWindow.shared

    var body: some View {
        if design.poppedOut {
            VStack(alignment: .leading, spacing: 8) {
                Text("Design is open in its own window").font(Signal.sans(17, .semibold))
                Text("Move it to the second display, or bring it back here.").font(Signal.sans(13)).foregroundStyle(Signal.inkMuted)
                PillButton(title: "Bring it back") { DesignWindow.bringBack() }.padding(.top, 6)
                    .help("Close the Design window and show Design here")
                Spacer()
            }
            .padding(24)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(Signal.bg)
        } else {
            DesignView()
        }
    }
}

/// The separate Design window: the same area, with a way back into Edit.
struct DesignWindowView: View {
    var body: some View {
        DesignView()
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Button("Put back in Edit") { DesignWindow.bringBack() }
                        .help("Close this window and show Design in Edit mode's tab")
                }
            }
            .onAppear { DesignWindow.shared.poppedOut = true }
            .onDisappear { DesignWindow.shared.poppedOut = false }
    }
}

struct DesignView: View {
    @Bindable var design = DesignWindow.shared
    var ui = UIState.shared
    var store = Store.shared
    @Environment(\.columnWidths) private var columns

    var body: some View {
        HStack(spacing: 0) {
            DesignSidebar().frame(width: columns.left)   // the service column's width in Show and Edit
            Hairline(vertical: true)
            Group {
                switch design.pick {
                case .look(let id):
                    // Picking a look in the list picks its row in the grid, on the screen picked before.
                    LooksPage()
                        .onAppear { selectLook(id) }
                        .onChange(of: id) { _, n in selectLook(n) }
                case .themes(let id):
                    if let i = store.show.themes.firstIndex(where: { $0.id == id }) {
                        VStack(spacing: 0) {
                            themeBar(store.show.themes[i])
                            ThemeEditor(theme: store.showBinding.themes[i])
                        }
                    } else { empty("Choose a theme, or add one with +") }
                case .stage(let id):
                    if let i = store.show.stageLayouts.firstIndex(where: { $0.id == id }) {
                        StageDesigner(layout: store.showBinding.stageLayouts[i])
                            .id(id)
                    } else { empty("Choose a stage layout, or add one with +") }
                case .lowerThird(let id):
                    if let i = store.show.lowerThirds.firstIndex(where: { $0.id == id }) {
                        LowerThirdEditor(design: store.showBinding.lowerThirds[i])
                    } else { empty("Add a lower third with +, then choose it on a screen in a look") }
                case .messageStyle(let id):
                    if let i = store.show.messageStyles.firstIndex(where: { $0.id == id }) {
                        MessageStyleEditor(style: store.showBinding.messageStyles[i])
                    } else { empty("Add a message style with +, then pick it for a message in Messages") }
                case .prop:
                    // Props are made and drawn in Edit's Props tab; an old pick shows the way there.
                    VStack(alignment: .leading, spacing: 10) {
                        empty("Props are made and drawn in Edit mode's Props tab.")
                        Button("Open Props") { UIState.shared.editProp(nil) }.padding(.horizontal, 14)
                    }
                case .canvas(let id):
                    CanvasPage().onAppear { if let id { ui.canvasID = id } }.onChange(of: id) { _, n in if let n { ui.canvasID = n } }
                case .transitions:
                    TransitionsPage()
                case .brand:
                    BrandPage()
                case .logo:
                    LogoPage()
                }
            }
            .frame(minWidth: 640, maxWidth: .infinity, maxHeight: .infinity)
            .layoutPriority(1)
        }
        .background(Signal.bg)
        .foregroundStyle(Signal.ink)
        .font(Signal.body)
        .tint(Signal.accent)
        .onAppear { design.pick = design.pick.resolved }
    }

    /// Above a theme: the way back to the slide its link came from, and a note when it is on air now
    /// (a change shows in the room at once).
    @ViewBuilder private func themeBar(_ t: Theme) -> some View {
        let back = design.backTo.flatMap { store.presentation($0) }
        let onAir = DesignView.onAirUse(of: t.id)
        if back != nil || onAir != nil {
            HStack(spacing: 12) {
                if let back {
                    Button { DesignWindow.goBack() } label: {
                        Label("Back to \(back.name)", systemImage: "chevron.left").font(Signal.sans(12))
                    }
                    .buttonStyle(.signalLink)
                    .help("Back to the slides of \(back.name)")
                }
                Spacer()
                if let onAir {
                    HStack(spacing: 5) {
                        Circle().fill(Signal.program).frame(width: 6, height: 6)
                        Text("Used on air in \(onAir). Changes show in the room at once.").font(Signal.sans(12)).foregroundStyle(Signal.inkMuted)
                    }
                }
            }
            .padding(.horizontal, 18).frame(height: 32)
            .overlay(alignment: .bottom) { Hairline() }
        }
    }

    /// The presentation on air whose words this theme draws, if any.
    @MainActor static func onAirUse(of theme: UUID) -> String? {
        let live = Live.shared, store = Store.shared
        guard let p = live.presentation(for: live.slide) ?? live.presentation(for: live.announcement) else { return nil }
        return store.theme(for: p).id == theme ? p.name : nil
    }

    private func selectLook(_ id: UUID?) {
        guard let id, ui.lookCell?.look != id,
              let screen = ui.lookCell?.screen ?? store.show.screens.first(where: \.enabled)?.id else { return }
        ui.lookCell = .init(look: id, screen: screen)
    }

    private func empty(_ text: String) -> some View {
        Text(text).foregroundStyle(Signal.inkMuted).frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

// MARK: - The source list

/// The Design sidebar's sections, each folded or open by the chevron in its header. Which are folded is kept
/// between launches under its own key; the system's own sidebar folding is turned off, because its chevron shows
/// only on hover and sits under the header's + button, so a folded section could not be found again.
enum DesignSection: String, CaseIterable {
    case looks, themes, stage, lowerThirds, messageStyles, canvases, show, brand

    var title: String {
        switch self {
        case .looks: "Looks"
        case .themes: "Themes"
        case .stage: "Stage layouts"
        case .lowerThirds: "Lower thirds"
        case .messageStyles: "Message styles"
        case .canvases: "Canvases"
        case .show: "Show"
        case .brand: "Brand"
        }
    }

    /// The folded sections' names, one per line. A new key: nothing folded before this was kept by the app, so every
    /// section starts open.
    static let foldedKey = "designSidebarFolded"

    /// A section by its name or title, singular too ("theme", "stage layouts", "lower third").
    static func named(_ w: String) -> DesignSection? {
        let k = w.lowercased().replacingOccurrences(of: " ", with: "").replacingOccurrences(of: "-", with: "")
        return allCases.first { s in
            let t = s.title.lowercased().replacingOccurrences(of: " ", with: "")
            return [s.rawValue.lowercased(), t].contains(k) || [k + "s", k + "es"].contains(t)
        } ?? (["stagelayout", "stages"].contains(k) ? .stage : ["transitions", "transition"].contains(k) ? .show : nil)
    }

    static func folded(_ raw: String) -> Set<DesignSection> {
        Set(raw.split(separator: "\n").compactMap { DesignSection(rawValue: String($0)) })
    }
    static func raw(_ folded: Set<DesignSection>) -> String { folded.map(\.rawValue).sorted().joined(separator: "\n") }

    static var folded: Set<DesignSection> { folded(UserDefaults.standard.string(forKey: foldedKey) ?? "") }
    static func isOpen(_ s: DesignSection) -> Bool { !folded.contains(s) }

    /// Opens (true), folds (false) or flips (nil) a section, as its chevron does.
    static func set(_ s: DesignSection, open: Bool?) {
        var f = folded
        if open ?? f.contains(s) { f.remove(s) } else { f.insert(s) }
        UserDefaults.standard.set(raw(f), forKey: foldedKey)
    }
}

struct DesignSidebar: View {
    @Bindable var design = DesignWindow.shared
    var store = Store.shared
    var live = Live.shared
    @State private var deleting: DesignWindow.Pick?
    @AppStorage(DesignSection.foldedKey) private var foldedRaw = ""
    private func isOpen(_ s: DesignSection) -> Bool { !DesignSection.folded(foldedRaw).contains(s) }

    var body: some View {
        List(selection: Binding<DesignWindow.Pick?>(get: { design.pick }, set: { if let p = $0 { design.pick = p } })) {
            Section {
                if isOpen(.looks) {
                    ForEach(store.show.looks) { l in
                        HStack(spacing: 6) {
                            Image(systemName: "rectangle.3.group").foregroundStyle(Signal.inkSubtle)
                            Text(l.name).lineLimit(2).layoutPriority(1).help(l.name)
                            Spacer()
                            if l.id == store.currentLook.id {
                                HStack(spacing: 4) {
                                    Circle().fill(Signal.program).frame(width: 6, height: 6)
                                    Text("On air").font(Signal.sans(11, .semibold)).foregroundStyle(Signal.program)
                                }
                                .fixedSize()
                            }
                        }
                        .tag(DesignWindow.Pick.look(l.id))
                        .contextMenu {
                            Button("Make live") { live.perform(.setLook(l.id)) }
                            Button("Duplicate") { duplicateLook(l) }
                            Divider()
                            Button("Delete…", role: .destructive) { deleting = .look(l.id) }
                        }
                    }
                    .onMove { from, to in store.editShow { s in s.looks.move(fromOffsets: from, toOffset: to) } }
                }
            } header: { header(.looks) { addLook() } }
            .collapsible(false)

            Section {
                if isOpen(.themes) {
                    ForEach(store.show.themes) { t in
                        HStack(spacing: 6) {
                            Image(systemName: "textformat").foregroundStyle(Signal.inkSubtle)
                            // The types a theme is for sit under its name, so neither cuts the other off.
                            VStack(alignment: .leading, spacing: 1) {
                                Text(t.name).lineLimit(2).help(t.name)
                                if !typesUsing(t).isEmpty {
                                    Text(typesUsing(t)).font(Signal.sans(10)).foregroundStyle(Signal.inkSubtle).lineLimit(1)
                                }
                            }
                            Spacer()
                        }
                        .tag(DesignWindow.Pick.themes(t.id))
                        .draggable(ThemeDrag.prefix + t.id.uuidString)
                        .contextMenu {
                            Menu("Use for") {
                                ForEach(PresentationKind.allCases, id: \.self) { k in
                                    Button(k.plural) { store.setTypeTheme(k, t.id) }
                                }
                            }
                            Button("Duplicate") { duplicateTheme(t) }
                            Divider()
                            Button("Delete…", role: .destructive) { deleting = .themes(t.id) }
                        }
                    }
                    .onMove { from, to in store.editShow { s in s.themes.move(fromOffsets: from, toOffset: to) } }
                }
            } header: { header(.themes) { addTheme() } }
            .collapsible(false)

            Section {
                if isOpen(.stage) {
                    ForEach(store.show.stageLayouts) { l in
                        HStack(spacing: 6) {
                            Image(systemName: "music.mic").foregroundStyle(Signal.inkSubtle)
                            Text(l.name).lineLimit(2).layoutPriority(1).help(l.name)
                            Spacer()
                            if store.show.screens.contains(where: { $0.role == .stage && store.stageLayoutID(for: $0) == l.id }) {
                                Badge(text: "On stage", tone: .success).fixedSize()
                            }
                        }
                        .tag(DesignWindow.Pick.stage(l.id))
                        // Drag onto a slide in the main window: the slide puts this layout up.
                        .slideCommand(SlideCommand(title: "Stage \(l.name)", actions: [.setStageLayout(screen: nil, layout: l.id)]))
                        .contextMenu {
                            Button("Show on stage now") { live.perform(.setStageLayout(screen: nil, layout: l.id)) }
                            Button("Duplicate") { duplicateStage(l) }
                            Divider()
                            Button("Delete…", role: .destructive) { deleting = .stage(l.id) }
                        }
                    }
                    .onMove { from, to in store.editShow { s in s.stageLayouts.move(fromOffsets: from, toOffset: to) } }
                }
            } header: { header(.stage) { addStage() } }
            .collapsible(false)

            Section {
                if isOpen(.lowerThirds) {
                    ForEach(store.show.lowerThirds) { l in
                        HStack(spacing: 6) {
                            Image(systemName: "rectangle.bottomthird.inset.filled").foregroundStyle(Signal.inkSubtle)
                            Text(l.name).lineLimit(2).layoutPriority(1).help(l.name)
                            Spacer()
                            if store.show.looks.contains(where: { $0.screens.values.contains { $0.lowerThirdID == l.id } }) {
                                Badge(text: "In a look", tone: .success).fixedSize()
                            }
                        }
                        .tag(DesignWindow.Pick.lowerThird(l.id))
                        .contextMenu {
                            Button("Duplicate") { var c = l; c.id = UUID(); c.name += " copy"; store.editShow { $0.lowerThirds.append(c) }; design.pick = .lowerThird(c.id) }
                            Divider()
                            Button("Delete…", role: .destructive) { deleting = .lowerThird(l.id) }
                        }
                    }
                    .onMove { from, to in store.editShow { s in s.lowerThirds.move(fromOffsets: from, toOffset: to) } }
                }
            } header: {
                header(.lowerThirds) {
                    // No menu arrow: next to the section's own chevron it read as a second one.
                    Menu {
                        ForEach(LowerThird.starters, id: \.name) { st in
                            Button(st.name) {
                                // From the starting design, in the brand's fonts and colours.
                                var n = store.show.brand.lowerThird(st); n.id = UUID(); store.editShow { $0.lowerThirds.append(n) }
                                DesignSection.set(.lowerThirds, open: true); design.pick = .lowerThird(n.id)
                            }
                        }
                    } label: { Image(systemName: "plus").font(.system(size: 10, weight: .semibold)) }
                    .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().foregroundStyle(Signal.inkMuted)
                    .help("New, from a starting design")
                }
            }
            .collapsible(false)

            // How messages look. Each message picks one in Messages; the words stay there.
            Section {
                if isOpen(.messageStyles) {
                    ForEach(store.show.messageStyles) { m in
                        let used = store.show.messages(styled: m.id).count
                        HStack(spacing: 6) {
                            Image(systemName: m.box.h >= 900 ? "rectangle" : "rectangle.bottomthird.inset.filled").foregroundStyle(Signal.inkSubtle)
                            Text(m.name).lineLimit(2).layoutPriority(1).help(m.name)
                            Spacer()
                            Text(used == 0 ? "none" : "\(used) message\(used == 1 ? "" : "s")")
                                .font(Signal.sans(10)).foregroundStyle(Signal.inkSubtle).fixedSize()
                        }
                        .tag(DesignWindow.Pick.messageStyle(m.id))
                        .contextMenu {
                            Button("Duplicate") { duplicateMessageStyle(m) }
                            Divider()
                            Button("Delete…", role: .destructive) { deleting = .messageStyle(m.id) }
                                .disabled(store.show.messageStyles.count == 1 && used > 0)
                        }
                    }
                    .onMove { from, to in store.editShow { s in s.messageStyles.move(fromOffsets: from, toOffset: to) } }
                }
            } header: { header(.messageStyles) { addMessageStyle() } }
            .collapsible(false)

            // Canvases: one picture across several screens. They decide what each screen shows, so they live here.
            Section {
                if isOpen(.canvases) {
                    ForEach(store.show.canvases) { c in
                        HStack(spacing: 6) {
                            Image(systemName: "rectangle.split.3x1").foregroundStyle(Signal.inkSubtle)
                            Text(c.name).lineLimit(2).layoutPriority(1).help(c.name)
                            Spacer()
                            Text("\(c.width) × \(c.height)").font(Signal.sans(10)).foregroundStyle(Signal.inkSubtle).fixedSize()
                        }
                        .tag(DesignWindow.Pick.canvas(c.id))
                        .contextMenu {
                            Button("Delete…", role: .destructive) { deleting = .canvas(c.id) }
                        }
                    }
                    if store.show.canvases.isEmpty {
                        Text("None yet").foregroundStyle(Signal.inkSubtle).tag(DesignWindow.Pick.canvas(nil))
                    }
                }
            } header: { header(.canvases) { addCanvas() } }
            .collapsible(false)

            // The one home for transitions: the show's, each screen's, and who has their own.
            Section {
                if isOpen(.show) {
                    HStack(spacing: 6) {
                        Image(systemName: "rectangle.righthalf.inset.filled.arrow.right").foregroundStyle(Signal.inkSubtle)
                        VStack(alignment: .leading, spacing: 1) {
                            Text("Transitions")
                            Text("Words \(store.show.slideTransition.summary), media \(store.show.mediaTransition.summary)")
                                .font(Signal.sans(10)).foregroundStyle(Signal.inkSubtle).lineLimit(1)
                        }
                        Spacer()
                    }
                    .tag(DesignWindow.Pick.transitions)
                }
            } header: { header(.show) { EmptyView() } }
            .collapsible(false)

            // The church's colours and fonts, which new designs start from, and the logo Clear to logo shows.
            Section {
                if isOpen(.brand) {
                    HStack(spacing: 6) {
                        Image(systemName: "paintpalette").foregroundStyle(Signal.inkSubtle)
                        VStack(alignment: .leading, spacing: 1) {
                            Text("Colours and fonts")
                            if !store.show.brand.allColors.isEmpty {
                                HStack(spacing: 2) {
                                    ForEach(store.show.brand.allColors.prefix(8)) { c in
                                        RoundedRectangle(cornerRadius: 2).fill(c.color.color).frame(width: 10, height: 10)
                                    }
                                }
                            } else {
                                Text("Not set").font(Signal.sans(10)).foregroundStyle(Signal.inkSubtle)
                            }
                        }
                        Spacer()
                    }
                    .tag(DesignWindow.Pick.brand)
                    HStack(spacing: 6) {
                        Image(systemName: "seal").foregroundStyle(Signal.inkSubtle)
                        VStack(alignment: .leading, spacing: 1) {
                            Text("Logo")
                            Text(store.show.logo?.name ?? "None").font(Signal.sans(10)).foregroundStyle(Signal.inkSubtle).lineLimit(1)
                        }
                        Spacer()
                    }
                    .tag(DesignWindow.Pick.logo)
                }
            } header: { header(.brand) { EmptyView() } }
            .collapsible(false)
        }
        .listStyle(.sidebar)
        .scrollContentBackground(.hidden)
        .background(Signal.surface)
        .confirmationDialog("Delete \(deletingName)?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } })) {
            Button("Delete", role: .destructive) { delete() }
        } message: { Text(deletingNote) }
    }

    /// A section header: an always-shown chevron and the title, which fold or open the section when clicked, and
    /// the section's + at the end. A + opens a folded section, so what it makes can be seen.
    private func header(_ section: DesignSection, add: @escaping () -> Void) -> some View {
        header(section) {
            Button { DesignSection.set(section, open: true); add() } label: {
                Image(systemName: "plus").font(.system(size: 10, weight: .semibold))
            }
            .buttonStyle(.plain).foregroundStyle(Signal.inkMuted).help("New")
        }
    }

    private func header(_ section: DesignSection, @ViewBuilder trailing: () -> some View) -> some View {
        let open = isOpen(section)
        return HStack(spacing: 4) {
            Button { DesignSection.set(section, open: nil) } label: {
                HStack(spacing: 4) {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 9, weight: .bold))
                        .rotationEffect(.degrees(open ? 90 : 0))
                        .frame(width: 10)
                        .foregroundStyle(Signal.inkMuted)
                    Text(section.title)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(open ? "Fold \(section.title)" : "Open \(section.title)")
            .accessibilityLabel(section.title)
            .accessibilityValue(open ? "Open" : "Folded")
            trailing()
        }
    }

    /// "Songs, Scripture": the types that use this theme.
    private func typesUsing(_ t: Theme) -> String {
        PresentationKind.allCases.filter { store.show.typeThemes?[$0.rawValue] == t.id }.map(\.plural).joined(separator: ", ")
    }

    private func addLook() {
        let l = Look(name: "New Look")
        store.editShow { $0.looks.append(l) }
        design.pick = .look(l.id)
    }
    private func duplicateLook(_ l: Look) {
        var c = l; c.id = UUID(); c.name += " copy"
        store.editShow { $0.looks.append(c) }
        design.pick = .look(c.id)
    }
    private func addTheme() {
        // A new theme starts from the brand (its body font, light words on its dark background); Duplicate copies one.
        let t = store.show.brand.theme(named: ShowCreate.unique("New Theme", store.show.themes.map(\.name)))
        store.editShow { $0.themes.append(t) }
        design.pick = .themes(t.id)
    }
    private func duplicateTheme(_ t: Theme) {
        var c = t; c.id = UUID(); c.name += " copy"
        store.editShow { $0.themes.append(c) }
        design.pick = .themes(c.id)
    }
    private func addStage() {
        var l = Defaults.stageLayout(); l.name = "New Stage Layout"
        store.editShow { $0.stageLayouts.append(l) }
        design.pick = .stage(l.id)
    }
    private func addMessageStyle() {
        // A new style starts from the brand (its body font, light words on a dark bar); Duplicate copies one.
        let m = store.show.brand.messageStyle(named: ShowCreate.unique("New message style", store.show.messageStyles.map(\.name)))
        store.editShow { $0.messageStyles.append(m) }
        design.pick = .messageStyle(m.id)
    }
    private func duplicateMessageStyle(_ m: MessageStyle) {
        var c = m; c.id = UUID(); c.name = ShowCreate.unique(m.name + " copy", store.show.messageStyles.map(\.name))
        store.editShow { $0.messageStyles.append(c) }
        design.pick = .messageStyle(c.id)
    }
    private func addCanvas() {
        let c = MediaCanvas(name: "New canvas")
        store.editShow { $0.canvases.append(c) }
        design.pick = .canvas(c.id)
    }
    private func duplicateStage(_ l: StageLayout) {
        var c = l; c.id = UUID(); c.name += " copy"
        c.items = c.items.map { var i = $0; i.id = UUID(); return i }
        store.editShow { $0.stageLayouts.append(c) }
        design.pick = .stage(c.id)
    }

    private var deletingName: String {
        switch deleting {
        case .look(let id): store.look(id)?.name ?? "this look"
        case .themes(let id): store.theme(id)?.name ?? "this theme"
        case .stage(let id): store.show.stageLayouts.first { $0.id == id }?.name ?? "this stage layout"
        case .lowerThird(let id): store.show.lowerThirds.first { $0.id == id }?.name ?? "this lower third"
        case .messageStyle(let id): store.show.messageStyles.first { $0.id == id }?.name ?? "this message style"
        case .prop(let id): store.show.props.first { $0.id == id }?.name ?? "this prop"
        case .canvas(let id): store.canvas(id)?.name ?? "this canvas"
        case .transitions, .brand, .logo, nil: ""
        }
    }
    private var deletingNote: String {
        switch deleting {
        case .themes(let id):
            let own = store.presentations.filter { $0.themeID == id }.count
            let types = PresentationKind.allCases.filter { store.show.typeThemes?[$0.rawValue] == id }.map(\.plural)
            var parts: [String] = []
            if own > 0 { parts.append("\(own) presentation\(own == 1 ? "" : "s") picked it and will follow their type instead") }
            if !types.isEmpty { parts.append("\(types.joined(separator: ", ")) will use the first theme until you choose another") }
            return parts.isEmpty ? "Nothing uses it." : parts.joined(separator: ". ") + "."
        case .stage: return "Stage screens and looks that use it go back to their own layout."
        case .lowerThird: return "Looks that use it show the words with their theme again."
        case .messageStyle(let id?):
            let used = store.show.messages(styled: id).map(\.name)
            let next = store.show.messageStyles.first { $0.id != id }?.name ?? ""
            return used.isEmpty ? "No message uses it." : "\(used.joined(separator: ", ")) will use \(next) instead."
        case .prop: return "It comes off the screens if it is up. Slides and macros that show it skip it."
        case .canvas: return "Its screens go back to showing their own media."
        default: return "Screens keep showing what they show now."
        }
    }

    private func delete() {
        switch deleting {
        case .look(let id?):
            store.editShow { s in s.looks.removeAll { $0.id == id }; if s.lookID == id { s.lookID = s.looks.first?.id } }
            design.pick = .look(nil).resolved
        case .themes(let id?):
            store.editShow { s in
                s.themes.removeAll { $0.id == id }
                if var m = s.typeThemes { for (k, v) in m where v == id { m[k] = nil }; s.typeThemes = m }
                for i in s.looks.indices { for (sid, var sl) in s.looks[i].screens where sl.themeID == id { sl.themeID = nil; s.looks[i].screens[sid] = sl } }
            }
            for var p in store.presentations where p.themeID == id || p.streamThemeID == id {
                if p.themeID == id { p.themeID = nil }
                if p.streamThemeID == id { p.streamThemeID = nil }
                store.update(p)
            }
            design.pick = .themes(nil).resolved
        case .stage(let id?):
            store.editShow { s in
                s.stageLayouts.removeAll { $0.id == id }
                for i in s.screens.indices where s.screens[i].stageLayoutID == id { s.screens[i].stageLayoutID = s.stageLayouts.first?.id }
                for i in s.looks.indices { for (sid, var sl) in s.looks[i].screens where sl.stageLayoutID == id { sl.stageLayoutID = nil; s.looks[i].screens[sid] = sl } }
            }
            live.stageLayouts = live.stageLayouts.filter { $0.value != id }
            design.pick = .stage(nil).resolved
        case .lowerThird(let id?):
            store.editShow { s in
                s.lowerThirds.removeAll { $0.id == id }
                for i in s.looks.indices { for (sid, var sl) in s.looks[i].screens where sl.lowerThirdID == id { sl.lowerThirdID = nil; s.looks[i].screens[sid] = sl } }
            }
            design.pick = .lowerThird(nil).resolved
        case .prop(let id?):
            if live.props.contains(id) { live.perform(.toggleProp(id)) }
            store.editShow { s in
                s.props.removeAll { $0.id == id }
                for i in s.propCollections.indices { s.propCollections[i].items.removeAll { $0 == id } }
            }
            design.pick = .prop(nil).resolved
        case .messageStyle(let id?):
            store.editShow { s in
                // Its messages move to the first other style; the last one in use can't be deleted.
                let next = s.messageStyles.first(where: { $0.id != id })?.id
                guard next != nil || !s.messages.contains(where: { $0.styleID == id }) else { return }
                for i in s.messages.indices where s.messages[i].styleID == id { s.messages[i].styleID = next }
                s.messageStyles.removeAll { $0.id == id }
            }
            design.pick = .messageStyle(nil).resolved
        case .canvas(let id?):
            store.editShow { s in
                s.canvases.removeAll { $0.id == id }
                for i in s.screens.indices where s.screens[i].canvasID == id { s.screens[i].canvasID = nil }
            }
            design.pick = .canvas(nil).resolved
        default: break
        }
        deleting = nil
    }
}

/// A theme dragged from the list onto a look's screen.
enum ThemeDrag {
    static let prefix = "cuescreens-theme:"
    static func id(_ s: String) -> UUID? { s.hasPrefix(prefix) ? UUID(uuidString: String(s.dropFirst(prefix.count))) : nil }
}

// MARK: - Theme editor

/// A theme on a big preview: drag the text box to move it, its corner to size
/// it; type, font, color and background on the right.
struct ThemeEditor: View {
    @Binding var theme: Theme
    @Bindable var design = DesignWindow.shared
    var store = Store.shared
    @Environment(\.columnWidths) private var columns

    var body: some View {
        // One split only (the window's): a split inside a split shared its width badly and clipped the preview.
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 12) {
                // The name and the preview picker side by side where they fit; at the window's default size
                // the five segments don't, so the picker becomes a menu instead of pushing the pane off its left edge.
                ViewThatFits(in: .horizontal) {
                    header(segmented: true)
                    header(segmented: false)
                }
                ThemeCanvas(theme: $theme, sample: design.sample, previewStart: design.previewStart)
                    .aspectRatio(16 / 9, contentMode: .fit)
                    .frame(maxWidth: .infinity)
                usedBy
                Spacer(minLength: 0)
            }
            .padding(18)
            .frame(minWidth: 360, maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            Hairline(vertical: true)
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    ThemeTextInspector(style: $theme.text)
                    TextEffectsInspector(style: $theme.text)
                    TextBuildInspector(animation: Binding(get: { theme.text.animation }, set: { theme.text.animation = $0 })) { design.previewStart = Date() }
                    boxInspector
                    backgroundInspector
                }
                .padding(16)
            }
            .frame(width: columns.right)   // the right column's width in Show and Edit
            .background(Signal.surface)
        }
    }

    private func header(segmented: Bool) -> some View {
        HStack(spacing: 10) {
            TextField("Name", text: $theme.name).textFieldStyle(.plain).font(Signal.sans(20, .bold))
                .frame(minWidth: 180).layoutPriority(1)
            Spacer(minLength: 0)
            Group {
                if segmented {
                    Picker("Preview", selection: $design.sample) {
                        ForEach(PresentationKind.allCases, id: \.self) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.segmented)
                } else {
                    Picker("Preview", selection: $design.sample) {
                        ForEach(PresentationKind.allCases, id: \.self) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.menu)
                }
            }
            .fixedSize()
            .help("What the preview shows")
        }
    }

    /// Which types this theme is the default for, as switches, and who picked it on their own.
    private var usedBy: some View {
        VStack(alignment: .leading, spacing: 8) {
            Caps("Default theme for")
            FlowRow(spacing: 6) {
                ForEach(PresentationKind.allCases, id: \.self) { k in
                    let on = store.show.typeThemes?[k.rawValue] == theme.id
                    Button {
                        store.setTypeTheme(k, on ? nil : theme.id)
                    } label: {
                        Label(k.plural, systemImage: on ? "checkmark" : k.icon)
                            .font(Signal.sans(12, .semibold))
                            .padding(.horizontal, 10).frame(height: 26)
                            .foregroundStyle(on ? Signal.accent : Signal.inkMuted)
                            .background(Capsule().fill(on ? Signal.accentSoft : Signal.surfaceRaised))
                    }
                    .buttonStyle(.plain)
                    .help(on ? "\(k.plural) use this theme. Click to stop." : "Use this theme for \(k.plural.lowercased())")
                }
            }
            let own = store.presentations.filter { $0.themeID == theme.id }.count
            let looks = store.show.looks.filter { $0.screens.values.contains { $0.themeID == theme.id } }.map(\.name)
            Text([own > 0 ? "\(own) presentation\(own == 1 ? "" : "s") picked it on their own" : nil,
                  looks.isEmpty ? nil : "Looks: \(looks.joined(separator: ", "))"].compactMap { $0 }.joined(separator: ". "))
                .font(Signal.bodySm).foregroundStyle(Signal.inkMuted)
        }
    }

    private var boxInspector: some View {
        VStack(alignment: .leading, spacing: 8) {
            Caps("Text box")
            HStack(spacing: 6) {
                ForEach([("Full", Box.safe), ("Lower third", Box.lowerThird), ("Top", Box(x: 120, y: 60, w: 1680, h: 300))], id: \.0) { name, b in
                    PillButton(title: name) { theme.textBox = b }
                }
            }
            Grid(alignment: .leading, horizontalSpacing: 8, verticalSpacing: 6) {
                GridRow { number("X", $theme.textBox.x); number("Y", $theme.textBox.y) }
                GridRow { number("Width", $theme.textBox.w); number("Height", $theme.textBox.h) }
            }
            Text("Or drag the box on the preview. Its corner sizes it.").font(Signal.bodySm).foregroundStyle(Signal.inkSubtle)
        }
    }

    private var backgroundInspector: some View {
        VStack(alignment: .leading, spacing: 8) {
            Caps("Background")
            HStack {
                ColorPicker("Color", selection: Binding(get: { theme.background.color }, set: { theme.background = RGBA($0) }))
                Spacer()
                PillButton(title: "Transparent") { theme.background = .clear }
                    .help("Nothing behind the words: video and pictures on the media layer show through")
            }
            HStack {
                Text(theme.media?.name ?? "No picture or video").lineLimit(1).foregroundStyle(Signal.inkMuted)
                Spacer()
                PillButton(title: "Choose…") { if let p = pickFile() { theme.media = MediaRef.from(url: URL(fileURLWithPath: p)) } }
                if theme.media != nil { PillButton(title: "Remove") { theme.media = nil } }
            }
        }
    }

    private func number(_ label: String, _ v: Binding<Double>) -> some View {
        HStack(spacing: 4) {
            Text(label).foregroundStyle(Signal.inkMuted).frame(width: 46, alignment: .leading)
            TextField("", value: v, format: .number.precision(.fractionLength(0))).textFieldStyle(.roundedBorder).frame(width: 70)
        }
    }
}

/// The preview: a sample slide in the theme, with its text box to drag.
struct ThemeCanvas: View {
    @Binding var theme: Theme
    var sample: PresentationKind
    var previewStart: Date? = nil
    @State private var start: Box?

    static func slide(_ kind: PresentationKind) -> Slide {
        switch kind {
        case .song: .text("Amazing grace how sweet the sound\nThat saved a wretch like me")
        case .message: .text("Grace changes everything")
        case .announcement: .text("Family lunch after the second service\nEveryone is welcome")
        case .scripture: .text("For God so loved the world, that he gave his only begotten Son\nJohn 3:16")
        case .other: .text("Welcome")
        }
    }

    var body: some View {
        GeometryReader { geo in
            let s = min(geo.size.width / canvasSize.width, geo.size.height / canvasSize.height)
            let b = theme.textBox
            ZStack(alignment: .topLeading) {
                CanvasFit(transparent: true) { SlideCanvas(slide: Self.slide(sample), theme: theme).environment(\.buildStart, previewStart) }
                Rectangle()
                    .strokeBorder(Signal.accent, style: StrokeStyle(lineWidth: 1.5, dash: [6, 4]))
                    .background(Color.white.opacity(0.001))
                    .frame(width: b.w * s, height: b.h * s)
                    .offset(x: b.x * s, y: b.y * s)
                    .gesture(DragGesture(minimumDistance: 1)
                        .onChanged { v in
                            let o = start ?? b; if start == nil { start = b }
                            theme.textBox.x = clamp((o.x + v.translation.width / s).rounded(), 0, canvasSize.width - o.w)
                            theme.textBox.y = clamp((o.y + v.translation.height / s).rounded(), 0, canvasSize.height - o.h)
                        }
                        .onEnded { _ in start = nil })
                    .onHover { h in if h { NSCursor.openHand.push() } else { NSCursor.pop() } }
                Circle().fill(Signal.accent).frame(width: 12, height: 12)
                    .offset(x: (b.x + b.w) * s - 6, y: (b.y + b.h) * s - 6)
                    .gesture(DragGesture(minimumDistance: 1)
                        .onChanged { v in
                            let o = start ?? b; if start == nil { start = b }
                            theme.textBox.w = clamp((o.w + v.translation.width / s).rounded(), 100, canvasSize.width - o.x)
                            theme.textBox.h = clamp((o.h + v.translation.height / s).rounded(), 60, canvasSize.height - o.y)
                        }
                        .onEnded { _ in start = nil })
                    .onHover { h in if h { NSCursor.crosshair.push() } else { NSCursor.pop() } }
            }
            .frame(width: canvasSize.width * s, height: canvasSize.height * s)
            .frame(width: geo.size.width, height: geo.size.height)
        }
        .clipShape(RoundedRectangle(cornerRadius: 4))
        .overlay(RoundedRectangle(cornerRadius: 4).stroke(Signal.line))
    }

    private func clamp(_ v: Double, _ lo: Double, _ hi: Double) -> Double { min(max(v, lo), max(lo, hi)) }
}

/// Font, size, color, alignment and effects, laid out for a narrow column.
struct ThemeTextInspector: View {
    @Binding var style: TextStyle

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Caps("Text")
            Picker("Font", selection: $style.font) {
                ForEach(TextStyleEditor.choices(for: style.font), id: \.self) { Text(TextStyleEditor.label($0)).tag($0) }
            }
            HStack {
                Picker("Weight", selection: $style.weight) {
                    ForEach([100, 200, 300, 400, 500, 600, 700, 800, 900], id: \.self) { Text(Self.weightName($0)).tag($0) }
                }
                Toggle("Italic", isOn: $style.italic).toggleStyle(.checkbox)
            }
            HStack {
                Text("Size").foregroundStyle(Signal.inkMuted)
                Slider(value: $style.size, in: 20...220)
                TextField("", value: $style.size, format: .number.precision(.fractionLength(0))).textFieldStyle(.roundedBorder).frame(width: 52)
            }
            HStack {
                ColorPicker("Color", selection: Binding(get: { style.color.color }, set: { style.color = RGBA($0) }))
                Spacer()
                Toggle("All caps", isOn: $style.uppercase).toggleStyle(.checkbox)
            }
            Picker("Across", selection: $style.hAlign) {
                Image(systemName: "text.alignleft").tag(HAlign.leading)
                Image(systemName: "text.aligncenter").tag(HAlign.center)
                Image(systemName: "text.alignright").tag(HAlign.trailing)
            }.pickerStyle(.segmented)
            Picker("Down", selection: $style.vAlign) {
                Text("Top").tag(VAlign.top); Text("Middle").tag(VAlign.middle); Text("Bottom").tag(VAlign.bottom)
            }.pickerStyle(.segmented)
            HStack {
                Text("Line spacing").foregroundStyle(Signal.inkMuted)
                Slider(value: $style.lineSpacing, in: -20...60)
                Text("\(Int(style.lineSpacing))").font(Signal.mono(11)).frame(width: 28, alignment: .trailing)
            }
            Toggle("Shrink to fit", isOn: $style.shrinkToFit).toggleStyle(.checkbox)
            HStack {
                Text("Outline").foregroundStyle(Signal.inkMuted)
                Slider(value: $style.outline, in: 0...12)
                ColorPicker("", selection: Binding(get: { style.outlineColor.color }, set: { style.outlineColor = RGBA($0) })).labelsHidden()
            }
        }
    }

    static func weightName(_ w: Int) -> String {
        switch w {
        case 100: "Thin"
        case 200: "Extra light"
        case 300: "Light"
        case 400: "Regular"
        case 500: "Medium"
        case 600: "Semibold"
        case 700: "Bold"
        case 800: "Extra bold"
        default: "Black"
        }
    }
}

// MARK: - Stage layouts

/// The stage layout editor, with where it is used and how to put it up.
struct StageDesigner: View {
    @Binding var layout: StageLayout
    var store = Store.shared
    var live = Live.shared

    var body: some View {
        let layoutID = layout.id
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 10) {
                    TextField("Name", text: $layout.name).textFieldStyle(.plain).font(Signal.sans(20, .bold))
                    Spacer()
                    // Drag this chip onto a slide: the slide puts the layout up when it goes live.
                    CommandChip(title: "Stage \(layout.name)", icon: "music.mic")
                        .slideCommand(SlideCommand(title: "Stage \(layout.name)", actions: [.setStageLayout(screen: nil, layout: layout.id)]))
                        .help("Drag onto a slide in the main window: that slide puts this layout on the stage screens")
                    PrimaryButton(title: "Show on stage", icon: "play.fill", height: Signal.controlSM) {
                        live.perform(.setStageLayout(screen: nil, layout: layout.id))
                    }
                }
                StageLayoutEditor(layout: $layout)
                let stages = store.show.screens.filter { $0.role == .stage }
                if !stages.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        Caps("Each stage screen's own layout")
                        ForEach(stages) { s in
                            Toggle(s.name, isOn: Binding(get: { s.stageLayoutID == layoutID }, set: { on in
                                store.editShow { sh in
                                    if let i = sh.screens.firstIndex(where: { $0.id == s.id }) {
                                        sh.screens[i].stageLayoutID = on ? layoutID : (sh.stageLayouts.first { $0.id != layoutID }?.id)
                                    }
                                }
                            })).toggleStyle(.checkbox)
                        }
                        Text("A look can change it, and so can a slide with this layout dropped on it, until the next look.")
                            .font(Signal.bodySm).foregroundStyle(Signal.inkSubtle)
                    }
                }
            }
            .padding(18)
        }
    }
}
