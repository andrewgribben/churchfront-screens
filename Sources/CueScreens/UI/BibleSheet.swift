import SwiftUI
import UniformTypeIdentifiers

/// The Bible: pick a version (or up to four side by side), type a reference, see the verses as they will
/// split onto slides, make slides. Versions are imported (from ProPresenter or a file) and removed under Versions.
/// `embedded`: the same view as a tab of Show's lower panel, where Return puts the verses on screen.
struct BibleSheet: View {
    #if DEBUG
    /// The reference a new panel starts with, for the screenshot self-test.
    static var startReference: String?
    #endif
    var embedded = false
    @Environment(\.dismiss) private var dismiss
    @State private var reference = ""
    @State private var verseNumbers = false
    @State private var maxChars = 220.0
    @State private var note: String?
    @State private var versionNames: [String] = BibleLibrary.shared.lastUsed
    @State private var showVersions = false
    @FocusState private var focused: Bool
    var store = Store.shared
    @State private var library = BibleLibrary.shared

    private var versions: Result<[Bible], Error> { Result { try library.versions(versionNames) } }

    private var lookup: Result<(versions: [Bible], passages: [Bible.Passage]), Error> {
        Result {
            let vs = try versions.get()
            return (vs, try vs[0].passages(reference))
        }
    }

    var body: some View {
        if embedded { panel } else { sheet }
    }

