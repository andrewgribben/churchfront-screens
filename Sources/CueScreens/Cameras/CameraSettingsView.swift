import SwiftUI

/// Settings, Video inputs, Camera control: turn camera control on, add the PTZ cameras Screens may move, give each
/// its address, login, the video input that shows it and the macro that puts it on air. Only a person does this
/// here; the connector can rename and relink a camera but never add one, change its address or turn this on.
struct CameraControlSection: View {
    /// The video inputs found on this Mac, by source path and the name the app shows.
    var inputs: [(path: String, name: String)]
    var store = Store.shared
    @State private var loginFor: Camera?
    @State private var removing: Camera?
    /// Bumped when a login is saved or cleared, so the rows read the Keychain again.
    @State private var loginTick = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                LabelText("Camera control", size: 11)
                Text("PTZ cameras over ONVIF").font(Signal.sans(11)).foregroundStyle(Signal.inkSubtle)
            }
            HStack(spacing: 12) {
                RowSwitch(isOn: Binding(get: { store.show.cameraSettings.enabled },
                                        set: { on in store.editShow { $0.cameraSettings.enabled = on } }))
                    .accessibilityLabel("Control PTZ cameras from Screens")
                VStack(alignment: .leading, spacing: 2) {
                    Text("Control PTZ cameras from Screens").font(Signal.sans(13, .semibold))
                    Text(store.show.cameraSettings.enabled
                         ? "On: the cameras below can be moved from Screens. Screens only talks to the addresses typed here."
                         : "Off: Screens sends nothing to any camera. Turn it on to add your cameras.")
                        .font(Signal.sans(11)).foregroundStyle(Signal.inkSubtle).fixedSize(horizontal: false, vertical: true)
                }
                Spacer()
                if store.show.cameraSettings.enabled {
                    Button("Add camera") { store.editShow { $0.addCamera() } }
                }
            }
            .padding(14)
            .background(RoundedRectangle(cornerRadius: Signal.rMD).fill(Signal.surface))
            .overlay(RoundedRectangle(cornerRadius: Signal.rMD).stroke(Signal.line))

            if store.show.cameraSettings.enabled {
                if store.show.cameras.isEmpty {
                    Text("No cameras yet. Add camera, then type its address and login.")
                        .font(Signal.sans(12)).foregroundStyle(Signal.inkSubtle)
                        .padding(14).frame(maxWidth: .infinity, alignment: .leading)
                        .background(RoundedRectangle(cornerRadius: Signal.rMD).fill(Signal.surface))
                }
                let showing = CameraOnAir.showingPaths()
                ForEach(store.show.cameras) { c in card(c, state: CameraOnAir.state(c, showing: showing)) }
            }
        }
        .sheet(item: $loginFor) { c in
            CameraLoginSheet(camera: c) { loginTick += 1 }
        }
        .alert("Remove \(removing?.name ?? "the camera")?", isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } })) {
            Button("Remove", role: .destructive) {
                if let c = removing { store.editShow { $0.cameras.removeAll { $0.id == c.id } } }
                removing = nil
            }
            Button("Cancel", role: .cancel) { removing = nil }
        } message: {
            Text("Screens stops controlling it. Nothing on the camera changes. Edit, Undo puts it back.")
        }
    }

    private func edit(_ id: UUID, _ body: @escaping (inout Camera) -> Void) {
        store.editShow { s in
            guard let i = s.cameras.firstIndex(where: { $0.id == id }) else { return }
            body(&s.cameras[i])
        }
    }

    private func card(_ c: Camera, state: CameraOnAir.State) -> some View {
        let _ = loginTick
        let login = CameraLogin.isSaved(c.id)
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "video.circle").font(.system(size: 16)).foregroundStyle(Signal.inkMuted)
                Text(c.name).font(Signal.sans(13, .semibold))
                switch state {
                case .onAir: StatusChip("On air", .live)
                case .free: StatusChip("Not on air", .off)
                case .noInput: StatusChip("Pick its video input", .warn)
                }
                Spacer()
                Button("Remove…") { removing = c }.buttonStyle(.signalLink).font(Signal.sans(12))
            }
            FieldRow("Name") {
                CommitField(placeholder: "Camera 1", text: c.name) { v in edit(c.id) { $0.name = v; $0.tidyTyped() } }
                    .frame(width: 220)
            }
            FieldRow("Address") {
                HStack(spacing: 8) {
                    CommitField(placeholder: "192.168.1.20", text: c.host) { v in edit(c.id) { $0.host = v; $0.tidyTyped() } }
                        .frame(width: 160)
                    Text("Port").foregroundStyle(Signal.inkSubtle)
                    // Saved when typing ends, so a number on its way to the port is never taken (and reset) early.
                    CommitField(placeholder: "\(Camera.defaultPort)", text: "\(c.port)") { v in
                        let p = Int(v.trimmingCharacters(in: .whitespaces)) ?? 0
                        edit(c.id) { $0.port = (1...65535).contains(p) ? p : Camera.defaultPort }
                    }
                    .frame(width: 70)
                }
            }
            FieldRow("Login") {
                HStack(spacing: 8) {
                    Text(login ? "Saved in the Keychain" : "None yet").foregroundStyle(login ? Signal.ink : Signal.inkSubtle)
                    Button(login ? "Change…" : "Set login…") { loginFor = c }
                    if login {
                        Button("Clear") { CameraLogin.clear(c.id); loginTick += 1 }.buttonStyle(.signalLink)
                    }
                }
            }
            FieldRow("Video input") {
                Picker("", selection: Binding(get: { c.inputID ?? "" }, set: { v in edit(c.id) { $0.inputID = v.isEmpty ? nil : v } })) {
                    Text("None picked").tag("")
                    ForEach(inputChoices(c), id: \.path) { i in Text(i.name).tag(i.path) }
                }
                .labelsHidden().frame(width: 260)
                .help("The input this camera comes into the Mac on. Screens uses it to tell when the camera is on air.")
            }
            FieldRow("Put on air by") {
                Picker("", selection: Binding(get: { c.switchMacroID?.uuidString ?? "" },
                                              set: { v in edit(c.id) { $0.switchMacroID = UUID(uuidString: v) } })) {
                    Text("Its video input, on the video input layer").tag("")
                    ForEach(store.show.macros) { m in Text("The \(m.name) macro").tag(m.id.uuidString) }
                }
                .labelsHidden().frame(width: 260)
            }
            FieldRow("Picture") {
                CommitField(placeholder: c.defaultPictureStream.isEmpty ? "rtsp://address:554/live/av1" : c.defaultPictureStream,
                            text: c.pictureStream ?? "") { v in edit(c.id) { $0.pictureStream = v } }
                    .frame(width: 300)
                    .help("The camera's small picture stream, for the Cameras tab. Leave it empty for the usual one.")
            }
            FieldRow("Travel time") {
                HStack(spacing: 8) {
                    Slider(value: Binding(get: { c.travelSeconds }, set: { v in edit(c.id) { $0.travelSeconds = (v * 2).rounded() / 2 } }),
                           in: Camera.travelRange).frame(width: 160)
                    Text(String(format: "%.1f s", c.travelSeconds)).monospacedDigit().foregroundStyle(Signal.inkSubtle)
                }
                .help("How long a preset is given to get there before switching to this camera")
            }
            FieldRow("Speed") {
                HStack(spacing: 8) {
                    Slider(value: Binding(get: { c.speed }, set: { v in edit(c.id) { $0.speed = (v * 20).rounded() / 20 } }),
                           in: Camera.speedRange).frame(width: 160)
                    Text("\(Int((c.speed * 100).rounded())) %").monospacedDigit().foregroundStyle(Signal.inkSubtle)
                }
                .help("How fast the joystick and arrow keys move it")
            }
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: Signal.rMD).fill(Signal.surface))
        .overlay(RoundedRectangle(cornerRadius: Signal.rMD).stroke(state == .onAir ? Signal.program : Signal.line))
    }

    /// The inputs found now, with the camera's own kept in the list when it isn't plugged in at the moment, and
    /// without the inputs other cameras already use (each camera has its own).
    private func inputChoices(_ c: Camera) -> [(path: String, name: String)] {
        let taken = Set(store.show.cameras.filter { $0.id != c.id }.compactMap(\.inputID))
        var list = inputs.filter { !taken.contains($0.path) }
        if let own = c.inputID, !list.contains(where: { $0.path == own }) {
            list.insert((own, CameraTools.inputName(own) + " (not found now)"), at: 0)
        }
        return list
    }
}

