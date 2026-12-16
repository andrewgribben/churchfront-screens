import SwiftUI

/// Settings, Video inputs, Camera control: the one switch that turns camera control on. Each camera is added and set
/// up in Edit > Cameras (its address, login, video input, switch macro and picture), beside its picture. Only a person
/// turns this on; the connector never can.
struct CameraControlSection: View {
    var store = Store.shared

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
                         ? "On: Edit has a Cameras tab, where each camera is added, set up and moved. Screens only talks to the addresses typed there."
                         : "Off: Screens sends nothing to any camera, and Edit has no Cameras tab.")
                        .font(Signal.sans(11)).foregroundStyle(Signal.inkSubtle).fixedSize(horizontal: false, vertical: true)
                }
                Spacer()
                if store.show.cameraSettings.enabled {
                    Button(store.show.cameras.isEmpty ? "Add cameras in Edit…" : "Set up in Edit, Cameras…") { CamerasTabState.open(nil) }
                }
            }
            .padding(14)
            .background(RoundedRectangle(cornerRadius: Signal.rMD).fill(Signal.surface))
            .overlay(RoundedRectangle(cornerRadius: Signal.rMD).stroke(Signal.line))
        }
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
