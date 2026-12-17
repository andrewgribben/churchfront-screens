// Development self-tests: compiled into debug builds only, never into a release.
#if DEBUG
import AppKit
import SwiftUI

/// CUESCREENS_CAMERATABSHOTSTEST=<dir> on a throwaway library: the operator window on Edit > Cameras with two
/// pretend cameras inside the app (ONVIF answered in-process, pictures from two RTSP streams on 127.0.0.1), Camera 1
/// on air through a made-up video input, then Camera 2 picked, its picture taking the arrow keys, focus by hand, the
/// tab with no cameras, and Settings, Video inputs. Every screen's output is set to none first. Nothing is sent to a
/// real camera. Quits when done. The camera pictures are video layers, which drawing a view into a bitmap leaves
/// out, so they show black here; CAMERAPICTURES checks the pictures themselves.
@MainActor
enum CamerasTabShots {
    static func runIfAsked() {
        guard let path = ProcessInfo.processInfo.environment["CUESCREENS_CAMERATABSHOTSTEST"] else { return }
        let dir = URL(fileURLWithPath: path)
        Task { @MainActor in
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            let store = Store.shared, ui = UIState.shared, live = Live.shared, tab = CamerasTabState.shared
            store.editShow { s in for i in s.screens.indices { s.screens[i].output = .none } }
            ONVIFLink.sessionConfiguration = { PretendONVIFCamera.configuration() }
            PretendONVIFCamera.reset()
            CameraLinks.shared.factory = { cam in ONVIFLink(host: cam.host, port: UInt16(clamping: cam.port), login: { PretendONVIFCamera.login }) }
            let pic1 = PretendRTSPCamera(codec: .h264, width: 1280, height: 720), pic2 = PretendRTSPCamera(codec: .h264, width: 1280, height: 720)
            _ = await pic1.start(); _ = await pic2.start()
            pic1.setColor(r: 70, g: 96, b: 120); pic2.setColor(r: 120, g: 98, b: 70)
            let size = NSSize(width: 1800, height: 1060)
            if let w = NSApp.windows.first(where: { $0.title == TestCopy.mainWindowTitle }) { w.setContentSize(size) }
            @MainActor func shot(_ name: String, wait: Double = 2) async {
                try? await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000))
                guard let w = NSApp.windows.first(where: { $0.title == TestCopy.mainWindowTitle }), let v = w.contentView,
                      let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds) else { return }
                v.cacheDisplay(in: v.bounds, to: rep)
                try? rep.representation(using: .png, properties: [:])?.write(to: dir.appendingPathComponent(name + ".png"))
            }

            // Camera control on, no cameras yet.
            store.editShow { $0.cameraSettings.enabled = true; $0.cameras = [] }
            ui.mode = .program
            ui.editTab = .cameras
            await shot("01-edit-cameras-no-cameras")

            store.editShow { s in
                if !s.macros.contains(where: { $0.name == "Camera 1" }) { s.macros += [Macro(name: "Camera 1"), Macro(name: "Camera 2")] }
                s.addCamera(host: "127.0.0.1"); s.addCamera(host: "localhost")
                s.cameras[0].pictureStream = pic1.url; s.cameras[1].pictureStream = pic2.url
                s.cameras[0].inputID = "camera:test:shots-one"; s.cameras[1].inputID = "camera:test:shots-two"
            }
            CameraLogin.save(store.show.cameras[0].id, user: "admin", password: "not-a-real-password")
            live.playVideoInput(MediaRef(path: "camera:test:shots-one", kind: .camera, loop: true, muted: true))
            tab.pick(store.show.cameras[0].id)
            await shot("02-edit-cameras-camera1-on-air", wait: 5)
            tab.pick(store.show.cameras[1].id)
            await shot("03-edit-cameras-camera2-free", wait: 3)
            tab.focusPicture = true
            await shot("04-edit-cameras-picture-takes-keys", wait: 1)
            tab.focusPicture = false
            tab.autoFocus[store.show.cameras[1].id] = false
            await shot("05-edit-cameras-focus-by-hand", wait: 1)
            // A camera that doesn't answer.
            PretendONVIFCamera.with { PretendONVIFCamera.silent = true }
            CameraLinks.shared.restart(store.show.cameras[1].id)
            await shot("06-edit-cameras-not-answering", wait: 6)
            PretendONVIFCamera.with { PretendONVIFCamera.silent = false }

            // Practice: the switch on, what would have been sent, and the strip across the window in Edit and Show.
            let first = store.show.cameras[0].id
            store.editShow { $0.cameraSettings.practice = true }
            tab.pick(first)
            try? await Task.sleep(nanoseconds: 1_000_000_000)
            CameraMotion.drive(first, pan: -1, tilt: 0)
            CameraMotion.stop(first)
            CameraMotion.home(first)
            store.editShow { $0.editCameraPreset(first, slot: 2) { $0.name = "Piano" } }
            await CameraPresetActions.shared.recall(first, slot: 2)
            await shot("08-edit-cameras-practice", wait: 2)
            ui.mode = .operate
            await shot("09-show-practice-strip", wait: 2)
            ui.mode = .program
            store.editShow { $0.cameraSettings.practice = false }

            // Settings, Video inputs: only the switch now.
            UserDefaults.standard.set(SettingsView.Page.cameras.rawValue, forKey: "settingsPage")
            let w = NSWindow(contentRect: NSRect(origin: CGPoint(x: 60, y: 60), size: CGSize(width: 1400, height: 1100)), styleMask: [.titled, .resizable], backing: .buffered, defer: false)
            w.isReleasedWhenClosed = false
            w.contentView = NSHostingView(rootView: SettingsView().preferredColorScheme(.dark))
            w.orderFront(nil)
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            if let v = w.contentView, let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds) {
                v.cacheDisplay(in: v.bounds, to: rep)
                try? rep.representation(using: .png, properties: [:])?.write(to: dir.appendingPathComponent("07-settings-video-inputs-switch-only.png"))
            }
            w.close()
            live.stopVideoInput()
            pic1.stop(); pic2.stop()
            exit(0)
        }
    }
}
#endif
