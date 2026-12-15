import SwiftUI
import AppKit

/// Settings, Library and Backups: where the library is, its Bible versions, its automatic backups (slides and
/// settings only, never media), and media that's missing or kept somewhere temporary.
struct LibrarySettings: View {
    @State private var backups = Backups.shared
    @State private var restoring: Backups.Entry?
    @State private var missing: [MediaCheck.Item] = []
    @State private var temporary: [MediaCheck.Item] = []
    @State private var note: String?
    @State private var bibles = BibleLibrary.shared
    @State private var showProPresenterBibles = false
    @State private var showBibleVersions = false
    /// Read again after a change (the choice is kept in UserDefaults, which views don't watch).
    @State private var recordings = LibraryLocation.recordingsFolder
    @State private var recordingsMissing = LibraryLocation.recordingsFolderMissing
    var store = Store.shared

    private static let when: DateFormatter = {
        let f = DateFormatter(); f.dateStyle = .medium; f.timeStyle = .short; f.doesRelativeDateFormatting = true; return f
    }()

    var body: some View {
        Form {
            Section("Library") {
                LabeledContent("Folder") {
                    Button(store.root.path) { NSWorkspace.shared.activateFileViewerSelecting([store.root]) }.buttonStyle(.signalLink)
                }
                if Store.openedWithoutSaving {
                    Label("Opened without saving: another Mac had this library open. Changes here aren't saved.", systemImage: "lock")
                        .foregroundStyle(Signal.warning)
                }
                HStack {
                    Button("Move Library…") { moveLibrary() }
                    Button("Open Another Library…") { openLibrary() }
                    if LibraryLocation.isCustom { Button("Use \(LibraryLocation.defaultName)") { switchTo(nil, why: "use the library in \(LibraryLocation.defaultName)") } }
                }
                Text("Slides and settings live here. Pictures, videos and sounds stay where they are (your media folders) and are linked, so the library stays small. A library in a OneDrive or Dropbox folder is copied off this Mac too; open it on one Mac at a time (\(AppIdentity.name) warns if another has it open).")
                    .font(.caption).foregroundStyle(.secondary)
            }

            Section("Bible versions") {
                LabeledContent("In this library") {
                    Text(bibles.installed.map(\.abbreviation).joined(separator: ", ")).foregroundStyle(.secondary)
                }
                HStack {
                    Button("Import from ProPresenter…") { showProPresenterBibles = true }
                    Button("Manage Versions…") { showBibleVersions = true }
                }
                Text("Bible versions your church licenses in ProPresenter on this Mac can be imported into the library, to show in the Bible panel. ProPresenter's files are only read. The KJV is built in.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            .sheet(isPresented: $showProPresenterBibles) { ProPresenterBiblesSheet() }
            .sheet(isPresented: $showBibleVersions) { BibleVersionsSheet() }

            Section("Recordings") {
                LabeledContent("Folder") {
                    Button(recordings.path) {
                        if !recordingsMissing { NSWorkspace.shared.activateFileViewerSelecting([recordings]) }
                    }.buttonStyle(.signalLink)
                }
                if recordingsMissing {
                    Label("That folder can't be found: its drive may be unplugged. Recording asks what to do, and never saves to this Mac instead without asking.", systemImage: "exclamationmark.triangle")
                        .foregroundStyle(Signal.warning)
                }
                HStack {
                    Button("Choose Recordings Folder…") {
                        guard let folder = pickFolder("Choose where recordings are saved") else { return }
                        LibraryLocation.setRecordings(folder)
                        refreshRecordings()
                    }
                    if LibraryLocation.chosenRecordings != nil {
                        Button("Use \(LibraryLocation.defaultRecordingsName)") { LibraryLocation.setRecordings(nil); refreshRecordings() }
                    }
                }
                .disabled(Broadcast.shared.recording)
                Text("Where Record saves its .mov files. Kept on this Mac, so each Mac can record to its own drive. A folder on an external drive that isn't plugged in when recording starts is asked about, like the library. With no folder chosen, a library on an external drive records to that drive's Movies folder when it has one.")
                    .font(.caption).foregroundStyle(.secondary)
                RecordingOptions()
            }

            Section("Scheduled going live") { GoLiveScheduleEditor() }

            Section {
                LabeledContent("Last backup") {
                    Text(backups.entries.first.map { Self.when.string(from: $0.date) } ?? "None yet")
                }
                HStack {
                    Button("Back up now") { backups.backUp(note: "by hand"); note = "Backed up." }
                    Button("Show backups in Finder") {
                        try? FileManager.default.createDirectory(at: backups.folder, withIntermediateDirectories: true)
                        NSWorkspace.shared.activateFileViewerSelecting([backups.folder])
                    }.buttonStyle(.signalLink)
                }
                if let e = backups.lastError { Text(e).font(.caption).foregroundStyle(Signal.warning) }
                ForEach(backups.entries.prefix(10)) { e in
                    HStack {
                        Text(Self.when.string(from: e.date))
                        Text("\(e.presentations) presentations" + (e.note.isEmpty || e.note == "daily" ? "" : ", \(e.note)"))
                            .font(.caption).foregroundStyle(.secondary)
                        Spacer()
                        Button("Restore…") { restoring = e }
                    }
                }
                if backups.entries.count > 10 { Text("\(backups.entries.count - 10) older in Finder.").font(.caption).foregroundStyle(.secondary) }
                Text("Every day \(AppIdentity.name) saves a copy of your slides and settings (not media), keeping the last \(Backups.keep). Restoring makes a backup of now first, and Edit > Undo takes it back. Screens keep their outputs.")
                    .font(.caption).foregroundStyle(.secondary)
            } header: { Text("Backups") }

            Section {
                if missing.isEmpty {
                    Label("Every media file is where the library expects it.", systemImage: "checkmark.circle").foregroundStyle(Signal.success)
                } else {
                    ForEach(missing) { m in row(m, missing: true) }
                }
                if !temporary.isEmpty {
                    Text("In Downloads or on the Desktop, where they're easy to clean up by mistake:").font(.caption).foregroundStyle(.secondary)
                    ForEach(temporary) { m in row(m, missing: false) }
                }
                HStack {
                    Button("Check again") { check() }
                    if let n = note { Text(n).font(.caption).foregroundStyle(.secondary) }
                }
            } header: { Text("Media" + (missing.isEmpty ? "" : ": \(missing.count) missing")) }
        }
        .formStyle(.grouped)
        .onAppear { backups.refresh(); check(); refreshRecordings() }
        .confirmationDialog("Restore the backup from \(restoring.map { Self.when.string(from: $0.date) } ?? "")?",
                            isPresented: Binding(get: { restoring != nil }, set: { if !$0 { restoring = nil } }), presenting: restoring) { e in
            Button("Restore") {
                do { try backups.restore(e); note = "Restored. Edit > Undo takes it back." } catch { note = "Couldn't read that backup: \(error.localizedDescription)" }
                check()
            }
        } message: { e in
            Text("Your slides, playlists and settings go back to how they were then (\(e.presentations) presentations). A backup of now is made first. Media files aren't touched.")
        }
    }

    private func row(_ m: MediaCheck.Item, missing: Bool) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Image(systemName: missing ? "exclamationmark.triangle.fill" : "tray.and.arrow.down")
                .foregroundStyle(missing ? Signal.warning : Signal.inkMuted)
            VStack(alignment: .leading, spacing: 2) {
                Text((m.path as NSString).lastPathComponent).lineLimit(1)
                Text("Used by " + m.usedBy.prefix(3).joined(separator: ", ") + (m.usedBy.count > 3 ? " and \(m.usedBy.count - 3) more" : "")
                     + " · " + (m.path as NSString).deletingLastPathComponent)
                    .font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
            }
            Spacer()
            if missing {
                Button("Locate…") { locate(m) }
            } else {
                Button("Move to media folder…") { moveIn(m) }
            }
        }
    }

