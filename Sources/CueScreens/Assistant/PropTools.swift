import Foundation

/// make_prop: a picture or video made into a prop (an overlay) in one step, as the media browser's Make Prop does.
/// The connector (cuescreens-mcp) lists it with the rest, since it forwards every listed tool to the app.
@MainActor
enum PropTools {
    nonisolated static let names = ["make_prop"]
    static func handles(_ name: String) -> Bool { names.contains(name) }

    nonisolated(unsafe) static let definitions: [[String: Any]] = [
        ["name": "make_prop",
         "description": "Make a prop (an overlay, above the slides until hidden) from one picture or video: one media element named after the file. A 16:9 file, or one larger than the 1920x1080 canvas, fills the canvas fitted to its shape; a smaller one keeps its own size, centred. Pictures keep their transparency; videos are muted and loop. It is not shown; toggle it with the live tool (prop <name>) and move or size it with set_object kind prop. Returns the new prop.",
         "input_schema": ["type": "object", "properties": [
            "media": ["type": "string", "description": "A media bin item's name or path, or the path of a picture or video on this Mac (added to the media bin)"],
            "name": ["type": "string", "description": "The prop's name; the file's name without its extension when left out"],
            "collection": ["type": "string", "description": "Also add it to this prop collection (id or exact name)"],
         ], "required": ["media"]]],
    ]

    static func run(_ name: String, _ input: [String: Any]) async throws -> AssistantTools.Outcome {
        guard name == "make_prop" else { throw AssistantTools.ToolError(message: "Unknown tool \(name).") }
        let path = (input["media"] as? String ?? "").trimmingCharacters(in: .whitespaces)
        guard !path.isEmpty else { throw AssistantTools.ToolError(message: "Give media.") }
        let m = try AssistantTools.mediaRef(path)
        guard MediaProps.canMake(m) else {
            throw AssistantTools.ToolError(message: "\(m.name) is \(m.kind.rawValue == "audio" ? "a sound" : "a live source"). Props are made from pictures and videos.")
        }
        var into: UUID?
        if let c = (input["collection"] as? String)?.trimmingCharacters(in: .whitespaces), !c.isEmpty {
            guard let found = Store.shared.show.propCollections.first(where: { $0.id.uuidString == c || $0.name == c }) else {
                throw AssistantTools.ToolError(message: "No prop collection called \(c).")
            }
            into = found.id
        }
        guard let p = await MediaProps.make(from: m, name: input["name"] as? String, collection: into) else {
            throw AssistantTools.ToolError(message: "Couldn't make a prop from \(m.name).")
        }
        let b = p.elements.first?.box ?? .full
        let out: [String: Any] = ["id": p.id.uuidString, "name": p.name, "media": m.path, "kind": m.kind.rawValue,
                                  "box": ["x": b.x, "y": b.y, "w": b.w, "h": b.h]]
        return .init(text: ObjectTools.text(out), summary: "Made the prop \(p.name)")
    }
}
