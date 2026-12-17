import Foundation

/// Claude's hands on a camera: camera_move, camera_stop, camera_focus, camera_home, camera_snapshot and camera_tracking
/// (`CameraTrackingTool`: read and stop Follow a person, never start it). They do what
/// the Edit > Cameras controls do, through `CameraMotion`. In Edit Claude moves a camera freely (someone is framing a
/// shot); in Show it asks the operator first, the live camera included (the church's decision). Stopping is always
/// allowed, and a snapshot only looks.
@MainActor
enum CameraMoveTools {
    nonisolated static let names = ["camera_move", "camera_stop", "camera_focus", "camera_home", "camera_snapshot", CameraTrackingTool.name]
    static func handles(_ name: String) -> Bool { names.contains(name) }

    /// These change nothing in the library, so they make no undo step.
    nonisolated static let changeNothingInLibrary: Set<String> = Set(names)

    nonisolated(unsafe) private static let cameraProperty: [String: Any] = ["type": "string", "description": "The camera's name (\"Camera 1\") or id, from get_cameras. May be left out when there is only one camera."]

    nonisolated(unsafe) static let definitions: [[String: Any]] = [
        ["name": "camera_move",
         "description": "Move a PTZ camera for a short time, then stop it: pan or tilt in a direction, and or zoom in or out. For framing a shot with a person watching the picture (camera_snapshot shows it). In Edit mode it moves at once; in Show mode the operator is asked first. A camera on air can be moved (the church allows it), so say when it is. Moves nothing when camera control is off or the camera isn't answering.",
         "input_schema": ["type": "object", "properties": [
            "camera": cameraProperty,
            "direction": ["type": "string", "enum": ["left", "right", "up", "down", "up_left", "up_right", "down_left", "down_right"],
                          "description": "Which way to point the camera."],
            "zoom": ["type": "string", "enum": ["in", "out"], "description": "Zoom in (closer) or out (wider)."],
            "seconds": ["type": "number", "description": "How long to move, 0.1 to 3 seconds. Default 0.5."],
            "speed": ["type": "number", "description": "0.05 (slow) to 1 (fast). Default: the camera's own speed."],
         ] as [String: Any], "required": [String]()] as [String: Any]],
        ["name": "camera_stop",
         "description": "Stop a camera's movement now (pan, tilt, zoom and focus), or every camera's when no camera is named; Follow a person on it stops too. Always allowed.",
         "input_schema": ["type": "object", "properties": ["camera": ["type": "string", "description": "The camera's name or id. Leave out to stop every camera."]] as [String: Any],
                          "required": [String]()] as [String: Any]],
        ["name": "camera_focus",
         "description": "A camera's focus: auto (autofocus on), manual (autofocus off, focus held where it is), once (focus on what is in the picture now, then hold it), near or far (pull focus by hand for a short time). In Show mode the operator is asked first.",
         "input_schema": ["type": "object", "properties": [
            "camera": cameraProperty,
            "mode": ["type": "string", "enum": ["auto", "manual", "once", "near", "far"]],
            "seconds": ["type": "number", "description": "For near and far: how long to pull, 0.1 to 3 seconds. Default 0.5."],
         ] as [String: Any], "required": ["mode"]] as [String: Any]],
        ["name": "camera_home",
         "description": "Send a camera to its home position. In Show mode the operator is asked first.",
         "input_schema": ["type": "object", "properties": ["camera": cameraProperty] as [String: Any], "required": [String]()] as [String: Any]],
        ["name": "camera_snapshot",
         "description": "A still picture from a camera's small picture stream, as an image, to see the shot. Looks only: moves nothing. Takes a few seconds when the picture isn't already open.",
         "input_schema": ["type": "object", "properties": [
            "camera": cameraProperty,
            "width": ["type": "integer", "description": "Picture width in pixels, 160 to 1280. Default 640."],
         ] as [String: Any], "required": [String]()] as [String: Any]],
        CameraTrackingTool.definition,
    ]

    typealias Outcome = AssistantTools.Outcome
    typealias ToolError = AssistantTools.ToolError

    static func run(_ name: String, _ input: [String: Any], confirm: (String) async -> Bool) async throws -> Outcome {
        let show = Store.shared.show
        guard show.cameraSettings.enabled else {
            throw ToolError(message: "Camera control is off. The operator turns it on in Settings, Video inputs.")
        }
        let practice = CameraPractice.isOn ? " Practice is on (Edit > Cameras), so nothing was sent to the camera: the activity log says what would have been." : ""
        if name == CameraTrackingTool.name { return try CameraTrackingTool.run(input, camera: { try camera($0) }) }
        if name == "camera_stop" {
            if let ref = input["camera"] as? String, !ref.trimmingCharacters(in: .whitespaces).isEmpty {
                let c = try camera(ref)
                CameraMotion.stop(c.id)
                return Outcome(text: "Stopped \(c.name)." + practice, summary: "Stopped \(c.name)")
            }
            // As Show's Stop all camera movement: a preset on its way and a switch waiting for it are dropped too.
            CameraCues.shared.stop(nil, source: "Claude")
            return Outcome(text: "Stopped every camera, and dropped any switch waiting for one." + practice, summary: "Stopped every camera")
        }
        let c = try camera(input["camera"] as? String)
        if name == "camera_snapshot" {
            let width = min(1280, max(160, (input["width"] as? NSNumber)?.intValue ?? 640))
            switch await CameraStill.takeJPEG(c, width: width, rightWayUp: true) {
            case .failure(let p): throw ToolError(message: p.description)
            case .success(let jpeg):
                var o = Outcome(text: "\(c.name) now\(onAir(c) ? " (on air)" : ""): a \(width) pixel wide picture.", summary: "Looked at \(c.name)")
                o.image = jpeg
                return o
            }
        }
        try connected(c)
        let what = try plan(name, input, c)
        if UIState.shared.mode == .operate {
            let live = onAir(c) ? ", which is on air," : ""
            guard await confirm("Let Claude \(what.ask) \(c.name)\(live) now?") else {
                return Outcome(text: "The operator said no. \(c.name) wasn't moved.", summary: "Didn't move \(c.name)", declined: true)
            }
            try connected(c)   // still there after the question
        }
        // A camera still fading out of the screens after a dissolve isn't moved until the fade ends.
        await CameraOnAir.untilLeft(c.id)
        await what.run()
        Live.shared.log("Claude: \(what.done) \(c.name)")
        return Outcome(text: "\(what.done.prefix(1).uppercased() + what.done.dropFirst()) \(c.name)." + (onAir(c) ? " It is on air." : "") + practice,
                       summary: "\(what.done.prefix(1).uppercased() + what.done.dropFirst()) \(c.name)")
    }