    /// The lower panel's tab: versions and options on one row, the reference with its actions on the next, the
    /// verses as they will split onto slides filling the rest.
    private var panel: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 14) {
                versionRow
                options
                Button("Versions…") { showVersions = true }
                    .help("Import or remove Bible versions")
            }
            HStack(spacing: 8) {
                referenceField
                Button("Make slides") { make(addToService: false, show: false) }.disabled(!ok)
                Button("Add to service") { make(addToService: true, show: false) }.disabled(!ok)
                Button("Show now") { make(addToService: false, show: true) }.buttonStyle(.signalPrimary).disabled(!ok)
                    .help("Make the slides and put the first on screen")
            }
            preview.frame(maxHeight: .infinity)
            if let note { Text(note).font(Signal.sans(12)).foregroundStyle(Signal.inkMuted).lineLimit(1) }
        }
        .padding(.horizontal, 14).padding(.vertical, 12)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .onAppear(perform: appear)
        .sheet(isPresented: $showVersions) { BibleVersionsSheet() }
    }

    private var sheet: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline) {
                Text("Bible").font(Signal.heading)
                Spacer()
                Button("Versions…") { showVersions = true }
                    .help("Import or remove Bible versions")
            }
            versionRow
            referenceField
            options
            preview.frame(minHeight: 260, maxHeight: 380)
            if let note { Text(note).font(Signal.bodySm).foregroundStyle(Signal.inkMuted) }
            HStack(spacing: 10) {
                Button("Close") { dismiss() }
                Spacer()
                Button("Show now") { make(addToService: false, show: true) }.disabled(!ok)
                Button("Add to service") { make(addToService: true, show: false) }.disabled(!ok)
                Button("Make slides") { make(addToService: false, show: false) }.keyboardShortcut(.defaultAction).buttonStyle(.signalPrimary).disabled(!ok)
            }
        }
        .padding(20)
        .frame(width: 720)
        .onAppear(perform: appear)
        .sheet(isPresented: $showVersions) { BibleVersionsSheet() }
    }

    /// The reference, looked up as it is typed. Return makes the slides; in the panel it also shows the first.
    private var referenceField: some View {
        HStack(spacing: 6) {
            Image(systemName: "book").font(.system(size: 12)).foregroundStyle(Signal.inkSubtle)
            TextField("John 3:16, Psalm 23, 1 Cor 13:4-7; Matthew 11:28-30", text: $reference)
                .textFieldStyle(.plain).font(Signal.sans(embedded ? 14 : 16)).focused($focused)
                .onSubmit { make(addToService: false, show: embedded) }
                .accessibilityLabel("Bible reference")
        }
        .padding(.horizontal, 9).frame(height: embedded ? 28 : 32)
        .background(RoundedRectangle(cornerRadius: Signal.rSM).fill(Signal.surfaceRaised))
        .overlay(RoundedRectangle(cornerRadius: Signal.rSM).stroke(focused ? Signal.accent : Signal.line))
    }

    private var options: some View {
        HStack(spacing: 14) {
            Toggle("Verse numbers", isOn: $verseNumbers).toggleStyle(.checkbox)
            HStack(spacing: 6) {
                Text("Words a slide")
                Slider(value: $maxChars, in: 100...420, step: 20).frame(width: 120)
                    .accessibilityLabel("Words a slide")
                Text(maxChars < 180 ? "Fewer" : (maxChars > 300 ? "More" : "Standard")).foregroundStyle(Signal.inkMuted)
                    .frame(width: 58, alignment: .leading)
            }
        }
        .font(Signal.bodySm)
        .fixedSize()
    }

    private func appear() {
        if !embedded { focused = true }
        versionNames = versionNames.filter { library.bible($0) != nil }
        if versionNames.isEmpty { versionNames = ["KJV"] }
        #if DEBUG
        if let r = Self.startReference { reference = r }
        #endif
    }

    /// A menu per version shown, the first the main one; more go side by side.
    private var versionRow: some View {
        HStack(spacing: 8) {
            ForEach(Array(versionNames.enumerated()), id: \.offset) { i, name in
                HStack(spacing: 2) {
                    Menu {
                        ForEach(library.installed) { v in
                            Button("\(v.abbreviation)  \(v.name)") { choose(v.abbreviation, at: i) }
                                .disabled(versionNames.contains(v.abbreviation) && versionNames[i] != v.abbreviation)
                        }
                    } label: { Text(name).font(Signal.sans(13, .semibold)) }
                    .menuStyle(.borderlessButton).fixedSize()
                    .help(i == 0 ? (library.installed.first { $0.abbreviation == name }?.name ?? name) : "Shown beside the first")
                    if versionNames.count > 1 {
                        Button { versionNames.remove(at: i); remember() } label: { Image(systemName: "xmark.circle.fill") }
                            .buttonStyle(.plain).foregroundStyle(Signal.inkSubtle).help("Take this version off")
                    }
                }
                .padding(.horizontal, 8).padding(.vertical, 4)
                .background(RoundedRectangle(cornerRadius: Signal.rSM).fill(i == 0 ? Signal.accentSoft : Signal.surfaceRaised))
            }
            if versionNames.count < BibleLibrary.maxParallel {
                Menu {
                    ForEach(library.installed.filter { !versionNames.contains($0.abbreviation) }) { v in
                        Button("\(v.abbreviation)  \(v.name)") { versionNames.append(v.abbreviation); remember() }
                    }
                    Divider()
                    Button("Import more versions…") { showVersions = true }
                } label: { Label("Side by side", systemImage: "plus").font(Signal.sans(12)) }
                .menuStyle(.borderlessButton).fixedSize()
                .help("Show another version beside these")
            }
            Spacer(minLength: 0)
            if !embedded, let first = versionNames.first, let v = library.installed.first(where: { $0.abbreviation == first }) {
                Text(v.name).font(Signal.bodySm).foregroundStyle(Signal.inkMuted).lineLimit(1)
            }
        }
    }

    private func choose(_ abbr: String, at i: Int) {
        guard versionNames.indices.contains(i) else { return }
        versionNames[i] = abbr
        remember()
    }

    private func remember() { library.lastUsed = versionNames }

    private var ok: Bool { if case .success = lookup, !reference.trimmingCharacters(in: .whitespaces).isEmpty { return true } else { return false } }

    @ViewBuilder private var preview: some View {
        if reference.trimmingCharacters(in: .whitespaces).isEmpty {
            Text("Verses show here as they will split onto slides")
                .font(Signal.bodySm).foregroundStyle(Signal.inkSubtle)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(RoundedRectangle(cornerRadius: Signal.rSM).fill(Signal.surfaceSunken))
        } else {
            switch lookup {
            case .failure(let e):
                Text(e.localizedDescription).font(Signal.bodySm).foregroundStyle(Signal.warning)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            case .success(let found):
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        ForEach(Array(found.passages.enumerated()), id: \.offset) { _, p in
                            let slides = Bible.parallel(p, in: found.versions[0], versions: found.versions, maxChars: Int(maxChars), verseNumbers: verseNumbers)
                            VStack(alignment: .leading, spacing: 6) {
                                HStack {
                                    LabelText(p.reference + (found.versions.count > 1 ? " (\(Bible.names(found.versions)))" : ""), size: 11).foregroundStyle(Signal.accent)
                                    Spacer()
                                    Text("\(p.verses.count) verse\(p.verses.count == 1 ? "" : "s"), \(slides.count) slide\(slides.count == 1 ? "" : "s")")
                                        .font(Signal.sans(11)).foregroundStyle(Signal.inkSubtle)
                                }
                                ForEach(Array(slides.enumerated()), id: \.offset) { i, s in
                                    HStack(alignment: .top, spacing: 8) {
                                        Text("\(i + 1)").font(Signal.mono(11)).foregroundStyle(Signal.inkSubtle).frame(width: 18, alignment: .trailing)
                                        ForEach(Array(found.versions.enumerated()), id: \.offset) { c, v in
                                            VStack(alignment: .leading, spacing: 2) {
                                                if found.versions.count > 1 { Text(v.abbreviation).font(Signal.sans(11, .semibold)).foregroundStyle(Signal.inkSubtle) }
                                                Text(s.texts[c].isEmpty ? "(Not in this translation)" : s.texts[c])
                                                    .font(Signal.sans(found.versions.count > 2 ? 12 : 13))
                                                    .foregroundStyle(s.texts[c].isEmpty ? Signal.inkSubtle : Signal.ink)
                                                    .fixedSize(horizontal: false, vertical: true)
                                            }
                                            .frame(maxWidth: .infinity, alignment: .topLeading)
                                        }
                                    }
                                }
                            }
                        }
                        let credits = found.versions.map(\.credit).filter { !$0.isEmpty }
                        if !credits.isEmpty {
                            Text(credits.joined(separator: "  ")).font(Signal.sans(11)).foregroundStyle(Signal.inkSubtle)
                        }
                    }
                    .padding(12)
                }
                .background(RoundedRectangle(cornerRadius: Signal.rSM).fill(Signal.surfaceSunken))
            }
        }
    }

    private func make(addToService: Bool, show: Bool) {
        guard case .success(let found) = lookup else { return }
        let p = Bible.presentation(found.passages, versions: found.versions, maxChars: Int(maxChars), verseNumbers: verseNumbers)
        let saved = BibleTools.save(p, addToService: addToService)
        if show { Live.shared.perform(.triggerSlide(presentation: saved.id, index: 0)) }
        UIState.shared.presentationID = saved.id
        note = "\(saved.name): \(saved.groups.reduce(0) { $0 + $1.slides.count }) slides" + (addToService ? ", added to \(store.currentPlaylist?.name ?? "the service")" : "") + (show ? ", on screen" : "") + "."
        if !show && !embedded { dismiss() }
    }
}

