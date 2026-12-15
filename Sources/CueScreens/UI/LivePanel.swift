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

/// The Macros tab of Show mode's operator panel: every macro as a big button (or a slim row), in the one order
/// set in Edit, Macros. Each shows the key that runs it (`MacroKeys`). Props have a tab of their own.
struct OperatorPanel: View {
    var ui = UIState.shared
    var store = Store.shared
    var live = Live.shared
    @State private var width: CGFloat = 320
    /// Grid of big buttons or a slim list, remembered.
    @AppStorage("operatorMacroList") private var listView = false
    @State private var query = ""

    var body: some View {
        let macros = store.show.macros
        let keys = MacroKeys.assignments(macros)
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        let shown = q.isEmpty ? macros : macros.filter { $0.name.lowercased().contains(q) }
        VStack(spacing: 0) {
            // Clearing lives in the top bar now (each layer glows red while it's up), so the macros start here.
            toolbar.padding(.horizontal, 12).padding(.top, 10).padding(.bottom, 8)
            ScrollView {
                VStack(alignment: .leading, spacing: 6) {
                    if macros.isEmpty {
                        Text("No macros yet. Switch to Edit mode, or ask Claude to build them.")
                            .font(Signal.sans(12)).foregroundStyle(Signal.inkSubtle).padding(.top, 8)
                    } else if shown.isEmpty {
                        Text("No macro matches “\(query)”.").font(Signal.sans(12)).foregroundStyle(Signal.inkSubtle).padding(.top, 8)
                    }
                    Group {
                        if listView {
                            VStack(spacing: 2) { ForEach(shown) { m in MacroRow(macro: m, key: keys[m.id]).contextMenu { editMenu(m) } } }
                        } else {
                            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: width < 250 ? 1 : 2), spacing: 6) {
                                ForEach(shown) { m in MacroButton(macro: m, key: keys[m.id]).contextMenu { editMenu(m) } }
                            }
                        }
                    }
                    .disabled(ui.gate(.macros) == .locked)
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

/// The key that runs a macro in Show mode: its own, or its number by position.
struct KeyBadge: View {
    var key: String
    var lit = false
    var body: some View {
        Text(MacroKeys.title(key)).font(Signal.mono(10, .semibold))
            .foregroundStyle(lit ? Signal.onAction.opacity(0.8) : Signal.inkSubtle)
            .padding(.horizontal, 5).frame(height: 16)
            .background(RoundedRectangle(cornerRadius: 3).fill(lit ? Color.white.opacity(0.15) : Signal.surfaceRaised))
            .help("Press \(MacroKeys.title(key)) in Show mode to run it")
            .accessibilityLabel("Key \(MacroKeys.title(key))")
    }
}

/// One macro as a slim row for the list view: icon, name, what it does, its key.
struct MacroRow: View {
    /// What a macro does, in words.
    static func summary(_ m: Macro) -> String {
        m.actions.isEmpty ? "Does nothing yet" : m.actions.map(\.named).joined(separator: " · ")
    }
    var macro: Macro
    var key: String?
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
                if let key { KeyBadge(key: key, lit: lit) }
            }
            .padding(.horizontal, 8).frame(maxWidth: .infinity, minHeight: 36)
            .background(RoundedRectangle(cornerRadius: Signal.rSM).fill(lit ? Signal.action : (hovering ? Signal.surfaceRaised : .clear)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .hoverSteps(macro.name, by: macro.stepsBy) { macro.actions }   // a picture of what it does, after a short hover
    }
}

/// One macro as a big button for Show mode: its icon in its colour and its name. A moment
/// that's up stays lit.
struct MacroButton: View {
    var macro: Macro
    var key: String? = nil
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
                if let key { KeyBadge(key: key, lit: lit) }
            }
            .padding(.horizontal, 10).frame(maxWidth: .infinity, minHeight: 46)
            .background(RoundedRectangle(cornerRadius: Signal.rMD).fill(lit ? Signal.action : (hovering ? Signal.surfaceRaised : Signal.surfaceRaised.opacity(0.6))))
            .overlay(RoundedRectangle(cornerRadius: Signal.rMD).stroke(lit ? .clear : Signal.line))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .hoverSteps(macro.name, by: macro.stepsBy) { macro.actions }   // a picture of what it does, after a short hover
    }
}
