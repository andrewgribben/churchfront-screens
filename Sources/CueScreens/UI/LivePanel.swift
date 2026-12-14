import SwiftUI

// MARK: - Tools column pieces

/// The row over a list in the tools column: New on the right.
struct ItemListHeader: View {
    var add: String
    var action: () -> Void
    var body: some View {
        HStack {
            Spacer()
            Button(action: action) { Label(add, systemImage: "plus") }
                .buttonStyle(.signalQuiet).font(Signal.sans(12, .semibold))
        }
    }
}

/// A small button beside an item's name that opens its editor.
struct EditItemButton: View {
    var help: String
    var action: () -> Void
    var body: some View {
        Button(action: action) { Image(systemName: "slider.horizontal.3").font(.system(size: 11, weight: .semibold)) }
            .buttonStyle(.plain).foregroundStyle(Signal.inkMuted).help(help)
            .accessibilityLabel("Edit")
    }
}

/// The line under a panel saying its items go onto slides.
var dragHint: some View {
    Text("Drag any of these onto a slide to fire it when the slide goes live.")
        .font(Signal.sans(11)).foregroundStyle(Signal.inkSubtle).frame(maxWidth: .infinity, alignment: .leading)
}

/// The Macros tab of Show mode's operator panel. Each macro collection is a group of big buttons
/// (Before service, During service, After service), with a collection called "More" (and any macro
/// in no collection) last. Props have a tab of their own.
struct OperatorPanel: View {
    var ui = UIState.shared
    var store = Store.shared
    var live = Live.shared
    @State private var width: CGFloat = 320
    /// Grid of big buttons or a slim list, remembered.
    @AppStorage("operatorMacroList") private var listView = false
    @AppStorage("operatorFolded") private var foldedRaw = ""
    @State private var query = ""

    struct Section { var name: String; var macros: [Macro] }

    /// The macros in the order the operator sees them: each collection, then "More" (and any macro in
    /// no collection) last. The number keys follow this order.
    static func sections(_ s: ShowConfig) -> [Section] {
        if s.macroCollections.isEmpty { return s.macros.isEmpty ? [] : [Section(name: "Macros", macros: s.macros)] }
        let find = { (id: UUID) in s.macros.first { $0.id == id } }
        var out = s.macroCollections.filter { $0.name.lowercased() != "more" }
            .map { Section(name: $0.name, macros: $0.items.compactMap(find)) }.filter { !$0.macros.isEmpty }
        let moreIDs = s.macroCollections.filter { $0.name.lowercased() == "more" }.flatMap(\.items)
        let grouped = Set(s.macroCollections.flatMap(\.items))
        let more = moreIDs.compactMap(find) + s.macros.filter { !grouped.contains($0.id) }
        var seen = Set<UUID>()
        out = out.map { Section(name: $0.name, macros: $0.macros.filter { seen.insert($0.id).inserted }) }
        let rest = more.filter { seen.insert($0.id).inserted }
        if !rest.isEmpty { out.append(Section(name: "More", macros: rest)) }
        return out
    }

    /// Macro for number key n (1...9, then 0 for 10).
    static func macroForKey(_ n: Int, in s: ShowConfig) -> Macro? {
        let all = sections(s).flatMap(\.macros)
        return n >= 1 && n <= all.count && n <= 10 ? all[n - 1] : nil
    }

    private var folded: Set<String> { Set(foldedRaw.split(separator: "\n").map(String.init)) }
    private func toggleFold(_ name: String) {
        var f = folded
        if f.contains(name) { f.remove(name) } else { f.insert(name) }
        foldedRaw = f.sorted().joined(separator: "\n")
    }

