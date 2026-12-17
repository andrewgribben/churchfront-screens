import SwiftUI
import AppKit

// The presets part of Edit > Cameras: the picked camera's preset list (below its picture), the "Save this position
// as a preset…" button (in its controls), and the picked preset's settings (in the right column). The tab hosts these
// three; everything they do goes through `CameraPresetActions`, as the connector's camera_preset does.

/// The picked camera's presets, by number: the camera's own slots, shared with the joystick (0 to 9 are its dialpad).
/// Each row has its picture, its name or else its number, travel time, and Go. Clicking a row picks it for the right
/// column. Explanations live in tooltips, not in captions.
struct CameraPresetsList: View {
    let cameraID: UUID
    @Binding var selection: PresetSlot?
    private var store: Store { Store.shared }
    private var actions: CameraPresetActions { CameraPresetActions.shared }

    init(cameraID: UUID, selection: Binding<PresetSlot?>) {
        self.cameraID = cameraID
        _selection = selection
    }

    var body: some View {
        let camera = store.show.camera(cameraID)
        let status = CameraLinks.shared.status[cameraID]
        let rows = actions.rows(cameraID)
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Text("Presets").font(Signal.sans(13, .semibold))
                if !rows.isEmpty { Text("\(rows.count)").font(Signal.sans(12).monospacedDigit()).foregroundStyle(Signal.inkSubtle) }
                if status?.online == true {
                    Button { Task { await actions.refresh(cameraID) } } label: {
                        Image(systemName: "arrow.clockwise").font(.system(size: 11, weight: .semibold))
                    }
                    .buttonStyle(.signalQuiet)
                    .help("Read \(camera?.name ?? "the camera")'s presets again, after one was saved or deleted on the joystick")
                    .accessibilityLabel("Read presets from the camera")
                }
                Spacer()
                Text("Travel").font(Signal.caption).foregroundStyle(Signal.inkSubtle).frame(width: 64, alignment: .trailing)
                    .help("How long a slide waits after recalling the preset before it switches to the camera")
                Color.clear.frame(width: 64, height: 1)
            }
            .padding(.horizontal, 4)

            if let why = unreadReason(camera, status) {
                Label(why.text, systemImage: why.icon).font(Signal.sans(12.5)).foregroundStyle(Signal.inkMuted)
                    .help(why.help ?? "")
                    .padding(12).frame(maxWidth: .infinity, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: Signal.rMD).fill(Signal.surface))
            }
            if rows.isEmpty, status?.online == true {
                Text("No presets yet").font(Signal.sans(12.5)).foregroundStyle(Signal.inkMuted)
                    .help("Point \(camera?.name ?? "the camera"), then Save as preset")
                    .padding(12).frame(maxWidth: .infinity, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: Signal.rMD).fill(Signal.surface))
            }
            ForEach(rows) { r in
                CameraPresetRowView(row: r, camera: camera, selected: selection == r.slot, online: status?.online == true) {
                    selection = r.slot
                } go: {
                    Task { await actions.recall(cameraID, slot: r.slot) }
                }
            }
            // The last request's result shows once: here, or beside the picked preset's buttons on the right.
            if selection == nil { CameraPresetNoteLine(cameraID: cameraID) }
        }
        .task(id: cameraID) {
            // Read the list once when shown; the link reads it again every half minute by itself.
            if CameraLinks.shared.status[cameraID]?.online == true { await actions.refresh(cameraID) }
        }
    }

    /// Why the list is empty, in a few words; the whole reason is the tooltip.
    private func unreadReason(_ c: Camera?, _ s: CameraLinks.Status?) -> (text: String, icon: String, help: String?)? {
        guard let c else { return ("Pick a camera", "video", nil) }
        if !store.show.cameraSettings.enabled { return ("Camera control is off", "video.slash", "Turn it on in Settings, Video inputs") }
        if !c.hasAddress { return ("No address yet", "network.slash", "Type \(c.name)'s address on the right") }
        guard let s else { return ("Connecting…", "ellipsis", nil) }
        if s.online { return nil }
        if let p = s.problem { return ("Not answering", "exclamationmark.triangle", "\(c.name) isn't answering: \(p) Its presets show here once it answers.") }
        return ("Connecting…", "ellipsis", "Its presets show here once \(c.name) answers")
    }
}

