import Foundation

/// camera_preset: a camera's presets for Claude and any MCP client, through the same `CameraPresetActions` as the
/// Cameras tab. Recalling moves the camera, so in Show it asks the operator first; saving over and deleting change
/// the camera's own slot (shared with the joystick, and not undone by Undo), so they always ask.
@MainActor
enum CameraPresetTools {
    nonisolated static let names = ["camera_preset"]
    static func handles(_ name: String) -> Bool { names.contains(name) }

    nonisolated static let actions = ["list", "recall", "save", "save_over", "rename", "set_travel", "delete"]

    nonisolated(unsafe) static let definitions: [[String: Any]] = [
        ["name": "camera_preset",
         "description": "A PTZ camera's presets. They are the camera's own numbered slots (0 to 127), the same ones the joystick uses: preset 2 here is joystick button 2, so the dialpad's 0 to 9 are the main positions. Screens keeps a name, a picture taken when it was saved, and a travel time (how long a recall is given before switching to the camera; the camera's own time unless set) for each. Every preset is kept for every service. Actions: list (the camera's presets: slot, name, whether the camera has it, travel time; also in get_cameras); recall (move the camera to it; it moves even when the camera is on air, and in Show the operator is asked first); save (where the camera points now, into a free slot: slot, or the first free of 0 to 9, then the next free; a slot the camera already has is refused, use save_over; the camera's list is read back to check it was kept, and a picture is taken); save_over (where it points now, over a preset it has: the operator is asked first, because the old position is lost and the joystick button goes to the new one); rename (Screens' name only; the camera keeps its number); set_travel (travel_seconds 0 to 10, or null for the camera's own time); delete (from the camera and Screens: the operator is asked first). Undo puts back Screens' names, pictures and travel times, not what the camera keeps. Name a preset by its number or its name.",
         "input_schema": ["type": "object", "properties": [
            "action": ["type": "string", "enum": actions],
            "camera": ["type": "string", "description": "The camera's name or id (get_cameras)."],
            "preset": ["type": "string", "description": "The preset, by number (\"2\") or name (\"Piano\"). For save: the slot to save into (left out: the first free of 0 to 9, then the next free)."],
            "name": ["type": "string", "description": "save, save_over: a name for it (optional). rename: the new name (empty clears it)."],
            "travel_seconds": ["type": ["number", "null"], "description": "set_travel: seconds, 0 to 10; null: the camera's own time. save: optional, the same."],
         ], "required": ["action", "camera"]]],
    ]