/// A text field that saves when Return is pressed or it loses focus, so a name or address is kept as one change
/// rather than one per letter, and is tidied only once it is finished.
struct CommitField: View {
    var placeholder: String
    var text: String
    var commit: (String) -> Void
    @State private var draft = ""
    @FocusState private var focused: Bool

    var body: some View {
        TextField(placeholder, text: $draft)
            .textFieldStyle(.roundedBorder)
            .focused($focused)
            .onAppear { draft = text }
            .onChange(of: text) { _, v in if !focused { draft = v } }
            .onChange(of: focused) { _, f in if !f, draft != text { commit(draft) } }
            .onSubmit { if draft != text { commit(draft) } }
    }
}

/// Typing a camera's login. It goes straight to the Keychain and is never shown again; only "Saved" is.
struct CameraLoginSheet: View {
    var camera: Camera
    var saved: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var user = ""
    @State private var password = ""
    @State private var problem: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Login for \(camera.name)").font(Signal.heading)
            Text("The camera's own user name and password (ONVIF). Kept in this Mac's Keychain, never in the library, its backups or anything Claude can read.")
                .font(Signal.sans(12)).foregroundStyle(Signal.inkSubtle).fixedSize(horizontal: false, vertical: true)
            FieldRow("User name") { TextField("admin", text: $user).textFieldStyle(.roundedBorder) }
            FieldRow("Password") { SecureField("", text: $password).textFieldStyle(.roundedBorder) }
            if let problem {
                Text(problem).font(Signal.sans(12)).foregroundStyle(Signal.warning).fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Save") {
                    problem = CameraLogin.save(camera.id, user: user, password: password)
                    if problem == nil { saved(); dismiss() }
                }
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 420)
    }
}