/// One preset in the list: its picture, its name or else its number, Joystick for the joystick's buttons, and a
/// warning only when the camera no longer has it. Where it was saved is the row's tooltip.
private struct CameraPresetRowView: View {
    let row: CameraPresetRow
    let camera: Camera?
    let selected: Bool
    let online: Bool
    let pick: () -> Void
    let go: () -> Void
    @State private var hovered = false

    var body: some View {
        HStack(spacing: 12) {
            CameraPresetPicture(path: row.preset?.picture, slot: row.slot, showsNumber: false, upsideDown: camera?.upsideDown == true)
                .frame(width: 96, height: 54)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 8) {
                    Text(row.label).font(Signal.sans(13, .semibold).monospacedDigit()).lineLimit(1)
                    if row.hasOwnName { Text("\(row.slot)").font(Signal.mono(11)).foregroundStyle(Signal.inkSubtle) }
                    if row.slot <= 9 { KindTag("Joystick", tint: Signal.inkMuted) }
                }
                if row.onCamera == false {
                    Label("Not on the camera", systemImage: "exclamationmark.triangle").font(Signal.sans(12)).foregroundStyle(Signal.warning)
                }
            }
            Spacer(minLength: 8)
            Text(CameraPresetActions.seconds(row.preset?.travelSeconds ?? camera?.travelSeconds ?? Camera.defaultTravel))
                .font(Signal.sans(12).monospacedDigit()).foregroundStyle(Signal.inkMuted).frame(width: 64, alignment: .trailing)
            Button("Go", action: go)
                .buttonStyle(.signalSecondary)
                .frame(width: 64)
                .disabled(!online || row.onCamera != true)
                .help(row.onCamera == true ? "Move \(camera?.name ?? "the camera") to \(row.label)" : "The camera doesn't have this preset")
                .accessibilityLabel("Go to \(row.name)")
        }
        .padding(.horizontal, 10).padding(.vertical, 8)
        .background(RoundedRectangle(cornerRadius: Signal.rMD).fill(selected ? Signal.accentSoft : (hovered ? Signal.surfaceRaised : Signal.surface)))
        .overlay(RoundedRectangle(cornerRadius: Signal.rMD).stroke(selected ? Signal.accent : Signal.line, lineWidth: selected ? 1.5 : 1))
        .contentShape(Rectangle())
        .onTapGesture(perform: pick)
        .onHover { hovered = $0 }
        .help(detail)
        .contextMenu {
            Button("Go") { go() }.disabled(!online || row.onCamera != true)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Preset \(row.slot)" + (row.hasOwnName ? ", \(row.name)" : ""))
        .accessibilityAddTraits(selected ? [.isSelected, .isButton] : .isButton)
        .accessibilityAction(.default, pick)
    }

    /// Where the preset was saved, for the row's tooltip.
    private var detail: String {
        let number = "Preset \(row.slot)" + (row.slot <= 9 ? ", joystick button \(row.slot)" : "")
        if row.onCamera == false { return "\(number): not on the camera now (deleted on the joystick?)" }
        if let d = row.preset?.savedAt { return "\(number): saved in Screens \(CameraPresetPictureCaption.when(d))" }
        return "\(number): saved on the camera or the joystick"
    }
}

/// What the last preset request on a camera did, or what it is doing now.
private struct CameraPresetNoteLine: View {
    let cameraID: UUID
    var body: some View {
        let a = CameraPresetActions.shared
        if let busy = a.busy[cameraID] {
            HStack(spacing: 6) {
                ProgressView().controlSize(.small)
                Text(busy).font(Signal.sans(12)).foregroundStyle(Signal.inkMuted)
            }
            .padding(.horizontal, 4)
        } else if let n = a.note[cameraID] {
            Text(n.text).font(Signal.sans(12)).foregroundStyle(n.problem ? Signal.warning : Signal.inkMuted)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 4)
        }
    }
}

/// A preset's picture, or its number on a dark tile when it has none.
struct CameraPresetPicture: View {
    let path: String?
    let slot: PresetSlot
    /// The number on the dark tile when there is no picture; off where the number is already beside it.
    var showsNumber = true
    /// The camera hangs upside down: its pictures are kept as the camera sent them and turned here, so switching
    /// Upside down on or off turns every preset's picture, old and new alike.
    var upsideDown = false
    @State private var image: NSImage?