    static func run(_ name: String, _ input: [String: Any], confirm: (String) async -> Bool) async throws -> AssistantTools.Outcome {
        let actions = CameraPresetActions.shared
        let show = Store.shared.show
        let action = (input["action"] as? String ?? "").trimmingCharacters(in: .whitespaces).lowercased()
        guard Self.actions.contains(action) else {
            throw AssistantTools.ToolError(message: "action is one of: \(Self.actions.joined(separator: ", ")).")
        }
        guard show.cameraSettings.enabled else {
            throw AssistantTools.ToolError(message: "Camera control is off. The operator turns it on in Settings, Video inputs.")
        }
        let ref = (input["camera"] as? String ?? "").trimmingCharacters(in: .whitespaces)
        guard let cam = show.camera(named: ref) else {
            let known = show.cameras.map(\.name)
            throw AssistantTools.ToolError(message: "No camera called \(ref.isEmpty ? "that" : ref). Cameras: \(known.isEmpty ? "none" : known.joined(separator: ", ")).")
        }
        let onCamera = actions.onCamera(cam.id)

        if action == "list" {
            return .init(text: ObjectTools.text(["camera": cam.name, "presets": report(cam)]))
        }

        let presetRef: String? = {
            if let n = input["preset"] as? Int { return String(n) }
            if let d = input["preset"] as? Double, d == d.rounded() { return String(Int(d)) }
            let s = (input["preset"] as? String)?.trimmingCharacters(in: .whitespaces)
            return s?.isEmpty == false ? s : nil
        }()

        func slot() throws -> PresetSlot {
            guard let r = presetRef else { throw AssistantTools.ToolError(message: "Say which preset, by number or name.") }
            guard let s = show.cameraPresetSlot(cam.id, r, onCamera: onCamera) else {
                throw AssistantTools.ToolError(message: "\(cam.name) has no preset \(r). Its presets: \(listWords(cam)).")
            }
            return s
        }
        func outcome(_ r: CameraPresetActions.Outcome, summary: String) throws -> AssistantTools.Outcome {
            switch r {
            case .success(let t): return .init(text: ObjectTools.text(["done": t, "presets": report(cam)]), summary: summary)
            case .failure(let p): throw AssistantTools.ToolError(message: p.description)
            }
        }
        func label(_ s: PresetSlot) -> String { CameraPresetActions.label(actions.rows(cam.id).first { $0.slot == s }, s) }
        func travel() throws -> Double?? {
            guard input.keys.contains("travel_seconds") else { return .none }
            if input["travel_seconds"] is NSNull { return .some(nil) }
            guard let t = (input["travel_seconds"] as? NSNumber)?.doubleValue, t.isFinite, Camera.travelRange.contains(t) else {
                throw AssistantTools.ToolError(message: "travel_seconds is a number of seconds from 0 to 10, or null for the camera's own time.")
            }
            return .some(t)
        }

        switch action {
        case "recall":
            let s = try slot()
            if UIState.shared.showMode {
                let onAir = CameraOnAir.state(cam) == .onAir ? " It is on air now, so the move will show." : ""
                guard await confirm("Let Claude move \(cam.name) to \(label(s))?\(onAir)") else {
                    return .init(text: "The operator said no. \(cam.name) wasn't moved.", summary: "\(cam.name) not moved")
                }
            }
            // A camera still fading out of the screens after a dissolve isn't moved until the fade ends.
            await CameraOnAir.untilLeft(cam.id)
            return try outcome(await actions.recall(cam.id, slot: s), summary: "\(cam.name) to \(label(s))")

        case "save":
            let t = try travel()
            let s: PresetSlot
            if let r = presetRef {
                guard let n = CameraPresetSlots.parse(r) else {
                    throw AssistantTools.ToolError(message: "For save, preset is the slot number to save into, 0 to \(ONVIFLink.maxSlot).")
                }
                s = n
            } else {
                guard onCamera != nil else { throw AssistantTools.ToolError(message: "\(cam.name)'s presets haven't been read yet (is it answering?). Try again in a moment.") }
                guard let free = actions.suggestedSlot(cam.id) else { throw AssistantTools.ToolError(message: "Every preset slot on \(cam.name) is in use.") }
                s = free
            }
            if onCamera?[s] != nil {
                throw AssistantTools.ToolError(message: "\(cam.name) already has preset \(s) (\(label(s))). Use save_over to replace it (the operator is asked), or save into a free slot: \(actions.suggestedSlot(cam.id).map(String.init) ?? "none free").")
            }
            let r = await actions.save(cam.id, slot: s, name: input["name"] as? String ?? "", replacing: false)
            if case .success = r, let t { actions.setTravel(cam.id, slot: s, seconds: t) }
            return try outcome(r, summary: "Saved \(cam.name) preset \(s)")

        case "save_over":
            let s = try slot()
            guard onCamera?[s] != nil else {
                throw AssistantTools.ToolError(message: "\(cam.name) doesn't have preset \(s) now, so there is nothing to save over. Use save.")
            }
            let t = try travel()
            guard await confirm("Let Claude save where \(cam.name) points now over \(label(s))? The old position can't be brought back, and joystick button \(s) will go to the new one.") else {
                return .init(text: "The operator said no. \(label(s)) on \(cam.name) is as it was.", summary: "Preset not saved over")
            }
            let r = await actions.save(cam.id, slot: s, name: input["name"] as? String ?? "", replacing: true)
            if case .success = r, let t { actions.setTravel(cam.id, slot: s, seconds: t) }
            return try outcome(r, summary: "Saved over \(cam.name) preset \(s)")

        case "rename":
            let s = try slot()
            guard let n = input["name"] as? String else { throw AssistantTools.ToolError(message: "Give the new name in name (empty clears it).") }
            return try outcome(actions.rename(cam.id, slot: s, to: n), summary: "Renamed \(cam.name) preset \(s)")

        case "set_travel":
            let s = try slot()
            guard let t = try travel() else { throw AssistantTools.ToolError(message: "Give travel_seconds (0 to 10), or null for the camera's own time.") }
            return try outcome(actions.setTravel(cam.id, slot: s, seconds: t), summary: "Travel time for \(cam.name) preset \(s)")

        default: // delete
            let s = try slot()
            let joystick = onCamera?[s] != nil ? " Joystick button \(s) will do nothing until something is saved there again." : ""
            guard await confirm("Let Claude delete \(label(s)) from \(cam.name)?\(joystick)") else {
                return .init(text: "The operator said no. \(label(s)) on \(cam.name) is kept.", summary: "Preset not deleted")
            }
            return try outcome(await actions.delete(cam.id, slot: s), summary: "Deleted \(cam.name) preset \(s)")
        }
    }

    /// A camera's presets for Claude: each slot with its name, whether the camera has it (null while its list isn't
    /// known), its travel time and whether Screens has a picture of it.
    static func report(_ c: Camera) -> [[String: Any]] {
        CameraPresetActions.shared.rows(c.id).map { r in
            var o: [String: Any] = ["preset": r.slot, "name": r.name, "on_camera": r.onCamera.map { $0 as Any } ?? NSNull(),
                                    "travel_seconds": r.preset?.travelSeconds ?? c.travelSeconds,
                                    "travel_is_cameras": r.preset?.travelSeconds == nil]
            if r.preset?.picture != nil { o["picture"] = true }
            if let d = r.preset?.savedAt { o["saved_by_screens"] = ISO8601DateFormatter().string(from: d) }
            if r.slot <= 9 { o["joystick_button"] = r.slot }
            return o
        }
    }

    /// For get_cameras: the camera's presets, whether its list has been read, and the slot a new preset would take.
    static func add(to o: inout [String: Any], _ c: Camera) {
        let actions = CameraPresetActions.shared
        o["presets"] = report(c)
        o["presets_read"] = actions.onCamera(c.id) != nil
        if let s = actions.suggestedSlot(c.id) { o["next_free_preset"] = s }
    }

    private static func listWords(_ c: Camera) -> String {
        let rows = CameraPresetActions.shared.rows(c.id)
        if rows.isEmpty { return CameraPresetActions.shared.onCamera(c.id) == nil ? "not read yet (is it answering?)" : "none" }
        return rows.map { $0.hasOwnName ? "\($0.slot) \($0.name)" : "\($0.slot)" }.joined(separator: ", ")
    }
}
