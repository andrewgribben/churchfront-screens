import AppKit
import SwiftUI

/// The New Song sheet, in two steps. It opens on search: one box for the title and artist, Return or Search
/// runs it, and the results show title, artist and the first lines of the words, with songs already in the
/// library above them. Picking a result (or choosing to paste or type the lyrics instead) moves to the words
/// step: the words, how they split into sections and slides, lines per slide, title, author and CCLI number,
/// all checked before the song is made.
struct NewSongSheet: View {
    enum Step { case search, words }
    /// How the words step was reached, for its heading and hint.
    enum Entry { case found, paste, type }

    @Environment(\.dismiss) private var dismiss
    var store = Store.shared

    @State private var step: Step
    @State private var entry: Entry
    // Search
    @State private var query = ""
    @State private var matches: [LyricsMatch] = []
    @State private var status = ""
    @State private var statusIsProblem = false
    @State private var searching = false
    @State private var loadingID: String? = nil
    @FocusState private var searchFocused: Bool
    // Words
    @State private var picked: LyricsMatch? = nil
    @State private var name = ""
    @State private var author = ""
    @State private var ccli = ""
    @State private var text = ""
    @State private var lines = 0            // 0: the app picks; 99: as written

    init(startOnWords: Bool = false, query: String = "", name: String = "", text: String = "") {
        _step = State(initialValue: startOnWords ? .words : .search)
        _entry = State(initialValue: startOnWords ? (text.isEmpty ? .paste : .found) : .found)
        _query = State(initialValue: query)
        _name = State(initialValue: name)
        _text = State(initialValue: text)
    }

    var body: some View {
        Group {
            switch step {
            case .search: searchStep
            case .words: wordsStep
            }
        }
        .padding(20)
        .frame(width: step == .search ? 680 : 920)
        .background(SheetToFront())
    }

    // MARK: Search