    var body: some View {
        let sections = Self.sections(store.show)
        let numbers = Dictionary(sections.flatMap(\.macros).prefix(10).enumerated().map { ($1.id, $0 + 1) }, uniquingKeysWith: { a, _ in a })
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        let shown = q.isEmpty ? sections : sections.map { Section(name: $0.name, macros: $0.macros.filter { $0.name.lowercased().contains(q) }) }.filter { !$0.macros.isEmpty }
        VStack(spacing: 0) {
            // Clearing lives in the top bar now (each layer glows red while it's up), so the macros start here.
            toolbar.padding(.horizontal, 12).padding(.top, 10).padding(.bottom, 8)
            ScrollView {
                VStack(alignment: .leading, spacing: listView ? 10 : 14) {
                    Group {
                    if store.show.macros.isEmpty {
                        Text("No macros yet. Switch to Edit mode, or ask Claude to build them.")
                            .font(Signal.sans(12)).foregroundStyle(Signal.inkSubtle).padding(.top, 8)
                    } else if shown.isEmpty {
                        Text("No macro matches “\(query)”.").font(Signal.sans(12)).foregroundStyle(Signal.inkSubtle).padding(.top, 8)
                    }
                    ForEach(shown, id: \.name) { g in
                        let isFolded = q.isEmpty && folded.contains(g.name)
                        VStack(alignment: .leading, spacing: 6) {
                            Button { toggleFold(g.name) } label: {
                                HStack(spacing: 6) {
                                    Caps(g.name)
                                    Spacer(minLength: 4)
                                    if isFolded { Text("\(g.macros.count)").font(Signal.sans(10)).foregroundStyle(Signal.inkSubtle) }
                                    Image(systemName: isFolded ? "chevron.right" : "chevron.down")
                                        .font(.system(size: 9, weight: .bold)).foregroundStyle(Signal.inkSubtle)
                                }
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain).help(isFolded ? "Show these macros" : "Fold this group away")
                            if !isFolded {
                                if listView {
                                    VStack(spacing: 2) { ForEach(g.macros) { m in MacroRow(macro: m, number: numbers[m.id]).contextMenu { editMenu(m) } } }
                                } else {
                                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: width < 250 ? 1 : 2), spacing: 6) {
                                        ForEach(g.macros) { m in MacroButton(macro: m, number: numbers[m.id]).contextMenu { editMenu(m) } }
                                    }
                                }
                            }
                        }
                    }
                    }
                    .disabled(ui.gate(.macros) == .locked)
                    if !store.show.macros.isEmpty {
                        Text("Number keys 1 to 9 run these too.").font(Signal.sans(11)).foregroundStyle(Signal.inkSubtle)
                    }
                }
                .padding(.horizontal, 12).padding(.bottom, 16)
                .background(GeometryReader { g in Color.clear.onAppear { width = g.size.width }.onChange(of: g.size.width) { _, w in width = w } })
            }
            .scrollIndicators(.visible)
            .frame(maxHeight: .infinity)
        }
        .frame(maxHeight: .infinity, alignment: .top)
    }

    private var toolbar: some View {
        HStack(spacing: 8) {
            HStack(spacing: 5) {
                Image(systemName: "magnifyingglass").font(.system(size: 10)).foregroundStyle(Signal.inkSubtle)
                TextField("Find macro", text: $query).textFieldStyle(.plain).font(Signal.sans(12))
                if !query.isEmpty {
                    Button { query = "" } label: { Image(systemName: "xmark.circle.fill").font(.system(size: 10)) }
                        .buttonStyle(.plain).foregroundStyle(Signal.inkSubtle).help("Clear the search")
                }
            }
            .padding(.horizontal, 8).frame(height: 26)
            .background(RoundedRectangle(cornerRadius: Signal.rSM).fill(Signal.surfaceRaised.opacity(0.6)))
            Picker("", selection: $listView) {
                Image(systemName: "square.grid.2x2").tag(false).help("Big buttons")
                Image(systemName: "list.bullet").tag(true).help("List")
            }
            .pickerStyle(.segmented).labelsHidden().frame(width: 72)
            // Edit mode makes macros from here too; each opens in the one macro editor, Edit's Macros workspace.
            if !ui.showMode {
                Button(action: newMacro) { Image(systemName: "plus").font(.system(size: 11, weight: .semibold)).frame(width: 22, height: 22) }
                    .buttonStyle(.plain).foregroundStyle(Signal.inkMuted).help("New macro").accessibilityLabel("New macro")
            }
        }
    }

    /// Edit mode only: a way into the macro editor from the button's right-click.
    @ViewBuilder private func editMenu(_ m: Macro) -> some View {
        if !ui.showMode { Button("Edit macro…") { ui.editMacro(m.id) } }
    }

    private func newMacro() {
        let m = Macro(name: ShowCreate.unique("New Macro", store.show.macros.map(\.name)))
        store.editShow { $0.macros.append(m) }
        ui.editMacro(m.id)
    }

}