/// The versions in the library, with Import from ProPresenter and Import a file.
struct BibleVersionsSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var library = BibleLibrary.shared
    @State private var message: String?
    @State private var failed = false
    @State private var askRemove: BibleLibrary.Installed?
    @State private var editingCredit: String?
    @State private var creditText = ""
    @State private var showProPresenter = false
    @State private var importing = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Bible versions").font(Signal.heading)
            Text("Imported versions are kept in the library's Bibles folder, so app updates leave them alone. The KJV is built in.")
                .font(Signal.bodySm).foregroundStyle(Signal.inkMuted).fixedSize(horizontal: false, vertical: true)

            LabelText("In this library", size: 11).foregroundStyle(Signal.inkSubtle)
            VStack(spacing: 0) {
                ForEach(library.installed) { v in installedRow(v) }
            }
            .background(RoundedRectangle(cornerRadius: Signal.rSM).fill(Signal.surfaceSunken))
            Text("Versions under copyright (NIV, ESV, NLT, The Message and others) come from the Bibles your church licenses in ProPresenter on this Mac. Show them only as your licence allows, with their copyright line.")
                .font(Signal.sans(11)).foregroundStyle(Signal.inkSubtle).fixedSize(horizontal: false, vertical: true)

            if let message { Text(message).font(Signal.bodySm).foregroundStyle(failed ? Signal.warning : Signal.inkMuted).fixedSize(horizontal: false, vertical: true) }
            HStack {
                Button("Import from ProPresenter…") { showProPresenter = true }.buttonStyle(.signalPrimary)
                    .help("List the Bibles ProPresenter has on this Mac and import the ones you pick")
                Button("Import a file…") { importFile() }.disabled(importing)
                    .help("A ProPresenter Bible file (.rvbible), or a Bible saved as JSON")
                if importing { ProgressView().controlSize(.small) }
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 560)
        .sheet(isPresented: $showProPresenter) { ProPresenterBiblesSheet() }
        .alert("Remove version", isPresented: Binding(get: { askRemove != nil }, set: { if !$0 { askRemove = nil } }), presenting: askRemove) { v in
            Button("Remove", role: .destructive) { remove(v) }
            Button("Cancel", role: .cancel) {}
        } message: { v in
            Text("Take the \(v.abbreviation) out of this library? Slides already made from it keep their words.")
        }
    }

    private func installedRow(_ v: BibleLibrary.Installed) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 10) {
                Text(v.abbreviation).font(Signal.sans(13, .bold)).frame(width: 56, alignment: .leading)
                VStack(alignment: .leading, spacing: 1) {
                    Text(v.name).font(Signal.bodySm)
                    Text(v.builtIn ? "Built in, public domain" : (v.publicDomain ? "Public domain" : "Under copyright") + (v.source.isEmpty ? "" : " · \(v.source)"))
                        .font(Signal.sans(11)).foregroundStyle(Signal.inkSubtle).lineLimit(1)
                }
                Spacer()
                if !v.builtIn {
                    Button(editingCredit == v.abbreviation ? "Cancel" : "Credit…") {
                        if editingCredit == v.abbreviation { editingCredit = nil } else { editingCredit = v.abbreviation; creditText = v.credit }
                    }
                    .help("The copyright line shown with its text")
                    Button("Remove") { askRemove = v }
                }
            }
            if editingCredit == v.abbreviation {
                HStack {
                    TextField("Copyright line, shown small under its text (empty for none)", text: $creditText).textFieldStyle(.roundedBorder)
                    Button("Save") {
                        do { try library.setCredit(v.abbreviation, creditText); editingCredit = nil; say("Saved the \(v.abbreviation) credit.") }
                        catch { say(error.localizedDescription, failed: true) }
                    }
                }
            } else if !v.credit.isEmpty {
                Text(v.credit).font(Signal.sans(10)).foregroundStyle(Signal.inkSubtle).lineLimit(2)
            }
        }
        .padding(.horizontal, 10).padding(.vertical, 7)
    }

    private func say(_ s: String, failed f: Bool = false) { message = s; failed = f }

    private func remove(_ v: BibleLibrary.Installed) {
        do { try library.remove(v.abbreviation); say("Removed the \(v.abbreviation).") }
        catch { say(error.localizedDescription, failed: true) }
    }

    private func importFile() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json, UTType(filenameExtension: "rvbible") ?? .data]
        panel.message = "Choose a ProPresenter Bible (.rvbible) or a Bible saved as JSON"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        importing = true
        say("Importing \(url.lastPathComponent)…")
        Task {
            defer { importing = false }
            do {
                let got = try await library.importFile(url)
                say("Imported the \(got.abbreviation) (\(got.name))." + (got.publicDomain ? "" : " Check its copyright line under Credit."))
            } catch {
                say("Couldn't import it: \(error.localizedDescription)", failed: true)
            }
        }
    }
}

