import SwiftUI

/// The Cameras group of the slide editor's and macro editor's "Add action" menu: each camera, then each of its
/// presets, to go to and switch to, or only to move. Shown while camera control is on and there are cameras.
struct CameraStepMenu: View {
    var add: (Action) -> Void
    var store = Store.shared

    var body: some View {
        let show = store.show
        if show.cameraSettings.enabled, !show.cameras.isEmpty {
            Menu("Cameras") {
                ForEach(show.cameras) { c in
                    let rows = CameraPresetActions.shared.rows(c.id)
                    Menu(c.name) {
                        if rows.isEmpty {
                            Text(CameraPresetActions.shared.onCamera(c.id) == nil ? "Presets not read yet" : "No presets yet")
                        }
                        Section("Go to it, then switch") {
                            ForEach(rows) { r in
                                Button("\(r.name)") { add(.cameraPreset(camera: c.id, preset: r.slot, thenSwitch: true, after: nil)) }
                            }
                        }
                        Section("Only move it") {
                            ForEach(rows) { r in
                                Button("\(r.name), only move") { add(.cameraPreset(camera: c.id, preset: r.slot, thenSwitch: false, after: nil)) }
                            }
                        }
                        Divider()
                        Button("Stop \(c.name)") { add(.cameraStop(c.id)) }
                    }
                }
                Button("Stop every camera") { add(.cameraStop(nil)) }
            }
        }
    }

    /// The preset a new action starts on: the camera's first known preset, else 1 (the joystick's first button).
    @MainActor static func firstPreset(_ c: Camera) -> PresetSlot {
        CameraPresetActions.shared.rows(c.id).first?.slot ?? 1
    }
}

/// A camera action's fields (mockup 03): the camera, the preset to go to (with its picture), then switch to it or
/// only move it, and how long to wait before switching. An action that would do nothing now says why, in amber.
struct CameraActionFields: View {
    var camera: UUID
    var preset: PresetSlot
    var thenSwitch: Bool
    var after: Double?
    var set: (Action) -> Void
    var store = Store.shared

    var body: some View {
        let show = store.show
        let cam = show.camera(camera)
        let rows = CameraPresetActions.shared.rows(camera)
        VStack(alignment: .leading, spacing: 8) {
            row("Camera") {
                Picker("", selection: Binding(get: { camera }, set: { c in
                    let keep = show.camera(c).map { CameraPresetActions.shared.rows($0.id).contains { $0.slot == preset } } ?? false
                    set(.cameraPreset(camera: c, preset: keep ? preset : show.camera(c).map(CameraStepMenu.firstPreset) ?? preset, thenSwitch: thenSwitch, after: after))
                })) {
                    ForEach(show.cameras) { Text($0.name).tag($0.id) }
                    if cam == nil { Text("Removed camera").tag(camera) }
                }.labelsHidden()
            }
            row("Go to") {
                HStack(spacing: 8) {
                    CameraPresetPicture(path: show.cameraPreset(camera, slot: preset)?.picture, slot: preset, upsideDown: cam?.upsideDown == true).frame(width: 48, height: 27)
                    Picker("", selection: Binding(get: { preset }, set: { set(.cameraPreset(camera: camera, preset: $0, thenSwitch: thenSwitch, after: after)) })) {
                        ForEach(rows) { Text($0.slot <= 9 ? "\($0.name) (button \($0.slot))" : $0.name).tag($0.slot) }
                        if !rows.contains(where: { $0.slot == preset }) { Text("Preset \(preset)").tag(preset) }
                    }.labelsHidden()
                }
            }
            row("Then") {
                Picker("", selection: Binding(get: { thenSwitch }, set: { set(.cameraPreset(camera: camera, preset: preset, thenSwitch: $0, after: after)) })) {
                    Text("Switch to it").tag(true)
                    Text("Only move it").tag(false)
                }.labelsHidden().pickerStyle(.segmented).fixedSize()
            }
            if thenSwitch, let cam {
                let travel = show.cameraPreset(camera, slot: preset)?.travelSeconds ?? cam.travelSeconds
                let value = after ?? travel
                row("Switch after") {
                    HStack(spacing: 8) {
                        Stepper(value: Binding(get: { value }, set: { set(.cameraPreset(camera: camera, preset: preset, thenSwitch: true, after: ($0 * 2).rounded() / 2)) }),
                                in: CameraCues.afterRange, step: 0.5) {
                            Text(CameraPresetActions.seconds(value)).font(Signal.sans(12).monospacedDigit()).frame(width: 44, alignment: .leading)
                        }
                        .accessibilityLabel("Switch after \(CameraPresetActions.seconds(value))")
                        if after == nil {
                            Text("its travel time").foregroundStyle(Signal.inkSubtle)
                        } else {
                            Button("Use its travel time (\(CameraPresetActions.seconds(travel)))") {
                                set(.cameraPreset(camera: camera, preset: preset, thenSwitch: true, after: nil))
                            }.buttonStyle(.signalLink)
                        }
                    }
                }
            }
            if let problem = CameraCues.problem(camera: camera, preset: preset) {
                Label(problem, systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(Signal.warning).fixedSize(horizontal: false, vertical: true)
            } else if let cam {
                Text(thenSwitch
                     ? "Moves \(cam.name) even when it is on air, then switches to it. A newer camera action or Clear all cancels a switch still waiting."
                     : "Moves \(cam.name) even when it is on air. Nothing switches.")
                    .foregroundStyle(Signal.inkSubtle).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func row<C: View>(_ label: String, @ViewBuilder _ content: () -> C) -> some View {
        HStack(spacing: 8) {
            Text(label).foregroundStyle(Signal.inkMuted).frame(width: 78, alignment: .leading)
            content()
        }
    }
}
