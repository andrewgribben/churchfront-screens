import SwiftUI

// Message styles: how a message looks on the audience screens, shared by every message that picks it.
// Design edits a style (font, place, bar); Messages keeps a message's words and picks its style.

/// A message drawn in a style on a dark sample background, as the audience screens would show it.
struct MessageStylePreview: View {
    var style: MessageStyle
    var text: String

    var body: some View {
        CanvasFit {
            ZStack(alignment: .topLeading) {
                LinearGradient(colors: [Color(red: 0.33, green: 0.22, blue: 0.16), Color(red: 0.15, green: 0.23, blue: 0.35)],
                               startPoint: .topLeading, endPoint: .bottomTrailing)
                    .frame(width: canvasSize.width, height: canvasSize.height)
                ElementView(element: SlideElement(text: text, box: style.box, style: style.style, fill: style.fill),
                            theme: Store.shared.defaultTheme, useThemeBox: false)
            }
            .frame(width: canvasSize.width, height: canvasSize.height, alignment: .topLeading)
        }
        .aspectRatio(16 / 9, contentMode: .fit)
        .clipShape(RoundedRectangle(cornerRadius: 4))
        .overlay(RoundedRectangle(cornerRadius: 4).stroke(Signal.line))
        .accessibilityLabel("Preview of \(style.name)")
    }

    /// Sample words for a message: its blanks filled with their names, or a plain line when there is none.
    static func sample(_ m: MessageDef?) -> String {
        guard let m else { return "Parent of 427, please come to the kids check in" }
        var values: [String: String] = [:]
        for t in m.tokens { values[t] = m.start(t).isEmpty ? t : m.start(t) + t }
        let s = m.render(values)
        return s.trimmingCharacters(in: .whitespaces).isEmpty ? m.name : s
    }
}

/// Design's editor for one message style: a big preview with a message that uses it, and on the right the
/// text, place and bar, then the messages that pick it, each a link to the message in Messages.
struct MessageStyleEditor: View {
    @Binding var style: MessageStyle
    var store = Store.shared
    @State private var sampleID: UUID?
    @Environment(\.columnWidths) private var columns

    private var users: [MessageDef] { store.show.messages(styled: style.id) }
    private var sample: MessageDef? { users.first { $0.id == sampleID } ?? users.first }

    var body: some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Message style").font(Signal.sans(12, .semibold)).foregroundStyle(Signal.accent)
                    TextField("Name", text: $style.name).textFieldStyle(.plain).font(Signal.sans(20, .bold))
                        .accessibilityLabel("Style name")
                    Text("How a message looks on the audience screens. What it says, and when, is set in Messages.")
                        .font(Signal.bodySm).foregroundStyle(Signal.inkMuted)
                }
                MessageStylePreview(style: style, text: MessageStylePreview.sample(sample))
                    .frame(maxWidth: .infinity)
                if users.count > 1 {
                    Picker("Preview with", selection: Binding(get: { sample?.id }, set: { sampleID = $0 })) {
                        ForEach(users) { Text($0.name).tag(Optional($0.id)) }
                    }
                    .fixedSize()
                }
                Spacer(minLength: 0)
            }
            .padding(18)
            .frame(minWidth: 360, maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            Hairline(vertical: true)
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    ThemeTextInspector(style: $style.style)
                    TextEffectsInspector(style: $style.style)
                    VStack(alignment: .leading, spacing: 8) {
                        Caps("Place")
                        HStack(spacing: 6) {
                            ForEach(MessageStyle.places, id: \.name) { p in
                                PillButton(title: p.name) { style.box = p.box }
                                    .help("Put the message's box \(p.name == "Full screen" ? "over the whole screen" : "along the \(p.name.lowercased())")")
                            }
                        }
                        BoxEditor(box: $style.box)
                        Text("On the 1920 × 1080 screen.").font(Signal.bodySm).foregroundStyle(Signal.inkSubtle)
                    }
                    VStack(alignment: .leading, spacing: 8) {
                        Caps("Bar")
                        HStack {
                            ColorPicker("Bar colour", selection: Binding(get: { style.fill.color }, set: { style.fill = RGBA($0) }))
                            Spacer()
                            PillButton(title: "None") { style.fill = .clear }
                                .help("No bar: the words alone, over what is behind them")
                        }
                    }
                    usedBy
                }
                .padding(16)
            }
            .frame(width: columns.right)
            .background(Signal.surface)
        }
        .onChange(of: style.id) { _, _ in sampleID = nil }
    }

    private var usedBy: some View {
        VStack(alignment: .leading, spacing: 6) {
            Caps("Used by")
            if users.isEmpty {
                Text("No message picks it yet. Pick it for a message in Messages.").font(Signal.bodySm).foregroundStyle(Signal.inkSubtle)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                ForEach(users) { m in
                    Button { UIState.shared.editMessage(m.id) } label: {
                        Label(m.name, systemImage: "chevron.right").labelStyle(TrailingIconLabel()).font(Signal.sans(13))
                    }
                    .buttonStyle(.signalLink)
                    .help("Open \(m.name) in Messages")
                }
                Text("Opens the message in Messages.").font(Signal.bodySm).foregroundStyle(Signal.inkSubtle)
            }
        }
    }
}

