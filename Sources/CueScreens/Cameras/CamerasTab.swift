import SwiftUI
import AppKit

// Edit > Cameras: the PTZ cameras Screens controls. On the left the cameras, each with its small picture and whether
// it answers and is on air; in the middle the picked camera's live picture, large; beside it the controls (move, zoom,
// focus, speed, home, stop) and the button that saves a preset; under them the camera's presets. The right column has
// the picked camera's settings, or the picked preset's. A camera that is on air is marked On air in red and can still
// be moved: the church decided a person framing a shot may move the live camera.
//
// The live picture takes the arrow keys only after it is clicked, so the keys never move a camera by surprise.

/// What the Cameras tab has picked, kept while the app runs.
@MainActor
@Observable
final class CamerasTabState {
    static let shared = CamerasTabState()
    /// The picked camera; nil or a camera that has gone means the first one.
    var cameraID: UUID?
    /// The picked preset of the picked camera: the right column shows it instead of the camera's settings.
    var presetSlot: PresetSlot?
    /// Whether each camera is on autofocus, as last read or set; nil while not known.
    var autoFocus: [UUID: Bool] = [:]
    /// Set to give the live picture the keyboard, as clicking it does (the screenshots use it).
    var focusPicture = false

    /// The camera the tab shows: the picked one, else the first.
    var camera: Camera? {
        let show = Store.shared.show
        return show.camera(cameraID) ?? show.cameras.first
    }

    func pick(_ id: UUID) {
        guard id != cameraID else { return }
        cameraID = id
        presetSlot = nil
    }

    /// Opens Edit > Cameras, on a camera when one is given. Does nothing while camera control is off.
    static func open(_ camera: UUID?) {
        guard Store.shared.show.cameraSettings.enabled else { return }
        let ui = UIState.shared
        ui.mode = .program
        ui.editTab = .cameras
        if let camera { shared.pick(camera) }
    }
}

/// A camera's state in words, for its card, its settings and Claude.
@MainActor
enum CameraWords {
    enum Tone { case good, waiting, bad, none }

    static func connection(_ c: Camera, _ s: CameraLinks.Status?) -> (text: String, tone: Tone) {
        if !c.hasAddress { return ("No address yet", .none) }
        guard let s else { return ("Not connected", .none) }
        if s.online { return ("Connected" + (s.model.map { " · \($0)" } ?? ""), .good) }
        if let p = s.problem { return ("Not answering: \(plain(p))", .bad) }
        return ("Connecting…", .waiting)
    }

    /// A camera problem in the operator's words. The network's own error text ("NSURLErrorDomain error -1001")
    /// becomes what to check; the engine's own sentences are already plain and are kept.
    static func plain(_ problem: String) -> String {
        let p = problem.lowercased()
        if p.contains("nsurlerrordomain") || p.contains("couldn’t be completed") || p.contains("couldn't be completed")
            || p.contains("timed out") || p.contains("could not connect") || p.contains("offline") {
            return "check its address, that it is switched on, and the network cable."
        }
        if p.contains("not authorized") || p.contains("401") { return "the login was turned down. Check the user name and password." }
        return problem
    }

    /// The camera's picture: its address, and the login to send for it.
    static func picture(_ c: Camera) -> (url: String, login: () -> RTSPLogin?)? {
        guard let url = CameraPictureAddress.url(host: c.host, typed: c.pictureStream) else { return nil }
        let id = c.id
        return (url, { CameraLogin.load(id).map { RTSPLogin(user: $0.user, password: $0.password) } })
    }
}

// MARK: - The middle