/// The Bibles ProPresenter has on this Mac, a checkbox each, those in the library already marked; Import
/// brings in the ones picked (one with the same abbreviation as a version here replaces it).
struct ProPresenterBiblesSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var library = BibleLibrary.shared
    @State private var picked: Set<String> = []
    @State private var scanned = false
    @State private var working = false
    @State private var message: String?
    @State private var failed = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Import from ProPresenter").font(Signal.heading)
            Text("The Bibles ProPresenter has on this Mac, in its Bibles folders. Pick the ones to bring into this library. ProPresenter's files are only read, never changed.")
                .font(Signal.bodySm).foregroundStyle(Signal.inkMuted).fixedSize(horizontal: false, vertical: true)
            if !scanned {
                ProgressView().controlSize(.small)
            } else if library.proPresenter.isEmpty {
                Text("No ProPresenter Bibles were found on this Mac.").font(Signal.bodySm).foregroundStyle(Signal.inkSubtle)
            } else {
                VStack(spacing: 0) {
                    ForEach(library.proPresenter) { f in row(f) }
                }
                .background(RoundedRectangle(cornerRadius: Signal.rSM).fill(Signal.surfaceSunken))
            }
            if let message { Text(message).font(Signal.bodySm).foregroundStyle(failed ? Signal.warning : Signal.inkMuted).fixedSize(horizontal: false, vertical: true) }
            HStack {
                Button("Look again") { scan() }.disabled(working)
                if working { ProgressView().controlSize(.small); Text("Importing…").font(Signal.sans(11)).foregroundStyle(Signal.inkMuted) }
                Spacer()
                Button("Close") { dismiss() }
                Button(picked.isEmpty ? "Import" : "Import \(picked.count)") { run() }
                    .buttonStyle(.signalPrimary).keyboardShortcut(.defaultAction).disabled(picked.isEmpty || working)
            }
        }
        .padding(20)
        .frame(width: 560)
        .task { scan() }
    }

    private func row(_ f: RVBible.Found) -> some View {
        let st = library.status(f)
        let on = Binding(get: { picked.contains(f.id) }, set: { if $0 { picked.insert(f.id) } else { picked.remove(f.id) } })
        return HStack(spacing: 10) {
            Toggle("", isOn: on).toggleStyle(.checkbox).labelsHidden().disabled(st.builtIn || working)
                .accessibilityLabel("Import \(f.name)")
            Text(f.abbreviation).font(Signal.sans(13, .bold)).frame(width: 56, alignment: .leading)
            VStack(alignment: .leading, spacing: 1) {
                Text(f.name).font(Signal.bodySm)
                Text(f.url.lastPathComponent + (f.publicDomain ? " · Public domain" : ""))
                    .font(Signal.sans(11)).foregroundStyle(Signal.inkSubtle).lineLimit(1)
            }
            Spacer()
            if st.builtIn {
                Text("Built in").font(Signal.sans(11)).foregroundStyle(Signal.inkSubtle)
            } else if st.fromThisFile {
                Label("Imported", systemImage: "checkmark").font(Signal.sans(11)).foregroundStyle(Signal.inkMuted)
            } else if st.have {
                Text("Replaces the \(f.abbreviation) here").font(Signal.sans(11)).foregroundStyle(Signal.inkMuted)
            }
        }
        .padding(.horizontal, 10).padding(.vertical, 7)
    }

    private func scan() {
        Task {
            await library.scanProPresenter()
            scanned = true
        }
    }

    private func run() {
        let picks = library.proPresenter.filter { picked.contains($0.id) }
        working = true
        message = nil
        Task {
            let (done, bad) = await library.importProPresenter(picks)
            working = false
            picked = []
            failed = !bad.isEmpty
            var parts: [String] = []
            if !done.isEmpty { parts.append("Imported " + done.map(\.abbreviation).joined(separator: ", ") + ". Pick them in the Bible panel.") }
            if !bad.isEmpty { parts.append("Not imported: " + bad.joined(separator: "; ") + ".") }
            message = parts.joined(separator: " ")
        }
    }
}

