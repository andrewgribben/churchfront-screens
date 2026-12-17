// Development self-tests: compiled into debug builds only, never into a release.
#if DEBUG
import Foundation

/// Camera setup (Settings, Video inputs, Camera control), part of the bugfix suite: the cameras kept in show.json,
/// the on/off switch only the operator turns on, logins in the Keychain and never in the library or the connector,
/// and which camera is on air from its linked video input. The made-up "test:" capture devices are never opened, and
/// no camera is contacted: nothing here sends anything to a camera.
extension BugfixSelfTest {
    @MainActor static func cameraSetup(_ check: (String, Bool) -> Void) async {
        let store = Store.shared, live = Live.shared
        let wasShow = store.show
        defer { live.perform(.clearAll, source: "test"); live.stopVideoInput(); store.editShow { $0 = wasShow } }
        func run(_ tool: String, _ input: [String: Any], yes: Bool = true) async -> AssistantTools.Outcome {
            await AssistantTools.run(tool, input, confirm: { _ in yes })
        }
        func json(_ s: String) -> [String: Any] { (try? JSONSerialization.jsonObject(with: Data(s.utf8))) as? [String: Any] ?? [:] }

        // A new library: camera control off, no cameras. An older show.json without the keys reads the same.
        let fresh = ShowConfig()
        check("cameras.newLibraryOff", !fresh.cameraSettings.enabled && fresh.cameras.isEmpty)
        let old = try? JSONDecoder().decode(ShowConfig.self, from: Data("{}".utf8))
        check("cameras.oldShowOff", old?.cameraSettings.enabled == false && old?.cameras.isEmpty == true)

        // A stored camera reads leniently: numbers out of range are brought back in, and the address loses a
        // scheme, port, path or login pasted with it.
        let odd = #"{"cameras":[{"id":"6B0D8E4C-1D5E-4C5A-9A51-1E7B9F3C2A10","name":"  ","host":" http://admin:pw@192.0.2.20:8080/onvif ","port":0,"travelSeconds":99,"speed":-1,"inputID":""}]}"#
        let c0 = (try? JSONDecoder().decode(ShowConfig.self, from: Data(odd.utf8)))?.cameras.first
        check("cameras.decodeSettles", c0?.name == "Camera" && c0?.host == "192.0.2.20" && c0?.port == Camera.defaultPort
              && c0?.travelSeconds == Camera.travelRange.upperBound && c0?.speed == Camera.speedRange.lowerBound && c0?.inputID == nil)
        check("cameras.defaults", Camera().travelSeconds == 1 && Camera().port == 8080 && Camera().speed == 0.4
              && Camera(host: "192.0.2.20").pictureURL?.absoluteString == "rtsp://192.0.2.20:554/live/av1"
              && Camera(host: "192.0.2.20", pictureStream: "rtsp://192.0.2.20:554/live/av0").pictureURL?.absoluteString == "rtsp://192.0.2.20:554/live/av0")

        // Adding: Camera 1, Camera 2, each linked to the macro already named after it.
        let m1 = Macro(name: "Camera 1"), m2 = Macro(name: "Camera 2")
        store.editShow { s in
            s.cameras = []; s.cameraSettings.enabled = false
            s.macros += [m1, m2]
            s.addCamera(host: "192.0.2.20"); s.addCamera(host: "192.0.2.21")
        }
        var cams = store.show.cameras
        check("cameras.add", cams.map(\.name) == ["Camera 1", "Camera 2"] && cams.map(\.switchMacroID) == [m1.id, m2.id])
        var renamedShow = store.show
        renamedShow.cameras[0].name = "Pulpit"
        check("cameras.changeNamed", ChangeEntry.describe(store.show, renamedShow) == "Changed cameras")

        // Each camera has its own video input; a deleted switch macro is unlinked.
        let in1 = "camera:test:ptz-one", in2 = "camera:test:ptz-two"
        store.editShow { s in s.cameras[0].inputID = in1; s.cameras[1].inputID = in1 }
        check("cameras.oneInputEach", store.show.cameras[0].inputID == in1 && store.show.cameras[1].inputID == nil)
        store.editShow { s in s.cameras[1].inputID = in2; s.macros.removeAll { $0.id == m2.id } }
        cams = store.show.cameras
        check("cameras.macroUnlinked", cams[1].switchMacroID == nil && cams[0].switchMacroID == m1.id)

        // The login: in the Keychain (a self-test run keeps it in memory), never in show.json or what Claude reads.
        let secret = "selftest-camera-pw-\(UUID().uuidString.prefix(6))"
        CameraLogin.save(cams[0].id, user: "ptzadmin", password: secret)
        let loaded = CameraLogin.load(cams[0].id)
        check("cameras.loginSaved", CameraLogin.isSaved(cams[0].id) && loaded?.user == "ptzadmin" && loaded?.password == secret
              && !CameraLogin.isSaved(cams[1].id))
        // Kept exactly as typed: spaces at either end of the password or user name stay; an empty password is refused
        // with a plain reason and nothing is saved.
        let spaced = CameraLogin.save(cams[1].id, user: " cam user", password: "pass word ")
        let spacedBack = CameraLogin.load(cams[1].id)
        check("cameras.loginExact", spaced == nil && spacedBack?.user == " cam user" && spacedBack?.password == "pass word ")
        CameraLogin.clear(cams[1].id)
        let empty = CameraLogin.save(cams[1].id, user: "admin", password: "")
        check("cameras.loginEmptyPasswordRefused", empty?.contains("password") == true && !CameraLogin.isSaved(cams[1].id)
              && CameraLogin.load(cams[1].id) == nil && CameraLogin.save(cams[1].id, user: "  ", password: "x") != nil)
        let file = String(data: (try? JSONEncoder().encode(store.show)) ?? Data(), encoding: .utf8) ?? ""
        check("cameras.loginNotInShow", !file.isEmpty && !file.contains(secret) && !file.contains("ptzadmin"))

        // get_cameras: listed, reads only, says the login is saved but never what it is.
        check("cameras.tool.listed", AssistantTools.listed.contains { $0["name"] as? String == "get_cameras" })
        let off = await run("get_cameras", [:])
        check("cameras.tool.off", !off.isError && json(off.text)["enabled"] as? Bool == false && off.text.contains("Settings, Video inputs"))
        store.editShow { $0.cameraSettings.enabled = true }
        let got = await run("get_cameras", [:])
        let rows = json(got.text)["cameras"] as? [[String: Any]] ?? []
        check("cameras.tool.report", !got.isError && rows.count == 2 && rows.first?["login_saved"] as? Bool == true
              && rows.last?["login_saved"] as? Bool == false && rows.first?["switch_macro"] as? String == "Camera 1"
              && rows.first?["address"] as? String == "192.0.2.20")
        check("cameras.tool.noLogin", !got.text.contains(secret) && !got.text.contains("ptzadmin"))
        let objText = await run("get_object", ["kind": "camera", "id": "Camera 1"])
        check("cameras.object.noLogin", !objText.isError && !objText.text.contains(secret) && objText.text.contains("192.0.2.20"))
        CameraLogin.clear(cams[0].id)
        check("cameras.loginCleared", !CameraLogin.isSaved(cams[0].id) && CameraLogin.load(cams[0].id) == nil)

        // On air from the linked video input: on the video input layer of an enabled audience screen.
        live.perform(.clearAll, source: "test")
        live.stopVideoInput()
        try? await Task.sleep(nanoseconds: 1_200_000_000)              // anything leaving has faded
        let screen = ScreenConfig(name: "Cameras Selftest Stream", enabled: true)
        store.editShow { s in
            s.screens.append(screen)
            if let li = s.looks.firstIndex(where: { $0.id == s.lookID }) {
                s.looks[li].screens[screen.id] = ScreenLook(layers: [.videoInput, .media, .slide, .announcements, .props])
            }
            s.cameras.append(Camera(name: "Camera 3", host: "192.0.2.22"))     // no video input picked
        }
        cams = store.show.cameras
        check("cameras.onAir.noneYet", CameraOnAir.state(cams[0]) == .free && CameraOnAir.state(cams[1]) == .free
              && CameraOnAir.state(cams[2]) == .noInput && CameraOnAir.state(cams[2]).treatAsOnAir)
        live.playVideoInput(MediaRef(path: in1, kind: .camera, loop: true, muted: true))
        check("cameras.onAir.videoInput", CameraOnAir.state(cams[0]) == .onAir && CameraOnAir.state(cams[1]) == .free
              && CameraOnAir.onAir().map(\.id) == [cams[0].id])
        let now = ConnectorTools.now()["cameras"] as? [String: Any]
        check("cameras.getNow", now?["on_air"] as? [String] == ["Camera 1"] && now?["not_known"] as? [String] == ["Camera 3"])

        // A dissolve to Camera 2: only Camera 2 is on air from the first frame, everywhere it is read; Camera 1 is
        // quietly leaving until the fade ends, then not.
        func getCameras() -> [String: String] {
            let rows = CameraTools.report()["cameras"] as? [[String: Any]] ?? []
            return Dictionary(uniqueKeysWithValues: rows.compactMap { o in (o["name"] as? String).map { ($0, o["on_air"] as? String ?? "") } })
        }
        let wasTransition = store.show.mediaTransition
        store.editShow { $0.mediaTransition = Transition(kind: .dissolve, duration: 0.8) }
        live.playVideoInput(MediaRef(path: in2, kind: .camera, loop: true, muted: true))
        let dissolveNow = ConnectorTools.now()["cameras"] as? [String: Any]
        let dissolveCams = getCameras()
        check("cameras.dissolve.onlyIncoming", CameraOnAir.state(cams[0]) == .free && CameraOnAir.state(cams[1]) == .onAir
              && CameraOnAir.onAir().map(\.id) == [cams[1].id])
        check("cameras.dissolve.getNow", dissolveNow?["on_air"] as? [String] == ["Camera 2"])
        check("cameras.dissolve.getCameras", dissolveCams["Camera 1"] == "free" && dissolveCams["Camera 2"] == "on air")
        check("cameras.dissolve.outgoingLeaving", CameraOnAir.isLeaving(cams[0]) && !CameraOnAir.isLeaving(cams[1])
              && CameraOnAir.leavingUntil(cams[0]).map { $0 > Date() } == true)
        try? await Task.sleep(nanoseconds: UInt64((CameraOnAir.fadeSeconds + 0.5) * 1_000_000_000))
        check("cameras.dissolve.leftAtFadeEnd", CameraOnAir.state(cams[0]) == .free && CameraOnAir.state(cams[1]) == .onAir
              && !CameraOnAir.isLeaving(cams[0]) && CameraOnAir.leaving.isEmpty)

        // A quick back-and-forth mid-dissolve (2 to 1 to 2): only the camera up last is on air, only the one it
        // replaced is leaving, and nothing is left leaving once the fades are over.
        live.playVideoInput(MediaRef(path: in1, kind: .camera, loop: true, muted: true))
        try? await Task.sleep(nanoseconds: 200_000_000)
        live.playVideoInput(MediaRef(path: in2, kind: .camera, loop: true, muted: true))
        let quickNow = ConnectorTools.now()["cameras"] as? [String: Any]
        check("cameras.quickSwitch.onlyLast", CameraOnAir.state(cams[1]) == .onAir && CameraOnAir.state(cams[0]) == .free
              && quickNow?["on_air"] as? [String] == ["Camera 2"])
        check("cameras.quickSwitch.leaving", CameraOnAir.isLeaving(cams[0]) && !CameraOnAir.isLeaving(cams[1]))
        try? await Task.sleep(nanoseconds: UInt64((CameraOnAir.fadeSeconds + 0.5) * 1_000_000_000))
        check("cameras.quickSwitch.clears", !CameraOnAir.isLeaving(cams[0]) && !CameraOnAir.isLeaving(cams[1]) && CameraOnAir.leaving.isEmpty)

        // A cut: the old camera is gone at once, so it is neither on air nor leaving.
        store.editShow { $0.mediaTransition = Transition(kind: .cut, duration: 0) }
        live.playVideoInput(MediaRef(path: in1, kind: .camera, loop: true, muted: true))
        let cutCams = getCameras()
        check("cameras.cut.onlyIncoming", CameraOnAir.state(cams[0]) == .onAir && CameraOnAir.state(cams[1]) == .free
              && cutCams["Camera 1"] == "on air" && cutCams["Camera 2"] == "free")
        check("cameras.cut.notLeaving", Live.shared.mediaOverlap == 0 && !CameraOnAir.isLeaving(cams[1]))
        live.playVideoInput(MediaRef(path: in2, kind: .camera, loop: true, muted: true))
        store.editShow { $0.mediaTransition = wasTransition }
        try? await Task.sleep(nanoseconds: UInt64((CameraOnAir.fadeSeconds + 0.5) * 1_000_000_000))
        check("cameras.onAir.faded", CameraOnAir.state(cams[0]) == .free && CameraOnAir.state(cams[1]) == .onAir)

        // On the media layer too, and in a prop that is up.
        live.stopVideoInput()
        live.playMedia(MediaRef(path: in1, kind: .camera, loop: true, muted: true))
        check("cameras.onAir.media", CameraOnAir.state(cams[0]) == .onAir)
        live.stopMedia()
        try? await Task.sleep(nanoseconds: UInt64((CameraOnAir.fadeSeconds + 0.5) * 1_000_000_000))
        check("cameras.onAir.allFree", CameraOnAir.state(cams[0]) == .free && CameraOnAir.state(cams[1]) == .free)
        let pip = MediaProps.prop(from: MediaRef(path: in2, kind: .camera, loop: true, muted: true), size: nil, name: "Cameras Selftest PiP")
        store.editShow { $0.props.append(pip) }
        live.props.insert(pip.id)
        check("cameras.onAir.prop", CameraOnAir.state(cams[1]) == .onAir)
        // A prop taken down keeps showing while it fades out: not on air, but leaving until the fade ends.
        live.props.remove(pip.id)
        check("cameras.onAir.propFading", CameraOnAir.state(cams[1]) == .free && CameraOnAir.isLeaving(cams[1]))
        try? await Task.sleep(nanoseconds: UInt64((CameraOnAir.fadeSeconds + 0.5) * 1_000_000_000))
        check("cameras.onAir.propGone", CameraOnAir.state(cams[1]) == .free && !CameraOnAir.isLeaving(cams[1]))

        // Inside the slide layer: a picture-in-picture box, a shape filled with the camera, the theme's background.
        let cam1 = MediaRef(path: in1, kind: .camera, loop: true, muted: true), cam2 = MediaRef(path: in2, kind: .camera, loop: true, muted: true)
        var box = MediaProps.prop(from: cam1, size: nil).elements[0]
        box.id = UUID()
        var shape = box
        shape.id = UUID(); shape.kind = .shape; shape.media = nil; shape.source = .media(cam2)
        var words = Slide.text("Welcome")
        words.elements.append(box)
        var shaped = Slide.text("Notices")
        shaped.elements.append(shape)
        let camTheme = Theme(name: "Cameras Selftest Theme", media: cam1)
        let pres = Presentation(name: "Cameras Selftest Slides", kind: .song,
                                groups: [SlideGroup(name: "Verse 1", color: .white, slides: [words, shaped, .text("Plain")])])
        var themed = Presentation(name: "Cameras Selftest Themed", kind: .song, groups: [SlideGroup(name: "Verse 1", color: .white, slides: [.text("Themed")])])
        themed.themeID = camTheme.id
        store.editShow { $0.themes.append(camTheme) }
        store.update(pres); store.update(themed)
        func waitFade() async { try? await Task.sleep(nanoseconds: UInt64((CameraOnAir.fadeSeconds + 0.5) * 1_000_000_000)) }
        live.slide = Live.Cue(presentationID: pres.id, index: 0)
        check("cameras.onAir.slideElement", CameraOnAir.state(cams[0]) == .onAir && CameraOnAir.state(cams[1]) == .free)
        live.slide = Live.Cue(presentationID: pres.id, index: 1)
        check("cameras.onAir.slideShape", CameraOnAir.state(cams[1]) == .onAir)
        live.slide = Live.Cue(presentationID: pres.id, index: 2)
        await waitFade()
        check("cameras.onAir.slideGone", CameraOnAir.state(cams[0]) == .free && CameraOnAir.state(cams[1]) == .free)
        live.slide = Live.Cue(presentationID: themed.id, index: 0)
        check("cameras.onAir.theme", CameraOnAir.state(cams[0]) == .onAir)
        live.slide = nil
        await waitFade()
        // The announcement layer and a prop's filled shape.
        let notices = Presentation(name: "Cameras Selftest Notices", kind: .announcement, groups: [SlideGroup(name: "Notices", color: .white, slides: [words])])
        store.update(notices)
        live.announcement = Live.Cue(presentationID: notices.id, index: 0)
        check("cameras.onAir.announcement", CameraOnAir.state(cams[0]) == .onAir)
        live.announcement = nil
        let fillProp = Prop(name: "Cameras Selftest Fill", elements: [shape])
        store.editShow { $0.props.append(fillProp) }
        live.props.insert(fillProp.id)
        check("cameras.onAir.propShape", CameraOnAir.state(cams[1]) == .onAir)
        live.props.remove(fillProp.id)
        await waitFade()

        // A look change that stops showing the video input: on air while it fades, then free.
        let noInput = Look(name: "Cameras Selftest Words Only")
        let wasLook = store.show.lookID
        store.editShow { s in
            s.looks.append(noInput)
            if let i = s.looks.firstIndex(where: { $0.id == noInput.id }) {
                for sc in s.screens where sc.role == .audience { s.looks[i].screens[sc.id] = ScreenLook(layers: [.slide]) }
            }
        }
        live.playVideoInput(cam1)
        check("cameras.onAir.beforeLook", CameraOnAir.state(cams[0]) == .onAir)
        live.perform(.setLook(noInput.id), source: "test")
        check("cameras.onAir.lookFading", CameraOnAir.state(cams[0]) == .free && CameraOnAir.isLeaving(cams[0]))
        await waitFade()
        check("cameras.onAir.lookGone", CameraOnAir.state(cams[0]) == .free && !CameraOnAir.isLeaving(cams[0]))
        if let wasLook { live.perform(.setLook(wasLook), source: "test") }
        live.stopVideoInput()
        await waitFade()

        // A screen that is off shows nothing: with every audience screen off, nothing is on air.
        store.editShow { s in for i in s.screens.indices where s.screens[i].role == .audience { s.screens[i].enabled = false } }
        live.playVideoInput(MediaRef(path: in1, kind: .camera, loop: true, muted: true))
        check("cameras.onAir.screenOff", CameraOnAir.state(cams[0]) == .free)
        live.stopVideoInput()

        // set_object kind camera: renames and relinks; never adds one, changes an address or turns control on.
        let renamed = await run("set_object", ["kind": "camera", "id": "Camera 2", "object": ["name": "Side camera", "travelSeconds": 2.5]])
        check("cameras.object.rename", !renamed.isError && store.show.camera(cams[1].id)?.name == "Side camera"
              && store.show.camera(cams[1].id)?.travelSeconds == 2.5)
        let moved = await run("set_object", ["kind": "camera", "id": "Side camera", "object": ["host": "192.0.2.99"]])
        check("cameras.object.addressRefused", moved.isError && store.show.camera(cams[1].id)?.host == "192.0.2.21")
        let replaced = await run("set_object", ["kind": "camera", "id": "Side camera", "replace": true,
                                                "object": ["id": cams[1].id.uuidString, "name": "Side camera"]])
        check("cameras.object.replaceKeepsAddress", !replaced.isError && store.show.camera(cams[1].id)?.host == "192.0.2.21")
        let added = await run("set_object", ["kind": "camera", "object": ["name": "Sneaky", "host": "192.0.2.50"]])
        check("cameras.object.addRefused", added.isError && store.show.cameras.count == 3)
        store.editShow { $0.cameraSettings.enabled = false }
        let on = await run("set_object", ["kind": "setting", "id": "cameraSettings", "object": ["value": ["enabled": true]]])
        check("cameras.switchOperatorOnly", on.isError && !store.show.cameraSettings.enabled)
        // Undo from the connector can't turn it on by taking back the operator turning it off.
        store.editShow { $0.cameraSettings.enabled = true }
        store.editShow { $0.cameraSettings.enabled = false }
        let undone = await run("undo", [:])
        check("cameras.undoKeepsOff", !undone.isError && !store.show.cameraSettings.enabled)
        let read = await run("get_object", ["kind": "setting", "id": "cameraSettings"])
        check("cameras.switchReadable", !read.isError && read.text.contains("enabled"))
        // The video input and the switch macro are the operator's, like the address.
        let relink = await run("set_object", ["kind": "camera", "id": "Camera 3", "object": ["inputID": "ndi:SELFTEST (Cam 3)"]])
        let remacro = await run("set_object", ["kind": "camera", "id": "Camera 1", "object": ["switchMacroID": NSNull()]])
        check("cameras.object.relinkRefused", relink.isError && store.show.camera(cams[2].id)?.inputID == nil
              && remacro.isError && store.show.camera(cams[0].id)?.switchMacroID == m1.id)

        // Undo and take-back from the connector leave the operator's camera setup alone: an address typed by the
        // operator, a camera the operator removed or added.
        store.editShow { s in if let i = s.cameras.firstIndex(where: { $0.id == cams[0].id }) { s.cameras[i].host = "192.0.2.30" } }
        _ = await run("undo", [:])
        check("cameras.undo.keepsAddress", store.show.camera(cams[0].id)?.host == "192.0.2.30")
        let removedOne = store.show.camera(cams[2].id)
        store.editShow { s in s.cameras.removeAll { $0.id == cams[2].id } }
        _ = await run("undo", [:])
        check("cameras.undo.noComeBack", removedOne != nil && store.show.camera(cams[2].id) == nil)
        store.editShow { s in s.cameras.append(removedOne!) }
        _ = await run("undo", ["change": 1])
        check("cameras.undo.keepsAdded", store.show.camera(cams[2].id) != nil)

        // Removing one asks the operator; no keeps it.
        let kept = await run("delete_object", ["kind": "camera", "id": "Camera 3"], yes: false)
        check("cameras.delete.asks", !kept.isError && store.show.camera(cams[2].id) != nil)
        let gone = await run("delete_object", ["kind": "camera", "id": "Camera 3"])
        check("cameras.delete", !gone.isError && store.show.camera(cams[2].id) == nil && store.show.cameras.count == 2)
    }
}
#endif