    var body: some View {
        ZStack {
            Signal.surfaceSunken
            if let image {
                Image(nsImage: image).resizable().aspectRatio(contentMode: .fill)
                    .rotationEffect(.degrees(upsideDown ? 180 : 0))
            } else if showsNumber {
                Text("\(slot)").font(Signal.sans(18, .semibold).monospacedDigit()).foregroundStyle(Signal.inkSubtle)
            } else {
                Image(systemName: "video").font(.system(size: 14)).foregroundStyle(Signal.inkSubtle.opacity(0.6))
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: Signal.rSM))
        .task(id: path) {
            image = path.flatMap { CameraPresetPictures.url($0) }.flatMap { NSImage(contentsOf: $0) }
        }
        .accessibilityHidden(true)
    }
}

enum CameraPresetPictureCaption {
    /// "today 10:42", "yesterday 19:05", "Sun 13 Dec 10:42".
    static func when(_ d: Date) -> String {
        let cal = Calendar.current
        let time = d.formatted(date: .omitted, time: .shortened)
        if cal.isDateInToday(d) { return "today \(time)" }
        if cal.isDateInYesterday(d) { return "yesterday \(time)" }
        return d.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated)) + " " + time
    }
}

// MARK: Saving

/// "Save as preset…": opens a sheet to pick a number (the joystick's 0 to 9 first, then the next
/// free) and a name. A number the camera already has is saved over only after a second yes.
struct CameraPresetSaveButton: View {
    let cameraID: UUID
    @State private var open = false

    init(cameraID: UUID) { self.cameraID = cameraID }

    var body: some View {
        let online = CameraLinks.shared.status[cameraID]?.online == true
        Button("Save as preset…") { open = true }
            .buttonStyle(.signalPrimary)
            .disabled(!online || CameraPresetActions.shared.busy[cameraID] != nil)
            .help(online ? "Keep where the camera points now as a numbered preset, the same number as the joystick's button." : "The camera isn't answering.")
            .sheet(isPresented: $open) { CameraPresetSaveSheet(cameraID: cameraID) }
    }
}

struct CameraPresetSaveSheet: View {
    let cameraID: UUID
    @Environment(\.dismiss) private var dismiss
    @State private var slotText = ""
    @State private var name = ""
    @State private var confirmOver = false
    @State private var saving = false
    @State private var problem: String?

    private var actions: CameraPresetActions { CameraPresetActions.shared }

