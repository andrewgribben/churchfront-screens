// Development self-tests: compiled into debug builds only, never into a release.
#if DEBUG
import AppKit
import SwiftUI

/// CUESCREENS_SHOWCAMERASSHOTSTEST=<dir> on a throwaway library: the operator window in Show mode on the Cameras tab,
/// with two pretend cameras inside the app (ONVIF answered in-process, pictures from two RTSP streams on 127.0.0.1):
/// Camera 2 on air through a made-up video input, Camera 1 on its way to a preset with a switch waiting, a camera at
/// a preset, the tab locked by the Show profile, a camera that doesn't answer, and no cameras. Every screen's output
/// is set to none first. Nothing is sent to a real camera. Quits when done. The pictures are video layers, which drawing a view into a bitmap leaves out, so they show black here.
@MainActor
enum ShowCamerasShots {
    static func runIfAsked() {
        guard let path = ProcessInfo.processInfo.environment["CUESCREENS_SHOWCAMERASSHOTSTEST"] else { return }
        let dir = URL(fileURLWithPath: path)
        Task { @MainActor in
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            let store = Store.shared, ui = UIState.shared, live = Live.shared, cues = CameraCues.shared
            store.editShow { s in for i in s.screens.indices { s.screens[i].output = .none } }
            ONVIFLink.sessionConfiguration = { PretendONVIFCamera.configuration() }
            PretendONVIFCamera.reset()
            CameraLinks.shared.factory = { cam in ONVIFLink(host: cam.host, port: UInt16(clamping: cam.port), login: { PretendONVIFCamera.login }) }
            cues.switchHook = { _ in }   // the waiting switch counts down but switches nothing
            let pic1 = PretendRTSPCamera(codec: .h264, width: 1280, height: 720), pic2 = PretendRTSPCamera(codec: .h264, width: 1280, height: 720)
            _ = await pic1.start(); _ = await pic2.start()
            let size = NSSize(width: 1800, height: 1060)
            if let w = NSApp.windows.first(where: { $0.title == TestCopy.mainWindowTitle }) { w.setContentSize(size) }
            @MainActor func shot(_ name: String, wait: Double = 2) async {
                try? await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000))
                guard let w = NSApp.windows.first(where: { $0.title == TestCopy.mainWindowTitle }), let v = w.contentView,
                      let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds) else { return }
                v.cacheDisplay(in: v.bounds, to: rep)
                try? rep.representation(using: .png, properties: [:])?.write(to: dir.appendingPathComponent(name + ".png"))
            }

            store.editShow { s in
                s.cameraSettings.enabled = true
                s.addCamera(host: "127.0.0.1"); s.addCamera(host: "localhost")
                s.cameras[0].name = "Camera 1"; s.cameras[1].name = "Camera 2"
                s.cameras[0].pictureStream = pic1.url; s.cameras[1].pictureStream = pic2.url
                s.cameras[0].inputID = "camera:test:show-shots-one"; s.cameras[1].inputID = "camera:test:show-shots-two"
                let c1 = s.cameras[0].id, c2 = s.cameras[1].id
                s.cameraPresets = [CameraPreset(cameraID: c1, slot: 1, name: "Wide"), CameraPreset(cameraID: c1, slot: 2, name: "Piano"),
                                   CameraPreset(cameraID: c1, slot: 4, name: "Band"), CameraPreset(cameraID: c1, slot: 5, name: "Baptism"),
                                   CameraPreset(cameraID: c2, slot: 3, name: "Pulpit"), CameraPreset(cameraID: c2, slot: 6, name: "Wide"),
                                   CameraPreset(cameraID: c2, slot: 7, name: "Band left")]
            }
            let cam1 = store.show.cameras[0], cam2 = store.show.cameras[1]
            live.playVideoInput(MediaRef(path: "camera:test:show-shots-two", kind: .camera, loop: true, muted: true))
            ui.mode = .operate
            ui.showTab = .cameras
            await shot("01-show-cameras-connecting", wait: 1)

            // Camera 1 on its way to Piano, switching in a few seconds; Camera 2 on air.
            cues.run(camera: cam1.id, preset: 2, thenSwitch: true, after: 8, source: "Show")
            await shot("02-show-cameras-going-on-air-in", wait: 5)
            // Camera 1 at Piano; Camera 2 sent to Pulpit while on air.
            CameraCues.shared.cancelSwitches("Shots")
            cues.run(camera: cam2.id, preset: 3, thenSwitch: false, after: nil, source: "Show")
            await shot("03-show-cameras-at-preset", wait: 2.5)
            // Locked by the Show profile: presets greyed, Stop all camera movement still there.
            store.editShow { $0.showProfile.set(.cameras, .locked) }
            await shot("04-show-cameras-locked", wait: 1)
            store.editShow { $0.showProfile.set(.cameras, .open) }
            // A camera that doesn't answer.
            PretendONVIFCamera.with { PretendONVIFCamera.silent = true }
            CameraLinks.shared.restart(cam1.id)
            await shot("05-show-cameras-not-answering", wait: 6)
            PretendONVIFCamera.with { PretendONVIFCamera.silent = false }
            // The other tabs beside it: Cameras dragged first.
            ui.showTabOrder = TabOrder.move(.cameras, onto: .messages, in: ui.showTabOrder)
            await shot("06-show-cameras-tab-moved-first", wait: 1)
            ui.showTabOrder = UIState.ShowTab.allCases
            // No cameras yet.
            store.editShow { $0.cameras = [] }
            await shot("07-show-cameras-no-cameras", wait: 1)
            live.stopVideoInput()
            pic1.stop(); pic2.stop()
            exit(0)
        }
    }
}
#endif