/// A label with its icon after the title ("Parent Page ›").
struct TrailingIconLabel: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 4) { configuration.title; configuration.icon.font(.system(size: 9, weight: .semibold)) }
    }
}

/// The Look section of a message's inspector in Messages: the style it picks, with a preview, a link to
/// edit the style in Design, and who else shares it.
struct MessageLookPicker: View {
    @Binding var message: MessageDef
    var store = Store.shared

    var body: some View {
        let style = store.show.messageStyle(for: message)
        let others = store.show.messages(styled: style.id).filter { $0.id != message.id }.map(\.name)
        VStack(alignment: .leading, spacing: 8) {
            Caps("Look")
            HStack(alignment: .top, spacing: 10) {
                MessageStylePreview(style: style, text: MessageStylePreview.sample(message)).frame(width: 120)
                VStack(alignment: .leading, spacing: 6) {
                    Picker("Style", selection: Binding(get: { message.styleID }, set: { message.styleID = $0 })) {
                        ForEach(store.show.messageStyles) { Text($0.name).tag(Optional($0.id)) }
                    }
                    .labelsHidden()
                    .accessibilityLabel("Message style")
                    Button { DesignWindow.open(.messageStyle(style.id)) } label: {
                        Label("Edit style in Design", systemImage: "chevron.right").labelStyle(TrailingIconLabel()).font(Signal.sans(12))
                    }
                    .buttonStyle(.signalLink)
                    .help("Open \(style.name) in Design")
                }
            }
            Text(others.isEmpty ? (message.shows == .stage ? "Used when it also goes to the audience screens. On stage it takes the stage layout's message box."
                                                          : "Only this message uses it.")
                 : "Shared with \(others.joined(separator: ", ")). A change shows on \(others.count == 1 ? "both" : "all of them").")
                .font(Signal.sans(11)).foregroundStyle(Signal.inkSubtle).fixedSize(horizontal: false, vertical: true)
            if !others.isEmpty {
            Button("Give it a style of its own") {
                var c = style; c.id = UUID(); c.name = ShowCreate.unique(message.name, store.show.messageStyles.map(\.name))
                let id = message.id
                store.editShow { s in
                    s.messageStyles.append(c)
                    if let j = s.messages.firstIndex(where: { $0.id == id }) { s.messages[j].styleID = c.id }
                }
            }
            .buttonStyle(.signalQuiet).font(Signal.sans(12))
            .help("Copy this style for this message alone, so changing it leaves the others as they are")
            }
        }
    }
}
