import SwiftUI

// Where timers, messages and props are made and changed. Each has one home: timers and messages in Edit mode's
// Timers and messages workspace (the tools column, on a timer or message), props in Edit mode's Design area beside
// lower thirds, since a prop is drawn on the same canvas. Show mode's operator panel runs them all.

/// Above an editor in the tools column: back to the list, and Delete (asked first).
struct ItemEditBar: View {
    var back: String
    var noun: String
    var name: String
    var onBack: () -> Void
    var onDelete: () -> Void
    @State private var asking = false

    var body: some View {
        HStack(spacing: 8) {
            Button(action: onBack) { Label(back, systemImage: "chevron.left").font(Signal.sans(12)) }
                .buttonStyle(.signalLink).help("Back to the list")
            Spacer()
            Button("Delete…") { asking = true }
                .buttonStyle(.signalLink).font(Signal.sans(12)).foregroundStyle(Signal.danger)
                .help("Delete this \(noun)")
        }
        .confirmationDialog("Delete \(name)?", isPresented: $asking) {
            Button("Delete", role: .destructive, action: onDelete)
        } message: { Text("Slides and macros that use this \(noun) skip it.") }
    }
}

/// One labelled row in a tools column editor.
private struct EditorRow<Content: View>: View {
    var label: String
    @ViewBuilder var content: Content
    init(_ label: String, @ViewBuilder content: () -> Content) { self.label = label; self.content = content() }
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label).font(Signal.sans(11)).foregroundStyle(Signal.inkMuted)
            content
        }
    }
}

// MARK: - Timers