    var body: some View {
        let camera = Store.shared.show.camera(cameraID)
        let onCamera = actions.onCamera(cameraID) ?? [:]
        let rows = actions.rows(cameraID)
        let slot = CameraPresetSlots.parse(slotText)
        let taken = slot.map { onCamera[$0] != nil } ?? false
        let takenName = slot.flatMap { s in rows.first { $0.slot == s }?.name }
        VStack(alignment: .leading, spacing: 14) {
            Text("Save \(camera?.name ?? "the camera")'s position").font(Signal.heading)
                .help("Presets are the camera's own numbers, shared with the joystick: preset 2 is button 2. Every preset is kept for every service.")

            SectionLabel("Joystick buttons")
            LazyVGrid(columns: Array(repeating: GridItem(.fixed(64), spacing: 6), count: 5), alignment: .leading, spacing: 6) {
                ForEach(Array(CameraPresetSlots.dialpad), id: \.self) { n in
                    let used = onCamera[n] != nil
                    Button { slotText = "\(n)" } label: {
                        VStack(spacing: 1) {
                            Text("\(n)").font(Signal.sans(15, .semibold).monospacedDigit())
                            Text(used ? (rows.first { $0.slot == n }?.name ?? "In use") : "Free")
                                .font(Signal.sans(9)).lineLimit(1).foregroundStyle(used ? Signal.warning : Signal.inkSubtle)
                        }
                        .frame(width: 64, height: 40)
                        .background(RoundedRectangle(cornerRadius: Signal.rSM).fill(slot == n ? Signal.accentSoft : Signal.surfaceRaised))
                        .overlay(RoundedRectangle(cornerRadius: Signal.rSM).stroke(slot == n ? Signal.accent : Signal.line))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Preset \(n), \(used ? "in use" : "free")")
                }
            }
            FieldRow("Number") {
                HStack(spacing: 8) {
                    TextField("0 to \(ONVIFLink.maxSlot)", text: $slotText).textFieldStyle(.roundedBorder).frame(width: 80)
                    if let next = actions.suggestedSlot(cameraID), slot != next {
                        Button("Next free: \(next)") { slotText = "\(next)" }.buttonStyle(.signalLink)
                    }
                }
            }
            FieldRow("Name") { TextField("Optional, such as Pulpit", text: $name).textFieldStyle(.roundedBorder) }
            if slotText.isEmpty == false && slot == nil {
                Text("Pick a number from 0 to \(ONVIFLink.maxSlot).").font(Signal.sans(12)).foregroundStyle(Signal.warning)
            } else if taken, let s = slot {
                Text("Preset \(s)\(takenName.map { " (\($0))" } ?? "") is already on the camera. Saving puts the camera's current position in its place, for the joystick's button too.")
                    .font(Signal.sans(12)).foregroundStyle(Signal.warning).fixedSize(horizontal: false, vertical: true)
            }
            if let problem {
                Text(problem).font(Signal.sans(12)).foregroundStyle(Signal.warning).fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                if saving { ProgressView().controlSize(.small); Text("Saving and reading the camera's list back…").font(Signal.caption).foregroundStyle(Signal.inkMuted) }
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                Button(taken ? "Save over preset \(slot ?? 0)…" : "Save") {
                    if taken { confirmOver = true } else if let s = slot { save(s, replacing: false) }
                }
                .keyboardShortcut(.defaultAction)
                .disabled(slot == nil || saving)
            }
        }
        .padding(20)
        .frame(width: 440)
        .onAppear {
            if slotText.isEmpty, let s = actions.suggestedSlot(cameraID) { slotText = "\(s)" }
        }
        .alert("Save over preset \(slot ?? 0)?", isPresented: $confirmOver) {
            Button("Save over", role: .destructive) { if let s = slot { save(s, replacing: true) } }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("\(takenName ?? "The preset")'s position is lost, and joystick button \(slot ?? 0) goes to where \(camera?.name ?? "the camera") points now. Undo can't bring it back.")
        }
    }

    private func save(_ slot: PresetSlot, replacing: Bool) {
        saving = true
        problem = nil
        Task {
            let r = await actions.save(cameraID, slot: slot, name: name, replacing: replacing, byOperator: true)
            saving = false
            switch r {
            case .success: dismiss()
            case .failure(let p): problem = p.description
            }
        }
    }
}

// MARK: The right column

/// The picked preset in the right column: Go to it now, its picture, name, travel time, Save over and Delete.
struct CameraPresetInspector: View {
    let cameraID: UUID
    @Binding var slot: PresetSlot?
    @State private var confirmOver = false
    @State private var confirmDelete = false
    private var actions: CameraPresetActions { CameraPresetActions.shared }

    init(cameraID: UUID, slot: Binding<PresetSlot?>) {
        self.cameraID = cameraID
        _slot = slot
    }

    var body: some View {
        let camera = Store.shared.show.camera(cameraID)
        let online = CameraLinks.shared.status[cameraID]?.online == true
        let busy = actions.busy[cameraID] != nil
        if let s = slot, let camera, let row = actions.rows(cameraID).first(where: { $0.slot == s }) {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    HStack(alignment: .top) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(camera.name + (s <= 9 ? " · Joystick \(s)" : "")).font(Signal.caption).foregroundStyle(Signal.inkSubtle)
                            Text(row.hasOwnName ? row.name : "Preset \(s)").font(Signal.heading).lineLimit(2)
                        }
                        Spacer()
                        Button("Go") { Task { await actions.recall(cameraID, slot: s) } }
                            .buttonStyle(.signalSecondary)
                            .disabled(!online || busy || row.onCamera != true)
                            .help("Move \(camera.name) to this preset now")
                    }
                    // Its picture only when it has one: a preset saved on the joystick has none, and an empty tile
                    // with a note under it said nothing the list doesn't.
                    if row.preset?.picture != nil {
                        CameraPresetPicture(path: row.preset?.picture, slot: s, upsideDown: camera.upsideDown)
                            .aspectRatio(16 / 9, contentMode: .fit)
                            .help(pictureCaption(row))
                    }

