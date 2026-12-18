import SwiftUI
import AVFoundation

/// Edit > Cameras' right column: the picked preset (from the presets piece), or else the picked camera's settings.
struct CamerasInspector: View {
    var store = Store.shared
    @Bindable var tab = CamerasTabState.shared

    var body: some View {
        if let cam = tab.camera {
            if tab.presetSlot != nil {
                CameraPresetInspector(cameraID: cam.id, slot: $tab.presetSlot)
                    .id("\(cam.id)-preset")
            } else {
                CameraSetupInspector(camera: cam).id(cam.id)
            }
        } else {
            EmptyNote(text: store.show.cameraSettings.enabled
                      ? "No cameras yet. New camera adds one."
                      : "Camera control is off. Turn it on in Settings, Video inputs.").padding(-14)
        }
    }
}

/// A camera's settings: name, whether it answers (Check camera), address and port, login, the video input that shows
/// it, the macro that puts it on air, its picture stream and whether it hangs upside down, travel time, and Remove.
/// Each field is a short label over its control; what a field is for is in its tooltip, not in a caption under it.
/// Only a person sets the address, input, macro and login here; the connector can rename a camera and change its
/// travel time, speed and Upside down.
struct CameraSetupInspector: View {
    var camera: Camera
    var store = Store.shared
    var links = CameraLinks.shared
    @State private var loginFor: Camera?
    @State private var removing = false
    /// Bumped when a login is saved or cleared, so the field reads the Keychain again.
    @State private var loginTick = 0
    @State private var inputs: [(path: String, name: String)] = []