/// A timer's name, kind, length or time, overrun and cues, sized for the tools column.
struct TimerEditor: View {
    @Binding var timer: TimerDef
    var store = Store.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            EditorRow("Name") { TextField("Name", text: $timer.name).textFieldStyle(.roundedBorder).accessibilityLabel("Timer name") }
            EditorRow("Kind") {
                Picker("Kind", selection: $timer.kind) {
                    Text("Countdown").tag(TimerKind.countdown)
                    Text("Count down to a time").tag(TimerKind.countdownToTime)
                    Text("Elapsed").tag(TimerKind.elapsed)
                    Text("Count down to the next service").tag(TimerKind.toNextService)
                }
                .labelsHidden()
            }
            switch timer.kind {
            case .countdown:
                EditorRow("Length") {
                    HStack(spacing: 6) {
                        TextField("Minutes", value: Binding(get: { timer.duration / 60 }, set: { timer.duration = max(0, $0) * 60 }), format: .number)
                            .textFieldStyle(.roundedBorder).frame(width: 70).accessibilityLabel("Minutes")
                        Text("minutes").foregroundStyle(Signal.inkMuted)
                    }
                }
            case .countdownToTime:
                EditorRow("Counts to") { DatePicker("Time", selection: $timer.target, displayedComponents: .hourAndMinute).labelsHidden() }
            case .toNextService:
                Text(store.show.serviceTimes.isEmpty ? "Add your service times in Settings, General first."
                     : "Counts to the next service time (Settings, General), picked when it starts or resets. Cued up to 20 minutes late, it still counts to that service and runs past zero.")
                    .font(Signal.sans(11)).foregroundStyle(Signal.inkSubtle).fixedSize(horizontal: false, vertical: true)
            case .elapsed:
                EmptyView()
            }
            Toggle("Keep counting past zero", isOn: $timer.allowsOverrun).toggleStyle(.checkbox)
            VStack(alignment: .leading, spacing: 6) {
                Caps("Cues")
                if timer.cues.isEmpty {
                    Text("None. Ask Claude to run something when this timer reaches a time.")
                        .font(Signal.sans(11)).foregroundStyle(Signal.inkSubtle).fixedSize(horizontal: false, vertical: true)
                }
                ForEach(Array(timer.cues.enumerated()), id: \.offset) { i, cue in
                    HStack(alignment: .top, spacing: 6) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("At \(Live.format(seconds: cue.at))\(timer.kind == .elapsed ? "" : " left")").font(Signal.sans(12, .semibold))
                            Text(cue.actions.map(\.named).joined(separator: " · ")).font(Signal.sans(11)).foregroundStyle(Signal.inkMuted).lineLimit(3)
                        }
                        Spacer(minLength: 0)
                        Button(role: .destructive) { timer.cues.remove(at: i) } label: { Image(systemName: "minus.circle") }
                            .buttonStyle(.signalQuiet).help("Remove this cue")
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// MARK: - Messages

/// A message's name, text with its blanks, text style, box and bar color, sized for the tools column.
struct MessageEditor: View {
    @Binding var message: MessageDef

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            EditorRow("Name") { TextField("Name", text: $message.name).textFieldStyle(.roundedBorder).accessibilityLabel("Message name") }
            EditorRow("Text") {
                TextField("{Child}, please come to the nursery", text: $message.template, axis: .vertical)
                    .lineLimit(1...4).textFieldStyle(.roundedBorder).accessibilityLabel("Message text")
                Text(message.tokens.isEmpty ? "Words in {braces} are blanks filled in when it goes up. {Message=Owner of a } starts the blank with words in it."
                     : "Blanks: \(message.tokens.joined(separator: ", ")). {Message=Owner of a } starts a blank with words in it.")
                    .font(Signal.sans(11)).foregroundStyle(Signal.inkSubtle).fixedSize(horizontal: false, vertical: true)
            }
            Hairline()
            Caps("Text style")
            TextStyleEditor(style: $message.style, compact: true)
            Hairline()
            Caps("Position")
            BoxEditor(box: $message.box)
            ColorPicker("Bar color", selection: Binding(get: { message.fill.color }, set: { message.fill = RGBA($0) }))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// MARK: - Props

/// A prop's name, how long it stays up, and its canvas: Design's editor for a prop.
struct PropEditor: View {
    @Binding var prop: Prop

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 12) {
                    TextField("Name", text: $prop.name).textFieldStyle(.roundedBorder).frame(maxWidth: 300).accessibilityLabel("Prop name")
                    Toggle("Clears itself after", isOn: Binding(get: { prop.autoClear != nil }, set: { prop.autoClear = $0 ? 15 : nil }))
                        .toggleStyle(.checkbox)
                    if prop.autoClear != nil {
                        TextField("", value: Binding(get: { prop.autoClear ?? 15 }, set: { prop.autoClear = max(1, $0) }), format: .number)
                            .textFieldStyle(.roundedBorder).frame(width: 50).accessibilityLabel("Seconds")
                        Text("seconds").foregroundStyle(Signal.inkMuted)
                    }
                    Spacer(minLength: 0)
                }
                PropCanvasEditor(prop: $prop)
            }
            .padding(18)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

/// A prop on the same canvas as slides: drag, size, snap, and fill boxes with media,
/// another screen's output or the live slide, for multiviews.
struct PropCanvasEditor: View {
    @Binding var prop: Prop
    @State private var selection: Set<UUID> = []
    @State private var snapping = true
    var store = Store.shared

    private var slide: Binding<Slide> {
        Binding(get: { Slide(id: prop.id, elements: prop.elements) }, set: { prop.elements = $0.elements })
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            CanvasToolbar(slide: slide, selection: $selection, snapping: $snapping, canUndo: false, canRedo: false,
                          undo: {}, redo: {}, previewBuild: nil)
            SlideCanvasEditor(slide: slide, theme: store.defaultTheme, selection: $selection, snapping: snapping)
                .background(Color.black).clipShape(RoundedRectangle(cornerRadius: 6))
                .frame(maxWidth: 760)
            ObjectList(slide: slide, selection: $selection).frame(maxWidth: 760, alignment: .leading)
            if selection.count == 1, let i = prop.elements.firstIndex(where: { selection.contains($0.id) }) {
                let id = prop.elements[i].id
                ObjectInspector(element: $prop.elements[i], theme: store.defaultTheme,
                                onDelete: { prop.elements.removeAll { $0.id == id }; selection = [] },
                                onEditMedia: {}, previewBuild: {})
                    .frame(maxWidth: 760, alignment: .leading)
            }
        }
        .onChange(of: prop.id) { _, _ in selection = [] }
    }
}