    // MARK: Library location

    private func pickFolder(_ message: String) -> URL? {
        let panel = NSOpenPanel()
        panel.message = message
        panel.canChooseFiles = false; panel.canChooseDirectories = true; panel.canCreateDirectories = true
        return panel.runModal() == .OK ? panel.url : nil
    }

    private func moveLibrary() {
        guard let folder = pickFolder("Choose where to keep your \(AppIdentity.name) library") else { return }
        if LibraryLocation.isLibrary(folder) {
            return switchTo(folder, why: "open the library already in \(folder.lastPathComponent) (yours here isn't copied)")
        }
        let dest = LibraryLocation.moveTarget(in: folder)
        if dest.standardizedFileURL.path == store.root.standardizedFileURL.path { note = "That's where the library already is."; return }
        if LibraryLocation.isLibrary(dest) {
            return switchTo(dest, why: "open the library already in \(dest.path) (yours here isn't copied)")
        }
        store.saveNow()
        do {
            try LibraryLocation.copyLibrary(from: store.root, to: dest)
        } catch {
            note = "Couldn't copy the library: \(error.localizedDescription)"
            return
        }
        switchTo(dest, why: "use the copy in \(dest.path). The library in \(store.root.path) stays as it is, as a spare")
    }

    private func openLibrary() {
        guard let folder = pickFolder("Choose a folder with a \(AppIdentity.name) library in it (or an empty folder for a new library)") else { return }
        // A library may be the folder itself or one inside it, under either name.
        let inside = [LibraryLocation.folderName, LibraryLocation.earlierFolderName].map { folder.appendingPathComponent($0) }
        let target = LibraryLocation.isLibrary(folder) ? folder : (inside.first(where: LibraryLocation.isLibrary) ?? folder)
        switchTo(target, why: LibraryLocation.isLibrary(target) ? "open the library in \(target.path)" : "start a new library in \(target.path)")
    }