    var body: some View {
        let _ = loginTick
        let c = camera
        let login = CameraLogin.isSaved(c.id)
        let onAir = CameraOnAir.state(c)
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .top) {
                InspectorTitle(eyebrow: "Camera", title: c.name)
                Spacer()
                if onAir == .onAir { OnAirTag().padding(.top, 2) }
            }
            check(c)
            Hairline()
            field("Name") {
                CommitField(placeholder: "Camera 1", text: c.name) { v in edit { $0.name = v; $0.tidyTyped() } }
            }
            field("Address", help: "Screens only talks to the address typed here. It never searches the network.") {
                HStack(spacing: 8) {
                    CommitField(placeholder: "192.168.1.20", text: c.host) { v in edit { $0.host = v; $0.tidyTyped() } }
                    Text("Port").font(Signal.sans(12)).foregroundStyle(Signal.inkSubtle)
                    // Saved when typing ends. Anything that isn't a port number keeps the port it had.
                    CommitField(placeholder: "\(Camera.defaultPort)", text: "\(c.port)") { v in
                        guard let p = Self.port(v) else { return }
                        edit { $0.port = p }
                    }
                    .frame(width: 64)
                }
            }
            field("Login") {
                HStack(spacing: 8) {
                    Text(login ? "Saved" : "None").font(Signal.sans(12.5))
                        .foregroundStyle(login ? Signal.ink : Signal.inkSubtle)
                    Spacer(minLength: 0)
                    Button(login ? "Change…" : "Set login…") { loginFor = c }.buttonStyle(.signalSecondary)
                        .help("The camera's ONVIF user name and password, kept in this Mac's Keychain")
                    if login {
                        Button("Clear") { CameraLogin.clear(c.id); loginTick += 1 }.buttonStyle(.signalLink)
                    }
                }
            }
            field("Video input", help: "The input this camera comes into the Mac on. With no switch macro, it tells Screens when the camera is on air.",
                  warning: Self.inputWarning(c, in: store.show)) {
                Picker("", selection: Binding(get: { c.inputID ?? "" }, set: { v in edit { $0.inputID = v.isEmpty ? nil : v } })) {
                    Text("None picked").tag("")
                    ForEach(inputChoices(c), id: \.path) { i in Text(i.name).tag(i.path) }
                }
                .labelsHidden()
            }
            field("Put on air by", help: "What a slide or macro runs to put this camera on air: a macro, or else just its video input on the video input layer.") {
                Picker("", selection: Binding(get: { c.switchMacroID?.uuidString ?? "" },
                                              set: { v in edit { $0.switchMacroID = UUID(uuidString: v) } })) {
                    Text(Self.inputOnly).tag("")
                    Divider()
                    ForEach(store.show.macros) { m in Text(m.name).tag(m.id.uuidString) }
                }
                .labelsHidden()
            }
            field("Picture", help: "The camera's small picture stream, for the Cameras tabs. Leave it empty for the usual one.") {
                VStack(alignment: .leading, spacing: 8) {
                    CommitField(placeholder: c.defaultPictureStream.isEmpty ? "rtsp://address:554/live/av1" : c.defaultPictureStream,
                                text: c.pictureStream ?? "") { v in edit { $0.pictureStream = v } }
                    Toggle("Upside down", isOn: Binding(get: { c.upsideDown }, set: { v in edit { $0.upsideDown = v } }))
                        .toggleStyle(.checkbox).font(Signal.sans(12.5))
                        .help("The camera hangs upside down: Screens shows its picture stream (the Cameras tabs, presets, stills) the right way up. Its video input and the screens are never turned, so flip the camera's own HDMI picture in the camera. Nothing on the camera changes.")
                }
            }
            field("Travel time", help: "How long a preset is given to get there before switching to this camera.") {
                HStack(spacing: 8) {
                    Slider(value: Binding(get: { c.travelSeconds }, set: { v in edit { $0.travelSeconds = (v * 2).rounded() / 2 } }),
                           in: Camera.travelRange)
                        .accessibilityLabel("Travel time")
                    Text(String(format: "%.1f s", c.travelSeconds)).font(Signal.sans(12)).monospacedDigit()
                        .foregroundStyle(Signal.inkSubtle).frame(width: 44, alignment: .trailing)
                }
            }
            Hairline()
            Button("Remove camera…") { removing = true }.buttonStyle(.signalLink)
        }
        .onAppear { inputs = CameraInputs.found() }
        .sheet(item: $loginFor) { c in
            CameraLoginSheet(camera: c) { loginTick += 1 }
        }
        .alert("Remove \(c.name)?", isPresented: $removing) {
            Button("Remove", role: .destructive) {
                store.editShow { $0.cameras.removeAll { $0.id == c.id } }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Screens stops controlling it. Nothing on the camera changes. Edit, Undo puts it back.")
        }
    }

    /// Whether the camera answers, and Check camera to connect to it again now.
    private func check(_ c: Camera) -> some View {
        let state = CameraWords.connection(c, links.status[c.id])
        return VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Image(systemName: state.tone == .good ? "checkmark.circle.fill" : state.tone == .bad ? "exclamationmark.triangle.fill" : "circle.dashed")
                    .foregroundStyle(state.tone == .good ? Signal.success : state.tone == .bad ? Signal.warning : Signal.inkSubtle)
                Text(state.text).font(Signal.sans(12.5)).foregroundStyle(Signal.ink).fixedSize(horizontal: false, vertical: true)
                    .help(links.status[c.id]?.problem ?? "")
            }
            Button("Check camera") { CameraLinks.shared.restart(c.id) }
                .buttonStyle(.signalSecondary)
                .disabled(!c.hasAddress)
                .help("Connect to \(c.name) again now, with the address and login above")
        }
    }

    /// Put on air by's first choice: no macro, just the camera's video input.
    static let inputOnly = "Video input only"

    /// A label over its control, for the narrow column. What the field is for is its tooltip. A warning puts a small
    /// triangle after the label, its words in the triangle's own tooltip.
    private func field<V: View>(_ label: String, help: String? = nil, warning: String? = nil, @ViewBuilder _ content: () -> V) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 5) {
                Text(label).font(Signal.sans(12, .medium)).foregroundStyle(Signal.inkMuted)
                if let warning {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(Signal.warning)
                        .help(warning)
                        .accessibilityLabel("Warning")
                        .accessibilityValue(warning)
                }
            }
            content()
        }
        .help(help ?? "")
    }

    /// When the camera's switch macro plays another input than the one linked here: what Screens does about it. On
    /// air follows the macro's input, so nothing has to change; relinking just makes setup say the same thing.
    static func inputWarning(_ c: Camera, in show: ShowConfig) -> String? {
        guard let played = CameraOnAir.macroDisagrees(c, in: show) else { return nil }
        let macro = show.macros.first { $0.id == c.switchMacroID }.map { "The switch macro \u{201C}\($0.name)\u{201D}" } ?? "The switch macro"
        return "\(macro) plays \(CameraTools.inputName(played)), not this input. Screens uses the macro's input to tell when \(c.name) is on air."
    }

    private func edit(_ body: @escaping (inout Camera) -> Void) {
        let id = camera.id
        store.editShow { s in
            guard let i = s.cameras.firstIndex(where: { $0.id == id }) else { return }
            body(&s.cameras[i])
        }
    }

    /// A typed port, or nil when it isn't one (the port it had is kept).
    static func port(_ typed: String) -> Int? {
        guard let p = Int(typed.trimmingCharacters(in: .whitespaces)), (1...65535).contains(p) else { return nil }
        return p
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

/// The video inputs this Mac has now (cameras, capture card inputs and NDI sources), by source path and the name the
/// app shows, as Settings, Video inputs lists them.
@MainActor
enum CameraInputs {
    static func found() -> [(path: String, name: String)] {
        let devices = CameraFeed.devices()
        let names = CameraFeed.names(devices.map { ($0.uniqueID, $0.localizedName) })
        let local = devices.map { d in (CameraFeed.ref(for: d).path, names[d.uniqueID] ?? d.localizedName) }
        let ndi = NDIFeed.runtime == nil ? [] : NDIFeed.shared.sources().map { (NDIFeed.ref(for: $0).path, "\(NDIFeed.shortName($0)) (NDI)") }
        return local + ndi
    }
}
