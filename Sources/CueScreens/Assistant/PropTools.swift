import Foundation

/// make_prop: a picture, video or live source made into a prop (an overlay) in one step, as the media browser's Make Prop does.
/// The connector (cuescreens-mcp) lists it with the rest, since it forwards every listed tool to the app.
@MainActor
enum PropTools {
    nonisolated static let names = ["make_prop"]
    static func handles(_ name: String) -> Bool { names.contains(name) }

    nonisolated(unsafe) static let definitions: [[String: Any]] = [
        ["name": "make_prop",
         "description": "Make a prop (an overlay, above the slides until hidden) from one picture, video or live source: one media element named after it. A 16:9 file, or one larger than the 1920x1080 canvas, fills the canvas fitted to its shape; a smaller one keeps its own size, centred. Pictures keep their transparency; videos are muted and loop. A camera, NDI source or window becomes a picture-in-picture: 640x360 in the bottom-right corner, rounded, with a thin white border (give box to place it elsewhere). It is not shown; toggle it with the live tool (prop <name>) and move or size it with set_object kind prop. Returns the new prop.",
         "input_schema": ["type": "object", "properties": [
            "media": ["type": "string", "description": "A media bin item's name or path, the path of a picture or video on this Mac (added to the media bin), or a live source: camera <name> (e.g. camera USB Video 2), ndi <name>, window <app>"],
            "box": ["type": "object", "description": "Where the media sits on the 1920x1080 canvas, in pixels; left out, as above",
                    "properties": ["x": ["type": "number"], "y": ["type": "number"], "w": ["type": "number"], "h": ["type": "number"]]],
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
            throw AssistantTools.ToolError(message: "\(m.name) is \(m.kind == .audio ? "a sound" : "a colour"). Props are made from pictures, videos, cameras, NDI sources and windows.")
        }
        var into: UUID?
        if let c = (input["collection"] as? String)?.trimmingCharacters(in: .whitespaces), !c.isEmpty {
            guard let found = Store.shared.show.propCollections.first(where: { $0.id.uuidString == c || $0.name == c }) else {
                throw AssistantTools.ToolError(message: "No prop collection called \(c).")
            }
            into = found.id
        }
        var box: Box?
        if let b = input["box"] as? [String: Any] {
            func num(_ k: String) -> Double? { (b[k] as? NSNumber)?.doubleValue }
            guard let x = num("x"), let y = num("y"), let w = num("w"), let h = num("h"), w > 0, h > 0 else {
                throw AssistantTools.ToolError(message: "box needs x, y, w and h, with w and h above 0.")
            }
            box = Box(x: x, y: y, w: w, h: h)
        }
        guard let p = await MediaProps.make(from: m, name: input["name"] as? String, collection: into, box: box) else {
            throw AssistantTools.ToolError(message: "Couldn't make a prop from \(m.name).")
        }
        let b = p.elements.first?.box ?? .full
        let out: [String: Any] = ["id": p.id.uuidString, "name": p.name, "media": m.path, "kind": m.kind.rawValue,
                                  "box": ["x": b.x, "y": b.y, "w": b.w, "h": b.h]]
        return .init(text: ObjectTools.text(out), summary: "Made the prop \(p.name)")
    }
}
