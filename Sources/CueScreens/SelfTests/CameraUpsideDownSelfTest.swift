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