    /// Saves the choice and relaunches; the screens engine is replaced when it has the old library.
    private func switchTo(_ url: URL?, why: String) {
        let a = NSAlert()
        a.messageText = "Relaunch \(AppIdentity.name)?"
        a.informativeText = "\(AppIdentity.name) will relaunch to \(why). The screens go dark for a moment."
        a.addButton(withTitle: "Relaunch")
        a.addButton(withTitle: "Cancel")
        guard a.runModal() == .alertFirstButtonReturn else { return }
        store.saveNow()
        LibraryLocation.set(url)
        LibraryLock.release()
        ScreensEngineLink.relaunch()
    }

    private func refreshRecordings() {
        recordings = LibraryLocation.recordingsFolder
        recordingsMissing = LibraryLocation.recordingsFolderMissing
    }

    private func check() {
        missing = MediaCheck.missing()
        temporary = MediaCheck.temporary()
    }

    private func locate(_ m: MediaCheck.Item) {
        let panel = NSOpenPanel()
        panel.message = "Find \((m.path as NSString).lastPathComponent)"
        panel.canChooseDirectories = false
        if let f = MediaCheck.mainFolder { panel.directoryURL = f }
        guard panel.runModal() == .OK, let url = panel.url else { return }
        MediaCheck.relink(m.path, to: url.path)
        note = "Linked \(url.lastPathComponent)."
        check()
    }

    private func moveIn(_ m: MediaCheck.Item) {
        let panel = NSOpenPanel()
        panel.message = "Choose the folder to move \((m.path as NSString).lastPathComponent) into"
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        if let f = MediaCheck.mainFolder { panel.directoryURL = f }
        guard panel.runModal() == .OK, let folder = panel.url else { return }
        do {
            let new = try MediaCheck.move(m.path, into: folder)
            note = "Moved to \((new as NSString).deletingLastPathComponent)."
        } catch {
            note = "Couldn't move it: \(error.localizedDescription)"
        }
        check()
    }
}


