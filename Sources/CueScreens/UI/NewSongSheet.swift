import AppKit
import SwiftUI

/// The New Song sheet: the words, pasted from anywhere or typed in, with how they split into sections and
/// slides, lines per slide, title, author and CCLI number, all checked before the song is made. Section
/// names are optional: the app finds the verses and chorus. Nothing is looked up or fetched; the words are
/// the church's own, projected under its own licence.
struct NewSongSheet: View {
    /// Pasting words or typing the song in, for the heading and hint.
    enum Entry: Hashable { case paste, type }

    @Environment(\.dismiss) private var dismiss
    var store = Store.shared

    @State private var entry: Entry
    @State private var name = ""
    @State private var author = ""
    @State private var ccli = ""
    @State private var text = ""
    @State private var lines = 0            // 0: the app picks; 99: as written

    init(typeIn: Bool = false, name: String = "", text: String = "") {
        _entry = State(initialValue: typeIn ? .type : .paste)
        _name = State(initialValue: name)
        _text = State(initialValue: text)
    }

    private var heading: String {
        switch entry {
        case .paste: "New song from lyrics"
        case .type: "Type in the song"
        }
    }

    private var hint: String {
        switch entry {
        case .paste: "Paste the words from anywhere. Section names are optional: the app finds the verses and chorus, and a SongSelect lyrics file gives its title and CCLI number."
        case .type: "Type the words, a blank line between stanzas. Put a section name such as Verse 1 or Chorus on its own line, or leave them out and let the app find them."
        }
    }

