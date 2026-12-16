// Development self-tests: compiled into debug builds only, never into a release.
#if DEBUG
import AppKit
import SwiftUI

/// CUESCREENS_TRACKINGSHOTSTEST=<dir> on a throwaway library: Show > Cameras with Follow a person, against two pretend
/// cameras inside the app (ONVIF answered in-process, pictures from two RTSP streams on 127.0.0.1) and a scripted person
/// in place of Vision: before following, Camera 2 following on air (Waist, then Close, with the outline), can't see
/// them, stopped and why, and the tab locked by the Show profile. Every screen's output is set to none first. Nothing is
/// sent to a real camera. Quits when done. The pictures are video layers, which drawing a view into a bitmap leaves
/// out, so they show black here (the outline still shows).
@MainActor
enum CameraTrackingShots {
    static func runIfAsked() {
        guard let path = ProcessInfo.processInfo.environment["CUESCREENS_TRACKINGSHOTSTEST"] else { return }
        let dir = URL(fileURLWithPath: path)
        Task { @MainActor in
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            let store = Store.shared, ui = UIState.shared, live = Live.shared, tracking = CameraTracking.shared
            store.editShow { s in for i in s.screens.indices { s.screens[i].output = .none } }
            ONVIFLink.sessionConfiguration = { PretendONVIFCamera.configuration() }
            PretendONVIFCamera.reset()
            CameraLinks.shared.factory = { cam in ONVIFLink(host: cam.host, port: UInt16(clamping: cam.port), login: { PretendONVIFCamera.login }) }
            let script = BugfixSelfTest.ScriptedPeople()
            CameraTracking.detectorForTests = { _ in script.people() }
            CameraTracking.onSendForTests = { script.turning(pan: $0, tilt: $1, zoom: $2) }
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
            /// Camera 2's Follow a person row on its own, which the tab may have scrolled out of view.
            @MainActor func row(_ name: String, locked: Bool = false) {
                guard let c = store.show.cameras.last else { return }
                let size = NSSize(width: 360, height: 130)
                let host = NSHostingView(rootView: CameraFollowSlot(camera: c, onAir: true, locked: locked).padding(12)
                    .frame(width: size.width, height: size.height, alignment: .topLeading).background(Signal.bg).environment(\.colorScheme, .dark))
                host.frame = NSRect(origin: .zero, size: size)
                host.layoutSubtreeIfNeeded()
                guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { return }
                host.cacheDisplay(in: host.bounds, to: rep)
                try? rep.representation(using: .png, properties: [:])?.write(to: dir.appendingPathComponent(name + ".png"))
            }

            store.editShow { s in
                s.cameraSettings.enabled = true
                s.addCamera(host: "127.0.0.1"); s.addCamera(host: "localhost")
                s.cameras[0].name = "Camera 1"; s.cameras[1].name = "Camera 2"
                s.cameras[0].pictureStream = pic1.url; s.cameras[1].pictureStream = pic2.url
                s.cameras[0].inputID = "camera:test:track-shots-one"; s.cameras[1].inputID = "camera:test:track-shots-two"
                let c1 = s.cameras[0].id, c2 = s.cameras[1].id
                s.cameraPresets = [CameraPreset(cameraID: c1, slot: 1, name: "Wide"), CameraPreset(cameraID: c1, slot: 2, name: "Piano"),
                                   CameraPreset(cameraID: c2, slot: 3, name: "Pulpit"), CameraPreset(cameraID: c2, slot: 6, name: "Wide")]
            }
            let cam2 = store.show.cameras[1]
            live.playVideoInput(MediaRef(path: "camera:test:track-shots-two", kind: .camera, loop: true, muted: true))
            ui.mode = .operate
            ui.showTab = .cameras
            await shot("01-follow-ready", wait: 4)
            row("row-1-ready")

            // Camera 2, on air, follows the preacher: Waist, then Close.
            script.place(CGPoint(x: 0.55, y: 0.3))
            tracking.start(cam2.id, size: .waist, by: .forTests)
            script.walk(to: CGPoint(x: 0.3, y: 0.3), speed: 0.2)
            await shot("02-follow-waist-on-air", wait: 2.5)
            row("row-2-waist-on-air")
            tracking.start(cam2.id, size: .close, by: .forTests)
            await shot("03-follow-close", wait: 1.5)
            row("row-3-close")
            // They step out of the picture: held still.
            script.place(nil)
            await shot("04-follow-cant-see", wait: 1.5)
            row("row-4-cant-see")
            // Stop all camera movement ends it, and the card says so.
            script.place(CGPoint(x: 0.5, y: 0.3))
            _ = await BugfixSelfTest.presetWait(3) { tracking.states[cam2.id]?.phase == .following }
            CameraStopAll.run(source: "Show")
            await shot("05-follow-stopped", wait: 1)
            row("row-5-stopped")
            // Locked by the Show profile: Close, Waist and Full greyed; stopping still works.
            store.editShow { $0.showProfile.set(.cameras, .locked) }
            await shot("06-follow-locked", wait: 1)
            row("row-6-locked", locked: true)
            store.editShow { $0.showProfile.set(.cameras, .open) }
            tracking.resetForTests()
            live.stopVideoInput()
            pic1.stop(); pic2.stop()
            exit(0)
        }
    }
}
#endif
