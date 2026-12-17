// Development self-tests: compiled into debug builds only, never into a release.
#if DEBUG
import Foundation
import AppKit

/// Practice mode ("Practice: don't send anything to the cameras"), against the pretend ONVIF camera inside the app,
/// part of the bugfix suite: with practice on, no command reaches a camera from any route (the Cameras tab's
/// controls, presets, slide and macro actions, remotes, ptz stop, Stop all and each connector tool), while reading
/// still works; each command is written down as what would have been sent; a slide's switch to the camera still
/// happens; saving and deleting a preset are refused and Screens' notes are left alone; turning practice on stops a
/// move Screens already had going; turning it off sends again; only the operator turns it on or off; get_cameras and
/// get_now say it is on. Nothing here reaches a real camera.
extension BugfixSelfTest {
    /// The practice checks on their own: CUESCREENS_CAMERAPRACTICETEST=<report.json>. They are also part of BUGFIX.
    @MainActor static func cameraPracticeRunIfAsked() {
        guard let out = ProcessInfo.processInfo.environment["CUESCREENS_CAMERAPRACTICETEST"] else { return }
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 1_000_000_000)
            var r: [String: Any] = [:]
            func check(_ name: String, _ ok: Bool) { r[name] = ok }
            await cameraPractice(check)
            r["failed"] = r.filter { ($0.value as? Bool) == false }.map(\.key).sorted()
            if let d = try? JSONSerialization.data(withJSONObject: r, options: [.prettyPrinted, .sortedKeys]) { try? d.write(to: URL(fileURLWithPath: out)) }
            NSApp.terminate(nil)
        }
    }

    @MainActor static func cameraPractice(_ check: (String, Bool) -> Void) async {
        let store = Store.shared, ui = UIState.shared, live = Live.shared
        let cues = CameraCues.shared, actions = CameraPresetActions.shared, links = CameraLinks.shared
        let practice = CameraPractice.shared
        let wasShow = store.show, wasMode = ui.mode, undoCount = store.connectorUndoCount
        var made: [UUID] = []
        defer {
            for id in made { store.delete(id) }
            store.dropConnectorUndo(since: undoCount)
            cues.resetForTests(); links.resetForTests(); actions.resetForTests(); practice.resetForTests()
            ONVIFLink.sessionConfiguration = nil
            ui.mode = wasMode
            store.editShow { $0 = wasShow }
            links.sync()
        }
        let wait = BugfixSelfTest.presetWait

        // Kept in the library, off in a new one and in an older one.
        check("practice.newLibraryOff", !ShowConfig().cameraSettings.practice)
        let old = try? JSONDecoder().decode(CameraSettings.self, from: Data(#"{"enabled":true}"#.utf8))
        let round = (try? JSONEncoder().encode(CameraSettings(enabled: true, practice: true))).flatMap { try? JSONDecoder().decode(CameraSettings.self, from: $0) }
        check("practice.codable", old?.practice == false && old?.enabled == true && round?.practice == true)

        // Two pretend cameras.
        // Links left by an earlier suite are torn down first, and their last stops let through, so they don't land
        // on the pretend camera after it is reset and count as something this suite sent.
        links.resetForTests()
        try? await Task.sleep(nanoseconds: 800_000_000)
        PretendONVIFCamera.reset()
        ONVIFLink.sessionConfiguration = { PretendONVIFCamera.configuration() }
        practice.resetForTests()
        links.factory = { c in ONVIFLink(host: c.host, port: UInt16(clamping: c.port), login: { PretendONVIFCamera.login }) }
        let cam1 = Camera(name: "Camera 1", host: "127.0.0.1", port: 8080)
        let cam2 = Camera(name: "Camera 2", host: "127.0.0.1", port: 8081)
        store.editShow { s in
            s.cameras = [cam1, cam2]; s.cameraSettings = CameraSettings(enabled: true)
            s.cameraPresets = [CameraPreset(cameraID: cam1.id, slot: 2, name: "Piano"),
                               CameraPreset(cameraID: cam1.id, slot: 3, name: "Pulpit", travelSeconds: 0.2)]
        }
        links.sync()
        let online = await wait(5) { actions.onCamera(cam1.id)?.isEmpty == false && actions.onCamera(cam2.id)?.isEmpty == false }
        check("practice.online", online)

        /// Everything but reading: moves, stops, recalls, saves, deletes, focus and home.
        func commands() -> Int {
            PretendONVIFCamera.with { PretendONVIFCamera.requests.filter { !$0.operation.hasPrefix("Get") }.count }
        }
        func backOnline(_ id: UUID) async -> Bool { await wait(5) { links.status[id]?.online == true && actions.onCamera(id)?.isEmpty == false } }

        // Connecting sends nothing (a stop then would cut off a move someone is making on the joystick): not a new
        // link, not Check camera, not the link reconnecting by itself.
        check("practice.connectSendsNothing", commands() == 0)
        links.restart(cam1.id)
        let checked = await backOnline(cam1.id)
        (links.realLink(for: cam2.id) as? ONVIFLink)?.start()
        let reconnected = await backOnline(cam2.id)
        try? await Task.sleep(nanoseconds: 600_000_000)
        check("practice.reconnectSendsNothing", checked && reconnected && commands() == 0)
        // A stop Screens owed when the link went (its own move just stopped) is still sent on reconnecting.
        CameraMotion.drive(cam2.id, pan: 1, tilt: 0)
        _ = await wait(2) { PretendONVIFCamera.sent("ContinuousMove").count > 0 }
        _ = await wait(2) { links.realLink(for: cam2.id)?.isOnline == true }
        let owedBefore = PretendONVIFCamera.sent("Stop").count
        CameraMotion.stop(cam2.id)
        (links.realLink(for: cam2.id) as? ONVIFLink)?.start()
        _ = await backOnline(cam2.id)
        check("practice.owedStopSent", await wait(3) { PretendONVIFCamera.sent("Stop").count >= owedBefore + 2 })
        try? await Task.sleep(nanoseconds: 800_000_000)
        func logged(_ s: String) -> Bool { live.activity.contains { $0.contains("Practice: \(s)") } }

        // The gate is what every route gets.
        check("practice.gateHandedOut", links.link(for: cam1.id) is PracticeGate && links.realLink(for: cam1.id) is ONVIFLink
              && links.link(for: cam1.id) === links.link(for: cam1.id))

        // Turning practice on stops a move Screens already had going: the gate would keep its stop from the camera.
        CameraMotion.drive(cam1.id, pan: 1, tilt: 0)
        _ = await wait(2) { PretendONVIFCamera.sent("ContinuousMove").count > 0 }
        let stopsBefore = PretendONVIFCamera.sent("Stop").count
        store.editShow { $0.cameraSettings.practice = true }
        check("practice.onStopsMove", await wait(3) { PretendONVIFCamera.sent("Stop").count > stopsBefore })
        check("practice.onLogged", await wait(2) { live.activity.contains { $0.contains("Camera practice is on") } })
        try? await Task.sleep(nanoseconds: 800_000_000)

        let before = commands()
        var switched: [String] = []
        cues.switchHook = { switched.append($0.name) }

        // The Cameras tab's controls.
        CameraMotion.drive(cam1.id, pan: -1, tilt: 0)
        CameraMotion.drive(cam1.id, pan: -1, tilt: 0)            // a held key renews the same move
        CameraMotion.zoom(cam1.id, 1)
        CameraMotion.focus(cam1.id, -1)
        CameraMotion.autoFocus(cam1.id, true)
        CameraMotion.focusOnce(cam1.id)
        CameraMotion.home(cam1.id)
        CameraMotion.stop(cam1.id)
        check("practice.tab.written", logged("would have moved Camera 1 left") && logged("would have zoomed Camera 1 in")
              && logged("would have focused Camera 1 nearer") && logged("would have sent Camera 1 home") && logged("would have stopped Camera 1"))
        check("practice.tab.heldKeyOnce", practice.entries.filter { $0.text == "would have moved Camera 1 left" }.count == 1)

        // Presets: a recall is written down; saving and deleting are refused, and Screens' notes stay as they were.
        let recall = await actions.recall(cam1.id, slot: 2)
        check("practice.preset.recall", (try? recall.get())?.contains("Practice is on") == true && logged("would have sent Camera 1 to Piano"))
        let presetsBefore = store.show.cameraPresets, onCameraBefore = actions.onCamera(cam1.id)
        let saved = await actions.save(cam1.id, slot: 50, name: "Practice test", replacing: false, byOperator: true)
        let deleted = await actions.delete(cam1.id, slot: 2, byOperator: true)
        if case .failure(let p) = saved { check("practice.preset.saveRefused", p.description.contains("Practice is on")) } else { check("practice.preset.saveRefused", false) }
        if case .failure(let p) = deleted { check("practice.preset.deleteRefused", p.description.contains("Practice is on")) } else { check("practice.preset.deleteRefused", false) }
        check("practice.preset.notesKept", store.show.cameraPresets == presetsBefore && actions.onCamera(cam1.id) == onCameraBefore
              && !PretendONVIFCamera.presetTokens.contains("50"))

        // A slide's action, a macro and a remote: nothing sent, written down, and the switch still happens.
        live.perform(.cameraPreset(camera: cam1.id, preset: 3, thenSwitch: true, after: nil), source: "test")
        check("practice.action.switchStillHappens", await wait(3) { switched == ["Camera 1"] } && logged("would have sent Camera 1 to Pulpit"))
        var song = Presentation(name: "Camera Practice Test Song", kind: .song, groups: [
            SlideGroup(name: "Verse 1", color: SlideGroup.defaultColor(for: "Verse"), slides: [Slide.text("Verse words")]),
        ])
        song.groups[0].slides[0].actions = [.cameraPreset(camera: cam2.id, preset: 6, thenSwitch: false, after: nil)]
        store.update(song)
        made.append(song.id)
        live.trigger(Live.Cue(presentationID: song.id, index: 0))
        check("practice.slide", await wait(3) { logged("would have sent Camera 2 to Preset 6") })
        live.perform(.clear(.slide), source: "test")
        let macro = Macro(name: "Practice macro test", actions: [.cameraPreset(camera: cam1.id, preset: 4, thenSwitch: false, after: nil)])
        store.editShow { $0.macros.append(macro) }
        live.perform(.macro(macro.id), source: "test")
        check("practice.macro", await wait(3) { logged("would have sent Camera 1 to Preset 4") })
        switched = []
        check("practice.remote", TextCommand.outcome("preset Piano on Camera 1 then switch after 0.1", source: "TCP") == .ok)
        check("practice.remoteSwitches", await wait(3) { switched == ["Camera 1"] })
        live.perform(.cameraStop(cam2.id), source: "test")
        live.perform(.cameraStop(nil), source: "test")
        check("practice.ptzStop", logged("would have stopped Camera 2"))

        // Claude's tools, in Edit (no question).
        ui.mode = .program
        func run(_ name: String, _ input: [String: Any]) async -> AssistantTools.Outcome {
            await AssistantTools.run(name, input, confirm: { _ in true })
        }
        let moved = await run("camera_move", ["camera": "Camera 1", "direction": "up", "seconds": 0.1])
        let focused = await run("camera_focus", ["camera": "Camera 1", "mode": "far", "seconds": 0.1])
        let homed = await run("camera_home", ["camera": "Camera 2"])
        let stopped = await run("camera_stop", [:])
        let recalled = await run("camera_preset", ["action": "recall", "camera": "Camera 1", "preset": "Piano"])
        let toolSave = await run("camera_preset", ["action": "save", "camera": "Camera 1", "preset": "51", "name": "Practice"])
        let byLive = await run("live", ["command": "preset Pulpit on Camera 1"])
        check("practice.tools.say", !moved.isError && moved.text.contains("Practice is on") && !stopped.isError && stopped.text.contains("Practice is on")
              && !focused.isError && !homed.isError && !recalled.isError && recalled.text.contains("Practice is on") && toolSave.isError && !byLive.isError)
        check("practice.tools.written", logged("would have moved Camera 1 up") && logged("would have focused Camera 1 further") && logged("would have sent Camera 2 home"))
        try? await Task.sleep(nanoseconds: 600_000_000)

        // Reconnecting while practising sends nothing either (not even a stop it may owe).
        links.restart(cam1.id)
        let practisingBack = await backOnline(cam1.id)
        (links.realLink(for: cam2.id) as? ONVIFLink)?.start()
        _ = await backOnline(cam2.id)
        try? await Task.sleep(nanoseconds: 600_000_000)
        check("practice.reconnectWhilePractising", practisingBack && commands() == before)

        // Turning practice off and on again writes a move still held afresh.
        CameraMotion.drive(cam2.id, pan: 1, tilt: 0)
        store.editShow { $0.cameraSettings.practice = false }
        _ = await wait(2) { live.activity.last?.contains("Camera practice is off") == true }
        store.editShow { $0.cameraSettings.practice = true }
        _ = await wait(2) { live.activity.last?.contains("Camera practice is on") == true }
        CameraMotion.drive(cam2.id, pan: 1, tilt: 0)
        check("practice.toggleForgetsMoves", practice.entries.filter { $0.text == "would have moved Camera 2 right" }.count == 2)
        CameraMotion.stop(cam2.id)
        try? await Task.sleep(nanoseconds: 300_000_000)

        // Not one command reached either camera, from any of it; reading went on.
        check("practice.nothingSent", commands() == before)
        check("practice.stillReads", links.link(for: cam1.id)?.isOnline == true && actions.onCamera(cam1.id)?.isEmpty == false)

        // Only the operator turns it on or off.
        let off = await run("set_object", ["kind": "setting", "id": "cameraSettings", "object": ["value": ["enabled": true, "practice": false]]])
        check("practice.operatorOnly", off.isError && store.show.cameraSettings.practice)
        // The operator turns practice off; Claude's undo leaves it off, says nothing was undone, and the operator's
        // step stays on their own undo list.
        try? await Task.sleep(nanoseconds: 1_000_000_000)        // its own undo step, not part of an earlier burst
        Store.withTestActing { store.editShow { $0.cameraSettings.practice = false } }
        let undo = await run("undo", [:])
        check("practice.undoKeepsOperators", !store.show.cameraSettings.practice)
        check("practice.undoSaysNothing", !undo.isError && undo.text.contains("Nothing was undone") && store.nextUndoIsOperators)
        store.undo()
        check("practice.operatorUndoKept", store.show.cameraSettings.practice)
        store.editShow { $0.cameraSettings.practice = true }
        let read = await run("get_object", ["kind": "setting", "id": "cameraSettings"])
        check("practice.readable", !read.isError && read.text.contains("practice"))

        // Claude can see it.
        let report = CameraTools.report()
        check("practice.getCameras", report["practice"] as? Bool == true && (report["practice_note"] as? String)?.contains("nothing is sent") == true
              && (report["practice_would_have"] as? [String])?.isEmpty == false)
        check("practice.getNow", (CameraOnAir.report()?["practice"] as? String)?.hasPrefix("on") == true)

        // The banner's words.
        check("practice.words", CameraPracticeBanner.sentence("would have sent Camera 1 to Piano") == "Would have sent Camera 1 to Piano"
              && CameraPractice.direction(pan: 0.3, tilt: -0.2) == "down and right" && CameraPractice.direction(pan: 0, tilt: 0) == nil
              && CameraPracticeSwitch.title == "Practice: don't send anything to the cameras")

        // Off again: commands reach the camera.
        store.editShow { $0.cameraSettings.practice = false }
        let gotos = PretendONVIFCamera.sent("GotoPreset").count
        let back = await actions.recall(cam1.id, slot: 2)
        check("practice.offSendsAgain", (try? back.get())?.contains("is going to") == true && PretendONVIFCamera.sent("GotoPreset").count == gotos + 1)
        check("practice.offLogged", await wait(2) { live.activity.contains { $0.contains("Camera practice is off") } })
        cues.switchHook = nil
    }
}
#endif
