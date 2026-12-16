import Foundation

/// get_cameras: the PTZ cameras Screens can move, for Claude and any MCP client. It reads only: it moves nothing and
/// sends nothing to a camera. A camera's login is never in it (only whether one is saved).
@MainActor
enum CameraTools {
    nonisolated static let names = ["get_cameras"]
    static func handles(_ name: String) -> Bool { names.contains(name) }

    nonisolated(unsafe) static let definitions: [[String: Any]] = [
        ["name": "get_cameras",
         "description": "The PTZ cameras Screens can move (Settings, Video inputs, Camera control): whether camera control is on, and for each camera its name, id, address, the video input that shows it, the macro that puts it on air, its travel time and speed, whether its login is saved, and whether it is on air now (its video input showing on an audience screen or the stream, fading included; a camera with no video input picked can't be told and counts as on air). Reads only: moves nothing. Change a camera's name, video input (inputID: a video input source's path, as in get_show's media section, e.g. camera:<id>), switch macro, travel time or speed with set_object kind camera. Turning camera control on, adding a camera, its address and its login are the operator's, in Settings.",
         "input_schema": ["type": "object", "properties": [String: Any](), "required": [String]()]],
    ]

    static func run(_ name: String, _ input: [String: Any]) throws -> AssistantTools.Outcome {
        guard name == "get_cameras" else { throw AssistantTools.ToolError(message: "Unknown tool \(name).") }
        return .init(text: ObjectTools.text(report()))
    }

    static func report() -> [String: Any] {
        let show = Store.shared.show
        let showing = CameraOnAir.showingPaths()
        var d: [String: Any] = ["enabled": show.cameraSettings.enabled]
        if !show.cameraSettings.enabled {
            d["note"] = "Camera control is off. The operator turns it on in Settings, Video inputs."
        }
        d["cameras"] = show.cameras.map { c -> [String: Any] in
            var o: [String: Any] = ["id": c.id.uuidString, "name": c.name, "address": c.host, "port": c.port,
                                    "travel_seconds": c.travelSeconds, "speed": c.speed,
                                    "login_saved": CameraLogin.isSaved(c.id),
                                    "on_air": CameraOnAir.state(c, showing: showing).rawValue]
            if let i = c.inputID { o["input"] = ["path": i, "name": inputName(i)] }
            if let m = show.macros.first(where: { $0.id == c.switchMacroID }) { o["switch_macro"] = m.name }
            o["picture_stream"] = c.pictureStream ?? c.defaultPictureStream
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

    /// Fields only the operator sets, in Settings: the camera's address (a prompt-injected document must not be able
    /// to point Screens at another device) and its picture stream's address.
    nonisolated static let operatorOnlyFields = ["host", "port", "pictureStream"]

    /// Checks a set_object or delete_object of kind camera from the connector before it is applied.
    static func checkObjectChange(adding: Bool, _ obj: [String: Any]) throws {
        if adding {
            throw AssistantTools.ToolError(message: "Cameras are added by the operator in Settings, Video inputs, with their address and login. Change an existing one by its id or name.")
        }
        let blocked = operatorOnlyFields.filter { obj[$0] != nil }
        if !blocked.isEmpty {
            throw AssistantTools.ToolError(message: "Not saved: a camera's address (\(blocked.joined(separator: ", "))) is set by the operator in Settings, Video inputs.")
        }
    }
}