                    VStack(alignment: .leading, spacing: 6) {
                        SectionLabel("Name")
                        CommitField(placeholder: "Name", text: row.preset?.name ?? "") { v in actions.rename(cameraID, slot: s, to: v) }
                    }
                    .help(s <= 9 ? "The same preset as joystick button \(s). The name is kept in Screens; the camera keeps the number."
                                 : "The camera keeps it as preset \(s). The name is kept in Screens.")

                    CameraPresetTravelField(cameraID: cameraID, camera: camera, slot: s, travel: row.preset?.travelSeconds)

                    if row.onCamera == false {
                        Label("Not on the camera", systemImage: "exclamationmark.triangle")
                            .font(Signal.sans(12.5)).foregroundStyle(Signal.warning)
                            .help("\(camera.name) doesn't list this preset now. It may have been deleted on the joystick. Save over puts the camera's current position in it again.")
                    }

                    HStack(spacing: 8) {
                        Button("Save over…") { confirmOver = true }
                            .buttonStyle(.signalSecondary)
                            .disabled(!online || busy)
                            .help("Save where \(camera.name) points now as this preset")
                        Button("Delete…") { confirmDelete = true }
                            .buttonStyle(.signalLink)
                            .disabled(busy || (row.onCamera != false && !online))
                    }
                    CameraPresetNoteLine(cameraID: cameraID)
                }
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .alert("Save over \(row.name)?", isPresented: $confirmOver) {
                Button("Save over", role: .destructive) {
                    Task { await actions.save(cameraID, slot: s, name: "", replacing: row.onCamera == true, byOperator: true) }
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("Preset \(s) goes to where \(camera.name) points now\(s <= 9 ? ", for joystick button \(s) too" : ""). The old position is lost; Undo can't bring it back.")
            }
            .alert("Delete \(row.name)?", isPresented: $confirmDelete) {
                Button("Delete", role: .destructive) {
                    Task {
                        if case .success = await actions.delete(cameraID, slot: s, byOperator: true) { slot = nil }
                    }
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text(row.onCamera == false
                     ? "Screens forgets its name and picture."
                     : "Preset \(s) is removed from \(camera.name)\(s <= 9 ? ", so joystick button \(s) does nothing until something is saved there again" : ""). Undo can't bring it back.")
            }
        } else {
            Text("Pick a preset").font(Signal.sans(12.5)).foregroundStyle(Signal.inkSubtle)
                .padding(16).frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    /// The picture's date as its tooltip; none when the date isn't known.
    private func pictureCaption(_ row: CameraPresetRow) -> String {
        row.preset?.savedAt.map { "Picture taken when it was saved, \(CameraPresetPictureCaption.when($0))" } ?? ""
    }
}

/// "Time to get there": the preset's own travel time, or the camera's.
private struct CameraPresetTravelField: View {
    let cameraID: UUID
    let camera: Camera
    let slot: PresetSlot
    let travel: Double?

    var body: some View {
        let actions = CameraPresetActions.shared
        let value = travel ?? camera.travelSeconds
        VStack(alignment: .leading, spacing: 6) {
            SectionLabel("Time to get there")
            HStack(spacing: 8) {
                Stepper(value: Binding(get: { value }, set: { actions.setTravel(cameraID, slot: slot, seconds: ($0 * 2).rounded() / 2) }),
                        in: Camera.travelRange, step: 0.5) {
                    Text(CameraPresetActions.seconds(value)).font(Signal.sans(13).monospacedDigit()).frame(width: 48, alignment: .leading)
                }
                .accessibilityLabel("Time to get there, \(CameraPresetActions.seconds(value))")
                if travel != nil {
                    Button("Reset") { actions.setTravel(cameraID, slot: slot, seconds: nil) }
                        .buttonStyle(.signalLink).font(Signal.sans(12))
                        .help("Use \(camera.name)'s usual time, \(CameraPresetActions.seconds(camera.travelSeconds))")
                }
            }
        }
        .help("A slide waits this long after recalling the preset before it switches to \(camera.name)" + (travel == nil ? ". Now \(camera.name)'s usual time." : "."))
    }
}