/// Edit > Cameras' middle: the cameras, the picked one's picture and controls, and its presets.
struct CamerasPage: View {
    var store = Store.shared
    @Bindable var tab = CamerasTabState.shared

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 14) {
                Text("Cameras").font(Signal.sans(24, .semibold)).fixedSize()
                Spacer(minLength: 12)
                CameraPracticeSwitch()
                Button { newCamera() } label: { Label("New camera", systemImage: "plus") }
                    .buttonStyle(.signalQuiet).font(Signal.sans(13, .semibold))
                    .help("Add a PTZ camera, then type its address and login on the right")
            }
            .padding(.horizontal, 24).padding(.top, 18).padding(.bottom, 12)
            CameraPracticePanel().padding(.horizontal, 24).padding(.bottom, 12)
            if let cam = tab.camera {
                ScrollView {
                    VStack(alignment: .leading, spacing: 22) {
                        HStack(alignment: .top, spacing: 16) {
                            CameraList(picked: cam.id)
                                .frame(width: 236)
                            CameraLivePicture(camera: cam)
                                .frame(minWidth: 320, maxWidth: .infinity)
                            CameraControlsBox(camera: cam)
                                .frame(width: 330)
                        }
                        // The row is as tall as its tallest block, so the controls box can stretch to the picture's bottom edge.
                        .fixedSize(horizontal: false, vertical: true)
                        CameraPresetsList(cameraID: cam.id, selection: $tab.presetSlot)
                    }
                    .padding(.horizontal, 24).padding(.bottom, 24)
                }
                .id(cam.id)
            } else {
                VStack(alignment: .leading, spacing: 8) {
                    Text("No cameras yet").font(Signal.sans(15, .semibold))
                    Text("New camera adds one. Then type its address and login on the right, and pick the video input it comes into this Mac on.")
                        .font(Signal.sans(13)).foregroundStyle(Signal.inkMuted).fixedSize(horizontal: false, vertical: true)
                    Button { newCamera() } label: { Label("New camera", systemImage: "plus") }
                        .buttonStyle(.signalSecondary).padding(.top, 8)
                }
                .padding(.horizontal, 24).padding(.vertical, 12).frame(maxWidth: 520, alignment: .leading)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
        }
    }

    private func newCamera() {
        var made: Camera?
        store.editShow { made = $0.addCamera() }
        if let made { tab.pick(made.id) }
    }
}

/// The cameras, as cards: picture, name, On air, and whether it answers. Click to pick.
private struct CameraList: View {
    var picked: UUID
    var store = Store.shared
    var links = CameraLinks.shared
    var tab = CamerasTabState.shared
    @State private var hovered: UUID?

    var body: some View {
        let showing = CameraOnAir.showingPaths()
        VStack(spacing: 10) {
            ForEach(store.show.cameras) { c in
                card(c, onAir: CameraOnAir.state(c, showing: showing) == .onAir)
            }
        }
    }

