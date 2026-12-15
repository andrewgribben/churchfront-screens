import SwiftUI
import UniformTypeIdentifiers

/// The Bible: pick a version (or up to four side by side), type a reference, see the verses as they will
/// split onto slides, make slides. Versions are downloaded, imported and removed under Versions.
/// `embedded`: the same view as a tab of Show's lower panel, where Return puts the verses on screen.
struct BibleSheet: View {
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
        VStack(alignment: .leading, spacing: embedded ? 10 : 14) {
            if embedded {
                HStack(alignment: .center, spacing: 10) {
                    versionRow
                    Button("Versions…") { showVersions = true }
                        .help("Download, import or remove Bible versions")
                }
            } else {
                HStack(alignment: .firstTextBaseline) {
                    Text("Bible").font(Signal.heading)
                    Spacer()
                    Button("Versions…") { showVersions = true }
                        .help("Download, import or remove Bible versions")
                }
                versionRow
            }
            TextField("John 3:16, Psalm 23, 1 Cor 13:4-7; Matthew 11:28-30", text: $reference)
                .textFieldStyle(.roundedBorder).font(Signal.sans(embedded ? 14 : 16)).focused($focused)
                .onSubmit { make(addToService: false, show: embedded) }
            HStack(spacing: 16) {
                Toggle("Verse numbers", isOn: $verseNumbers).toggleStyle(.checkbox)
                HStack(spacing: 6) {
                    Text("Words a slide")
                    Slider(value: $maxChars, in: 100...420, step: 20).frame(width: 140)
                    Text(maxChars < 180 ? "Fewer" : (maxChars > 300 ? "More" : "Standard")).foregroundStyle(Signal.inkMuted)
                }
            }
            .font(Signal.bodySm)

            if embedded {
                preview.frame(maxHeight: .infinity)
            } else {
                preview.frame(minHeight: 260, maxHeight: 380)
            }

            if let note { Text(note).font(Signal.bodySm).foregroundStyle(Signal.inkMuted) }
            HStack(spacing: 10) {
                if !embedded { Button("Close") { dismiss() } }
                Spacer()
                if embedded {
                    Button("Make slides") { make(addToService: false, show: false) }.disabled(!ok)
                    Button("Add to service") { make(addToService: true, show: false) }.disabled(!ok)
                    Button("Show now") { make(addToService: false, show: true) }.buttonStyle(.signalPrimary).disabled(!ok)
                        .help("Make the slides and put the first on screen, in the scripture theme")
                } else {
                    Button("Show now") { make(addToService: false, show: true) }.disabled(!ok)
                    Button("Add to service") { make(addToService: true, show: false) }.disabled(!ok)
                    Button("Make slides") { make(addToService: false, show: false) }.keyboardShortcut(.defaultAction).buttonStyle(.signalPrimary).disabled(!ok)
                }
            }
        }
        .padding(embedded ? 14 : 20)
        .frame(width: embedded ? nil : 720)
        .frame(maxWidth: embedded ? .infinity : nil, maxHeight: embedded ? .infinity : nil, alignment: .topLeading)
        .onAppear { if !embedded { focused = true }; versionNames = versionNames.filter { library.bible($0) != nil }; if versionNames.isEmpty { versionNames = ["KJV"] } }
        .sheet(isPresented: $showVersions) { BibleVersionsSheet() }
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
                    .help(i == 0 ? "The version the reference is read in" : "Shown beside the first")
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
                    Button("Get more versions…") { showVersions = true }
                } label: { Label("Side by side", systemImage: "plus").font(Signal.sans(12)) }
                .menuStyle(.borderlessButton).fixedSize()
                .help("Show another version beside these, on the same slides")
            }
            Spacer()
            if let first = versionNames.first, let v = library.installed.first(where: { $0.abbreviation == first }) {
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
            Text("Type a reference. Book names can be short (jn, ps, 1 cor), and several passages go together with a semicolon. "
                 + "Add a version with Side by side to show two to four versions together, each in its own column.")
                .font(Signal.bodySm).foregroundStyle(Signal.inkSubtle)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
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
                                                if found.versions.count > 1 { Text(v.abbreviation).font(Signal.sans(10, .bold)).foregroundStyle(Signal.inkSubtle) }
                                                Text(s.texts[c].isEmpty ? "(Not in the \(v.abbreviation))" : s.texts[c])
                                                    .font(Signal.sans(found.versions.count > 2 ? 11 : 13))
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
                            Text(credits.joined(separator: "  ")).font(Signal.sans(10)).foregroundStyle(Signal.inkSubtle)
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

/// The versions in the library, and those that can be downloaded.
struct BibleVersionsSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var library = BibleLibrary.shared
    @State private var message: String?
    @State private var failed = false
    @State private var askPermission: BibleLibrary.Available?
    @State private var askRemove: BibleLibrary.Installed?
    @State private var editingCredit: String?
    @State private var creditText = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Bible versions").font(Signal.heading)
            Text("Downloaded and imported versions are kept in the library's Bibles folder, so app updates leave them alone. The KJV is built in.")
                .font(Signal.bodySm).foregroundStyle(Signal.inkMuted).fixedSize(horizontal: false, vertical: true)

            LabelText("In this library", size: 11).foregroundStyle(Signal.inkSubtle)
            VStack(spacing: 0) {
                ForEach(library.installed) { v in installedRow(v) }
            }
            .background(RoundedRectangle(cornerRadius: Signal.rSM).fill(Signal.surfaceSunken))

            HStack {
                LabelText("Download", size: 11).foregroundStyle(Signal.inkSubtle)
                Spacer()
                Link("From \(BibleLibrary.repository)", destination: URL(string: BibleLibrary.repositoryPage)!).font(Signal.sans(11))
            }
            VStack(spacing: 0) {
                ForEach(library.available) { v in availableRow(v) }
            }
            .background(RoundedRectangle(cornerRadius: Signal.rSM).fill(Signal.surfaceSunken))
            if let n = library.catalogNote { Text(n).font(Signal.sans(11)).foregroundStyle(Signal.warning) }
            Text("That repository publishes public-domain versions only. For a version under copyright (NIV, ESV and others), import the file your church has, with the publisher's permission.")
                .font(Signal.sans(11)).foregroundStyle(Signal.inkSubtle).fixedSize(horizontal: false, vertical: true)

            if let message { Text(message).font(Signal.bodySm).foregroundStyle(failed ? Signal.warning : Signal.inkMuted).fixedSize(horizontal: false, vertical: true) }
            HStack {
                Button("Import a file…") { importFile() }
                    .help("A Bible as JSON: the app's own format, or book, chapter and verse")
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.defaultAction).buttonStyle(.signalPrimary)
            }
        }
        .padding(20)
        .frame(width: 560)
        .task { await library.refreshCatalog() }
        .alert("Copyright", isPresented: Binding(get: { askPermission != nil }, set: { if !$0 { askPermission = nil } }), presenting: askPermission) { v in
            Button("Download") { download(v, confirmed: true) }
            Button("Cancel", role: .cancel) {}
        } message: { v in
            Text("The \(v.abbreviation) isn't known to be in the public domain. Download it only if your church has the publisher's permission to show it.")
        }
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

    private func availableRow(_ v: BibleLibrary.Available) -> some View {
        let have = library.installed.contains { $0.abbreviation.caseInsensitiveCompare(v.abbreviation) == .orderedSame }
        return HStack(spacing: 10) {
            Text(v.abbreviation).font(Signal.sans(13, .bold)).frame(width: 56, alignment: .leading)
            VStack(alignment: .leading, spacing: 1) {
                Text(v.name).font(Signal.bodySm)
                Text((v.publicDomain ? "Public domain" : "Copyright: needs the publisher's permission") + (v.language == "en" ? "" : " · \(v.language)"))
                    .font(Signal.sans(11)).foregroundStyle(v.publicDomain ? Signal.inkSubtle : Signal.warning)
            }
            Spacer()
            if library.downloading.contains(v.abbreviation) {
                ProgressView().controlSize(.small)
                Text("Downloading").font(Signal.sans(11)).foregroundStyle(Signal.inkMuted)
            } else if have {
                Text(v.abbreviation == Bible.kjv.abbreviation ? "Built in" : "Installed").font(Signal.sans(11)).foregroundStyle(Signal.inkSubtle)
            } else {
                Button("Download") { download(v, confirmed: false) }
            }
        }
        .padding(.horizontal, 10).padding(.vertical, 7)
    }

    private func say(_ s: String, failed f: Bool = false) { message = s; failed = f }

    private func download(_ v: BibleLibrary.Available, confirmed: Bool) {
        if !v.publicDomain && !confirmed { askPermission = v; return }
        say("Downloading the \(v.abbreviation)…")
        Task {
            do {
                let got = try await library.install(v)
                say("The \(got.abbreviation) is ready. Pick it in the Bible panel.")
            } catch {
                say("The \(v.abbreviation) didn't download: \(error.localizedDescription)", failed: true)
            }
        }
    }

    private func remove(_ v: BibleLibrary.Installed) {
        do { try library.remove(v.abbreviation); say("Removed the \(v.abbreviation).") }
        catch { say(error.localizedDescription, failed: true) }
    }

    private func importFile() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        panel.message = "Choose a Bible saved as JSON"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let got = try library.importFile(url)
            say("Imported the \(got.abbreviation) (\(got.name))." + (got.publicDomain ? "" : " Check its copyright line under Credit."))
        } catch {
            say("Couldn't import it: \(error.localizedDescription)", failed: true)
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
            Scripture in any installed Bible version, one or up to four side by side. The KJV is built in; more can be \
            downloaded (public-domain versions from github.com/arron-taylor/bible-versions) or imported by the operator. \
            versions lists the installed versions and those that can be downloaded. install downloads one (version: its \
            abbreviation); remove takes a downloaded one out (the operator is asked). lookup returns the verses for a \
            reference ("John 3:16", "Psalm 23", "1 Cor 13:4-7; Matthew 11:28-30") in each version given. slides makes a \
            scripture presentation (a slide per screenful, the reference on each), optionally added to the upcoming service \
            or shown now. With two or more versions, each slide shows the same verses in a column per version, its \
            abbreviation above and "John 3:16 (NIV / ESV)" below; a lower third shows only the first version. version or \
            versions default to the one last used in the Bible panel.
            """,
        "input_schema": ["type": "object", "properties": [
            "action": ["type": "string", "enum": ["lookup", "slides", "versions", "install", "remove"]],
            "reference": ["type": "string"],
            "version": ["type": "string", "description": "An abbreviation: KJV, WEB…"],
            "versions": ["type": "array", "items": ["type": "string"], "description": "Up to four, side by side; the first is the one the reference is read in"],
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
            await lib.refreshCatalog()
            var out: [String: Any] = [
                "installed": lib.installed.map { v -> [String: Any] in
                    ["abbreviation": v.abbreviation, "name": v.name, "built_in": v.builtIn, "public_domain": v.publicDomain,
                     "credit": v.credit, "source": v.source] },
                "available": lib.available.map { v -> [String: Any] in
                    ["abbreviation": v.abbreviation, "name": v.name, "language": v.language, "public_domain": v.publicDomain,
                     "installed": lib.bible(v.abbreviation) != nil] },
                "default": lib.defaultVersion.abbreviation,
            ]
            if let n = lib.catalogNote { out["note"] = n }
            return Outcome(text: AssistantTools.json(out))
        case "install":
            guard let want = (input["version"] as? String ?? (input["versions"] as? [String])?.first)?.trimmingCharacters(in: .whitespaces), !want.isEmpty else {
                throw Bible.Problem(message: "Say which version to install, like WEB.")
            }
            if lib.bible(want) != nil { return Outcome(text: "The \(want.uppercased()) is installed already.") }
            if !lib.available.contains(where: { $0.abbreviation.caseInsensitiveCompare(want) == .orderedSame }) { await lib.refreshCatalog() }
            guard let v = lib.available.first(where: { $0.abbreviation.caseInsensitiveCompare(want) == .orderedSame }) else {
                throw Bible.Problem(message: "The \(want.uppercased()) can't be downloaded. Available: \(lib.available.map(\.abbreviation).joined(separator: ", ")).")
            }
            // Copyright: only the operator installs a version that needs the publisher's permission.
            guard v.publicDomain else {
                throw Bible.Problem(message: "The \(v.abbreviation) isn't known to be public domain, so only the operator can install it (Bible > Versions).")
            }
            let got = try await lib.install(v)
            return Outcome(text: "Installed the \(got.abbreviation) (\(got.name)).", summary: "Installed the \(got.abbreviation)")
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
        let primaryIndex = passages.first?.numbered.first?.book ?? 0
        let text = passages.flatMap { p -> [String] in
            versions.map { v -> String in
                let b = v === first ? primaryIndex : v.matchingBook(p.book, index: p.numbered.first?.book ?? primaryIndex, of: first.books.count)
                let lines = p.numbered.compactMap { n -> String? in
                    let t = v === first ? n.text : v.text(book: b, chapter: n.chapter, verse: n.verse)
                    return t.isEmpty ? (v === first ? nil : "\(n.verse) [not in the \(v.abbreviation)]") : "\(n.verse) \(t)"
                }
                return p.reference + " (\(v.abbreviation))\n" + lines.joined(separator: " ") + (v.credit.isEmpty ? "" : "\n" + v.credit)
            }
        }
        return Outcome(text: text.joined(separator: "\n\n"))
    }
}