/// Scripture for the assistant, text commands and the sheet.
@MainActor
enum BibleTools {
    typealias Outcome = AssistantTools.Outcome

    /// Saves a scripture presentation, reusing one with the same name.
    static func save(_ p: Presentation, addToService: Bool) -> Presentation {
        let store = Store.shared
        var p = p
        if let existing = store.presentations.first(where: { $0.name == p.name }) { p.id = existing.id }
        store.update(p)
        if addToService, let pl = store.currentPlaylist,
           !pl.items.contains(where: { if case .presentation(let id) = $0.kind { return id == p.id } else { return false } }) {
            store.editShow { s in
                if let i = s.playlists.firstIndex(where: { $0.id == pl.id }) { s.playlists[i].items.append(PlaylistItem(kind: .presentation(p.id))) }
            }
        }
        return p
    }

    /// "KJV WEB John 3:16" or "kjv/web John 3:16": the installed versions named first, and the rest.
    static func splitVersions(_ text: String) -> (versions: [String], rest: String) {
        let lib = BibleLibrary.shared
        var words = text.split(separator: " ", omittingEmptySubsequences: true).map(String.init)
        var names: [String] = []
        while let w = words.first {
            let parts = w.split(whereSeparator: { $0 == "/" || $0 == "," || $0 == "+" }).map(String.init)
            guard !parts.isEmpty, parts.allSatisfy({ lib.bible($0) != nil }) else { break }
            names += parts
            words.removeFirst()
        }
        return (names, words.joined(separator: " "))
    }