/// The number key that fires a macro in Show mode (0 stands for 10).
struct KeyBadge: View {
    var n: Int
    var lit = false
    var body: some View {
        Text(n == 10 ? "0" : "\(n)").font(Signal.mono(10, .semibold))
            .foregroundStyle(lit ? Signal.onAction.opacity(0.8) : Signal.inkSubtle)
            .padding(.horizontal, 5).frame(height: 16)
            .background(RoundedRectangle(cornerRadius: 3).fill(lit ? Color.white.opacity(0.15) : Signal.surfaceRaised))
            .help("Press \(n == 10 ? "0" : "\(n)") in Show mode to run it")
    }
}

/// One macro as a slim row for the list view: icon, name, what it does, its key.
struct MacroRow: View {
    /// What a macro does, in words.
    static func summary(_ m: Macro) -> String {
        m.actions.isEmpty ? "Does nothing yet" : m.actions.map(\.named).joined(separator: " · ")
    }
    var macro: Macro
    var number: Int?
    var live = Live.shared
    @State private var hovering = false

    var body: some View {
        let lit = macro.moment && live.momentID == macro.id
        Button { live.perform(.macro(macro.id)) } label: {
            HStack(spacing: 9) {
                Image(systemName: macro.icon ?? "bolt.fill").font(.system(size: 12))
                    .foregroundStyle(lit ? Signal.onAction : macro.color.color).frame(width: 18)
                VStack(alignment: .leading, spacing: 1) {
                    Text(macro.name).font(Signal.sans(12, .semibold)).lineLimit(1).foregroundStyle(lit ? Signal.onAction : Signal.ink)
                    Text(MacroRow.summary(macro)).font(Signal.sans(10)).lineLimit(1)
                        .foregroundStyle(lit ? Signal.onAction.opacity(0.75) : Signal.inkSubtle)
                }
                Spacer(minLength: 4)
                if let number { KeyBadge(n: number, lit: lit) }
            }
            .padding(.horizontal, 8).frame(maxWidth: .infinity, minHeight: 36)
            .background(RoundedRectangle(cornerRadius: Signal.rSM).fill(lit ? Signal.action : (hovering ? Signal.surfaceRaised : .clear)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .hoverSteps(macro.name, by: macro.stepsBy) { macro.actions }   // a picture of what it does, after a short hover
        .slideCommand(SlideCommand(title: macro.name, actions: [.macro(macro.id)]))
    }
}

/// One macro as a big button for Show mode: its icon in its colour and its name. A moment
/// that's up stays lit.
struct MacroButton: View {
    var macro: Macro
    var number: Int? = nil
    var live = Live.shared
    @State private var hovering = false

    var body: some View {
        let lit = macro.moment && live.momentID == macro.id
        Button { live.perform(.macro(macro.id)) } label: {
            HStack(spacing: 8) {
                Image(systemName: macro.icon ?? "bolt.fill").font(.system(size: 14))
                    .foregroundStyle(lit ? Signal.onAction : macro.color.color).frame(width: 20)
                Text(macro.name).font(Signal.sans(13, .semibold)).lineLimit(2).multilineTextAlignment(.leading)
                    .foregroundStyle(lit ? Signal.onAction : Signal.ink)
                Spacer(minLength: 0)
                if let number { KeyBadge(n: number, lit: lit) }
            }
            .padding(.horizontal, 10).frame(maxWidth: .infinity, minHeight: 46)
            .background(RoundedRectangle(cornerRadius: Signal.rMD).fill(lit ? Signal.action : (hovering ? Signal.surfaceRaised : Signal.surfaceRaised.opacity(0.6))))
            .overlay(RoundedRectangle(cornerRadius: Signal.rMD).stroke(lit ? .clear : Signal.line))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .hoverSteps(macro.name, by: macro.stepsBy) { macro.actions }   // a picture of what it does, after a short hover
        .slideCommand(SlideCommand(title: macro.name, actions: [.macro(macro.id)]))
    }
}