#if DEBUG
import AppKit
import SwiftUI

/// CUESCREENS_CAMERASHOTSTEST=<dir> on a throwaway library: draws Settings, Video inputs off screen with camera
/// control off, then on with two cameras (one on air, one with no video input picked), and the login sheet, as PNGs.
/// Every screen's output is set to none first. Sends nothing to any camera. Quits when done.
@MainActor
enum CameraSetupShots {
    static func runIfAsked() {
        guard let path = ProcessInfo.processInfo.environment["CUESCREENS_CAMERASHOTSTEST"] else { return }
        let dir = URL(fileURLWithPath: path)
        Task { @MainActor in
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            let store = Store.shared, live = Live.shared
            store.editShow { s in for i in s.screens.indices { s.screens[i].output = .none } }
            @MainActor func capture(_ view: some View, _ size: CGSize, _ name: String) async {
                let w = NSWindow(contentRect: NSRect(origin: CGPoint(x: 60, y: 60), size: size), styleMask: [.titled, .resizable], backing: .buffered, defer: false)
                w.isReleasedWhenClosed = false
                w.animationBehavior = .none
                w.contentView = NSHostingView(rootView: view.preferredColorScheme(.dark))
                w.orderFront(nil)
                try? await Task.sleep(nanoseconds: 1_800_000_000)
                if let v = w.contentView, let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds) {
                    v.cacheDisplay(in: v.bounds, to: rep)
                    try? rep.representation(using: .png, properties: [:])?.write(to: dir.appendingPathComponent(name + ".png"))
                }
                w.close()
            }
            UserDefaults.standard.set(SettingsView.Page.cameras.rawValue, forKey: "settingsPage")
            let size = CGSize(width: 1400, height: 1500)
            store.editShow { $0.cameraSettings.enabled = false; $0.cameras = [] }
            await capture(SettingsView(), size, "c1-settings-camera-control-off")
            store.editShow { s in
                s.cameraSettings.enabled = true
                if !s.macros.contains(where: { $0.name == "Camera 1" }) { s.macros += [Macro(name: "Camera 1"), Macro(name: "Camera 2")] }
                s.addCamera(host: "192.0.2.20"); s.addCamera(host: "192.0.2.21")
                s.cameras[0].inputID = "camera:test:shots-one"
            }
            CameraLogin.save(store.show.cameras[0].id, user: "admin", password: "not-a-real-password")
            live.playVideoInput(MediaRef(path: "camera:test:shots-one", kind: .camera, loop: true, muted: true))
            await capture(SettingsView(), size, "c2-settings-two-cameras-one-on-air")
            await capture(CameraLoginSheet(camera: store.show.cameras[1], saved: {}), CGSize(width: 420, height: 240), "c3-login-sheet")
            live.stopVideoInput()
            NSApp.terminate(nil)
        }
    }
}
#endif
