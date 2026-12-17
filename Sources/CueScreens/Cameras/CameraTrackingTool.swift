import Foundation

/// camera_tracking: Follow a person for Claude. Claude can read what each camera's following is doing and stop it; it
/// can't start it, change its shot or pick who it follows (the church's decision: only the operator does, in Show's
/// Cameras tab).
@MainActor
enum CameraTrackingTool {
    nonisolated static let name = "camera_tracking"

    nonisolated(unsafe) static let definition: [String: Any] = [
        "name": name,
        "description": "Follow a person (auto tracking): a camera following one person around the stage from its own picture, framed Close (shoulders up), Waist or Full. Only the operator starts it, changes its shot or picks who it follows, in Show's Cameras tab: Close, Waist and Full are toggles (pressing the lit one stops it), and while a camera is following, a click on another person in its picture follows them instead. It may then move the camera that is on air. Claude can read its state (action status, the default) and stop it (action stop: one camera, or every camera when none is named; the camera then holds still). Stopping is always allowed. Stop all camera movement, camera_stop and moving the camera by hand also stop it.",
        "input_schema": ["type": "object", "properties": [
            "action": ["type": "string", "enum": ["status", "stop"], "description": "status (default): which cameras are following someone, and how. stop: stop following."],
            "camera": ["type": "string", "description": "The camera's name or id, from get_cameras. Leave out for every camera."],
        ] as [String: Any], "required": [String]()] as [String: Any],
    ]

    static func run(_ input: [String: Any], camera find: (String?) throws -> Camera) throws -> AssistantTools.Outcome {
        let action = (input["action"] as? String)?.lowercased() ?? "status"
        let ref = (input["camera"] as? String)?.trimmingCharacters(in: .whitespaces)
        let one: Camera? = (ref?.isEmpty ?? true) ? nil : try find(ref)
        let tracking = CameraTracking.shared
        switch action {
        case "status":
            let cams = one.map { [$0] } ?? Store.shared.show.cameras
            return .init(text: ObjectTools.text(["cameras": cams.map(report)]),
                         summary: "Read Follow a person")
        case "stop":
            if let c = one {
                guard tracking.isFollowing(c.id) else {
                    return .init(text: "\(c.name) isn't following anyone.", summary: "\(c.name) wasn't following")
                }
                tracking.stop(c.id, why: "Claude stopped it")
                return .init(text: "\(c.name) stopped following and is holding still.", summary: "Stopped \(c.name) following")
            }
            let names = tracking.states.keys.compactMap { Store.shared.show.camera($0)?.name }.sorted()
            guard !names.isEmpty else { return .init(text: "No camera is following anyone.", summary: "Nothing was following") }
            tracking.stopAll(why: "Claude stopped it")
            return .init(text: "\(names.joined(separator: " and ")) stopped following and \(names.count == 1 ? "is" : "are") holding still.",
                         summary: "Stopped Follow a person")
        case "start", "follow", "close", "waist", "full", "size", "reframe":
            throw AssistantTools.ToolError(message: "Only the operator starts Follow a person, changes its shot or picks who it follows, in Show's Cameras tab. Claude can read it (status) and stop it (stop).")
        default:
            throw AssistantTools.ToolError(message: "action is status or stop.")
        }
    }

    /// One camera's following, for camera_tracking and get_cameras.
    static func report(_ c: Camera) -> [String: Any] {
        let tracking = CameraTracking.shared
        var o: [String: Any] = ["camera": c.name, "following": tracking.isFollowing(c.id)]
        if let s = tracking.states[c.id] {
            o["shot"] = s.size.word.lowercased()
            o["state"] = phaseWords(s.phase)
            o["seconds"] = Int(Date().timeIntervalSince(s.started))
            o["on_air"] = CameraOnAir.state(c) == .onAir
        } else if let e = tracking.ended[c.id] {
            o["last_stopped"] = e.text
            o["last_stopped_seconds_ago"] = Int(Date().timeIntervalSince(e.at))
        }
        return o
    }

    static func phaseWords(_ p: CameraTracking.Phase) -> String {
        switch p {
        case .looking: return "looking for someone in the picture"
        case .following: return "following"
        case .searching: return "can't see them, holding still"
        case .lost: return "lost sight of them, holding still"
        }
    }
}