/// Record when streaming, and the recording's quality: kept on this Mac, beside its recordings folder.
struct RecordingOptions: View {
    var b = Broadcast.shared

    var body: some View {
        Toggle(isOn: Binding(get: { b.recordWithStream }, set: { b.recordWithStream = $0 })) {
            Text("Record when streaming")
            Text("Going live starts a recording too, and ending the stream stops it. A recording already running is left alone. If the stream drops, the recording keeps going.")
        }
        Picker(selection: Binding(get: { b.recordQuality }, set: { b.recordQuality = $0 })) {
            ForEach(Broadcast.RecordQuality.allCases) { q in Text("\(q.rawValue): \(q.text)").tag(q) }
        } label: {
            Text("Recording quality")
            Text(b.recordQuality.about + ". The stream has its own quality, set in Stream, Setup; this one is only the file on disk.")
        }
        .disabled(b.recording)
    }
}

/// Going live by the clock (the show's goLiveSchedule): a weekday and time to go live, how it ends (no end, the
/// default, so the operator ends the stream; after a length; or at a time), and how long before each the operator is
/// warned.
struct GoLiveScheduleEditor: View {
    var store = Store.shared
    var b = Broadcast.shared
    var scheduler = GoLiveScheduler.shared

    private var schedule: GoLiveSchedule { store.show.goLiveSchedule }