    private var searchStep: some View {
        let library = SongSearch.inLibrary(query, within: true)
        let blank = query.trimmingCharacters(in: .whitespaces).isEmpty
        return VStack(alignment: .leading, spacing: 12) {
            Text("Add a song").font(Signal.sans(18, .bold))
            Text("Search for the song first. You'll check how it splits into slides before it's added.")
                .font(Signal.sans(12)).foregroundStyle(Signal.inkMuted)
            HStack(spacing: 8) {
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass").foregroundStyle(Signal.inkMuted)
                    TextField("Search for a song by title or artist", text: $query)
                        .textFieldStyle(.plain).font(Signal.sans(15))
                        .focused($searchFocused)
                        .onSubmit(search)
                }
                .padding(.horizontal, 10).padding(.vertical, 8)
                .background(RoundedRectangle(cornerRadius: 8).fill(Signal.surfaceRaised))
                .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(searchFocused ? Signal.accent : Signal.line))
                Button("Search", action: search)
                    .keyboardShortcut(.defaultAction).buttonStyle(.signalPrimary)
                    .disabled(searching || blank)
                    .help("Looks the words up on LRCLIB, a free open lyrics database. Project them under your church's CCLI licence.")
            }
            if searching || loadingID != nil {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text(searching ? "Searching LRCLIB for \u{201C}\(query.trimmingCharacters(in: .whitespaces))\u{201D}\u{2026}" : "Loading the words\u{2026}")
                        .font(Signal.sans(12)).foregroundStyle(Signal.inkMuted)
                }
            } else if !status.isEmpty {
                Label(status, systemImage: statusIsProblem ? "exclamationmark.triangle.fill" : "info.circle")
                    .font(Signal.sans(12, statusIsProblem ? .semibold : .regular))
                    .foregroundStyle(statusIsProblem ? Color.orange : Signal.inkMuted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if !library.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    Caps("In your library")
                    ForEach(library) { p in
                        HStack {
                            Image(systemName: "music.note.list").foregroundStyle(Signal.accent)
                            Text(p.name).font(Signal.sans(13, .semibold))
                            if !p.ccli.author.isEmpty { Text(p.ccli.author).font(Signal.sans(12)).foregroundStyle(Signal.inkMuted) }
                            Spacer()
                            Button("Open") { open(p) }
                        }
                    }
                }
            }
            if !matches.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    Caps("On the web")
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 4) {
                            ForEach(matches) { m in resultRow(m) }
                        }
                    }
                    .frame(height: 340)
                }
            }
            Divider()
            HStack(spacing: 10) {
                Text("Have the words already?").font(Signal.sans(12)).foregroundStyle(Signal.inkMuted)
                Button("Paste lyrics") { startWords(.paste) }
                Button("Type it in") { startWords(.type) }
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
            }
        }
        .onAppear { searchFocused = true }
    }

    private func resultRow(_ m: LyricsMatch) -> some View {
        let preview = (m.words ?? "").components(separatedBy: .newlines)
            .map(SongShaper.tidy).filter { !$0.isEmpty && SongShaper.header($0) == nil }.prefix(2).joined(separator: " / ")
        return Button { choose(m) } label: {
            HStack(alignment: .top, spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(m.title).font(Signal.sans(13, .semibold))
                        if !m.artist.isEmpty { Text(m.artist).font(Signal.sans(12)).foregroundStyle(Signal.ink) }
                    }
                    if !preview.isEmpty {
                        Text(preview).font(Signal.sans(11)).foregroundStyle(Signal.inkMuted).lineLimit(2)
                    }
                    // The album only when it says something the title doesn't (a single is often named after it).
                    Text([m.album, m.source].filter { !$0.isEmpty && !SongSearch.loose($0).hasPrefix(SongSearch.loose(m.title)) }
                        .joined(separator: " · "))
                        .font(Signal.sans(10)).foregroundStyle(Signal.inkMuted)
                }
                Spacer()
                if loadingID == m.id { ProgressView().controlSize(.small) }
                else { Image(systemName: "chevron.right").foregroundStyle(Signal.inkMuted) }
            }
            .padding(8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 6).fill(Signal.surfaceRaised))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(loadingID != nil)
        .help("Use these words and check the slides")
    }

    /// Runs on the Search button and on Return in the search box.
    private func search() {
        let q = query.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty, !searching else { return }
        searching = true
        status = ""
        statusIsProblem = false
        matches = []
        Task { @MainActor in
            let r = await SongSearch.search(title: q)
            matches = r.matches
            let note = SongSearch.note(title: q, found: r.matches.count, problems: r.problems)
            status = note.text
            statusIsProblem = note.problem
            searching = false
        }
    }

    private func choose(_ m: LyricsMatch) {
        loadingID = m.id
        Task { @MainActor in
            defer { loadingID = nil }
            do {
                text = try await SongSearch.words(for: m.id)
                picked = m
                name = m.title
                author = m.artist
                ccli = ""
                entry = .found
                step = .words
            } catch {
                status = "Couldn't load the words: \(error.localizedDescription)"
                statusIsProblem = true
            }
        }
    }

    private func startWords(_ e: Entry) {
        entry = e
        picked = nil
        text = ""
        author = ""
        ccli = ""
        // What was searched for is most likely the title.
        if name.isEmpty { name = query.trimmingCharacters(in: .whitespaces) }
        step = .words
    }

    // MARK: Words

    private var heading: String {
        switch entry {
        case .found: "Check the slides"
        case .paste: "Paste the lyrics"
        case .type: "Type in the song"
        }
    }

    private var hint: String {
        switch entry {
        case .found: "Change anything below before adding it. Section names like Verse 1 or [Chorus] are optional: the app finds the verses and chorus."
        case .paste: "Paste the words from anywhere. Section names are optional: the app finds the verses and chorus, and a SongSelect file gives its title and CCLI number."
        case .type: "Type the words, a blank line between stanzas. Put a section name such as Verse 1 or Chorus on its own line, or leave them out and let the app find them."
        }
    }

    private var wordsStep: some View {
        let shaped = SongShaper.shape(text, maxLines: lines)
        let song = SongShaper.song(shaped.text, name: name)
        let existing = SongSearch.inLibrary(name)
        let empty = text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Button { step = .search } label: { Label("Back to search", systemImage: "chevron.left") }
                Spacer()
            }
            Text(heading).font(Signal.sans(18, .bold))
            if let m = picked {
                Text("Words from \(m.source): \(m.title)\(m.artist.isEmpty ? "" : " by \(m.artist)"). Project them under your church's CCLI licence.")
                    .font(Signal.sans(12)).foregroundStyle(Signal.inkMuted)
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
                    .keyboardShortcut(.defaultAction).buttonStyle(.signalPrimary)
                    .disabled(empty)
            }
        }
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
    static var window: NSWindow? { NSApp.windows.first { $0.title == TestCopy.mainWindowTitle && $0.sheetParent == nil } }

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
