// Development self-tests: compiled into debug builds only, never into a release.
#if DEBUG
import AppKit
import Foundation

/// Props made from a picture or video (Make Prop, a drop on the Overlays panel, make_prop), part of the bugfix suite.
extension BugfixSelfTest {
    @MainActor static func mediaProps(_ check: (String, Bool) -> Void) async {
        // Where the media sits: 16:9 at any size fills, bigger than the canvas fits, smaller keeps its size, centred.
        check("mediaProp.box.hd", MediaProps.box(for: CGSize(width: 1920, height: 1080)) == .full)
        check("mediaProp.box.smallWide", MediaProps.box(for: CGSize(width: 1280, height: 720)) == .full)
        check("mediaProp.box.4k", MediaProps.box(for: CGSize(width: 3840, height: 2160)) == .full)
        check("mediaProp.box.bigSquare", MediaProps.box(for: CGSize(width: 2000, height: 2000)) == Box(x: 420, y: 0, w: 1080, h: 1080))
        check("mediaProp.box.small", MediaProps.box(for: CGSize(width: 400, height: 200)) == Box(x: 760, y: 440, w: 400, h: 200))
        check("mediaProp.box.unknown", MediaProps.box(for: nil) == .full)

        // A transparent PNG made here: named after the file, one media element at its own size, alpha kept.
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("media-props-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let png = dir.appendingPathComponent("Clear Badge.png")
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 300, pixelsHigh: 100, bitsPerSample: 8, samplesPerPixel: 4,
                                   hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        NSColor.clear.setFill(); NSRect(x: 0, y: 0, width: 300, height: 100).fill()
        NSColor.systemRed.setFill(); NSBezierPath(ovalIn: NSRect(x: 100, y: 0, width: 100, height: 100)).fill()
        NSGraphicsContext.restoreGraphicsState()
        try? rep.representation(using: .png, properties: [:])?.write(to: png)

        let store = Store.shared
        let before = store.show.props.count
        let ref = MediaRef.from(url: png)!
        let made = await MediaProps.make(from: ref)
        let el = made?.elements.first
        check("mediaProp.make.added", store.show.props.count == before + 1 && store.show.props.last?.id == made?.id)
        check("mediaProp.make.named", made?.name == "Clear Badge" && made?.elements.count == 1 && el?.kind == .media)
        check("mediaProp.make.ownSize", el?.box == Box(x: 810, y: 490, w: 300, h: 100))
        check("mediaProp.make.keepsShape", el?.keepsShape == true && el?.media?.path == png.path && el?.media?.id != ref.id)
        let px = el?.media.flatMap { MediaFilter.image($0, size: CGSize(width: 300, height: 100)) }
            .flatMap { $0.cgImage(forProposedRect: nil, context: nil, hints: nil) }
        check("mediaProp.make.alpha", px.map { $0.alphaInfo != .none && $0.alphaInfo != .noneSkipLast && $0.alphaInfo != .noneSkipFirst } ?? false)

        // Videos are muted and loop, whatever the bin's copy says.
        var vid = MediaRef(path: "/tmp/Walk In.mov", kind: .video)
        vid.loop = false; vid.muted = false
        let v = MediaProps.prop(from: vid, size: CGSize(width: 1920, height: 1080))
        check("mediaProp.video.mutedLoops", v.elements.first?.media?.muted == true && v.elements.first?.media?.endBehavior == .loop
              && v.name == "Walk In" && v.elements.first?.box == .full)
        check("mediaProp.notAudio", !MediaProps.canMake(MediaRef(path: "/tmp/a.mp3", kind: .audio))
              && !MediaProps.canMake(MediaRef(path: "camera:x", kind: .camera)))

        // It toggles on and off like any other prop.
        if let id = made?.id {
            Live.shared.perform(.toggleProp(id)); let on = Live.shared.props.contains(id)
            Live.shared.perform(.toggleProp(id)); let off = !Live.shared.props.contains(id)
            check("mediaProp.toggles", on && off)
        }

        // The tool: listed for Claude and the connector, makes a prop with a given name, refuses sounds.
        check("mediaProp.tool.listed", AssistantTools.listed.contains { $0["name"] as? String == "make_prop" })
        let t = await AssistantTools.run("make_prop", ["media": png.path, "name": "Badge Tool"], confirm: { _ in true })
        check("mediaProp.tool.made", !t.isError && store.show.props.last?.name == "Badge Tool" && t.text.contains("\"w\":300"))
        let bad = await AssistantTools.run("make_prop", ["media": "/no/such/file.png"], confirm: { _ in true })
        check("mediaProp.tool.missing", bad.isError)
    }
}
#endif
