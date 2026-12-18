// Development self-tests: compiled into debug builds only, never into a release.
#if DEBUG
import Foundation
import AppKit
import CoreGraphics

/// A camera that hangs upside down (`Camera.upsideDown`), and the camera screens' words, part of the CAMERAS suite
/// (and so of BUGFIX): the setting is kept in show.json and read back from an older library as off; every move goes
/// as it is asked for (the camera reverses its own pan and tilt, so turning them round as well sent Camera 2 the
/// wrong way); a still is turned the right way up; the connector sees and may change it but still not the
/// operator's fields; preset buttons say the number or the name, never "Preset 2"; and the switch macro picker says
/// the macro's own name.
extension BugfixSelfTest {
    @MainActor static func camerasUpsideDown(_ check: (String, Bool) -> Void) {
        let store = Store.shared
        let wasShow = store.show
        defer { store.editShow { $0 = wasShow } }

        // Kept, and off in a library from before.
        let cam = Camera(name: "Upside test", host: "127.0.0.1", upsideDown: true)
        let data = try? JSONEncoder().encode(cam)
        let back = data.flatMap { try? JSONDecoder().decode(Camera.self, from: $0) }
        check("upsideDown.kept", back?.upsideDown == true)
        let old = try? JSONDecoder().decode(Camera.self, from: Data(#"{"id":"62B5F5B7-7F65-491D-B3D4-3494DD2D9F33","name":"Camera 2","host":"127.0.0.1"}"#.utf8))
        check("upsideDown.offInOldLibrary", old?.upsideDown == false && Camera().upsideDown == false)

        // Moves go out as asked: the camera hung upside down reverses its own pan and tilt (tried on Camera 2:
        // turning them round here as well sent it the opposite way to its turned picture).
        store.editShow { $0.cameras.append(cam); $0.cameraSettings.practice = false }
        let id = cam.id
        let fake = RecordingLink()
        let gate = PracticeGate(camera: id, real: fake)
        gate.drive(pan: 0.5, tilt: -0.25)
        gate.driveRaw(pan: 300, tilt: -120)
        gate.zoom(0.4)
        check("upsideDown.movesAsAsked", fake.drives.first.map { $0.pan == 0.5 && $0.tilt == -0.25 } == true
              && fake.raws.first.map { $0.pan == 300 && $0.tilt == -120 } == true && fake.zooms == [0.4])
        // Practising writes the move down and sends nothing.
        store.editShow { $0.cameraSettings.practice = true }
        let before = fake.drives.count
        gate.drive(pan: 0.5, tilt: 0)
        check("upsideDown.practiceSendsNothing", fake.drives.count == before
              && CameraPractice.shared.entries.last?.text.contains("right") == true)
        store.editShow { $0.cameraSettings.practice = false }

        // A still is turned half round: the top-left pixel ends at the bottom right.
        if let img = quadrantImage(), let turned = CameraStill.turned(img) {
            check("upsideDown.stillTurned", pixel(turned, 0, 0) == pixel(img, img.width - 1, img.height - 1)
                  && pixel(turned, img.width - 1, img.height - 1) == pixel(img, 0, 0) && turned.width == img.width)
        } else {
            check("upsideDown.stillTurned", false)
        }
        // A preset's picture is kept as the camera sent it and turned when shown, so switching Upside down later
        // turns old pictures too; what Claude is handed is turned already.
        if let img = quadrantImage(), let c = store.show.camera(id) {
            let preset = CameraStill.kept(img, c, rightWayUp: false), snapshot = CameraStill.kept(img, c, rightWayUp: true)
            check("upsideDown.presetPictureKeptAsSent", pixel(preset, 0, 0) == pixel(img, 0, 0)
                  && pixel(snapshot, 0, 0) == pixel(img, img.width - 1, img.height - 1)
                  && CameraPresetPicture(path: nil, slot: 1, upsideDown: true).upsideDown)
        } else {
            check("upsideDown.presetPictureKeptAsSent", false)
        }

        // The connector: get_cameras says it, set_object may change it, and the operator's fields stay theirs.
        let report = CameraTools.report()
        let listed = (report["cameras"] as? [[String: Any]])?.first { $0["id"] as? String == id.uuidString }
        check("upsideDown.getCameras", listed?["upside_down"] as? Bool == true
              && (CameraTools.definitions.first?["description"] as? String)?.contains("upside_down") == true)
        var changed = store.show.cameras
        if let i = changed.firstIndex(where: { $0.id == id }) { changed[i].upsideDown = false; changed[i].host = "10.0.0.9" }
        let kept = CameraTools.keepOperatorCameras(changed, was: store.show.cameras).first { $0.id == id }
        check("upsideDown.connectorMaySet", kept?.upsideDown == false && kept?.host == "127.0.0.1"
              && (try? CameraTools.checkObjectChange(adding: false, ["upsideDown": true])) != nil)

        // Preset words: the number, or the name when it has one.
        let plain = CameraPresetRow(slot: 2, cameraName: "2", onCamera: true)
        let named = CameraPresetRow(slot: 4, preset: CameraPreset(cameraID: id, slot: 4, name: "Pulpit"), onCamera: true)
        check("words.presetLabel", plain.label == "2" && named.label == "Pulpit" && !plain.label.contains("Preset"))
        // The switch macro picker: plain names and a short first choice.
        check("words.switchMacro", CameraSetupInspector.inputOnly == "Video input only")

        // A video input another app holds is left stopped instead of starting a session with no camera in it
        // (AVFoundation throws, and the app quit, when the Camera 2 only macro ran in a test copy).
        check("capture.noInputNoStart", !CameraCapture.canStart(inputs: 0, outputs: 1) && CameraCapture.canStart(inputs: 1, outputs: 1))
    }

    /// A 4 × 4 picture with a different colour in each corner.
    private static func quadrantImage() -> CGImage? {
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(data: nil, width: 4, height: 4, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                  bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        let colours: [(CGFloat, CGFloat, CGFloat)] = [(1, 0, 0), (0, 1, 0), (0, 0, 1), (1, 1, 0)]
        for (i, c) in colours.enumerated() {
            ctx.setFillColor(red: c.0, green: c.1, blue: c.2, alpha: 1)
            ctx.fill(CGRect(x: (i % 2) * 2, y: (i / 2) * 2, width: 2, height: 2))
        }
        return ctx.makeImage()
    }

    /// The colour at (x, y) from the top left, as RGB bytes.
    private static func pixel(_ img: CGImage, _ x: Int, _ y: Int) -> [UInt8] {
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(data: nil, width: img.width, height: img.height, bitsPerComponent: 8, bytesPerRow: img.width * 4,
                                  space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue),
              let raw = ctx.data else { return [] }
        ctx.draw(img, in: CGRect(x: 0, y: 0, width: img.width, height: img.height))
        let p = raw.assumingMemoryBound(to: UInt8.self).advanced(by: (y * img.width + x) * 4)
        return [p[0], p[1], p[2]]
    }
}

/// Upside down never reaches the video input (part of CAMERAS, VIDEOINPUTS and so BUGFIX): with it on, the camera's
/// switch macro puts its USB video input live unturned on the video input layer and the media layer, as Stream and
/// Stream NDI send them; only the camera's picture stream (the camera panels, stills) is turned, and moves still go
/// out as asked. The camera flips its own HDMI picture, so turning the input here would put it upside down on air.
extension BugfixSelfTest {
    /// The video input checks on their own: CUESCREENS_VIDEOINPUTSTEST=<report.json>.
    @MainActor static func videoInputsRunIfAsked() {
        guard let out = ProcessInfo.processInfo.environment["CUESCREENS_VIDEOINPUTSTEST"] else { return }
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 1_000_000_000)
            var r: [String: Any] = [:]
            func check(_ name: String, _ ok: Bool) { r[name] = ok }
            await videoInputUnturned(check)
            r["failed"] = r.filter { ($0.value as? Bool) == false }.map(\.key).sorted()
            if let d = try? JSONSerialization.data(withJSONObject: r, options: [.prettyPrinted, .sortedKeys]) { try? d.write(to: URL(fileURLWithPath: out)) }
            NSApp.terminate(nil)
        }
    }

    @MainActor static func videoInputUnturned(_ check: (String, Bool) -> Void) async {
        let store = Store.shared, live = Live.shared
        let wasShow = store.show, wasMedia = live.media, wasInput = live.videoInput
        defer {
            live.media = wasMedia
            live.videoInput = wasInput
            store.editShow { $0 = wasShow }
        }
        guard let li = store.show.looks.firstIndex(where: { $0.id == store.currentLook.id }) else {
            check("videoInput.setup", false); return
        }

        // A made-up USB video input with a different colour in each corner, so a half turn shows.
        let deviceID = "test:upside-down-input"
        let capture = CameraCaptures.capture(deviceID)
        let (w, h) = (64, 36)
        var buffer: CVPixelBuffer?
        CVPixelBufferCreate(kCFAllocatorDefault, w, h, kCVPixelFormatType_32BGRA,
                            [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary, &buffer)
        typealias Pixel = SIMD3<UInt8>
        let tl = Pixel(255, 0, 0), tr = Pixel(0, 255, 0), bl = Pixel(0, 0, 255), br = Pixel(255, 255, 0)
        if let buffer, CVPixelBufferLockBaseAddress(buffer, []) == kCVReturnSuccess, let base = CVPixelBufferGetBaseAddress(buffer) {
            let row = CVPixelBufferGetBytesPerRow(buffer)
            for y in 0..<h {
                for x in 0..<w {
                    let c = y < h / 2 ? (x < w / 2 ? tl : tr) : (x < w / 2 ? bl : br)
                    let p = base.advanced(by: y * row + x * 4).assumingMemoryBound(to: UInt8.self)
                    p[0] = c.z; p[1] = c.y; p[2] = c.x; p[3] = 255
                }
            }
            CVPixelBufferUnlockBaseAddress(buffer, [])
        }
        capture.retain()
        capture.setTestFrame(buffer)
        defer { capture.setTestFrame(nil); capture.release() }

        // Camera 2 as the owner has it: Upside down on, its input picked and a switch macro that plays the input.
        let input = MediaRef(path: "camera:" + deviceID, kind: .camera, loop: true, muted: true)
        let macro = Macro(name: "Upside test switch", actions: [.playVideoInput(input)])
        let cam = Camera(name: "Upside test", host: "127.0.0.1", inputID: input.path, switchMacroID: macro.id, upsideDown: true)
        let projector = ScreenConfig(name: "Test projector", enabled: false)
        let stream = ScreenConfig(name: "Test stream", enabled: false)
        store.editShow {
            $0.cameras = [cam]
            $0.cameraSettings.practice = false
            $0.macros.append(macro)
            $0.screens = [projector, stream]
            $0.looks[li].screens[projector.id] = ScreenLook(layers: [.media, .slide, .messages])
            $0.looks[li].screens[stream.id] = ScreenLook(layers: [.videoInput, .media, .slide, .messages])
            $0.mediaTransition = Transition(kind: .cut)
        }
        live.media = nil
        live.videoInput = nil

        func framePixel(_ frame: CVPixelBuffer, _ x: Int, _ y: Int) -> Pixel? {
            guard CVPixelBufferLockBaseAddress(frame, .readOnly) == kCVReturnSuccess else { return nil }
            defer { CVPixelBufferUnlockBaseAddress(frame, .readOnly) }
            guard let base = CVPixelBufferGetBaseAddress(frame) else { return nil }
            let p = base.advanced(by: y * CVPixelBufferGetBytesPerRow(frame) + x * 4).assumingMemoryBound(to: UInt8.self)
            return Pixel(p[2], p[1], p[0])
        }
        func near(_ a: Pixel?, _ b: Pixel) -> Bool {
            guard let a else { return false }
            return (0..<3).allSatisfy { abs(Int(a[$0]) - Int(b[$0])) < 40 }
        }
        /// The four corners of a screen's frame as its outputs send it, unturned: top left red, bottom right yellow.
        func unturned(_ screen: UUID) -> Bool {
            let out = NDIOutputs.compositor(screenID: screen, format: .landscape, alpha: false)
            out.refreshOverlay()
            guard let f = out.renderFrame() else { return false }
            let fw = CVPixelBufferGetWidth(f), fh = CVPixelBufferGetHeight(f)
            return near(framePixel(f, fw / 8, fh / 8), tl) && near(framePixel(f, fw * 7 / 8, fh / 8), tr)
                && near(framePixel(f, fw / 8, fh * 7 / 8), bl) && near(framePixel(f, fw * 7 / 8, fh * 7 / 8), br)
        }

        // The switch macro puts the input live as it is: no adjustment carried with it.
        live.runSwitchMacro(macro.id)
        let end = Date().addingTimeInterval(3)
        while Date() < end, live.videoInput?.path != input.path { try? await Task.sleep(nanoseconds: 20_000_000) }
        try? await Task.sleep(nanoseconds: 300_000_000)
        check("videoInput.macroPutsInputLive", live.videoInput?.path == input.path)
        check("videoInput.macroCarriesNoTurn", live.videoInput?.adjust == nil && store.show.macros.last?.actions == [.playVideoInput(input)])

        // On the video input layer (Stream and Stream NDI send this frame), unturned with Upside down on.
        check("videoInput.inputLayerUnturned", unturned(stream.id))
        // The same input on the media layer, unturned too.
        live.videoInput = nil
        live.media = input
        check("videoInput.mediaLayerUnturned", unturned(projector.id) && unturned(stream.id))
        // Upside down off gives the very same frames: the setting plays no part in what goes out.
        store.editShow { $0.cameras[0].upsideDown = false }
        let offMedia = unturned(projector.id)
        live.media = nil
        live.videoInput = input
        let offInput = unturned(stream.id)
        store.editShow { $0.cameras[0].upsideDown = true }
        check("videoInput.sameWithUpsideDownOff", offMedia && offInput && unturned(stream.id))

        // Only the camera's picture stream is turned: the camera panels and the stills.
        guard let c = store.show.camera(cam.id) else { check("videoInput.previewTurned", false); return }
        let panel = CameraPictureView(url: "rtsp://127.0.0.1:554/live/av1", name: c.name, upsideDown: c.upsideDown)
        if let img = quadrantImage() {
            let still = CameraStill.kept(img, c, rightWayUp: true)
            check("videoInput.previewTurned", panel.upsideDown && pixel(still, 0, 0) == pixel(img, img.width - 1, img.height - 1))
        } else {
            check("videoInput.previewTurned", false)
        }

        // Moves still go out as asked, as before.
        let fake = RecordingLink()
        let gate = PracticeGate(camera: cam.id, real: fake)
        gate.drive(pan: 0.5, tilt: -0.25)
        check("videoInput.controlsUnchanged", fake.drives.first.map { $0.pan == 0.5 && $0.tilt == -0.25 } == true)
    }
}

/// A link that only writes down what it was asked to do.
private final class RecordingLink: PTZLink {
    var onState: ((Bool) -> Void)?
    var onPresets: (([PresetSlot: String]) -> Void)?
    var onModel: ((String) -> Void)?
    var onProblem: ((CameraProblem?) -> Void)?
    var isOnline = true
    var presets: [PresetSlot: String] = [:]
    var drives: [(pan: Double, tilt: Double)] = []
    var raws: [(pan: Int, tilt: Int)] = []
    var zooms: [Double] = []

    func start() {}
    func stop() {}
    func stop(then done: (() -> Void)?) { done?() }
    func drive(pan: Double, tilt: Double) { drives.append((pan, tilt)) }
    func driveRaw(pan: Int, tilt: Int) { raws.append((pan, tilt)) }
    func zoom(_ speed: Double) { zooms.append(speed) }
    func focus(_ speed: Double) {}
    func stopMoving() {}
    func home() {}
    func autoFocus(_ on: Bool) {}
    func focusOnce() {}
    func recall(_ slot: PresetSlot, _ done: ((CameraProblem?) -> Void)?) { done?(nil) }
    func readPresets(_ done: ((Result<[PresetSlot: String], CameraProblem>) -> Void)?) { done?(.success([:])) }
    func savePreset(_ slot: PresetSlot, name: String, replacing: Bool, _ done: @escaping (Result<PresetSlot, CameraProblem>) -> Void) { done(.success(slot)) }
    func deletePreset(_ slot: PresetSlot, _ done: @escaping (CameraProblem?) -> Void) { done(nil) }
}
#endif