    private func card(_ c: Camera, onAir: Bool) -> some View {
        let on = c.id == picked
        let state = CameraWords.connection(c, links.status[c.id])
        return Button { tab.pick(c.id) } label: {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 10) {
                    Group {
                        if let p = CameraWords.picture(c) {
                            CameraPictureView(url: p.url, name: c.name, compact: true, showsLiveSize: false, upsideDown: c.upsideDown, login: p.login)
                        } else {
                            Signal.surfaceSunken.overlay(Image(systemName: "video.slash").foregroundStyle(Signal.inkSubtle))
                        }
                    }
                    .frame(width: 88, height: 50)
                    .clipShape(RoundedRectangle(cornerRadius: Signal.rSM))
                    .allowsHitTesting(false)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(c.name).font(Signal.sans(14, .semibold)).foregroundStyle(Signal.ink).lineLimit(1)
                        if onAir { OnAirTag() }
                    }
                    Spacer(minLength: 0)
                }
                HStack(spacing: 6) {
                    Circle().fill(dot(state.tone)).frame(width: 6, height: 6)
                    Text(state.text).font(Signal.sans(11.5)).foregroundStyle(Signal.inkMuted).lineLimit(2)
                }
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: Signal.rMD).fill(on ? Signal.accentSoft : (hovered == c.id ? Signal.surfaceRaised : Signal.surface)))
            .overlay(RoundedRectangle(cornerRadius: Signal.rMD).stroke(on ? Signal.accent : Signal.line, lineWidth: on ? 1.5 : 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { inside in hovered = inside ? c.id : (hovered == c.id ? nil : hovered) }
        .accessibilityLabel("\(c.name), \(onAir ? "on air, " : "")\(state.text)")
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    private func dot(_ t: CameraWords.Tone) -> Color {
        switch t {
        case .good: Signal.success
        case .waiting: Signal.inkSubtle
        case .bad: Signal.warning
        case .none: Signal.inkSubtle
        }
    }
}

/// The red On air tag: the only red in the tab.
struct OnAirTag: View {
    var body: some View {
        HStack(spacing: 4) {
            Circle().fill(.white).frame(width: 5, height: 5)
            Text("On air").font(Signal.sans(11, .semibold))
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 7).frame(height: 18)
        .background(Capsule().fill(Signal.program))
        .accessibilityLabel("On air")
    }
}

// MARK: - The picture

/// The picked camera's live picture. Clicked, it takes the arrow keys (move) and + and − (zoom) until Escape or a
/// click anywhere else; a key let go stops the camera. `CameraKeyHold` keeps the held keys and lets them go when
/// their key-up can't arrive.
private struct CameraLivePicture: View {
    var camera: Camera
    @FocusState private var focused: Bool
    @State private var hold: CameraKeyHold?

    var body: some View {
        let onAir = CameraOnAir.state(camera) == .onAir
        VStack(alignment: .leading, spacing: 8) {
            ZStack(alignment: .topLeading) {
                if let p = CameraWords.picture(camera) {
                    CameraPictureView(url: p.url, name: camera.name, upsideDown: camera.upsideDown, login: p.login)
                } else {
                    // No address yet: an empty frame with a faint camera, and where to type it in the tooltip.
                    Signal.surfaceSunken.aspectRatio(16 / 9, contentMode: .fit)
                        .overlay(Image(systemName: "video.slash").font(.system(size: 22)).foregroundStyle(Signal.inkSubtle.opacity(0.6)))
                        .help("Type \(camera.name)'s address on the right to see its picture")
                }
                HStack(spacing: 6) {
                    Text(camera.name).font(Signal.sans(12, .semibold)).foregroundStyle(.white)
                        .padding(.horizontal, 8).frame(height: 22)
                        .background(RoundedRectangle(cornerRadius: Signal.rSM).fill(Color.black.opacity(0.6)))
                    if onAir { OnAirTag() }
                }
                .padding(10)
            }
            .clipShape(RoundedRectangle(cornerRadius: Signal.rMD))
            .background(CameraKeyHoldAnchor(hold: hold))
            .overlay(RoundedRectangle(cornerRadius: Signal.rMD)
                .stroke(focused ? Signal.accent : (onAir ? Signal.program : Signal.line), lineWidth: focused ? 2.5 : (onAir ? 2 : 1)))
            .contentShape(Rectangle())
            .focusable(interactions: .activate)
            .focusEffectDisabled()
            .focused($focused)
            .onTapGesture { focused = true }
            .onKeyPress(keys: CameraKeyHold.characters, phases: [.down, .repeat, .up]) { press in
                hold?.press(press.key, up: press.phase == .up, modifiers: press.modifiers)
                return .handled
            }
            .onKeyPress(.escape) { focused = false; return .handled }
            .onChange(of: focused) { _, f in if !f { letGo() }; CamerasTabState.shared.focusPicture = f }
            .onChange(of: CamerasTabState.shared.focusPicture) { _, f in if f != focused { focused = f } }
            .onAppear {
                let h = CameraKeyHold(cameraID: camera.id)
                h.dropFocus = { CamerasTabState.shared.focusPicture = false }
                hold = h
            }
            .onDisappear { hold?.end(); hold = nil }
            .accessibilityLabel("\(camera.name) picture")
            .accessibilityHint("Click, then use the arrow keys to move the camera")
            .help("Click, then move \(camera.name) with the arrow keys; + and − zoom, Escape lets go")
        }
    }

    private func letGo() { hold?.letGo() }
}

// MARK: - The controls

/// Move, zoom, focus, speed, home and stop for the picked camera, and the button that saves a preset.
private struct CameraControlsBox: View {
    var camera: Camera
    var store = Store.shared
    var links = CameraLinks.shared
    var tab = CamerasTabState.shared

    var body: some View {
        let online = links.status[camera.id]?.online == true
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .top, spacing: 18) {
                VStack(alignment: .leading, spacing: 8) {
                    Caps("Move")
                    MovePad(cameraID: camera.id)
                }
                VStack(alignment: .leading, spacing: 8) {
                    Caps("Zoom")
                    HStack(spacing: 6) {
                        HoldButton(title: "Wider", help: "Hold to zoom out") { CameraMotion.zoom(camera.id, $0 ? -1 : 0) }
                        HoldButton(title: "Closer", help: "Hold to zoom in") { CameraMotion.zoom(camera.id, $0 ? 1 : 0) }
                    }
                    Caps("Focus").padding(.top, 6)
                    focusControls
                }
            }
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Caps("Speed")
                    Spacer()
                    Text("\(Int((camera.speed * 100).rounded())) %").font(Signal.sans(11)).monospacedDigit().foregroundStyle(Signal.inkSubtle)
                }
                HStack(spacing: 8) {
                    Text("Slow").font(Signal.sans(11)).foregroundStyle(Signal.inkSubtle)
                    Slider(value: Binding(get: { camera.speed }, set: { v in setSpeed(v) }), in: Camera.speedRange)
                        .accessibilityLabel("Speed")
                    Text("Fast").font(Signal.sans(11)).foregroundStyle(Signal.inkSubtle)
                }
            }
            HStack(spacing: 8) {
                Button { CameraMotion.home(camera.id) } label: { Label("Home", systemImage: "house") }
                    .buttonStyle(.signalSecondary)
                    .help("Send \(camera.name) to its home position")
                Button { CameraMotion.stop(camera.id) } label: { Label("Stop", systemImage: "stop.fill") }
                    .buttonStyle(.signalSecondary)
                    .help("Stop every movement of \(camera.name) now")
            }
            CameraPresetSaveButton(cameraID: camera.id)
            if !online {
                Label(camera.hasAddress ? "Not connected" : "No address", systemImage: "exclamationmark.triangle")
                    .font(Signal.sans(12)).foregroundStyle(Signal.inkMuted)
                    .help(camera.hasAddress ? "\(camera.name) isn't connected, so these do nothing yet" : "Type \(camera.name)'s address on the right first")
            }
        }
        .padding(16)
        .frame(maxHeight: .infinity, alignment: .top)
        .background(RoundedRectangle(cornerRadius: Signal.rMD).fill(Signal.surface))
        .overlay(RoundedRectangle(cornerRadius: Signal.rMD).stroke(Signal.line))
        .onAppear { readFocus() }
        .onChange(of: online) { _, on in if on { readFocus() } }
    }

    @ViewBuilder private var focusControls: some View {
        let auto = tab.autoFocus[camera.id]
        VStack(alignment: .leading, spacing: 6) {
            FilterPills(items: [(true, "Auto"), (false, "By hand")],
                        selection: Binding(get: { auto ?? true }, set: { on in
                            tab.autoFocus[camera.id] = on
                            CameraMotion.autoFocus(camera.id, on)
                        }))
                .fixedSize()
            if auto == false {
                HStack(spacing: 6) {
                    HoldButton(title: "Near", help: "Hold to focus nearer", repeatEvery: 1) { CameraMotion.focus(camera.id, $0 ? -0.5 : 0) }
                    HoldButton(title: "Far", help: "Hold to focus further", repeatEvery: 1) { CameraMotion.focus(camera.id, $0 ? 0.5 : 0) }
                }
            }
            Button("Focus once") { CameraMotion.focusOnce(camera.id) }
                .buttonStyle(.signalSecondary)
                .help("Focus on what is in the picture now, then hold that focus")
        }
    }

    private func readFocus() {
        let id = camera.id
        CameraLinks.shared.link(for: id)?.readAutoFocus { on in
            MainActor.assumeIsolated { if let on { CamerasTabState.shared.autoFocus[id] = on } }
        }
    }

    private func setSpeed(_ v: Double) {
        let id = camera.id
        store.editShow { s in
            guard let i = s.cameras.firstIndex(where: { $0.id == id }) else { return }
            s.cameras[i].speed = (v * 20).rounded() / 20
        }
    }
}

