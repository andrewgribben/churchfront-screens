// Development self-tests: compiled into debug builds only, never into a release.
#if DEBUG
import AppKit
import SwiftUI

/// A camera, NDI source or window placed as media (a picture-in-picture prop), part of the bugfix suite. The made-up
/// "test:" cameras are counted but never opened.
extension BugfixSelfTest {
    @MainActor static func cameraProps(_ check: (String, Bool) -> Void) async {
        let store = Store.shared
        let cam = MediaRef(path: "camera:test:pip", kind: .camera, loop: true, muted: true)

        // Live sources make props; a camera becomes a framed picture-in-picture in the bottom-right corner.
        check("cameraProp.canMake", MediaProps.canMake(cam) && MediaProps.canMake(MediaRef(path: "ndi:X", kind: .ndi))
              && MediaProps.canMake(MediaRef(path: "window:a|b|c", kind: .window)) && !MediaProps.canMake(MediaRef(path: "#000000", kind: .color)))
        let p = MediaProps.prop(from: cam, size: nil, name: "Camera PiP")
        let el = p.elements.first
        let pip = Box(x: 1232, y: 672, w: 640, h: 360)
        check("cameraProp.pipBox", MediaProps.pipBox == pip && el?.box == pip && el?.kind == .media && el?.media?.kind == .camera)
        check("cameraProp.framed", el?.cornerRadius == MediaProps.pipCornerRadius && el?.stroke == .white && (el?.strokeWidth ?? 0) > 0
              && el?.keepsShape == true && p.name == "Camera PiP" && el?.media?.id != cam.id && el?.media?.path == cam.path)
        let placed = MediaProps.prop(from: cam, size: nil, box: Box(x: 10, y: 20, w: 320, h: 180))
        check("cameraProp.ownBox", placed.elements.first?.box == Box(x: 10, y: 20, w: 320, h: 180))

        // Outputs hold the feeds of placed live sources and keep drawing while one shows.
        check("cameraProp.feeds", FillFeeds.sources(p.elements).map(\.path) == [cam.path])
        let snap = OverlaySnapshot(props: [p], defaultTheme: store.defaultTheme)
        check("cameraProp.snapshotFeeds", snap.feeds.map(\.path) == [cam.path] && snap.movingUntil == .distantFuture)
        let still = OverlaySnapshot(props: [MediaProps.prop(from: MediaRef(path: "/tmp/x.png", kind: .image), size: nil)], defaultTheme: store.defaultTheme)
        check("cameraProp.pictureStill", still.feeds.isEmpty && still.movingUntil == nil)

        // One capture, shared: the video input layer and the prop's output hold the same session.
        CameraFeed.shared.start(cam)
        for m in snap.feeds { FillFeeds.shared.retain(m) }
        let cap = CameraCaptures.existing("test:pip")
        check("cameraProp.oneSession", cap != nil && cap === CameraCaptures.capture("test:pip") && cap?.holders == 2)
        for m in snap.feeds { FillFeeds.shared.release(m) }
        CameraFeed.shared.stop()
        try? await Task.sleep(nanoseconds: 2_000_000_000)             // the fills' grace
        check("cameraProp.released", cap?.holders == 0)

        // Drawn: a stand-in in thumbnails, black until a frame comes on an output, and the border over the picture.
        func pixel(_ view: some View, _ x: Int, _ y: Int) -> [UInt8] {
            guard let cg = FrameCompositor.drawForTest(AnyView(view), scale: 0.5, designSize: canvasSize) else { return [] }
            var px = [UInt8](repeating: 0, count: 4)
            let ctx = CGContext(data: &px, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: CGColorSpaceCreateDeviceRGB(),
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
            ctx?.draw(cg, in: CGRect(x: -x, y: -(cg.height - 1 - y), width: cg.width, height: cg.height))
            return px
        }
        guard let e = el else { return }
        let canvas = { (live: Bool) in
            ZStack(alignment: .topLeading) { ElementView(element: e, theme: store.defaultTheme, useThemeBox: false, live: live) }
                .frame(width: canvasSize.width, height: canvasSize.height, alignment: .topLeading)
        }
        // Middle of the box, at half scale; and a point on the border's line.
        let mid = (Int((pip.x + pip.w / 2) / 2), Int((pip.y + pip.h / 3) / 2))
        let edge = (Int((pip.x + pip.w / 2) / 2), Int((pip.y + 1) / 2))
        let thumb = pixel(canvas(false), mid.0, mid.1)
        check("cameraProp.thumbStandIn", thumb.count == 4 && thumb[3] == 255 && thumb[0] > 20 && thumb[0] < 80)
        let out = pixel(canvas(true).environment(\.buildNow, Date()), mid.0, mid.1)
        check("cameraProp.outputBlack", out.count == 4 && out[3] == 255 && out[0] < 10)
        let border = pixel(canvas(true).environment(\.buildNow, Date()), edge.0, edge.1)
        check("cameraProp.border", border.count == 4 && border[0] > 200 && border[1] > 200 && border[2] > 200)
        let outside = pixel(canvas(true).environment(\.buildNow, Date()), 100, 100)
        check("cameraProp.restClear", outside.count == 4 && outside[3] == 0)

        // The tool takes a camera (here a bin item, since test cameras aren't devices) and a box; refuses a colour.
        store.editShow { $0.media.append(cam) }
        let t = await AssistantTools.run("make_prop", ["media": cam.path, "name": "Tool PiP"], confirm: { _ in true })
        let made = store.show.props.last
        check("cameraProp.tool", !t.isError && made?.name == "Tool PiP" && made?.elements.first?.box == pip && t.text.contains("\"kind\":\"camera\""))
        let boxed = await AssistantTools.run("make_prop", ["media": cam.path, "box": ["x": 40, "y": 40, "w": 480, "h": 270]], confirm: { _ in true })
        check("cameraProp.toolBox", !boxed.isError && store.show.props.last?.elements.first?.box == Box(x: 40, y: 40, w: 480, h: 270))
        let badBox = await AssistantTools.run("make_prop", ["media": cam.path, "box": ["x": 40, "w": 0]], confirm: { _ in true })
        check("cameraProp.toolBadBox", badBox.isError)
        let noCam = await AssistantTools.run("make_prop", ["media": "camera No Such Camera Here"], confirm: { _ in true })
        check("cameraProp.toolNoCamera", noCam.isError)
        // Shown and hidden like any prop.
        if let id = made?.id {
            Live.shared.perform(.toggleProp(id)); let on = Live.shared.props.contains(id)
            Live.shared.perform(.toggleProp(id)); let off = !Live.shared.props.contains(id)
            check("cameraProp.toggles", on && off)
        }
        store.editShow { s in s.media.removeAll { $0.path == cam.path }; s.props.removeAll { $0.elements.first?.media?.path == cam.path } }
    }
}
#endif
