// Development self-tests: compiled into debug builds only, never into a release.
#if DEBUG
import AppKit
import SwiftUI

/// CUESCREENS_CROSSEDCAMERASHOTSTEST=<dir> on a throwaway library: Show > Cameras with two pretend cameras whose
/// switch macros are crossed against their linked inputs (two identical capture dongles told apart only by number).
/// Camera 2 is on air; Camera 1's picture is double-clicked; the tab is drawn before, during the dissolve and after
/// it. The same view is kept from before the double-click and drawn again, as the operator window keeps it, so a
/// card that never redraws once the dissolve ends shows here. Then Camera 1's setup, with its input warning. Every
/// screen's output is set to none first; nothing is sent to a real camera. Quits when done. Pictures are a video
/// layer, which drawing a view into a bitmap leaves out, so they show black.
@MainActor
enum ShowCameraCrossedShots {
    static func runIfAsked() {
        guard let path = ProcessInfo.processInfo.environment["CUESCREENS_CROSSEDCAMERASHOTSTEST"] else { return }
        let dir = URL(fileURLWithPath: path)
        Task { @MainActor in
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            let store = Store.shared, ui = UIState.shared, live = Live.shared
            store.editShow { s in for i in s.screens.indices { s.screens[i].output = .none } }
            ONVIFLink.sessionConfiguration = { PretendONVIFCamera.configuration() }
            PretendONVIFCamera.reset()
            CameraLinks.shared.factory = { cam in ONVIFLink(host: cam.host, port: UInt16(clamping: cam.port), login: { PretendONVIFCamera.login }) }

            let one = "camera:test:crossed-shots-usb-video", two = "camera:test:crossed-shots-usb-video-2"
            func ref(_ p: String) -> MediaRef { MediaRef(path: p, kind: .camera, loop: true, muted: true) }
            let m1 = Macro(name: "Camera 1", actions: [.playVideoInput(ref(two))])
            let m2 = Macro(name: "Camera 2", actions: [.playVideoInput(ref(one))])
            var c1 = Camera(name: "Camera 1", host: "127.0.0.1", port: 8080, inputID: one); c1.switchMacroID = m1.id
            var c2 = Camera(name: "Camera 2", host: "127.0.0.1", port: 8081, inputID: two); c2.switchMacroID = m2.id
            store.editShow { s in
                s.cameraSettings.enabled = true
                s.mediaTransition = Transition(kind: .dissolve, duration: 1)
                s.macros += [m1, m2]
                s.cameras = [c1, c2]
                s.cameraPresets = [CameraPreset(cameraID: c1.id, slot: 1), CameraPreset(cameraID: c1.id, slot: 2),
                                   CameraPreset(cameraID: c2.id, slot: 1), CameraPreset(cameraID: c2.id, slot: 2)]
            }
            CameraLinks.shared.sync()
            ui.mode = .operate
            ui.showTab = .cameras
            _ = await BugfixSelfTest.presetWait(6) { CameraLinks.shared.status[c1.id]?.online == true && CameraLinks.shared.status[c2.id]?.online == true }

            func host<V: View>(_ v: V, _ size: NSSize) -> NSHostingView<AnyView> {
                let h = NSHostingView(rootView: AnyView(v.frame(width: size.width, height: size.height, alignment: .topLeading)
                    .background(Signal.surface).environment(\.colorScheme, .dark)))
                h.frame = NSRect(origin: .zero, size: size)
                return h
            }
            func draw(_ h: NSView, _ name: String) async {
                h.layoutSubtreeIfNeeded()
                try? await Task.sleep(nanoseconds: 200_000_000)
                h.layoutSubtreeIfNeeded()
                guard let rep = h.bitmapImageRepForCachingDisplay(in: h.bounds) else { return }
                h.cacheDisplay(in: h.bounds, to: rep)
                try? rep.representation(using: .png, properties: [:])?.write(to: dir.appendingPathComponent(name + ".png"))
            }
            let tabSize = NSSize(width: 380, height: 640)

            // Camera 2 on air by its own macro.
            live.perform(.macro(m2.id), source: "test")
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            let kept = host(ShowCamerasTab(), tabSize)
            await draw(kept, "01-before-camera2-on-air")

            // Double-click Camera 1.
            _ = CameraPictureClickLayer.double(c1.id)
            try? await Task.sleep(nanoseconds: 250_000_000)
            await draw(kept, "02-during-dissolve")

            // Well after the dissolve: the same view, drawn again as it stands, and a fresh one.
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            await draw(kept, "03-after-dissolve-same-view")
            await draw(host(ShowCamerasTab(), tabSize), "04-after-dissolve-fresh-view")

            // Camera 1's setup in Edit > Cameras.
            if let c = store.show.camera(c1.id) {
                await draw(host(ScrollView { CameraSetupInspector(camera: c).padding(14) }, NSSize(width: 300, height: 560)), "05-setup-camera1")
            }
            live.stopVideoInput()
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            exit(0)
        }
    }
}
#endif