/// The move pad: up, down, left and right, held to move; the middle stops.
private struct MovePad: View {
    var cameraID: UUID

    var body: some View {
        ZStack {
            Circle().fill(Signal.surfaceSunken).overlay(Circle().stroke(Signal.lineStrong))
            VStack(spacing: 0) {
                arrow("chevron.up", "Up", pan: 0, tilt: 1)
                HStack(spacing: 0) {
                    arrow("chevron.left", "Left", pan: -1, tilt: 0)
                    Button { CameraMotion.stop(cameraID) } label: {
                        Circle().fill(Signal.surfaceRaised).overlay(Circle().stroke(Signal.lineStrong))
                            .overlay(Image(systemName: "stop.fill").font(.system(size: 11)).foregroundStyle(Signal.inkMuted))
                            .frame(width: 40, height: 40)
                    }
                    .buttonStyle(.plain)
                    .help("Stop")
                    .accessibilityLabel("Stop")
                    arrow("chevron.right", "Right", pan: 1, tilt: 0)
                }
                arrow("chevron.down", "Down", pan: 0, tilt: -1)
            }
        }
        .frame(width: 128, height: 128)
    }

    private func arrow(_ icon: String, _ name: String, pan: Double, tilt: Double) -> some View {
        HoldArea(help: "Hold to move \(name.lowercased())") { down in
            CameraMotion.drive(cameraID, pan: down ? pan : 0, tilt: down ? tilt : 0)
        } label: { pressed in
            Image(systemName: icon).font(.system(size: 14, weight: .semibold))
                .foregroundStyle(pressed ? Signal.accent : Signal.ink)
                .frame(width: 42, height: 42)
                .contentShape(Rectangle())
        }
        .accessibilityLabel("Move \(name.lowercased())")
    }
}

