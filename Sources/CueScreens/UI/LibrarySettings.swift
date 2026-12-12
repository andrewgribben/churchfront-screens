import SwiftUI
import AppKit

/// Settings, Library and Backups: where the library is, its automatic backups (slides and
/// settings only, never media), and media that's missing or kept somewhere temporary.
struct LibrarySettings: View {
    @State private var backups = Backups.shared
    @State private var restoring: Backups.Entry?
    @State private var missing: [MediaCheck.Item] = []
    @State private var temporary: [MediaCheck.Item] = []
    @State private var note: String?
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
                    Button(store.root.path) { NSWorkspace.shared.activateFileViewerSelecting([store.root]) }.buttonStyle(.link)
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
                Text("Slides and settings live here. Pictures, videos and sounds stay where they are (your media folders) and are linked, so the library stays small. A library in a OneDrive or Dropbox folder is copied off this Mac too; open it on one Mac at a time (Churchfront Screens warns if another has it open).")
                    .font(.caption).foregroundStyle(.secondary)
            }

            Section("Recordings") {
                LabeledContent("Folder") {
                    Button(recordings.path) {
                        if !recordingsMissing { NSWorkspace.shared.activateFileViewerSelecting([recordings]) }
                    }.buttonStyle(.link)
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

            Section("Scheduled recordings") { RecordScheduleEditor() }

            Section {
                LabeledContent("Last backup") {
                    Text(backups.entries.first.map { Self.when.string(from: $0.date) } ?? "None yet")
                }
                HStack {
                    Button("Back up now") { backups.backUp(note: "by hand"); note = "Backed up." }
                    Button("Show backups in Finder") {
                        try? FileManager.default.createDirectory(at: backups.folder, withIntermediateDirectories: true)
                        NSWorkspace.shared.activateFileViewerSelecting([backups.folder])
                    }.buttonStyle(.link)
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
                Text("Every day Churchfront Screens saves a copy of your slides and settings (not media), keeping the last \(Backups.keep). Restoring makes a backup of now first, and Edit > Undo takes it back. Screens keep their outputs.")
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
        guard let folder = pickFolder("Choose where to keep your Churchfront Screens library") else { return }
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
        guard let folder = pickFolder("Choose a folder with a Churchfront Screens library in it (or an empty folder for a new library)") else { return }
        // A library may be the folder itself or one inside it, under either name.
        let inside = [LibraryLocation.folderName, LibraryLocation.earlierFolderName].map { folder.appendingPathComponent($0) }
        let target = LibraryLocation.isLibrary(folder) ? folder : (inside.first(where: LibraryLocation.isLibrary) ?? folder)
        switchTo(target, why: LibraryLocation.isLibrary(target) ? "open the library in \(target.path)" : "start a new library in \(target.path)")
    }

    /// Saves the choice and relaunches; the screens engine is replaced when it has the old library.
    private func switchTo(_ url: URL?, why: String) {
        let a = NSAlert()
        a.messageText = "Relaunch Churchfront Screens?"
        a.informativeText = "Churchfront Screens will relaunch to \(why). The screens go dark for a moment."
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

/// Recordings by the clock (the show's recordSchedule): a weekday and time to start, and a time or a length to stop.
struct RecordScheduleEditor: View {
    var store = Store.shared

    var body: some View {
        ForEach(store.show.recordSchedule) { r in
            HStack(spacing: 8) {
                Toggle("", isOn: Binding(get: { r.enabled }, set: { v in edit(r.id) { $0.enabled = v } })).labelsHidden()
                Picker("", selection: Binding(get: { r.weekday }, set: { v in edit(r.id) { $0.weekday = v } })) {
                    ForEach(1...7, id: \.self) { d in Text(Calendar.current.weekdaySymbols[d - 1]).tag(d) }
                }
                .labelsHidden().frame(width: 120)
                DatePicker("", selection: Binding(get: { date(r.hour, r.minute) }, set: { v in
                    let c = Calendar.current.dateComponents([.hour, .minute], from: v)
                    edit(r.id) { $0.hour = c.hour ?? 10; $0.minute = c.minute ?? 25 }
                }), displayedComponents: .hourAndMinute).labelsHidden()
                Picker("", selection: Binding(get: { r.stopsAtTime }, set: { v in edit(r.id) { $0.stopsAtTime = v } })) {
                    Text("for").tag(false)
                    Text("until").tag(true)
                }
                .labelsHidden().frame(width: 70)
                if r.stopsAtTime {
                    DatePicker("", selection: Binding(get: { date(r.stopHour, r.stopMinute) }, set: { v in
                        let c = Calendar.current.dateComponents([.hour, .minute], from: v)
                        edit(r.id) { $0.stopHour = c.hour ?? 12; $0.stopMinute = c.minute ?? 0 }
                    }), displayedComponents: .hourAndMinute).labelsHidden()
                } else {
                    TextField("", value: Binding(get: { r.minutes }, set: { v in edit(r.id) { $0.minutes = min(ScheduledRecording.longest, max(1, v)) } }), format: .number)
                        .frame(width: 50).multilineTextAlignment(.trailing)
                    Text("minutes")
                }
                Spacer()
                Button(role: .destructive) { store.editShow { $0.recordSchedule.removeAll { $0.id == r.id } } } label: { Image(systemName: "minus.circle") }
                    .buttonStyle(.borderless).help("Remove this scheduled recording")
            }
        }
        HStack {
            Button("Add a scheduled recording") { store.editShow { $0.recordSchedule.append(ScheduledRecording()) } }
            if !store.show.serviceTimes.isEmpty {
                Button("Add one for each service time") { addForServices() }
                    .help("Starts 5 minutes before each service time in General, for 90 minutes")
            }
        }
        if let (start, s) = RecordingScheduler.next(in: store.show.recordSchedule) {
            Text("Next: \(start.formatted(.dateTime.weekday(.wide).day().month().hour().minute())), "
                 + (s.stopsAtTime ? String(format: "until %d:%02d.", s.stopHour, s.stopMinute) : "for \(s.length) minutes.")).font(.caption)
        }
        Text("Recording starts by itself at these times and stops after the length or at the time given, into the recordings folder above. A recording already running then is left alone, and the schedule never stops a recording it didn't start. The stream never starts by the clock. Slides, macros and remotes can also start and stop recording (Record actions; OSC /record/on, /record/off, /record/toggle).")
            .font(.caption).foregroundStyle(.secondary)
    }

    private func date(_ h: Int, _ m: Int) -> Date {
        Calendar.current.date(bySettingHour: h, minute: m, second: 0, of: Date()) ?? Date()
    }

    private func edit(_ id: UUID, _ body: (inout ScheduledRecording) -> Void) {
        store.editShow { s in if let i = s.recordSchedule.firstIndex(where: { $0.id == id }) { body(&s.recordSchedule[i]) } }
    }

    private func addForServices() { store.editShow { $0.recordSchedule = ScheduledRecording.adding(forServices: $0.serviceTimes, to: $0.recordSchedule) } }
}
