// Development self-tests: compiled into debug builds only, never into a release.
#if DEBUG
import Foundation
import AppKit

/// Show > Cameras, part of the bugfix suite, against the pretend ONVIF camera inside the app: the tab is in Show's row
/// only while camera control is on, opens by its words and is lockable (never hidden) by the Show profile; a preset
/// button sends the camera even when it is on air; the state in words follows a recall, its travel time and a waiting
/// switch; Stop all camera movement (the button, Command-period's menu item, `ptz stop` and Claude's camera_stop)
/// stops every camera, drops a waiting switch and ends what Follow a person adds; Command-period is in the menu only
/// while camera control is on and no command can take it. Nothing reaches a real camera.
extension BugfixSelfTest {
    /// Only these checks: CUESCREENS_SHOWCAMERASTEST=<report.json> (Tools/dev/run_selftests.sh SHOWCAMERAS).
    @MainActor static func showCamerasRunIfAsked() {
        guard let out = ProcessInfo.processInfo.environment["CUESCREENS_SHOWCAMERASTEST"] else { return }
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            var r: [String: Any] = [:]
            func check(_ name: String, _ ok: Bool) { r[name] = ok }
            await showCameras(check)
            r["failed"] = r.filter { ($0.value as? Bool) == false }.map(\.key).sorted()
            if let d = try? JSONSerialization.data(withJSONObject: r, options: [.prettyPrinted, .sortedKeys]) { try? d.write(to: URL(fileURLWithPath: out)) }
            NSApp.terminate(nil)
        }
    }

    /// The owner's setup: two identical capture dongles, each camera linked to one, each camera's switch macro playing
    /// the other (the macros are right, the links crossed). Camera 2 is on air; a double-click on Camera 1 dissolves
    /// to it; once the dissolve ends exactly one camera is on air, Camera 1, everywhere on air is read, and the card
    /// is told to draw again without anything else changing.
    @MainActor static func showCamerasCrossed(_ check: (String, Bool) -> Void, cam1 id1: UUID, cam2 id2: UUID) async {
        let store = Store.shared, live = Live.shared
        let wasTransition = store.show.mediaTransition
        defer { store.editShow { $0.mediaTransition = wasTransition } }
        func ref(_ p: String) -> MediaRef { MediaRef(path: p, kind: .camera, loop: true, muted: true) }
        guard let i1 = store.show.camera(id1)?.inputID, let i2 = store.show.camera(id2)?.inputID else {
            check("showCameras.crossed.setup", false); return
        }
        let macro1 = Macro(name: "Camera 1", actions: [.playVideoInput(ref(i2))])
        let macro2 = Macro(name: "Camera 2", actions: [.playVideoInput(ref(i1))])
        store.editShow { s in
            s.mediaTransition = Transition(kind: .dissolve, duration: 1.6)
            s.macros += [macro1, macro2]
            if let i = s.cameras.firstIndex(where: { $0.id == id1 }) { s.cameras[i].switchMacroID = macro1.id }
            if let i = s.cameras.firstIndex(where: { $0.id == id2 }) { s.cameras[i].switchMacroID = macro2.id }
        }
        func cam(_ id: UUID) -> Camera? { store.show.camera(id) }
        func live1() -> Bool { cam(id1).map { CameraOnAir.state($0) == .onAir } ?? false }
        func live2() -> Bool { cam(id2).map { CameraOnAir.state($0) == .onAir } ?? false }
        func onAirNames() -> [String] { CameraOnAir.onAir().map(\.name) }

        // Camera 2 on air by its own macro, the fade from whatever was up before over.
        live.perform(.macro(macro2.id), source: "test")
        let start = await presetWait(4) { live2() && !live1() }
        check("showCameras.crossed.camera2First", start && onAirNames() == ["Camera 2"])

        // Double-click Camera 1: its macro dissolves to the input linked to Camera 2.
        let ran = CameraPictureClickLayer.double(id1)
        let up = await presetWait(1) { live1() }
        check("showCameras.crossed.doubleClickRuns", ran && up && live.videoInput?.path == i2 && CameraOnAir.lastSwitched == id1)
        // A view drawing the cards reads on air; nothing it watches changes when the dissolve ends, so it is told then.
        final class Flag: @unchecked Sendable { var on = false }
        let redraw = Flag()
        withObservationTracking { _ = CameraOnAir.Changes.shared.count } onChange: { redraw.on = true }
        // From the dissolve's first frame only the incoming camera is on air, on the cards and to Claude.
        func states() -> [String: String] {
            let cams = CameraTools.report()["cameras"] as? [[String: Any]] ?? []
            return Dictionary(uniqueKeysWithValues: cams.compactMap { o in (o["name"] as? String).map { ($0, o["on_air"] as? String ?? "") } })
        }
        func cards() -> [Bool] {
            let showing = CameraOnAir.showingPaths()
            return [id1, id2].map { id in cam(id).map { CameraOnAir.state($0, showing: showing) == .onAir } ?? false }
        }
        func leaving(_ id: UUID) -> Bool { cam(id).map { CameraOnAir.isLeaving($0) } ?? false }
        check("showCameras.dissolve.onlyIncoming", live1() && !live2() && onAirNames() == ["Camera 1"] && cards() == [true, false])
        check("showCameras.dissolve.getNow", CameraOnAir.report()?["on_air"] as? [String] == ["Camera 1"])
        check("showCameras.dissolve.getCameras", states()["Camera 1"] == "on air" && states()["Camera 2"] == "free")
        // Camera 2 is still partly on the screens: quietly leaving.
        check("showCameras.dissolve.outgoingLeaving", leaving(id2) && !leaving(id1))

        // The operator is never held: a preset press on the leaving camera goes at once.
        let gotoBefore = PretendONVIFCamera.sent("GotoPreset").count
        CameraCues.shared.run(camera: id2, preset: 4, thenSwitch: false, after: nil, source: "Show")
        let operatorPreset = await presetWait(0.5) { PretendONVIFCamera.sent("GotoPreset").count == gotoBefore + 1 }
        // So does an arrow move (its stop also drops anything already waiting on the camera, as a stop always does).
        let movesBefore = PretendONVIFCamera.sent("ContinuousMove").count
        CameraMotion.drive(id2, pan: 1, tilt: 0)
        CameraMotion.stop(id2)
        let operatorArrow = await presetWait(0.3) { PretendONVIFCamera.sent("ContinuousMove").count == movesBefore + 1 }
        // A slide's camera action and Claude's move on it wait for the fade; Claude's question doesn't say on air.
        live.perform(.cameraPreset(camera: id2, preset: 4, thenSwitch: false, after: nil), source: "macro")
        final class Box: @unchecked Sendable { var done = false; var asked = "" }
        let claude = Box()
        Task { @MainActor in
            _ = try? await CameraMoveTools.run("camera_move", ["camera": "Camera 2", "direction": "left", "seconds": 0.1],
                                               confirm: { q in claude.asked = q; return true })
            claude.done = true
        }
        try? await Task.sleep(nanoseconds: 150_000_000)
        let stillLeaving = leaving(id2)
        check("showCameras.leaving.operatorNotHeld", operatorPreset && operatorArrow)
        check("showCameras.leaving.slideAndClaudeHeld", stillLeaving && PretendONVIFCamera.sent("GotoPreset").count == gotoBefore + 1
              && PretendONVIFCamera.sent("ContinuousMove").count == movesBefore + 1 && !claude.done)
        check("showCameras.leaving.askSaysNotOnAir", UIState.shared.mode != .operate || (!claude.asked.isEmpty && !claude.asked.contains("on air")))
        let released = await presetWait(CameraOnAir.fadeSeconds + 2) {
            PretendONVIFCamera.sent("GotoPreset").count == gotoBefore + 2 && claude.done
        }
        check("showCameras.leaving.goesAtFadeEnd", released && !leaving(id2)
              && PretendONVIFCamera.sent("ContinuousMove").count > movesBefore + 1)
        let fadeEnd = Date().addingTimeInterval(CameraOnAir.fadeSeconds + 0.6)
        while Date() < fadeEnd { try? await Task.sleep(nanoseconds: 100_000_000) }
        check("showCameras.crossed.redrawnAfterDissolve", redraw.on)
        check("showCameras.crossed.onlyCamera1", live1() && !live2() && onAirNames() == ["Camera 1"])

        // The same answer wherever on air is read: get_now, get_cameras, Follow a person's report.
        let now = CameraOnAir.report()?["on_air"] as? [String]
        check("showCameras.crossed.getNow", now == ["Camera 1"])
        check("showCameras.crossed.getCameras", states()["Camera 1"] == "on air" && states()["Camera 2"] == "free")
        check("showCameras.crossed.setupWarns", cam(id1).flatMap { CameraSetupInspector.inputWarning($0, in: store.show) } != nil
              && cam(id2).flatMap { CameraSetupInspector.inputWarning($0, in: store.show) } != nil)

        // And back: double-click Camera 2, the same the other way.
        _ = CameraPictureClickLayer.double(id2)
        let back = await presetWait(CameraOnAir.fadeSeconds + 2) { live2() && !live1() }
        check("showCameras.crossed.backToCamera2", back && onAirNames() == ["Camera 2"])
        _ = await presetWait(CameraOnAir.fadeSeconds + 2) { !leaving(id1) }

        // A quick back-and-forth mid-dissolve (2 to 1 to 2): only Camera 2 is on air, only Camera 1 is leaving, and
        // nothing is left leaving once the fades are over.
        _ = CameraPictureClickLayer.double(id1)
        try? await Task.sleep(nanoseconds: 250_000_000)
        _ = CameraPictureClickLayer.double(id2)
        let quickUp = await presetWait(1) { live2() }
        check("showCameras.quickSwitch.onlyLast", quickUp && !live1() && onAirNames() == ["Camera 2"] && cards() == [false, true]
              && CameraOnAir.report()?["on_air"] as? [String] == ["Camera 2"])
        check("showCameras.quickSwitch.leaving", leaving(id1) && !leaving(id2))
        try? await Task.sleep(nanoseconds: UInt64((CameraOnAir.fadeSeconds + 0.5) * 1_000_000_000))
        check("showCameras.quickSwitch.clears", !leaving(id1) && !leaving(id2) && CameraOnAir.leaving.isEmpty)

        // A cut: Camera 1 is on air at once, Camera 2 is neither on air nor leaving, and a slide's move on it goes now.
        store.editShow { $0.mediaTransition = .cut }
        _ = CameraPictureClickLayer.double(id1)
        let cutUp = await presetWait(1) { live1() }
        check("showCameras.cut.onlyIncoming", cutUp && !live2() && onAirNames() == ["Camera 1"] && cards() == [true, false]
              && CameraOnAir.report()?["on_air"] as? [String] == ["Camera 1"])
        check("showCameras.cut.notLeaving", live.mediaOverlap == 0 && !leaving(id2))
        let cutBefore = PretendONVIFCamera.sent("GotoPreset").count
        live.perform(.cameraPreset(camera: id2, preset: 4, thenSwitch: false, after: nil), source: "macro")
        check("showCameras.cut.slideNotHeld", await presetWait(0.5) { PretendONVIFCamera.sent("GotoPreset").count == cutBefore + 1 })
        _ = CameraPictureClickLayer.double(id2)
        _ = await presetWait(1) { live2() }
        store.editShow { $0.mediaTransition = Transition(kind: .dissolve, duration: 1.6) }

        // With no switch macros, the linked inputs say: Camera 1's input up means Camera 1 is on air.
        store.editShow { s in for i in s.cameras.indices where [id1, id2].contains(s.cameras[i].id) { s.cameras[i].switchMacroID = nil } }
        live.playVideoInput(ref(i1))
        let fallback = await presetWait(CameraOnAir.fadeSeconds + 2) { onAirNames() == ["Camera 1"] }
        check("showCameras.crossed.noMacroUsesLink", fallback)
        store.editShow { s in s.macros.removeAll { $0.id == macro1.id || $0.id == macro2.id } }
    }

    @MainActor static func showCameras(_ check: (String, Bool) -> Void) async {
        let store = Store.shared, ui = UIState.shared, live = Live.shared
        let cues = CameraCues.shared, actions = CameraPresetActions.shared, links = CameraLinks.shared
        let wasShow = store.show, wasMode = ui.mode, wasShowTab = ui.showTab, wasOrder = ui.showTabOrder
        let wasInput = live.videoInput, wasExtras = cues.alsoOnStopAll
        defer {
            cues.resetForTests(); links.resetForTests(); actions.resetForTests()
            cues.alsoOnStopAll = wasExtras
            ONVIFLink.sessionConfiguration = nil
            live.perform(.clear(.videoInput), source: "test")
            if let wasInput { live.playVideoInput(wasInput) }
            ui.mode = wasMode; ui.showTab = wasShowTab; ui.showTabOrder = wasOrder
            store.editShow { $0 = wasShow }
            links.sync()
        }
        func settled(_ s: Double = 0.3) async { try? await Task.sleep(nanoseconds: UInt64(s * 1_000_000_000)) }
        func menuItem(_ title: String) -> NSMenuItem? {
            func items(_ menu: NSMenu?) -> [NSMenuItem] { (menu?.items ?? []).flatMap { [$0] + items($0.submenu) } }
            return items(NSApp.mainMenu).first { $0.title == title }
        }

        // MARK: The tab in Show's row

        store.editShow { $0.cameraSettings.enabled = false; $0.cameras = [] }
        ui.mode = .operate
        check("showCameras.hiddenWhenOff", !UIState.ShowTab.visible.contains(.cameras) && !UIState.ShowTab.cameras.available)
        ui.showTab = .messages
        _ = CommandParser.parse("show cameras"); await settled()
        check("showCameras.refusedWhenOff", ui.showTab == .messages)
        KeyMap.openTool(.cameras)
        check("showCameras.openToolRefusedWhenOff", ui.showTab == .messages)
        store.editShow { $0.cameraSettings.enabled = true }
        check("showCameras.shownWhenOn", UIState.ShowTab.visible.contains(.cameras) && UIState.ShowTab.named("cameras") == .cameras
              && UIState.ShowTab.named("ptz") == .cameras && UIState.ShowTab.named("camera") == .cameras)
        _ = CommandParser.parse("show cameras"); await settled()
        check("showCameras.command", ui.mode == .operate && ui.showTab == .cameras)
        check("showCameras.draggable", TabOrder.move(.cameras, onto: .messages, in: UIState.ShowTab.allCases).first == .cameras)
        // An operator's order saved before the tab existed keeps its tabs where they were and gets Cameras at the end.
        let older: [UIState.ShowTab] = [.sync, .messages, .timers, .props, .macros]
        check("showCameras.orderFromOlder", TabOrder.merged(older) == older + [.cameras])
        // Lockable by the Show profile, never hidden; open as a church finds it.
        check("showCameras.gate", UIState.ShowTab.cameras.gate == .cameras && ShowGate.cameras.states == [.open, .locked]
              && ShowProfile().state(.cameras) == .open && ShowGate.cameras.title == "Cameras")
        check("showCameras.lockedNote", LockedNote.reason(.cameras).contains("Stop all camera movement"))
        // Turned off while open: the panel shows Messages.
        store.editShow { $0.cameraSettings.enabled = false }
        check("showCameras.offFallsBack", !ui.showTab.available)
        store.editShow { $0.cameraSettings.enabled = true }

        // MARK: Two pretend cameras, one on air

        PretendONVIFCamera.reset()
        ONVIFLink.sessionConfiguration = { PretendONVIFCamera.configuration() }
        links.resetForTests(); actions.resetForTests(); cues.resetForTests()
        links.factory = { c in ONVIFLink(host: c.host, port: UInt16(clamping: c.port), login: { PretendONVIFCamera.login }) }
        let cam1 = Camera(name: "Camera 1", host: "127.0.0.1", port: 8080, inputID: "camera:test:show-cameras-one")
        let cam2 = Camera(name: "Camera 2", host: "127.0.0.1", port: 8081, inputID: "camera:test:show-cameras-two")
        store.editShow { s in
            s.cameras = [cam1, cam2]; s.cameraSettings.enabled = true
            s.cameraPresets = [CameraPreset(cameraID: cam1.id, slot: 2, name: "Piano", travelSeconds: 0.6),
                               CameraPreset(cameraID: cam2.id, slot: 4, name: "Pulpit", travelSeconds: 0.4)]
        }
        links.sync()
        let online = await presetWait(5) { actions.onCamera(cam1.id)?.isEmpty == false && actions.onCamera(cam2.id)?.isEmpty == false }
        check("showCameras.online", online)
        check("showCameras.words.ready", CameraShowWords.state(cam1).text == "Ready")
        check("showCameras.rows", actions.rows(cam1.id).contains { $0.slot == 2 && $0.name == "Piano" && $0.onCamera == true })

        live.playVideoInput(MediaRef(path: "camera:test:show-cameras-two", kind: .camera, loop: true, muted: true))
        let onAir = await presetWait(3) { CameraOnAir.state(cam2) == .onAir }
        check("showCameras.onAir", onAir && CameraOnAir.state(cam1) != .onAir)

        // A preset button on the camera that is on air still sends it (the church's decision), as "only move it".
        let gotoBefore = PretendONVIFCamera.sent("GotoPreset").count
        cues.run(camera: cam2.id, preset: 4, thenSwitch: false, after: nil, source: "Show")
        let sentOnAir = await presetWait(3) { PretendONVIFCamera.sent("GotoPreset").count > gotoBefore && actions.sentTo[cam2.id]?.slot == 4 }
        check("showCameras.onAirRecallMoves", sentOnAir)
        check("showCameras.words.going", CameraShowWords.state(cam2).text == "Going to Pulpit" && CameraShowWords.ticking(cam2))
        _ = await presetWait(2) { !CameraShowWords.ticking(cam2) }
        check("showCameras.words.at", CameraShowWords.state(cam2).text == "At Pulpit" && !CameraShowWords.ticking(cam2))

        // A slide's "then switch": the waiting switch counts down in the words.
        var switched: [String] = []
        cues.switchHook = { switched.append($0.name) }
        cues.run(camera: cam1.id, preset: 2, thenSwitch: true, after: 5, source: "test")
        let waiting = await presetWait(3) { cues.pending[cam1.id] != nil }
        let w = CameraShowWords.state(cam1)
        check("showCameras.words.pending", waiting && w.text.contains("Piano") && w.text.contains("on air in") && w.tone == .moving)

        // Moving by hand forgets where the preset put it.
        CameraMotion.drive(cam2.id, pan: 1, tilt: 0)
        CameraMotion.stop(cam2.id)
        check("showCameras.words.handMoveForgets", actions.sentTo[cam2.id] == nil && CameraShowWords.state(cam2).text == "Ready")

        // The card's Wider and Closer, on the camera that is on air: pressed, it zooms, with the zoom alone in the
        // request (the church's cameras ignore a zoom sent with a PanTilt of 0, 0); let go, it stops, with a Stop of
        // the zoom alone after the Stop of both (a Stop of both leaves their zoom running).
        func zoomPress(_ direction: Double, _ sign: String) async -> (pressed: Bool, released: Bool) {
            await settled(1)    // the hand move and stop above have gone out
            let moves = PretendONVIFCamera.sent("ContinuousMove").count, stops = PretendONVIFCamera.sent("Stop").count
            ShowCameraZoom.hold(cam2.id, direction, true)
            _ = await presetWait(1) { PretendONVIFCamera.sent("ContinuousMove").count > moves }
            let body = PretendONVIFCamera.sent("ContinuousMove").dropFirst(moves).first ?? ""
            let pressed = body.contains("<tptz:Velocity><tt:Zoom x=\"\(sign)0.400\"/></tptz:Velocity>")
            ShowCameraZoom.hold(cam2.id, direction, false)
            _ = await presetWait(1.5) { PretendONVIFCamera.sent("Stop").count >= stops + 2 }
            let sent = PretendONVIFCamera.sent("Stop").dropFirst(stops)
            let released = sent.first?.contains("<tptz:PanTilt>true</tptz:PanTilt><tptz:Zoom>true</tptz:Zoom>") == true
                && sent.dropFirst().first?.contains("<tptz:PanTilt>false</tptz:PanTilt><tptz:Zoom>true</tptz:Zoom>") == true
            await settled(0.6)
            return (pressed, released)
        }
        let closer = await zoomPress(1, ""), wider = await zoomPress(-1, "-")
        check("showCameras.zoom.closerZoomsIn", closer.pressed)
        check("showCameras.zoom.widerZoomsOut", wider.pressed)
        check("showCameras.zoom.releaseStops", closer.released && wider.released)

        // MARK: The card's words and its picture's clicks

        // A preset is said by its name, else just its number, never "Preset 5".
        cues.run(camera: cam1.id, preset: 5, thenSwitch: false, after: nil, source: "Show")
        _ = await presetWait(3) { actions.sentTo[cam1.id]?.slot == 5 }
        let five = CameraShowWords.state(cam1).text
        check("showCameras.words.presetNumber", (five == "Going to 5" || five == "At 5") && CameraShowWords.presetWord(cam1.id, 2) == "Piano"
              && CameraShowWords.presetWord(cam1.id, 5) == "5")
        check("showCameras.words.detail", CameraShowWords.state(cam1).detail.contains("5"))

        // Dragging and scrolling the pictures, once the switch waiting above has given way to that recall.
        await showCamerasPictureDrive(check, cam1: cam1.id, cam2: cam2.id)

        // Double-click: the camera's switch macro runs, as its own button would, and puts it on air.
        let switchMacro = Macro(name: "Camera 1 shot", actions: [.playVideoInput(MediaRef(path: "camera:test:show-cameras-one", kind: .camera, loop: true, muted: true))])
        store.editShow { s in
            s.macros.append(switchMacro)
            if let i = s.cameras.firstIndex(where: { $0.id == cam1.id }) { s.cameras[i].switchMacroID = switchMacro.id }
        }
        var singles: [CGPoint] = [], doubles = 0
        let clicks = CameraPictureClicks(single: { singles.append($0) }, double: {
            doubles += 1
            if let c = store.show.camera(cam1.id) { CameraGoLive.run(c) }
        })
        clicks.interval = { 0.25 }
        // The two clicks of a double-click: the first never acts as a single click.
        clicks.click(at: CGPoint(x: 0.4, y: 0.5), count: 1)
        clicks.click(at: CGPoint(x: 0.4, y: 0.5), count: 2)
        let wentLive = await presetWait(3) { CameraOnAir.state(cam1) == .onAir }
        await settled(0.5)
        check("showCameras.doubleClick.goesLive", wentLive && live.lastMacroID == switchMacro.id && doubles == 1)
        check("showCameras.doubleClick.logged", live.activity.suffix(20).contains { $0.contains("Show: ") })
        check("showCameras.doubleClick.noSingle", singles.isEmpty)
        // A single click acts once the double-click interval has passed, where it landed.
        clicks.click(at: CGPoint(x: 0.7, y: 0.2), count: 1)
        await settled(0.1)
        let early = singles.isEmpty
        await settled(0.4)
        check("showCameras.click.waitsForDoubleClick", early && singles == [CGPoint(x: 0.7, y: 0.2)] && doubles == 1)
        check("showCameras.click.interval", CameraPictureClicks(single: { _ in }, double: {}).interval() == NSEvent.doubleClickInterval)
        check("showCameras.click.unit", CameraPictureClicks.unit(CGPoint(x: 95, y: 53.5), in: CGSize(width: 380, height: 214)) == CGPoint(x: 0.25, y: 0.25)
              && CameraPictureClicks.unit(CGPoint(x: 500, y: -4), in: CGSize(width: 380, height: 214)) == CGPoint(x: 1, y: 0))
        // A triple-click runs the switch macro once, and never acts as a single click.
        live.playVideoInput(MediaRef(path: "camera:test:show-cameras-two", kind: .camera, loop: true, muted: true))
        _ = await presetWait(3) { CameraOnAir.state(cam2) == .onAir }
        let doublesBefore = doubles, singlesBefore = singles.count
        clicks.click(at: CGPoint(x: 0.4, y: 0.5), count: 1)
        clicks.click(at: CGPoint(x: 0.4, y: 0.5), count: 2)
        clicks.click(at: CGPoint(x: 0.4, y: 0.5), count: 3)
        await settled(0.5)
        check("showCameras.tripleClick.once", doubles == doublesBefore + 1 && singles.count == singlesBefore)

        // The Show profile locking the tab after the picture's handler was made: read on every click, so nothing runs.
        ui.mode = .operate
        live.playVideoInput(MediaRef(path: "camera:test:show-cameras-two", kind: .camera, loop: true, muted: true))
        // Camera 1 fades out with the video input's transition first.
        _ = await presetWait(4) { CameraOnAir.state(cam2) == .onAir && CameraOnAir.state(cam1) != .onAir }
        live.lastMacroID = nil
        store.editShow { $0.showProfile.set(.cameras, .locked) }
        let lockedDouble = CameraPictureClickLayer.double(cam1.id)
        await settled(0.3)
        check("showCameras.doubleClick.lockedNothing", CameraPictureClickLayer.lockedNow() && !lockedDouble
              && live.lastMacroID == nil && CameraOnAir.state(cam1) != .onAir)
        store.editShow { $0.showProfile.set(.cameras, .open) }
        let openDouble = CameraPictureClickLayer.double(cam1.id)
        check("showCameras.doubleClick.unlockedRuns", !CameraPictureClickLayer.lockedNow() && openDouble && live.lastMacroID == switchMacro.id)
        _ = await presetWait(4) { CameraOnAir.state(cam1) == .onAir && CameraOnAir.state(cam2) != .onAir }

        // Practice: the card's state says so.
        store.editShow { $0.cameraSettings.practice = true }
        let practising = store.show.camera(cam1.id).flatMap { CameraFollowWords.state($0, onAir: false) }
        check("showCameras.words.practice", practising?.text == "Practice" && practising?.detail.contains("Practice is on") == true)
        store.editShow { $0.cameraSettings.practice = false }

        // No switch macro: nothing happens but a word in the tooltip and the activity log.
        let macroBefore = live.lastMacroID
        if let c2 = store.show.camera(cam2.id) {
            let why = CameraGoLive.run(c2)
            check("showCameras.doubleClick.noMacro", why?.contains("no switch macro") == true && live.lastMacroID == macroBefore
                  && CameraOnAir.state(cam2) != .onAir)
        } else {
            check("showCameras.doubleClick.noMacro", false)
        }
        live.playVideoInput(MediaRef(path: "camera:test:show-cameras-two", kind: .camera, loop: true, muted: true))
        _ = await presetWait(3) { CameraOnAir.state(cam2) == .onAir }

        // MARK: Switch macros crossed against the linked inputs

        await showCamerasCrossed(check, cam1: cam1.id, cam2: cam2.id)
        cameraOnAirRules(check)
        // Back as the checks below expect: Camera 1's macro plays its own input, Camera 2 has none and is on air.
        store.editShow { s in
            if let i = s.cameras.firstIndex(where: { $0.id == cam1.id }) { s.cameras[i].switchMacroID = switchMacro.id }
            if let i = s.cameras.firstIndex(where: { $0.id == cam2.id }) { s.cameras[i].switchMacroID = nil }
        }
        live.playVideoInput(MediaRef(path: "camera:test:show-cameras-two", kind: .camera, loop: true, muted: true))
        _ = await presetWait(4) { CameraOnAir.state(cam2) == .onAir && CameraOnAir.state(cam1) != .onAir }

        // MARK: Stop all camera movement

        var followStopped = 0
        cues.alsoOnStopAll = [{ followStopped += 1 }]
        cues.run(camera: cam2.id, preset: 4, thenSwitch: false, after: nil, source: "Show")
        _ = await presetWait(3) { actions.sentTo[cam2.id] != nil }
        let stopsBefore = PretendONVIFCamera.sent("Stop").count
        CameraStopAll.run(source: "Show")
        check("showCameras.stopAll.dropsSwitch", cues.pending.isEmpty && actions.sentTo.isEmpty && followStopped == 1)
        let stopped = await presetWait(3) { PretendONVIFCamera.sent("Stop").count >= stopsBefore + 2 }
        check("showCameras.stopAll.stopsEveryCamera", stopped)
        await settled(5.5)
        check("showCameras.stopAll.noLateSwitch", switched.isEmpty)
        check("showCameras.stopAll.logged", live.activity.suffix(5).contains { $0.contains("every camera stopped") })

        // The command words and Claude's camera_stop do the same.
        cues.run(camera: cam1.id, preset: 2, thenSwitch: true, after: 5, source: "test")
        _ = await presetWait(3) { cues.pending[cam1.id] != nil }
        live.perform(.cameraStop(nil), source: "test")
        check("showCameras.ptzStopAll", cues.pending.isEmpty && followStopped == 2)
        cues.run(camera: cam1.id, preset: 2, thenSwitch: true, after: 5, source: "test")
        _ = await presetWait(3) { cues.pending[cam1.id] != nil }
        let o = await AssistantTools.run("camera_stop", [:], confirm: { _ in false })
        check("showCameras.claudeStopAll", !o.isError && cues.pending.isEmpty && followStopped == 3)

        // A recall still being sent, and one queued behind it, when Stop all comes: the queued one is never sent, the
        // stop is sent again once the camera has answered the first, and the tab never says it got there.
        func ops() -> [(op: String, body: String)] { PretendONVIFCamera.with { PretendONVIFCamera.requests.map { ($0.operation, $0.body) } } }
        func token(_ n: Int) -> String { "<tptz:PresetToken>\(n)</tptz:PresetToken>" }
        await settled(1)
        PretendONVIFCamera.with { PretendONVIFCamera.slow["GotoPreset"] = 0.8 }
        let start = ops().count
        cues.run(camera: cam1.id, preset: 2, thenSwitch: false, after: nil, source: "Show")
        cues.run(camera: cam1.id, preset: 5, thenSwitch: false, after: nil, source: "Show")
        _ = await presetWait(2) { ops().dropFirst(start).contains { $0.op == "GotoPreset" } }
        CameraStopAll.run(source: "Show")
        await settled(2.5)
        PretendONVIFCamera.with { PretendONVIFCamera.slow = [:] }
        let after = Array(ops().dropFirst(start))
        let gotos = after.enumerated().filter { $0.element.op == "GotoPreset" }
        let stopsAfterGoto = gotos.first.map { g in after.dropFirst(g.offset + 1).filter { $0.op == "Stop" }.count } ?? 0
        check("showCameras.stopAll.queuedRecallDropped", gotos.count == 1 && gotos.first?.element.body.contains(token(2)) == true
              && !after.contains { $0.op == "GotoPreset" && $0.body.contains(token(5)) })
        check("showCameras.stopAll.stopResentAfterRecall", stopsAfterGoto >= 3
              && after.lastIndex(where: { $0.op == "Stop" }) ?? -1 > gotos.last?.offset ?? Int.max)
        check("showCameras.stopAll.neverSaysAt", actions.sentTo[cam1.id] == nil && !CameraShowWords.state(cam1).text.hasPrefix("At ")
              && !CameraShowWords.state(cam1).text.hasPrefix("Going"))

        // Letting go of a move by hand and recalling straight after: the let-go's second stop doesn't cut the recall
        // short, and the let-go doesn't drop the recall.
        CameraMotion.drive(cam1.id, pan: 1, tilt: 0)
        await settled(0.3)
        let beforeLetGo = ops().count
        CameraMotion.letGo(cam1.id)
        cues.run(camera: cam1.id, preset: 2, thenSwitch: false, after: nil, source: "Show")
        await settled(1.5)
        let tail = Array(ops().dropFirst(beforeLetGo))
        let lastGoto = tail.lastIndex { $0.op == "GotoPreset" }
        check("showCameras.letGoThenRecall", lastGoto != nil && !tail.dropFirst((lastGoto ?? 0) + 1).contains { $0.op == "Stop" }
              && actions.sentTo[cam1.id]?.slot == 2)

        // The words stop redrawing once they settle.
        let sentAt = actions.sentTo[cam1.id]?.at ?? Date()
        let settlesAt = CameraShowWords.settles(cam1, now: sentAt)
        check("showCameras.words.settle", settlesAt.map { CameraShowWords.redraws(until: $0, now: sentAt).last! > $0 } == true
              && CameraShowWords.settles(cam1) == nil
              && CameraShowWords.settles(cam1, now: Date().addingTimeInterval(120)) == nil)

        // Command-period while Ask Claude works stops Claude and the cameras; from the menu by key it also cancels a
        // text box being edited, and a click doesn't.
        final class Typing: NSTextView { var cancelled = 0; override func cancelOperation(_ sender: Any?) { cancelled += 1 } }
        let box = Typing(frame: .zero)
        let key = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command, timestamp: 0, windowNumber: 0, context: nil,
                                   characters: ".", charactersIgnoringModifiers: ".", isARepeat: false, keyCode: 47)
        let stopsBeforeKey = followStopped
        CameraStopAll.fromMenu(event: key, responder: box)
        CameraStopAll.fromMenu(event: nil, responder: box)
        check("showCameras.key.cancelsTyping", box.cancelled == 1 && followStopped == stopsBeforeKey + 2)
        CameraStopAll.withClaude()
        check("showCameras.key.withClaude", followStopped == stopsBeforeKey + 3 && AskClaude.shared.question == nil)

        // Camera control off: Stop all does nothing and says nothing.
        store.editShow { $0.cameraSettings.enabled = false }
        CameraStopAll.run(source: "Show")
        check("showCameras.stopAll.offDoesNothing", followStopped == stopsBeforeKey + 3)

        // MARK: Command-period

        check("showCameras.key.reserved", KeyMap.problem(KeyMap.Combo(key: ".", modifiers: .command), for: .timers)?.contains("Stop All Camera Movement") == true)
        check("showCameras.key.helpOff", !CameraStopAll.helpRows.contains { $0.0 == "Command Period" })
        await settled(0.5)
        check("showCameras.menu.offAbsent", menuItem(CameraStopAll.title) == nil && menuItem("Turn On Camera Control…") != nil)
        store.editShow { $0.cameraSettings.enabled = true }
        CustomKeys.refreshMenus()
        await settled(0.8)
        let item = menuItem(CameraStopAll.title)
        check("showCameras.menu.onCommandPeriod", item?.keyEquivalent == "." && item?.keyEquivalentModifierMask.intersection([.command, .shift, .option, .control]) == .command)
        check("showCameras.key.helpOn", CameraStopAll.helpRows.contains { $0.0 == "Command Period" } && HelpView.keyRows.contains { $0.0 == "Command Period" })
        cues.run(camera: cam1.id, preset: 2, thenSwitch: true, after: 5, source: "test")
        _ = await presetWait(3) { cues.pending[cam1.id] != nil }
        if let item, let menu = item.menu, let i = menu.items.firstIndex(of: item) { menu.performActionForItem(at: i) }
        await settled()
        check("showCameras.menu.stops", cues.pending.isEmpty && followStopped == stopsBeforeKey + 4)
    }

    /// Dragging and scrolling a card's picture (`CameraPictureDrive`) against the pretend cameras: a drag on the
    /// camera on air pans it (operator moves are never held) and the release stops it; a scroll zooms with the zoom
    /// alone and stops shortly after; a camera hung upside down is driven as asked (right is right on its turned
    /// picture); practice writes the move down and sends nothing; the locked Show profile and a camera that doesn't
    /// answer send nothing.
    @MainActor static func showCamerasPictureDrive(_ check: (String, Bool) -> Void, cam1 id1: UUID, cam2 id2: UUID) async {
        let store = Store.shared
        func settled(_ s: Double) async { try? await Task.sleep(nanoseconds: UInt64(s * 1_000_000_000)) }
        func moves() -> [String] { PretendONVIFCamera.sent("ContinuousMove") }
        func stops() -> Int { PretendONVIFCamera.sent("Stop").count }
        func picture(_ id: UUID) -> CameraPictureDrive { CameraPictureDrive(cameraID: id) { CameraPictureClickLayer.canMoveNow(id) } }
        let size = CGSize(width: 300, height: 169)
        /// A drag from the middle by `dx`, `dy` points, held a moment, then let go. Returns the first move sent and
        /// whether at least two stops followed the release.
        func drag(_ id: UUID, _ dx: CGFloat, _ dy: CGFloat) async -> (move: String?, stopped: Bool) {
            await settled(0.8)
            let m = moves().count
            let d = picture(id)
            d.pressed(at: CGPoint(x: 150, y: 84))
            d.moved(to: CGPoint(x: 150 + dx, y: 84 + dy), size: size)
            _ = await presetWait(1) { moves().count > m }
            let first = moves().dropFirst(m).first
            let s = stops()
            d.released()
            let stopped = await presetWait(1.5) { stops() >= s + 2 }
            return (first, stopped)
        }
        func panX(_ body: String?) -> Double? {
            guard let body, let r = body.range(of: "<tt:PanTilt x=\""), let end = body[r.upperBound...].firstIndex(of: "\"") else { return nil }
            return Double(body[r.upperBound..<end])
        }
        func tiltY(_ body: String?) -> Double? {
            guard let body, let r = body.range(of: "\" y=\""), let end = body[r.upperBound...].firstIndex(of: "\"") else { return nil }
            return Double(body[r.upperBound..<end])
        }

        // On air: a drag right pans right, a drag up tilts up, and the release stops it.
        let onAir = store.show.camera(id2).map { CameraOnAir.state($0) == .onAir } == true
        let right = await drag(id2, 70, 0), up = await drag(id2, 0, -70)
        check("showCameras.pictureDrive.onAirPans", onAir && (panX(right.move) ?? 0) > 0 && tiltY(right.move) == 0)
        check("showCameras.pictureDrive.upTilts", (tiltY(up.move) ?? 0) > 0 && panX(up.move) == 0)
        check("showCameras.pictureDrive.releaseStops", right.stopped && up.stopped)
        let left = await drag(id2, -70, 30)
        check("showCameras.pictureDrive.leftAndDown", (panX(left.move) ?? 0) < 0 && (tiltY(left.move) ?? 0) < 0)

        // Scrolling zooms with the zoom alone in the request, and stops shortly after the scroll.
        await settled(0.8)
        let m = moves().count, s = stops()
        let d = picture(id2)
        d.scrolled(dy: 6, precise: true)
        _ = await presetWait(1) { moves().count > m }
        let zoomBody = moves().dropFirst(m).first ?? ""
        let zoomStopped = await presetWait(1.5) { stops() >= s + 2 }
        check("showCameras.pictureDrive.scrollZooms", zoomBody.contains("<tptz:Velocity><tt:Zoom x=\"0.") && !zoomBody.contains("PanTilt")
              && zoomStopped && !d.moving)

        // Upside down: a drag right still sends a pan right (the camera reverses its own, so its turned picture
        // moves right).
        store.editShow { s in if let i = s.cameras.firstIndex(where: { $0.id == id1 }) { s.cameras[i].upsideDown = true } }
        let turned = await drag(id1, 70, 0)
        check("showCameras.pictureDrive.upsideDownAsAsked", (panX(turned.move) ?? 0) > 0 && turned.stopped)
        store.editShow { s in if let i = s.cameras.firstIndex(where: { $0.id == id1 }) { s.cameras[i].upsideDown = false } }

        // Practice: written down, nothing sent.
        store.editShow { $0.cameraSettings.practice = true }
        await settled(0.8)
        let practiceMoves = moves().count
        let p = picture(id1)
        p.pressed(at: CGPoint(x: 150, y: 84))
        p.moved(to: CGPoint(x: 220, y: 84), size: size)
        let said = CameraPractice.shared.entries.last?.text ?? ""
        p.released()
        p.scrolled(dy: 6, precise: true)
        await settled(0.6)
        check("showCameras.pictureDrive.practiceLogsOnly", moves().count == practiceMoves && said.contains("would have moved Camera 1 right")
              && CameraPractice.shared.entries.suffix(4).contains { $0.text.contains("would have zoomed Camera 1 in") })
        store.editShow { $0.cameraSettings.practice = false }

        // Locked by the Show profile: nothing is sent, and the press is not a click either.
        UIState.shared.mode = .operate
        store.editShow { $0.showProfile.set(.cameras, .locked) }
        await settled(0.5)
        let lockedMoves = moves().count
        let l = picture(id1)
        l.pressed(at: CGPoint(x: 150, y: 84))
        let lockedNotClick = l.moved(to: CGPoint(x: 220, y: 84), size: size)
        let lockedScroll = l.scrolled(dy: 6, precise: true)
        await settled(0.5)
        check("showCameras.pictureDrive.lockedNothing", !CameraPictureClickLayer.canMoveNow(id1) && lockedNotClick && l.released()
              && !lockedScroll && moves().count == lockedMoves)
        store.editShow { $0.showProfile.set(.cameras, .open) }
        // A linked camera that stops answering can't be moved from its picture: a drag sends nothing and isn't a
        // click, a scroll goes to the column. Answering again, it can.
        let answering = CameraPictureClickLayer.canMoveNow(id1)
        PretendONVIFCamera.with { PretendONVIFCamera.silent = true }
        CameraLinks.shared.restart(id1)
        let quiet = await presetWait(8) { CameraLinks.shared.status[id1]?.online == false }
        let quietMoves = moves().count
        let q = picture(id1)
        q.pressed(at: CGPoint(x: 150, y: 84))
        let quietNotClick = q.moved(to: CGPoint(x: 220, y: 84), size: size)
        let quietScroll = q.scrolled(dy: 6, precise: true)
        await settled(0.5)
        check("showCameras.pictureDrive.notAnswering", answering && quiet && !CameraPictureClickLayer.canMoveNow(id1) && quietNotClick
              && q.released() && !quietScroll && moves().count == quietMoves)
        PretendONVIFCamera.with { PretendONVIFCamera.silent = false }
        CameraLinks.shared.restart(id1)
        // The pretend cameras go quiet together: both answer again before the checks after this.
        if CameraLinks.shared.status[id2]?.online != true { CameraLinks.shared.restart(id2) }
        let back = await presetWait(8) { CameraLinks.shared.status[id1]?.online == true && CameraLinks.shared.status[id2]?.online == true }
        check("showCameras.pictureDrive.answeringAgain", back && CameraPictureClickLayer.canMoveNow(id1))
    }
}
#endif