/// A button that acts while held: `change(true)` on press (again every `repeatEvery` seconds while held, for a
/// camera request that stops unless renewed), `change(false)` on release or when the pointer leaves it. Edit >
/// Cameras and the Show > Cameras cards (Wider and Closer) use it. `fill` stretches it across the room it is given;
/// switched off (`enabled` false) it is dimmed and disabled.
struct HoldButton: View {
    var title: String
    var help: String
    var repeatEvery: TimeInterval? = nil
    var fill = false
    var enabled = true
    var accessibilityName: String? = nil
    var change: (Bool) -> Void

    var body: some View {
        HoldArea(help: help, repeatEvery: repeatEvery, change: change) { pressed in
            Text(title).font(Signal.sans(12.5, .medium))
                .foregroundStyle(pressed ? Signal.onAction : Signal.ink)
                .padding(.horizontal, 12).frame(maxWidth: fill ? .infinity : nil).frame(height: 28)
                // Held, it fills like a selected toggle (the shot buttons beside it on the Show card).
                .background(RoundedRectangle(cornerRadius: Signal.rSM).fill(pressed ? Signal.accentStrong : Signal.surfaceRaised))
                .overlay(RoundedRectangle(cornerRadius: Signal.rSM).stroke(Signal.lineStrong))
        }
        .opacity(enabled ? 1 : 0.4)
        // Disabled, not just deaf to the pointer, so VoiceOver and the keyboard don't offer it either.
        .disabled(!enabled)
        .accessibilityLabel(accessibilityName ?? title)
    }
}

/// The press-and-hold behind the move pad and the hold buttons. For VoiceOver, its action is a short press.
private struct HoldArea<Label: View>: View {
    var help: String
    var repeatEvery: TimeInterval? = nil
    var change: (Bool) -> Void
    @ViewBuilder var label: (Bool) -> Label
    @State private var pressed = false
    @State private var renew: Task<Void, Never>?
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        label(pressed)
            .contentShape(Rectangle())
            .onLongPressGesture(minimumDuration: 3600, maximumDistance: 40, perform: {}, onPressingChanged: { down in
                // A disabled button takes no new press; a release always goes out.
                guard down != pressed, !down || isEnabled else { return }
                pressed = down
                change(down)
                renew?.cancel(); renew = nil
                if down, let every = repeatEvery {
                    renew = Task { @MainActor in
                        while !Task.isCancelled {
                            try? await Task.sleep(nanoseconds: UInt64(every * 1_000_000_000))
                            if Task.isCancelled || !pressed { break }
                            change(true)
                        }
                    }
                }
            })
            .onDisappear {
                renew?.cancel(); renew = nil
                if pressed { pressed = false; change(false) }
            }
            // Disabled while held (the camera stopped answering, the Show profile locked it): let go, so the camera
            // is never left moving.
            .onChange(of: isEnabled) { _, on in
                guard !on, pressed else { return }
                renew?.cancel(); renew = nil
                pressed = false; change(false)
            }
            .help(help)
            .accessibilityElement(children: .ignore)
            .accessibilityAddTraits(.isButton)
            .accessibilityAction {
                guard isEnabled else { return }
                change(true)
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { change(false) }
            }
    }
}