    nonisolated(unsafe) static let definitions: [[String: Any]] = [[
        "name": "bible", "eager_input_streaming": true,
        "description": """
            Scripture in any installed Bible version, one or up to four side by side. The KJV is built in; more come from \
            the Bibles the church licenses in ProPresenter on this Mac (or a Bible file the operator picks). versions lists \
            the installed versions. propresenter lists ProPresenter's Bibles on this Mac (name, abbreviation, file, whether \
            imported). import brings in ProPresenter Bibles (versions: their abbreviations or file names; the operator is \
            asked); one with the abbreviation of a version already here replaces it. remove takes an imported one out (the \
            operator is asked). lookup returns the verses for a reference ("John 3:16", "Psalm 23", "1 Cor 13:4-7; Matthew \
            11:28-30") in each version given. slides makes a scripture presentation (a slide per screenful, the reference on \
            each), optionally added to the upcoming service or shown now. With two or more versions, each slide shows the \
            same verses in a column per version, its abbreviation above and "John 3:16 (NIV / ESV)" below; a lower third \
            shows only the first version. A book a version doesn't have (The Passion Translation has 30) is reported as not \
            in this translation. version or versions default to the one last used in the Bible panel.
            """,
        "input_schema": ["type": "object", "properties": [
            "action": ["type": "string", "enum": ["lookup", "slides", "versions", "propresenter", "import", "remove"]],
            "reference": ["type": "string"],
            "version": ["type": "string", "description": "An abbreviation: KJV, NIV, MSG…"],
            "versions": ["type": "array", "items": ["type": "string"], "description": "Up to four, side by side; the first is the one the reference is read in. For import: ProPresenter Bibles by abbreviation or file name"],
            "name": ["type": "string", "description": "Presentation name; defaults to the reference and versions"],
            "verse_numbers": ["type": "boolean"],
            "max_chars": ["type": "integer", "description": "About how many characters a slide holds in one version; 220 by default. Side by side, each column holds less"],
            "add_to_service": ["type": "boolean"],
            "show": ["type": "boolean"],
        ], "required": ["action"]],
    ]]