    var body: some View {
        ForEach(schedule.entries) { r in
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 8) {
                    Toggle("", isOn: Binding(get: { r.enabled }, set: { v in edit(r.id) { $0.enabled = v } })).labelsHidden()
                        .help("On: goes live at this time each week")
                    Picker("", selection: Binding(get: { r.weekday }, set: { v in edit(r.id) { $0.weekday = v } })) {
                        ForEach(1...7, id: \.self) { d in Text(Calendar.current.weekdaySymbols[d - 1]).tag(d) }
                    }
                    .labelsHidden().frame(width: 120)
                    DatePicker("", selection: Binding(get: { date(r.hour, r.minute) }, set: { v in
                        let c = Calendar.current.dateComponents([.hour, .minute], from: v)
                        edit(r.id) { $0.hour = c.hour ?? 10; $0.minute = c.minute ?? 25 }
                    }), displayedComponents: .hourAndMinute).labelsHidden()
                    Picker("", selection: Binding(get: { r.endMode }, set: { v in edit(r.id) { $0.endMode = v } })) {
                        Text("No end").tag(ScheduledGoLive.EndMode.none)
                        Text("Ends after").tag(ScheduledGoLive.EndMode.after)
                        Text("Ends at").tag(ScheduledGoLive.EndMode.at)
                    }
                    .labelsHidden().frame(width: 110)
                    .help("No end: the stream stays live until you end it. Or end it after a length, or at a time.")
                    switch r.endMode {
                    case .none:
                        Text("Stays live until you end it").foregroundStyle(.secondary)
                    case .at:
                        DatePicker("", selection: Binding(get: { date(r.endHour, r.endMinute) }, set: { v in
                            let c = Calendar.current.dateComponents([.hour, .minute], from: v)
                            edit(r.id) { $0.endHour = c.hour ?? 12; $0.endMinute = c.minute ?? 0 }
                        }), displayedComponents: .hourAndMinute).labelsHidden()
                    case .after:
                        TextField("", value: Binding(get: { r.minutes }, set: { v in edit(r.id) { $0.minutes = min(ScheduledGoLive.longest, max(1, v)) } }), format: .number)
                            .frame(width: 50).multilineTextAlignment(.trailing)
                        Text("minutes")
                    }
                    Spacer()
                    Button(role: .destructive) { store.editShow { $0.goLiveSchedule.entries.removeAll { $0.id == r.id } } } label: { Image(systemName: "minus.circle") }
                        .buttonStyle(.signalQuiet).help("Remove this go-live time")
                }
                macroPicker(r)
            }
        }
        HStack {
            Button("Add a go-live time") { store.editShow { $0.goLiveSchedule.entries.append(ScheduledGoLive()) } }
            if !store.show.serviceTimes.isEmpty {
                Button("Add one for each service time") { addForServices() }
                    .help("Goes live 5 minutes before each service time in General, for 90 minutes")
            }
        }
        Stepper(value: Binding(get: { schedule.warningMinutes }, set: { v in
            store.editShow { $0.goLiveSchedule.warningMinutes = min(GoLiveSchedule.warningRange.upperBound, max(GoLiveSchedule.warningRange.lowerBound, v)) }
        }), in: GoLiveSchedule.warningRange) {
            Text("Warn \(schedule.warningMinutes) minute\(schedule.warningMinutes == 1 ? "" : "s") before going live")
        }
        if let (start, s) = scheduler.next(in: schedule) {
            Text("Next: \(start.formatted(.dateTime.weekday(.wide).day().month().hour().minute())), \(s.endText).").font(.caption)
        }
        if !schedule.entries.filter(\.enabled).isEmpty, let problem = b.goLiveProblem {
            Label("Can't go live yet: \(problem)", systemImage: "exclamationmark.triangle.fill").font(.caption).foregroundStyle(Signal.warning)
        }
        Text("The stream goes live by itself at these times, to \(b.destinationText) as set in the Stream panel (GO LIVE, Setup). With No end it stays live until you end it; otherwise it ends after the length or at the time given. A macro set on a time runs just before it goes live. Before each, the main window counts down with Cancel (skips that one time) and Go live now. A stream already live then is left alone, and the schedule only ends a stream it started. \(b.recordWithStream ? "Record when streaming is on, so a recording starts and stops with it." : "Turn on Record when streaming above to record it too.")")
            .font(.caption).foregroundStyle(.secondary)
    }

    /// The macro run as this time goes live, under its row and lined up with the weekday: None, or one of the show's macros.
    private func macroPicker(_ r: ScheduledGoLive) -> some View {
        let macros = store.show.macros
        let chosen = r.macroID.flatMap { id in macros.contains { $0.id == id } ? id : nil }
        return HStack(spacing: 8) {
            Text("Run macro").foregroundStyle(.secondary)
            Picker("Run macro", selection: Binding(get: { chosen }, set: { v in edit(r.id) { $0.macroID = v } })) {
                Text("None").tag(UUID?.none)
                if !macros.isEmpty { Divider() }
                ForEach(macros) { m in Text(m.name).tag(UUID?.some(m.id)) }
            }
            .labelsHidden().fixedSize()
            .help("Runs just before the stream goes live on schedule, e.g. a pre-live look or an announcement loop. It does only what its steps say.")
            if r.macroID != nil, chosen == nil {
                Label("Its macro was deleted", systemImage: "exclamationmark.triangle.fill").font(.caption).foregroundStyle(Signal.warning)
            }
        }
        .padding(.leading, 44)
    }

    private func date(_ h: Int, _ m: Int) -> Date {
        Calendar.current.date(bySettingHour: h, minute: m, second: 0, of: Date()) ?? Date()
    }

    private func edit(_ id: UUID, _ body: (inout ScheduledGoLive) -> Void) {
        store.editShow { s in if let i = s.goLiveSchedule.entries.firstIndex(where: { $0.id == id }) { body(&s.goLiveSchedule.entries[i]) } }
    }

    private func addForServices() {
        store.editShow { $0.goLiveSchedule.entries = ScheduledGoLive.adding(forServices: $0.serviceTimes, to: $0.goLiveSchedule.entries) }
    }
}
