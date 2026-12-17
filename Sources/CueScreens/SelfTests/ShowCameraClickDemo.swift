// Development self-tests: compiled into debug builds only, never into a release.
#if DEBUG
import AppKit
import SwiftUI

/// CUESCREENS_CAMERACLICKDEMO=<dir> on a throwaway library: Show > Cameras with one pretend camera (ONVIF answered
/// in-process, its picture an RTSP stream on 127.0.0.1) and two scripted people in place of Vision, left open for 150
/// seconds so a person (or computer use) can click its picture. Its switch macro puts a made-up video input on
/// screen. Every screen's output is set to none first. Nothing is sent to a real camera. Every half second it writes
/// what happened to <dir>/state.json: the activity log, whether the camera is following, at what shot, whom (the
/// outline's middle), and whether it is on air. Quits by itself.
@MainActor
enum ShowCameraClickDemo {
    static func runIfAsked() {
        guard let path = ProcessInfo.processInfo.environment["CUESCREENS_CAMERACLICKDEMO"] else { return }
        let dir = URL(fileURLWithPath: path)
        Task { @MainActor in
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            let store = Store.shared, ui = UIState.shared, tracking = CameraTracking.shared
            store.editShow { s in for i in s.screens.indices { s.screens[i].output = .none } }
            ONVIFLink.sessionConfiguration = { PretendONVIFCamera.configuration() }
            PretendONVIFCamera.reset()
            CameraLinks.shared.factory = { cam in ONVIFLink(host: cam.host, port: UInt16(clamping: cam.port), login: { PretendONVIFCamera.login }) }
            let two = BugfixSelfTest.TwoPeople()
            CameraTracking.detectorForTests = { _ in two.people() }
            let pic = PretendRTSPCamera(codec: .h264, width: 1280, height: 720)
            _ = await pic.start()
            let macro = Macro(name: "Camera 1 shot", actions: [.playVideoInput(MediaRef(path: "camera:test:click-demo", kind: .camera, loop: true, muted: true))])
            store.editShow { s in
                s.cameraSettings.enabled = true
                s.macros.append(macro)
                s.addCamera(host: "127.0.0.1")
                s.cameras[0].name = "Camera 1"
                s.cameras[0].pictureStream = pic.url
                s.cameras[0].inputID = "camera:test:click-demo"
                s.cameras[0].switchMacroID = macro.id
            }
            let cam = store.show.cameras[0]
            ui.mode = .operate
            ui.showTab = .cameras
            if let w = NSApp.windows.first(where: { $0.title == TestCopy.mainWindowTitle }) { w.setContentSize(NSSize(width: 1500, height: 950)) }
            let end = Date().addingTimeInterval(150)
            while Date() < end {
                let st = tracking.states[cam.id]
                let r: [String: Any] = [
                    "following": st != nil, "shot": st?.size.word ?? "", "outlineMidX": st?.outline.map { Double($0.midX) } ?? -1,
                    "onAir": CameraOnAir.state(cam) == .onAir, "lastMacro": Live.shared.lastMacroID == macro.id,
                    "activity": Array(Live.shared.activity.suffix(15)),
                ]
                if let d = try? JSONSerialization.data(withJSONObject: r, options: [.prettyPrinted, .sortedKeys]) {
                    try? d.write(to: dir.appendingPathComponent("state.json"))
                }
                try? await Task.sleep(nanoseconds: 500_000_000)
            }
            tracking.resetForTests()
            pic.stop()
            exit(0)
        }
    }
}
#endif
