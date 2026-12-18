// Development self-tests: compiled into debug builds only, never into a release.
#if DEBUG
import AppKit
import SwiftUI

/// CUESCREENS_SHOWCAMERACARDSHOTSTEST=<dir> on a throwaway library: Show > Cameras with one pretend camera (ONVIF
/// answered in-process, its picture an RTSP stream on 127.0.0.1, a scripted person in place of Vision), drawn on its
/// own at the right column's width in every state of the card: ready, moving to a preset, at a preset, following at
/// each shot, can't see them, no one found, not answering, practice on, on air, locked by the Show profile, and a
/// second camera mid-dissolve (only the incoming one marked On air) and after it. Every
/// screen's output is set to none first. Nothing is sent to a real camera. Quits when done. The picture is a video
/// layer, which drawing a view into a bitmap leaves out, so it shows black here (the followed person's outline shows).
@MainActor
enum ShowCameraCardShots {
    static func runIfAsked() {
        guard let path = ProcessInfo.processInfo.environment["CUESCREENS_SHOWCAMERACARDSHOTSTEST"] else { return }
        let dir = URL(fileURLWithPath: path)
        Task { @MainActor in
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            let store = Store.shared, ui = UIState.shared, live = Live.shared, tracking = CameraTracking.shared, cues = CameraCues.shared
            store.editShow { s in for i in s.screens.indices { s.screens[i].output = .none } }
            ONVIFLink.sessionConfiguration = { PretendONVIFCamera.configuration() }
            PretendONVIFCamera.reset(presetTokens: ["0", "1", "2", "3", "4", "5", "6", "7", "8", "9", "31"])
            CameraLinks.shared.factory = { cam in ONVIFLink(host: cam.host, port: UInt16(clamping: cam.port), login: { PretendONVIFCamera.login }) }
            cues.switchHook = { _ in }
            let script = BugfixSelfTest.ScriptedPeople()
            CameraTracking.detectorForTests = { _ in script.people() }
            CameraTracking.onSendForTests = { script.turning(pan: $0, tilt: $1, zoom: $2) }
            CameraTracking.endIfNoOneAfter = 1.5
            let pic = PretendRTSPCamera(codec: .h264, width: 1280, height: 720)
            _ = await pic.start()

            store.editShow { s in
                s.cameraSettings.enabled = true
                s.addCamera(host: "127.0.0.1")
                s.cameras[0].name = "Camera 1"
                s.cameras[0].pictureStream = pic.url
                s.cameras[0].inputID = "camera:test:card-shots-one"
                s.cameraPresets = [CameraPreset(cameraID: s.cameras[0].id, slot: 1, travelSeconds: 6)]
            }
            let cam = store.show.cameras[0]
            ui.mode = .operate
            ui.showTab = .cameras
            _ = await BugfixSelfTest.presetWait(6) { CameraLinks.shared.status[cam.id]?.online == true }

            @MainActor func card(_ name: String, wait: Double = 1, locked: Bool = false, height: CGFloat = 470) async {
                try? await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000))
                let size = NSSize(width: 380, height: height)
                let host = NSHostingView(rootView: ShowCamerasTab(locked: locked)
                    .frame(width: size.width, height: size.height, alignment: .topLeading)
                    .background(Signal.surface).environment(\.colorScheme, .dark))
                host.frame = NSRect(origin: .zero, size: size)
                host.layoutSubtreeIfNeeded()
                try? await Task.sleep(nanoseconds: 300_000_000)
                host.layoutSubtreeIfNeeded()
                guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { return }
                host.cacheDisplay(in: host.bounds, to: rep)
                try? rep.representation(using: .png, properties: [:])?.write(to: dir.appendingPathComponent(name + ".png"))
            }

            await card("01-ready")
            cues.run(camera: cam.id, preset: 1, thenSwitch: false, after: nil, source: "Show")
            await card("02-moving-to-preset", wait: 1.5)
            await card("03-at-preset", wait: 6)

            script.place(CGPoint(x: 0.5, y: 0.3))
            tracking.start(cam.id, size: .close, by: .forTests)
            _ = await BugfixSelfTest.presetWait(3) { tracking.states[cam.id]?.phase == .following }
            await card("04-following-close")
            tracking.start(cam.id, size: .waist, by: .forTests)
            await card("05-following-waist")
            tracking.start(cam.id, size: .full, by: .forTests)
            await card("06-following-full")
            script.place(nil)
            await card("07-cant-see-them", wait: 1.5)
            tracking.stop(cam.id, why: "test")
            tracking.start(cam.id, size: .waist, by: .forTests)
            await card("08-no-one-found", wait: 2.5)

            PretendONVIFCamera.with { PretendONVIFCamera.silent = true }
            CameraLinks.shared.restart(cam.id)
            await card("09-not-answering", wait: 6)
            PretendONVIFCamera.with { PretendONVIFCamera.silent = false }
            CameraLinks.shared.restart(cam.id)
            _ = await BugfixSelfTest.presetWait(6) { CameraLinks.shared.status[cam.id]?.online == true }

            store.editShow { $0.cameraSettings.practice = true }
            await card("10-practice-on", wait: 7)
            store.editShow { $0.cameraSettings.practice = false }

            live.playVideoInput(MediaRef(path: "camera:test:card-shots-one", kind: .camera, loop: true, muted: true))
            script.place(CGPoint(x: 0.5, y: 0.3))
            _ = await BugfixSelfTest.presetWait(3) { CameraOnAir.state(cam) == .onAir }
            tracking.start(cam.id, size: .waist, by: .forTests)
            _ = await BugfixSelfTest.presetWait(3) { tracking.states[cam.id]?.phase == .following }
            await card("11-on-air-following")
            await card("12-locked", locked: true, height: 560)
            tracking.resetForTests()

            // A second camera, and a long dissolve to it: from its first frame only Camera 2 shows On air.
            store.editShow { s in
                s.addCamera(host: "127.0.0.1")
                s.cameras[1].name = "Camera 2"
                s.cameras[1].inputID = "camera:test:card-shots-two"
                s.mediaTransition = Transition(kind: .dissolve, duration: 4)
            }
            try? await Task.sleep(nanoseconds: 1_000_000_000)
            live.playVideoInput(MediaRef(path: "camera:test:card-shots-two", kind: .camera, loop: true, muted: true))
            // The two shots look alike by design (only the incoming camera is marked either way), so what was
            // leaving when each was taken goes in a note beside them.
            var notes: [String] = []
            @MainActor func note(_ name: String) {
                let cams = store.show.cameras
                let leaving = cams.filter { CameraOnAir.isLeaving($0) }.map(\.name)
                notes.append("\(name): on air \(CameraOnAir.onAir().map(\.name)), leaving \(leaving)")
            }
            await card("13-dissolve-only-incoming-on-air", wait: 0.2, height: 1020)
            note("13-dissolve-only-incoming-on-air")
            await card("14-after-dissolve", wait: 4.5, height: 1020)
            note("14-after-dissolve")
            try? notes.joined(separator: "\n").write(to: dir.appendingPathComponent("13-14-states.txt"), atomically: true, encoding: .utf8)
            live.stopVideoInput()
            pic.stop()
            exit(0)
        }
    }
}
#endif