    static func run(_ input: [String: Any], confirm: (String) async -> Bool) async throws -> Outcome {
        let lib = BibleLibrary.shared
        let action = input["action"] as? String ?? "lookup"
        switch action {
        case "versions":
            let out: [String: Any] = [
                "installed": lib.installed.map { v -> [String: Any] in
                    ["abbreviation": v.abbreviation, "name": v.name, "built_in": v.builtIn, "public_domain": v.publicDomain,
                     "credit": v.credit, "source": v.source] },
                "default": lib.defaultVersion.abbreviation,
                "more": "More versions come from ProPresenter's Bibles on this Mac: action propresenter lists them, import brings them in.",
            ]
            return Outcome(text: AssistantTools.json(out))
        case "propresenter":
            let found = await lib.scanProPresenter()
            let list = found.map { f -> [String: Any] in
                let st = lib.status(f)
                return ["abbreviation": f.abbreviation, "name": f.name, "file": f.url.lastPathComponent, "folder": f.url.deletingLastPathComponent().path,
                        "public_domain": f.publicDomain, "imported": st.fromThisFile, "built_in": st.builtIn,
                        "replaces_installed": st.have && !st.fromThisFile && !st.builtIn]
            }
            return Outcome(text: AssistantTools.json(["propresenter_bibles": list, "folders": RVBible.folders.map(\.path)]))
        case "import", "install":
            // "install" is the older name, from when versions were downloaded.
            var wanted = input["versions"] as? [String] ?? []
            if let one = input["version"] as? String { wanted += one.split(whereSeparator: { $0 == "/" || $0 == "," }).map(String.init) }
            wanted = wanted.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
            guard !wanted.isEmpty else { throw Bible.Problem(message: "Say which ProPresenter Bibles to import, like MSG or tpt-en.rvbible (action propresenter lists them).") }
            let found = await lib.scanProPresenter()
            var picks: [RVBible.Found] = [], unknown: [String] = []
            for w in wanted {
                if let f = found.first(where: { $0.abbreviation.caseInsensitiveCompare(w) == .orderedSame || $0.url.lastPathComponent.caseInsensitiveCompare(w) == .orderedSame
                    || $0.url.deletingPathExtension().lastPathComponent.caseInsensitiveCompare(w) == .orderedSame }) {
                    if !picks.contains(f) { picks.append(f) }
                } else { unknown.append(w) }
            }
            guard unknown.isEmpty else {
                throw Bible.Problem(message: "ProPresenter has no Bible \(unknown.joined(separator: ", ")) on this Mac. It has: "
                                    + (found.isEmpty ? "none" : found.map { "\($0.abbreviation) (\($0.name))" }.joined(separator: ", ")) + ".")
            }
            let names = picks.map { "\($0.abbreviation) (\($0.name))" }.joined(separator: ", ")
            guard await confirm("Let Claude import \(names) from ProPresenter into this library?") else {
                return Outcome(text: "The operator said no. Nothing was imported.", isError: true, summary: "Didn't import Bible versions")
            }
            let (done, bad) = await lib.importProPresenter(picks)
            var parts: [String] = []
            if !done.isEmpty { parts.append("Imported " + done.map { "\($0.abbreviation) (\($0.name))" }.joined(separator: ", ") + ".") }
            if !bad.isEmpty { parts.append("Not imported: " + bad.joined(separator: "; ") + ".") }
            let doneNames: String = done.map(\.abbreviation).joined(separator: ", ")
            return Outcome(text: parts.joined(separator: " "), isError: done.isEmpty,
                           summary: done.isEmpty ? "Didn't import Bible versions" : "Imported \(doneNames)")
        case "remove":
            guard let want = input["version"] as? String ?? (input["versions"] as? [String])?.first, let v = lib.bible(want) else {
                throw Bible.Problem(message: "That version isn't installed.")
            }
            guard await confirm("Let Claude remove the \(v.abbreviation) (\(v.translation)) from this library?") else {
                return Outcome(text: "The operator said no. The \(v.abbreviation) stays.", isError: true, summary: "Didn't remove a Bible version")
            }
            try lib.remove(v.abbreviation)
            return Outcome(text: "Removed the \(v.abbreviation).", summary: "Removed the \(v.abbreviation)")
        default:
            break
        }
        var names = input["versions"] as? [String] ?? []
        if names.isEmpty, let one = input["version"] as? String { names = one.split(whereSeparator: { $0 == "/" || $0 == "," }).map(String.init) }
        let versions = try lib.versions(names)
        let ref = input["reference"] as? String ?? ""
        let passages = try versions[0].passages(ref)
        if action == "slides" {
            let p = Bible.presentation(passages, versions: versions, name: input["name"] as? String, maxChars: input["max_chars"] as? Int ?? 220,
                                       verseNumbers: input["verse_numbers"] as? Bool ?? false)
            let saved = save(p, addToService: input["add_to_service"] as? Bool ?? false)
            if input["show"] as? Bool ?? false { Live.shared.perform(.triggerSlide(presentation: saved.id, index: 0), source: "assistant") }
            let n = saved.groups.reduce(0) { $0 + $1.slides.count }
            return Outcome(text: "Made \(saved.name), \(n) slide\(n == 1 ? "" : "s"). Its id is \(saved.id.uuidString).",
                           summary: "Scripture: \(passages.map(\.reference).joined(separator: "; ")) (\(Bible.names(versions)))")
        }
        let first = versions[0]
        let text = passages.flatMap { p -> [String] in
            versions.map { v -> String in
                let index = p.numbered.first?.book ?? 0
                guard let b = v.matchingBook(of: first, index: index) else {
                    return p.reference + " (\(v.abbreviation))\n\(first.books[index].name) is not in this translation (\(v.abbreviation))."
                }
                var given: Set<Int> = []
                let lines = p.numbered.compactMap { n -> String? in
                    if v === first { return n.text.isEmpty ? nil : "\(v.verseLabel(book: b, chapter: n.chapter, verse: n.verse)) \(n.text)" }
                    // A version printing several verses as one passage gives it once, numbered as it prints it.
                    let starts = v.holders(book: b, chapter: n.chapter, verse: n.verse).filter { !given.contains(n.chapter * 1000 + $0) }
                    given.formUnion(starts.map { n.chapter * 1000 + $0 })
                    let parts = starts.map { "\(v.verseLabel(book: b, chapter: n.chapter, verse: $0)) \(v.text(book: b, chapter: n.chapter, verse: $0))" }
                    if !parts.isEmpty { return parts.joined(separator: " ") }
                    return v.holders(book: b, chapter: n.chapter, verse: n.verse).isEmpty ? "\(n.verse) [not in the \(v.abbreviation)]" : nil
                }
                return p.reference + " (\(v.abbreviation))\n" + lines.joined(separator: " ") + (v.credit.isEmpty ? "" : "\n" + v.credit)
            }
        }
        return Outcome(text: text.joined(separator: "\n\n"))
    }
}