    /// What a call does: the words for the operator's question, the words once done, and the doing.
    private struct Plan {
        var ask: String
        var done: String
        var run: () async -> Void
    }

    private static func plan(_ name: String, _ input: [String: Any], _ c: Camera) throws -> Plan {
        let id = c.id
        let seconds = min(3, max(0.1, (input["seconds"] as? NSNumber)?.doubleValue ?? 0.5))
        let secs = String(format: "%g", (seconds * 10).rounded() / 10)
        switch name {
        case "camera_move":
            let dir = (input["direction"] as? String)?.lowercased()
            let zoomWord = (input["zoom"] as? String)?.lowercased()
            guard dir != nil || zoomWord != nil else { throw ToolError(message: "Give a direction, a zoom (in or out), or both.") }
            let d: (pan: Double, tilt: Double)
            switch dir {
            case nil: d = (0, 0)
            case "left": d = (-1, 0)
            case "right": d = (1, 0)
            case "up": d = (0, 1)
            case "down": d = (0, -1)
            case "up_left": d = (-1, 1)
            case "up_right": d = (1, 1)
            case "down_left": d = (-1, -1)
            case "down_right": d = (1, -1)
            default: throw ToolError(message: "direction is left, right, up, down, up_left, up_right, down_left or down_right.")
            }
            let z: Double
            switch zoomWord {
            case nil: z = 0
            case "in": z = 1
            case "out": z = -1
            default: throw ToolError(message: "zoom is in or out.")
            }
            let speed = (input["speed"] as? NSNumber).map { min(Camera.speedRange.upperBound, max(Camera.speedRange.lowerBound, $0.doubleValue)) }
            var words: [String] = []
            if let dir { words.append(dir.replacingOccurrences(of: "_", with: " and ")) }
            if let zoomWord { words.append("zoom \(zoomWord)") }
            let how = words.joined(separator: ", ")
            return Plan(ask: "move (\(how), \(secs) s)", done: "moved (\(how), \(secs) s)") {
                if d != (0, 0) { CameraMotion.drive(id, pan: d.pan, tilt: d.tilt, speed: speed) }
                if z != 0 { CameraMotion.zoom(id, z, speed: speed) }
                try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
                CameraMotion.letGo(id)
            }
        case "camera_focus":
            switch (input["mode"] as? String)?.lowercased() {
            case "auto": return Plan(ask: "turn on autofocus on", done: "turned on autofocus on") { CameraMotion.autoFocus(id, true) }
            case "manual": return Plan(ask: "turn off autofocus on", done: "turned off autofocus on") { CameraMotion.autoFocus(id, false) }
            case "once": return Plan(ask: "focus", done: "focused") { CameraMotion.focusOnce(id) }
            case let m? where m == "near" || m == "far":
                return Plan(ask: "pull focus \(m) (\(secs) s) on", done: "pulled focus \(m) (\(secs) s) on") {
                    CameraMotion.focus(id, m == "near" ? -0.5 : 0.5)
                    try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
                    CameraMotion.focus(id, 0)
                }
            default: throw ToolError(message: "mode is auto, manual, once, near or far.")
            }
        case "camera_home":
            return Plan(ask: "send home", done: "sent home") { CameraMotion.home(id) }
        default:
            throw ToolError(message: "Unknown tool \(name).")
        }
    }

    /// The camera named, or the only one when none is named.
    static func camera(_ ref: String?) throws -> Camera {
        let show = Store.shared.show
        let r = ref?.trimmingCharacters(in: .whitespaces) ?? ""
        if r.isEmpty {
            if show.cameras.count == 1 { return show.cameras[0] }
            throw ToolError(message: show.cameras.isEmpty ? "There are no cameras. The operator adds them in Edit, Cameras."
                            : "Which camera? " + show.cameras.map(\.name).joined(separator: ", ") + ".")
        }
        guard let c = show.camera(named: r) else {
            throw ToolError(message: "No camera called \(r). The cameras are: " + (show.cameras.isEmpty ? "none" : show.cameras.map(\.name).joined(separator: ", ")) + ".")
        }
        return c
    }

    /// Refuses a camera that can't be moved now, saying why.
    private static func connected(_ c: Camera) throws {
        guard c.hasAddress else { throw ToolError(message: "\(c.name) has no address yet. The operator types it in Edit, Cameras.") }
        let s = CameraLinks.shared.status[c.id]
        guard CameraLinks.shared.link(for: c.id) != nil, s?.online == true else {
            throw ToolError(message: "\(c.name) isn't answering" + (s?.problem.map { ": \(CameraWords.plain($0))" } ?? "") + ". Nothing was sent to it.")
        }
    }

    private static func onAir(_ c: Camera) -> Bool { CameraOnAir.state(c) == .onAir }
}