    var body: some View {
        let shaped = SongShaper.shape(text, maxLines: lines)
        let song = SongShaper.song(shaped.text, name: name)
        let existing = SongShaper.inLibrary(name)
        let empty = text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(heading).font(Signal.sans(18, .bold))
                Spacer()
                Picker("", selection: $entry) {
                    Text("Paste lyrics").tag(Entry.paste)
                    Text("Type it in").tag(Entry.type)
                }
                .pickerStyle(.segmented).labelsHidden().frame(width: 220)
                .help("Paste words from anywhere, or type the song in")
            }
            Text(hint).font(Signal.sans(12)).foregroundStyle(Signal.inkMuted).fixedSize(horizontal: false, vertical: true)
            HStack {
                TextField("Song title", text: $name).textFieldStyle(.roundedBorder)
                TextField("Artist or author", text: $author).textFieldStyle(.roundedBorder).frame(width: 240)
                TextField("CCLI song number", text: $ccli).textFieldStyle(.roundedBorder).frame(width: 160)
            }
            if let have = existing.first {
                HStack {
                    Image(systemName: "music.note.list").foregroundStyle(Signal.accent)
                    Text("\(have.name) is already in your library.").font(Signal.sans(12, .semibold))
                    Button("Open it") { open(have) }
                    Spacer()
                }
            }
            HStack(alignment: .top, spacing: 14) {
                VStack(alignment: .leading, spacing: 6) {
                    Caps("Words")
                    TextEditor(text: $text).font(.custom("Figtree", size: 14)).frame(minHeight: 340)
                        .scrollContentBackground(.hidden).padding(6).background(RoundedRectangle(cornerRadius: 6).fill(Signal.surfaceRaised))
                    Button("Write the sections into the words") { text = shaped.text }
                        .disabled(empty || shaped.text == text)
                        .help("Puts the section names and slide breaks into the words, to rename a section or move a line before adding the song.")
                }
                VStack(alignment: .leading, spacing: 6) {
                    Caps("Slides")
                    if !song.groups.isEmpty {
                        Text(SongShaper.order(song).joined(separator: ", ")).font(Signal.sans(11)).foregroundStyle(Signal.inkMuted)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    ScrollView {
                        VStack(alignment: .leading, spacing: 8) {
                            if song.groups.isEmpty {
                                Text("The slides show here as you add words.").font(Signal.sans(11)).foregroundStyle(Signal.inkMuted)
                            }
                            ForEach(song.groups) { g in
                                VStack(alignment: .leading, spacing: 4) {
                                    HStack(spacing: 6) {
                                        Circle().fill(g.color.color).frame(width: 8, height: 8)
                                        Text(g.name).font(Signal.sans(12, .semibold))
                                    }
                                    ForEach(g.slides) { s in
                                        Text(s.plainText).font(Signal.sans(11)).frame(maxWidth: .infinity, alignment: .leading)
                                            .padding(6).background(RoundedRectangle(cornerRadius: 4).fill(Signal.surfaceRaised))
                                    }
                                }
                            }
                        }
                    }
                }.frame(width: 320).frame(minHeight: 380)
            }
            HStack {
                Picker("Lines per slide", selection: $lines) {
                    Text("Automatic (\(SongShaper.autoLines(text)))").tag(0)
                    ForEach(2...6, id: \.self) { Text("\($0)").tag($0) }
                    Text("As written").tag(99)
                }.frame(width: 240)
                Text("\(song.groups.count) sections, \(song.groups.reduce(0) { $0 + $1.slides.count }) slides").font(Signal.sans(12)).foregroundStyle(Signal.inkMuted)
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button(existing.isEmpty ? "Add song" : "Add another copy") { create(shaped) }
                    .keyboardShortcut(.defaultAction).buttonStyle(.borderedProminent)
                    .disabled(empty)
            }
        }
        .padding(20)
        .frame(width: 920)
        .background(SheetToFront())
        .onChange(of: text) { _, new in
            // A pasted SongSelect file fills in what it knows.
            let s = SongShaper.shape(new)
            if name.trimmingCharacters(in: .whitespaces).isEmpty && !s.title.isEmpty { name = s.title }
            if ccli.isEmpty { ccli = s.ccli.songNumber }
            if author.isEmpty { author = s.ccli.author }
        }
    }

    private func open(_ p: Presentation) {
        UIState.shared.presentationID = p.id
        UIState.shared.playlistID = nil
        dismiss()
    }

    private func create(_ shaped: SongShaper.Shaped) {
        var c = shaped.ccli
        c.songNumber = ccli.trimmingCharacters(in: .whitespaces)
        c.author = author.trimmingCharacters(in: .whitespaces)
        let p = SongShaper.song(shaped.text, name: name.trimmingCharacters(in: .whitespaces), ccli: c)
        store.update(p)
        open(p)
    }
}

/// The operator window, which the library's sheets hang off.
@MainActor
enum OperatorWindow {
    static var window: NSWindow? { NSApp.windows.first { $0.title == "Churchfront Screens" && $0.sheetParent == nil } }

    /// Makes the app active and puts the operator window in front and key, out of the Dock or reopened if it
    /// was closed, so a sheet opened on it is the front window.
    static func bringForward() {
        NSApp.activate(ignoringOtherApps: true)
        guard let w = window, w.isVisible || w.isMiniaturized else { DesignWindow.shared.opener?(id: "main"); return }
        if w.isMiniaturized { w.deminiaturize(nil) }
        w.makeKeyAndOrderFront(nil)
    }
}

/// Put inside a sheet: once the sheet has its window, the window it hangs off comes to the front and the
/// sheet takes the keyboard, so the sheet never opens behind another window or without focus.
struct SheetToFront: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView { Probe() }
    func updateNSView(_ nsView: NSView, context: Context) {}

    final class Probe: NSView {
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard let sheet = window else { return }
            DispatchQueue.main.async {
                // Only a sheet on a window: the view drawn on its own (off screen, in a test) is left alone.
                guard let parent = sheet.sheetParent else { return }
                NSApp.activate(ignoringOtherApps: true)
                if parent.isMiniaturized { parent.deminiaturize(nil) }
                parent.orderFront(nil)
                sheet.makeKeyAndOrderFront(nil)
            }
        }
    }
}
