// Development self-tests: compiled into debug builds only, never into a release.
#if DEBUG
import AppKit
import CoreImage
import CoreVideo
import SwiftUI

/// A video input set Upside down (Settings, Video inputs): kept in show.json by the input's device id, read by
/// older shows without it, turned half round in every frame an output sends (screens, Stream, Stream NDI,
/// recordings, Multiview tiles) and in the views on the screens, and set through the connector. Two inputs of
/// the same make keep their own settings. The made-up "test:" cameras are never opened.
extension BugfixSelfTest {
    /// The checks on their own: CUESCREENS_VIDEOINPUTSTEST=<report.json>. They are also part of BUGFIX.
    @MainActor static func videoInputsRunIfAsked() {
        guard let out = ProcessInfo.processInfo.environment["CUESCREENS_VIDEOINPUTSTEST"] else { return }
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 1_000_000_000)
            var r: [String: Any] = [:]
            func check(_ name: String, _ ok: Bool) { r[name] = ok }
            await videoInputUpsideDown(check) { k, v in r[k] = v }
            r["failed"] = r.filter { ($0.value as? Bool) == false }.map(\.key).sorted()
            if let d = try? JSONSerialization.data(withJSONObject: r, options: [.prettyPrinted, .sortedKeys]) { try? d.write(to: URL(fileURLWithPath: out)) }
            NSApp.terminate(nil)
        }
    }

    @MainActor static func videoInputUpsideDown(_ check: (String, Bool) -> Void, note: (String, Any) -> Void = { _, _ in }) async {
        let store = Store.shared, live = Live.shared
        let wasShow = store.show, undoCount = store.connectorUndoCount, changeCount = store.changes.count
        guard let screen = store.show.screens.first(where: { $0.role == .audience }),
              let li = store.show.looks.firstIndex(where: { $0.id == store.currentLook.id }) else {
            check("upside.setup", false); return
        }
        // Two capture boxes of the same make: different device ids.
        let idA = "test:ms2109-a", idB = "test:ms2109-b"
        let camA = MediaRef(path: "camera:" + idA, kind: .camera, loop: true, muted: true)
        let camB = MediaRef(path: "camera:" + idB, kind: .camera, loop: true, muted: true)
        let capA = CameraCaptures.capture(idA), capB = CameraCaptures.capture(idB)
        defer {
            live.perform(.clear(.videoInput), source: "test")
            capA.setTestFrame(nil); capB.setTestFrame(nil)
            store.dropConnectorUndo(since: undoCount)
            // The connector's changes leave the day's list as it was, so later suites count from where they expect.
            if store.changes.count > changeCount { store.changes.removeSubrange(changeCount...) }
            store.editShow { $0 = wasShow }
        }

        // Old show.json files load with no options; the key is optional, and a bad entry is skipped.
        let old = try? JSONDecoder().decode(ShowConfig.self, from: Data("{}".utf8))
        check("upside.oldShowLoads", old != nil && old?.videoInputs.isEmpty == true)
        let odd = try? JSONDecoder().decode(ShowConfig.self, from: Data(#"{"videoInputs": {"x": {"upsideDown": "yes"}, "y": {}, "z": {"upsideDown": true}}}"#.utf8))
        check("upside.lenient", odd?.videoInputs == ["z": VideoInputOptions(upsideDown: true)])
        var saved = ShowConfig()
        saved.videoInputs[idA] = VideoInputOptions(upsideDown: true)
        let round = (try? JSONEncoder().encode(saved)).flatMap { try? JSONDecoder().decode(ShowConfig.self, from: $0) }
        check("upside.roundTrip", round?.isUpsideDown(input: idA) == true && round?.isUpsideDown(input: idB) == false)
        var settle = ShowConfig()
        settle.videoInputs = [idA: VideoInputOptions(upsideDown: false), "": VideoInputOptions(upsideDown: true)]
        settle.settleVideoInputs()
        check("upside.settleDropsEmpty", settle.videoInputs.isEmpty)

        // A frame with four coloured corners (row 0 is the top): red top left, green top right, blue bottom left,
        // white bottom right. Turned half round, each corner goes to the opposite one (a turn, not a mirror).
        func frame(_ w: Int = 64, _ h: Int = 36) -> CVPixelBuffer? {
            var pb: CVPixelBuffer?
            CVPixelBufferCreate(kCFAllocatorDefault, w, h, kCVPixelFormatType_32BGRA, [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary, &pb)
            guard let pb, CVPixelBufferLockBaseAddress(pb, []) == kCVReturnSuccess, let base = CVPixelBufferGetBaseAddress(pb) else { return nil }
            defer { CVPixelBufferUnlockBaseAddress(pb, []) }
            let row = CVPixelBufferGetBytesPerRow(pb)
            for y in 0..<h {
                for x in 0..<w {
                    let p = base.advanced(by: y * row + x * 4).assumingMemoryBound(to: UInt8.self)
                    let (r, g, b): (UInt8, UInt8, UInt8) = y < h / 2 ? (x < w / 2 ? (255, 0, 0) : (0, 255, 0)) : (x < w / 2 ? (0, 0, 255) : (255, 255, 255))
                    p[0] = b; p[1] = g; p[2] = r; p[3] = 255
                }
            }
            return pb
        }
        typealias Pixel = SIMD3<UInt8>
        let red = Pixel(255, 0, 0), green = Pixel(0, 255, 0), blue = Pixel(0, 0, 255), white = Pixel(255, 255, 255)
        func pixel(_ pb: CVPixelBuffer, _ x: Int, _ y: Int) -> Pixel? {
            guard CVPixelBufferLockBaseAddress(pb, .readOnly) == kCVReturnSuccess, let base = CVPixelBufferGetBaseAddress(pb) else { return nil }
            defer { CVPixelBufferUnlockBaseAddress(pb, .readOnly) }
            let p = base.advanced(by: y * CVPixelBufferGetBytesPerRow(pb) + x * 4).assumingMemoryBound(to: UInt8.self)
            return Pixel(p[2], p[1], p[0])
        }
        func near(_ p: Pixel?, _ q: Pixel) -> Bool {
            guard let p else { return false }
            return zip([p.x, p.y, p.z], [q.x, q.y, q.z]).allSatisfy { abs(Int($0) - Int($1)) < 16 }
        }
        /// The four corners of a 320 by 180 picture: top left, top right, bottom left, bottom right.
        func corners(_ pb: CVPixelBuffer?) -> [Pixel?] {
            guard let pb else { return [] }
            let w = CVPixelBufferGetWidth(pb), h = CVPixelBufferGetHeight(pb)
            return [pixel(pb, w / 8, h / 8), pixel(pb, w * 7 / 8, h / 8), pixel(pb, w / 8, h * 7 / 8), pixel(pb, w * 7 / 8, h * 7 / 8)]
        }
        func shows(_ c: [Pixel?], _ want: [Pixel]) -> Bool { c.count == 4 && zip(c, want).allSatisfy { near($0, $1) } }
        let upright = [red, green, blue, white], turned = [white, blue, green, red]

        guard let fa = frame(), let fb = frame() else { check("upside.frames", false); return }
        capA.setTestFrame(fa); capB.setTestFrame(fb)

        // The turn itself keeps the picture where it was.
        let src = CIImage(cvPixelBuffer: fa)
        check("upside.sameExtent", VideoInputTurn.turned(src).extent == src.extent)
        let moved = src.transformed(by: CGAffineTransform(translationX: 100, y: 50))
        check("upside.sameExtentMoved", VideoInputTurn.turned(moved).extent == moved.extent)

        // What an output sends (Stream, Stream NDI, recordings and the screens are drawn this way).
        live.perform(.clearAll, source: "test")
        store.editShow { $0.looks[li].screens[screen.id] = ScreenLook(layers: [.videoInput, .media, .slide]) }
        func output() -> CVPixelBuffer? {
            // A capture nothing holds drops its last frame, so the made-up frames are put back before each draw.
            capA.setTestFrame(fa); capB.setTestFrame(fb)
            let c = FrameCompositor(screenID: screen.id, width: 320, height: 180, frameRate: 30, keying: false)
            c.refreshOverlay()
            return c.renderFrame()
        }
        live.perform(.playVideoInput(camA), source: "test")
        check("upside.offByDefault", !store.show.isUpsideDown(input: idA) && !VideoInputTurn.isUpsideDown(idA))
        check("upside.outputUpright", shows(corners(output()), upright))

        // Turned in Settings: stored with that input only, and the output turns at once.
        store.editShow { $0.videoInputs[idA, default: VideoInputOptions()].upsideDown = true; $0.settleVideoInputs() }
        check("upside.storedByID", store.show.videoInputs == [idA: VideoInputOptions(upsideDown: true)])
        check("upside.renderCopy", VideoInputTurn.isUpsideDown(idA) && !VideoInputTurn.isUpsideDown(idB))
        check("upside.outputTurned", shows(corners(output()), turned))
        live.perform(.playVideoInput(camB), source: "test")
        try? await Task.sleep(nanoseconds: UInt64((live.mediaOverlap + 0.8) * 1_000_000_000))
        check("upside.otherInputUntouched", shows(corners(output()), upright))
        live.perform(.playVideoInput(camA), source: "test")
        try? await Task.sleep(nanoseconds: UInt64((live.mediaOverlap + 0.8) * 1_000_000_000))

        // On the media layer and on a canvas too: wherever the input is shown.
        live.perform(.clear(.videoInput), source: "test")
        live.perform(.playMedia(camA), source: "test")
        try? await Task.sleep(nanoseconds: UInt64((live.mediaOverlap + 0.8) * 1_000_000_000))
        check("upside.mediaLayerTurned", shows(corners(output()), turned))
        live.perform(.clear(.media), source: "test")
        live.perform(.playVideoInput(camA), source: "test")

        // A camera in a box (a picture-in-picture prop, a fill) is turned the same way.
        FillFeeds.shared.retain(camA)
        capA.setTestFrame(fa)
        let fill = FillFeeds.shared.image(camA)
        FillFeeds.shared.release(camA)
        func cgCorners(_ cg: CGImage?) -> [Pixel?] {
            guard let cg else { return [] }
            var px = [UInt8](repeating: 0, count: cg.width * cg.height * 4)
            let ctx = CGContext(data: &px, width: cg.width, height: cg.height, bitsPerComponent: 8, bytesPerRow: cg.width * 4,
                                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
            ctx?.draw(cg, in: CGRect(x: 0, y: 0, width: cg.width, height: cg.height))
            func at(_ x: Int, _ y: Int) -> Pixel { let i = (y * cg.width + x) * 4; return Pixel(px[i], px[i + 1], px[i + 2]) }
            let w = cg.width, h = cg.height
            return [at(w / 8, h / 8), at(w * 7 / 8, h / 8), at(w / 8, h * 7 / 8), at(w * 7 / 8, h * 7 / 8)]
        }
        check("upside.fillTurned", shows(cgCorners(fill), turned))

        // A Multiview or stage tile placed on an output.
        capA.setTestFrame(fa)
        let tile = FrameCompositor.PlacedFeed(camera: idA, rect: CGRect(x: 0, y: 0, width: 64, height: 36))
        check("upside.tileFrame", tile.frame(CACurrentMediaTime()) === fa)

        // The views on the screens (a camera on a screen, a Multiview tile, the program and preview pictures): the
        // preview sits in a layer turned about its middle. Drawn here with a red square in the bottom left quarter.
        let host = NSView(frame: CGRect(x: 0, y: 0, width: 80, height: 40))
        host.wantsLayer = true
        let turn = CameraLayerView.turnLayer(in: host)
        let square = CALayer()
        square.frame = CGRect(x: 0, y: 0, width: 40, height: 20)
        square.backgroundColor = NSColor(srgbRed: 1, green: 0, blue: 0, alpha: 1).cgColor
        turn.addSublayer(square)
        func drawn() -> [Pixel] {
            var px = [UInt8](repeating: 0, count: 80 * 40 * 4)
            let ctx = CGContext(data: &px, width: 80, height: 40, bitsPerComponent: 8, bytesPerRow: 320, space: CGColorSpaceCreateDeviceRGB(),
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            host.layer?.render(in: ctx)
            // The bitmap's rows run from the top: the first row of `px` is the top of the view.
            func at(_ x: Int, _ y: Int) -> Pixel { let i = (y * 80 + x) * 4; return Pixel(px[i], px[i + 1], px[i + 2]) }
            return [at(10, 10), at(70, 10), at(10, 30), at(70, 30)]
        }
        CameraLayerView.setTurn(turn, false)
        let flat = drawn()
        CameraLayerView.setTurn(turn, true)
        let halfTurn = drawn()
        check("upside.layerUpright", near(flat[2], red) && !near(flat[1], red))
        check("upside.layerTurned", near(halfTurn[1], red) && !near(halfTurn[2], red))
        check("upside.viewReadsSetting", CameraLayerView(deviceID: idA).upsideDown && !CameraLayerView(deviceID: idB).upsideDown
              && CameraLayerView(media: camA).upsideDown)

        // Costs nothing noticeable: frames with the turn take about as long as frames without it.
        func timeFrames() -> Double {
            let c = FrameCompositor(screenID: screen.id, width: 1920, height: 1080, frameRate: 30, keying: false)
            c.refreshOverlay()
            _ = c.renderFrame()
            let t0 = CACurrentMediaTime()
            for _ in 0..<30 { _ = c.renderFrame() }
            return (CACurrentMediaTime() - t0) / 30 * 1000
        }
        guard let big = frame(1920, 1080) else { return }
        capA.setTestFrame(big)
        let withTurn = timeFrames()
        store.editShow { $0.videoInputs[idA] = nil }
        let without = timeFrames()
        note("upside.msPerFrameTurned", withTurn)
        note("upside.msPerFrameUpright", without)
        check("upside.noCost", withTurn < without * 1.5 + 2)
        capA.setTestFrame(fa)

        // The connector: get_object and set_object setting videoInputs, by id; the broadcast status says it too. The
        // made-up inputs aren't devices on this Mac: one in the media bin is known by its id.
        store.editShow { $0.media.append(camB) }
        let set = await AssistantTools.run("set_object", ["kind": "setting", "id": "videoInputs", "object": ["value": [idB: ["upsideDown": true]]]], confirm: { _ in true })
        check("upside.toolSet", !set.isError && store.show.isUpsideDown(input: idB) && !store.show.isUpsideDown(input: idA))
        let get = await AssistantTools.run("get_object", ["kind": "setting", "id": "videoInputs"], confirm: { _ in true })
        let listed = (try? JSONSerialization.jsonObject(with: Data(get.text.utf8)) as? [String: Any])?["inputs"] as? [[String: Any]] ?? []
        check("upside.toolGet", !get.isError && listed.contains { $0["id"] as? String == idB && $0["upsideDown"] as? Bool == true && $0["connected"] as? Bool == false })
        let off = await AssistantTools.run("set_object", ["kind": "setting", "id": "videoInputs", "object": ["value": [idB: ["upsideDown": false]]]], confirm: { _ in true })
        check("upside.toolOff", !off.isError && store.show.videoInputs.isEmpty)
        let unknown = await AssistantTools.run("set_object", ["kind": "setting", "id": "videoInputs", "object": ["value": ["No Such Input": ["upsideDown": true]]]], confirm: { _ in true })
        check("upside.toolUnknown", unknown.isError && store.show.videoInputs.isEmpty)
        store.editShow { $0.videoInputs[idA] = VideoInputOptions(upsideDown: true) }
        let bad = await AssistantTools.run("set_object", ["kind": "setting", "id": "videoInputs", "object": ["value": [idA: ["upsideDown": "yes"]]]], confirm: { _ in true })
        check("upside.toolBadValue", bad.isError && store.show.isUpsideDown(input: idA))
        let about = ObjectTools.settings.first { $0.key == "videoInputs" }?.what ?? ""
        check("upside.toolDescribed", about.contains("upsideDown") && about.contains("Stream NDI") && about.contains("kind camera")
              && (ObjectTools.definitions.first?["description"] as? String ?? "").contains("videoInputs"))
        let broadcast = BroadcastTools.definitions.compactMap { $0["description"] as? String }.joined()
        check("upside.broadcastDescribed", broadcast.contains("upside_down"))

    }
}
#endif
