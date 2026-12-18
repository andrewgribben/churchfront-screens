import Foundation

/// get_cameras: the PTZ cameras Screens can move, for Claude and any MCP client. It reads only: it moves nothing and
/// sends nothing to a camera. A camera's login is never in it (only whether one is saved).
@MainActor
enum CameraTools {
    nonisolated static let names = ["get_cameras"]
    static func handles(_ name: String) -> Bool { names.contains(name) }

    nonisolated(unsafe) static let definitions: [[String: Any]] = [
        ["name": "get_cameras",
         "description": "The PTZ cameras Screens can move (Settings, Video inputs, Camera control): whether camera control is on, whether practice is on (practice: nothing is sent to any camera, and every camera command is logged as what would have been sent instead; switching to a camera still happens; only the operator turns it on or off, in Edit > Cameras), and for each camera its name, id, address, the video input that shows it, the macro that puts it on air, its travel time and speed, upside_down (the camera hangs upside down: Screens shows its picture stream, stills and what Follow a person sees turned the right way up; its video input, the media layer, Stream and the screens are never turned; moves are sent as they are, and go the way the turned picture looks; nothing on the camera changes), whether its login is saved, its presets (the camera's own numbered slots, shared with the joystick: number, name, whether the camera has it, travel time; camera_preset changes them), whether it is following a person (camera_tracking) and whether it is on air now (its video input showing on an audience screen or the stream; during a dissolve only the incoming camera is on air; a camera with no video input picked can't be told and counts as on air). Reads only: moves nothing. Change a camera's name, travel time, speed or upsideDown with set_object kind camera. Turning camera control on, adding or removing a camera, its address, its video input, its switch macro and its login are the operator's, in Settings, Video inputs.",
         "input_schema": ["type": "object", "properties": [String: Any](), "required": [String]()]],
    ]

    static func run(_ name: String, _ input: [String: Any]) throws -> AssistantTools.Outcome {
        guard name == "get_cameras" else { throw AssistantTools.ToolError(message: "Unknown tool \(name).") }
        return .init(text: ObjectTools.text(report()))
    }

    static func report() -> [String: Any] {
        let show = Store.shared.show
        let showing = CameraOnAir.showingPaths()
        var d: [String: Any] = ["enabled": show.cameraSettings.enabled, "practice": show.cameraSettings.practice]
        if show.cameraSettings.practice {
            d["practice_note"] = "Practice is on: nothing is sent to any camera. Camera commands are logged as what would have been sent. Only the operator turns it off, in Edit > Cameras."
            let recent = CameraPractice.shared.entries.suffix(5).map(\.text)
            if !recent.isEmpty { d["practice_would_have"] = Array(recent) }
        }
        if !show.cameraSettings.enabled {
            d["note"] = "Camera control is off. The operator turns it on in Settings, Video inputs."
        }
        d["cameras"] = show.cameras.map { c -> [String: Any] in
            var o: [String: Any] = ["id": c.id.uuidString, "name": c.name, "address": c.host, "port": c.port,
                                    "travel_seconds": c.travelSeconds, "speed": c.speed, "upside_down": c.upsideDown,
                                    "login_saved": CameraLogin.isSaved(c.id),
                                    "on_air": CameraOnAir.state(c, showing: showing).rawValue]
            if let i = c.inputID { o["input"] = ["path": i, "name": inputName(i)] }
            if let m = show.macros.first(where: { $0.id == c.switchMacroID }) { o["switch_macro"] = m.name }
            // On air goes by the input the switch macro plays; say so when the linked input names another one.
            if let played = CameraOnAir.macroDisagrees(c, in: show) {
                o["switch_macro_input"] = ["path": played, "name": inputName(played)]
                o["input_note"] = "The switch macro plays a different input from the one linked here. On air follows the macro's input. The operator can relink it in Settings, Video inputs."
            }
            o["picture_stream"] = c.pictureStream ?? c.defaultPictureStream
            CameraPresetTools.add(to: &o, c)
            o["follow_a_person"] = CameraTrackingTool.report(c).filter { $0.key != "camera" }
            return o
        }
        return d
    }

    /// A video input's name as the app shows it, from its path.
    static func inputName(_ path: String) -> String {
        if path.hasPrefix("camera:") { return MediaRef(path: path, kind: .camera).name }
        if path.hasPrefix("ndi:") { return MediaRef(path: path, kind: .ndi).name }
        if path.hasPrefix("window:") { return MediaRef(path: path, kind: .window).name }
        return (path as NSString).lastPathComponent
    }

    // MARK: set_object kind camera

    /// Fields only the operator sets, in Settings: the camera's address and its picture stream's address (a
    /// prompt-injected document must not be able to point Screens at another device), the video input that tells
    /// when it is on air (relinking it could make the camera on air read as free), and the macro that puts it on air
    /// (a camera action runs it, so it must not become any other macro).
    nonisolated static let operatorOnlyFields = ["host", "port", "pictureStream", "inputID", "switchMacroID"]

    /// Copies the operator's fields of `from` onto `c`.
    static func keepOperatorFields(_ c: inout Camera, from old: Camera) {
        c.host = old.host; c.port = old.port; c.pictureStream = old.pictureStream
        c.inputID = old.inputID; c.switchMacroID = old.switchMacroID
    }

    /// The cameras after a change from the connector: the same cameras as before, in the same places, each with the
    /// operator's fields as before. Only a camera's name, travel time, speed and Upside down come from `new`.
    static func keepOperatorCameras(_ new: [Camera], was: [Camera]) -> [Camera] {
        let changed = Dictionary(new.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        return was.map { old in
            guard var c = changed[old.id] else { return old }
            keepOperatorFields(&c, from: old)
            return c
        }
    }

    /// Checks a set_object or delete_object of kind camera from the connector before it is applied.
    static func checkObjectChange(adding: Bool, _ obj: [String: Any]) throws {
        if adding {
            throw AssistantTools.ToolError(message: "Cameras are added by the operator in Settings, Video inputs, with their address and login. Change an existing one by its id or name.")
        }
        let blocked = operatorOnlyFields.filter { obj[$0] != nil }
        if !blocked.isEmpty {
            throw AssistantTools.ToolError(message: "Not saved: \(blocked.joined(separator: ", ")) is the operator's to set, in Settings, Video inputs (a camera's address, video input and switch macro).")
        }
    }
}
