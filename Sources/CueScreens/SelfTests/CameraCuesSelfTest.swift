// Development self-tests: compiled into debug builds only, never into a release.
#if DEBUG
import Foundation
import AppKit
import SwiftUI

/// The camera action on slides, macros, remotes and the connector (`Action.cameraPreset`, `CameraCues`), against the
/// pretend ONVIF camera inside the app, part of the bugfix suite: the command words; recall, wait, switch in that
/// order; the wait is the action's, else the preset's travel time, else the camera's; the camera moves even when it
/// counts as on air; the latest action wins; Clear all cancels a waiting switch without stopping the camera; a
/// missing preset does nothing and says so (amber in Edit); the switch runs the camera's switch macro, which can't
/// set itself off again; slide_actions keeps one camera action per camera beside lighting cues; the live tool asks
/// first in Show. Nothing here reaches a real camera, and no slide here sends OSC or MIDI.
extension BugfixSelfTest {
    /// The camera action checks on their own: CUESCREENS_CAMERACUESTEST=<report.json>. They are also part of BUGFIX.
    @MainActor static func cameraCuesRunIfAsked() {
        guard let out = ProcessInfo.processInfo.environment["CUESCREENS_CAMERACUESTEST"] else { return }
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 1_000_000_000)
            var r: [String: Any] = [:]
            func check(_ name: String, _ ok: Bool) { r[name] = ok }
            await cameraCues(check)
            r["failed"] = r.filter { ($0.value as? Bool) == false }.map(\.key).sorted()
            if let d = try? JSONSerialization.data(withJSONObject: r, options: [.prettyPrinted, .sortedKeys]) { try? d.write(to: URL(fileURLWithPath: out)) }
            NSApp.terminate(nil)
        }
    }

    @MainActor static func cameraCues(_ check: (String, Bool) -> Void) async {
        let store = Store.shared, ui = UIState.shared, live = Live.shared
        let cues = CameraCues.shared, actions = CameraPresetActions.shared, links = CameraLinks.shared
        let wasShow = store.show, wasMode = ui.mode, undoCount = store.connectorUndoCount
        let wasStage = live.stageMessage
        var made: [UUID] = []
        defer {
            for id in made { store.delete(id) }
            store.dropConnectorUndo(since: undoCount)
            cues.resetForTests(); links.resetForTests(); actions.resetForTests()
            ONVIFLink.sessionConfiguration = nil
            ui.mode = wasMode
            store.editShow { $0 = wasShow }
            live.perform(.hideStageMessage, source: "test")
            if let wasStage { live.perform(.stageMessage(wasStage), source: "test") }
            links.sync()
        }
        func sent(_ op: String) -> Int { PretendONVIFCamera.sent(op).count }
        func lastGoto() -> String? { PretendONVIFCamera.sent("GotoPreset").last.flatMap { s in
            s.range(of: #"<tptz:PresetToken>[^<]*</tptz:PresetToken>"#, options: .regularExpression).map { String(s[$0]) } } }
        func token(_ n: Int) -> String { "<tptz:PresetToken>\(n)</tptz:PresetToken>" }

        // Two pretend cameras (both answered by the pretend camera in the app).
        PretendONVIFCamera.reset()
        ONVIFLink.sessionConfiguration = { PretendONVIFCamera.configuration() }
        links.resetForTests()
        links.factory = { c in ONVIFLink(host: c.host, port: UInt16(clamping: c.port), login: { PretendONVIFCamera.login }) }
        let cam1 = Camera(name: "Camera 1", host: "127.0.0.1", port: 8080)
        let cam2 = Camera(name: "Camera 2", host: "127.0.0.1", port: 8081)
        store.editShow { s in
            s.cameras = [cam1, cam2]; s.cameraSettings.enabled = true
            s.cameraPresets = [CameraPreset(cameraID: cam1.id, slot: 2, name: "Piano"),
                               CameraPreset(cameraID: cam1.id, slot: 5, name: "Wide on stage"),
                               CameraPreset(cameraID: cam1.id, slot: 3, name: "Pulpit", travelSeconds: 0.3)]
        }
        links.sync()
        let online = await presetWait(5) { actions.onCamera(cam1.id)?.isEmpty == false && actions.onCamera(cam2.id)?.isEmpty == false }
        check("cameraCues.online", online)

        // MARK: Words

        let piano = Action.cameraPreset(camera: cam1.id, preset: 2, thenSwitch: false, after: nil)
        check("cameraCues.words.move", CommandParser.parse("preset Piano on Camera 1") == [piano])
        check("cameraCues.words.switch", CommandParser.parse("preset piano on camera 1 then switch")
              == [.cameraPreset(camera: cam1.id, preset: 2, thenSwitch: true, after: nil)])
        check("cameraCues.words.after", CommandParser.parse("preset 7 on Camera 2 then switch after 2.5")
              == [.cameraPreset(camera: cam2.id, preset: 7, thenSwitch: true, after: 2.5)]
              && CommandParser.parse("preset 7 on Camera 2 switch after 3 seconds") == [.cameraPreset(camera: cam2.id, preset: 7, thenSwitch: true, after: 3)])
        check("cameraCues.words.onInName", CommandParser.parse("preset Wide on stage on Camera 1") == [.cameraPreset(camera: cam1.id, preset: 5, thenSwitch: false, after: nil)])
        check("cameraCues.words.byNumberAndId", CommandParser.parse("preset 2 on \(cam1.id.uuidString)") == [piano]
              && CommandParser.parse("preset Preset 2 on Camera 1") == [piano])
        check("cameraCues.words.unknown", CommandParser.parse("preset Piano on Camera 9").isEmpty && CommandParser.parse("preset Balcony on Camera 1").isEmpty
              && CommandParser.parse("preset 200 on Camera 1").isEmpty && CommandParser.parse("preset 2 on Camera 1 then switch after 90").isEmpty
              && CommandParser.parse("preset Piano").isEmpty)
        check("cameraCues.words.why", CameraCueWords.why("preset Balcony on Camera 1")?.contains("Piano") == true
              && CameraCueWords.why("preset Piano on Camera 9")?.contains("Camera 2") == true
              && CameraCueWords.why("preset Piano on Camera 1") == nil && CameraCueWords.why("next") == nil)
        check("cameraCues.words.stop", CommandParser.parse("ptz stop") == [.cameraStop(nil)] && CommandParser.parse("ptz stop Camera 2") == [.cameraStop(cam2.id)]
              && CommandParser.parse("ptz stop all") == [.cameraStop(nil)] && CommandParser.parse("ptz go").isEmpty)
        // "camera" keeps its old meaning (a source on the video input layer); no camera word starts with it.
        check("cameraCues.words.cameraUntouched", !CommandParser.parse("camera").contains { if case .cameraPreset = $0 { return true }; return false })
        let sw = Action.cameraPreset(camera: cam1.id, preset: 3, thenSwitch: true, after: 1.5)
        // A preset whose own name is a number reads back by its slot, not as the slot that number names.
        store.editShow { $0.editCameraPreset(cam1.id, slot: 8) { $0.name = "4" } }
        let named4 = Action.cameraPreset(camera: cam1.id, preset: 8, thenSwitch: false, after: nil)
        check("cameraCues.words.numberName", CameraCueWords.words(named4) == "preset 8 on Camera 1" && CommandParser.parse(CameraCueWords.words(named4)!) == [named4])
        check("cameraCues.words.readBack", [piano, sw, .cameraStop(nil), .cameraStop(cam2.id)].allSatisfy { a in
            CameraCueWords.words(a).map { CommandParser.parse($0) == [a] } == true })

        // Kept in a slide like any action, and an older show still loads.
        var slide = Slide.text("Chorus")
        slide.actions = [sw, .cameraStop(nil)]
        let back = (try? JSONEncoder().encode(slide)).flatMap { try? JSONDecoder().decode(Slide.self, from: $0) }
        check("cameraCues.codable", back?.actions == slide.actions)

        // Words for Edit, its chip and its kind.
        check("cameraCues.sentence", piano.named == "Camera 1 to Piano, only move it" && sw.named == "Camera 1 to Pulpit, then switch after 1.5 s"
              && Action.cameraPreset(camera: cam1.id, preset: 3, thenSwitch: true, after: nil).named == "Camera 1 to Pulpit, then switch after 0.3 s"
              && Action.cameraPreset(camera: cam1.id, preset: 2, thenSwitch: true, after: nil).named == "Camera 1 to Piano, then switch after 1 s")
        check("cameraCues.kind", piano.category == .camera && piano.stepTag == "Camera" && ActionCategory.camera.title == "Cameras"
              && CommandChip.tint(for: piano) == ActionCategory.camera.defaultColor.color && piano.destination == nil)
        // A missing preset, a removed camera, camera control off: amber in Edit, with why.
        let missing = Action.cameraPreset(camera: cam1.id, preset: 99, thenSwitch: true, after: nil)
        check("cameraCues.amber", missing.cameraProblem?.contains("no preset 99") == true && CommandChip.tint(for: missing) == Signal.warning
              && Action.cameraPreset(camera: UUID(), preset: 2, thenSwitch: false, after: nil).cameraProblem != nil && piano.cameraProblem == nil)

        // MARK: Running

        var switched: [String] = []
        cues.switchHook = { switched.append($0.name) }

        // Recall, wait (the preset's travel time), switch, in that order. The camera has no video input picked, so it
        // counts as on air: it moves all the same (the church's decision).
        check("cameraCues.countsAsOnAir", CameraOnAir.state(store.show.camera(cam1.id)!).treatAsOnAir)
        var gotos = sent("GotoPreset")
        let start = Date()
        live.perform(.cameraPreset(camera: cam1.id, preset: 3, thenSwitch: true, after: nil), source: "test")
        let recalled = await presetWait(3) { sent("GotoPreset") == gotos + 1 }
        let waiting = await presetWait(1) { cues.pending[cam1.id] != nil }
        check("cameraCues.recallFirst", recalled && lastGoto() == token(3) && switched.isEmpty)
        check("cameraCues.pendingShown", waiting && (AssistantTools.liveState()["camera_switch_waiting"] as? [String])?.first?.contains("Camera 1 to Pulpit") == true)
        let didSwitch = await presetWait(3) { switched == ["Camera 1"] }
        check("cameraCues.switchAfterTravel", didSwitch && Date().timeIntervalSince(start) >= 0.3 && cues.pending.isEmpty)
        check("cameraCues.waitTimes", CameraCues.wait(cam1, 3, after: nil) == 0.3 && CameraCues.wait(cam1, 2, after: nil) == Camera.defaultTravel
              && CameraCues.wait(cam1, 3, after: 4) == 4 && Camera.defaultTravel == 1)

        // Only move: no switch.
        switched = []
        gotos = sent("GotoPreset")
        live.perform(piano, source: "test")
        _ = await presetWait(3) { sent("GotoPreset") == gotos + 1 }
        try? await Task.sleep(nanoseconds: 300_000_000)
        check("cameraCues.onlyMove", sent("GotoPreset") == gotos + 1 && switched.isEmpty)

        // Latest wins on one camera: the newer action's switch is the only one.
        switched = []
        live.perform(.cameraPreset(camera: cam1.id, preset: 2, thenSwitch: true, after: 0.8), source: "test")
        _ = await presetWait(2) { cues.pending[cam1.id] != nil }
        live.perform(.cameraPreset(camera: cam1.id, preset: 3, thenSwitch: true, after: 0.2), source: "test")
        try? await Task.sleep(nanoseconds: 1_400_000_000)
        check("cameraCues.latestWins.sameCamera", switched == ["Camera 1"] && lastGoto() == token(3))

        // Latest wins across cameras: a newer switch to Camera 2 drops Camera 1's waiting switch.
        switched = []
        live.perform(.cameraPreset(camera: cam1.id, preset: 2, thenSwitch: true, after: 0.8), source: "test")
        _ = await presetWait(2) { cues.pending[cam1.id] != nil }
        live.perform(.cameraPreset(camera: cam2.id, preset: 4, thenSwitch: true, after: 0.1), source: "test")
        try? await Task.sleep(nanoseconds: 1_400_000_000)
        check("cameraCues.latestWins.otherCamera", switched == ["Camera 2"])

        // Only moving another camera leaves a waiting switch alone.
        switched = []
        live.perform(.cameraPreset(camera: cam1.id, preset: 2, thenSwitch: true, after: 0.5), source: "test")
        _ = await presetWait(2) { cues.pending[cam1.id] != nil }
        live.perform(.cameraPreset(camera: cam2.id, preset: 4, thenSwitch: false, after: nil), source: "test")
        _ = await presetWait(2) { switched == ["Camera 1"] }
        check("cameraCues.moveOtherKeepsSwitch", switched == ["Camera 1"])

        // Clear all cancels a waiting switch; the camera is not stopped.
        switched = []
        let stops = sent("Stop")
        live.perform(.cameraPreset(camera: cam1.id, preset: 3, thenSwitch: true, after: 0.6), source: "test")
        _ = await presetWait(2) { cues.pending[cam1.id] != nil }
        live.perform(.clearAll, source: "test")
        try? await Task.sleep(nanoseconds: 1_000_000_000)
        check("cameraCues.clearAllCancels", switched.isEmpty && cues.pending.isEmpty && sent("Stop") == stops
              && live.activity.last { $0.contains("Clear all") && $0.contains("cancelled") } != nil)

        // A missing preset: nothing sent, no switch, and the log says why.
        gotos = sent("GotoPreset")
        live.perform(missing, source: "test")
        _ = await presetWait(2) { live.activity.last?.contains("no preset 99") == true }
        try? await Task.sleep(nanoseconds: 300_000_000)
        check("cameraCues.missingPreset", sent("GotoPreset") == gotos && switched.isEmpty
              && live.activity.contains { $0.contains("no preset 99") && $0.contains("No switch") })

        // Camera control off: nothing sent, and it says so.
        store.editShow { $0.cameraSettings.enabled = false }
        gotos = sent("GotoPreset")
        live.perform(piano, source: "test")
        _ = await presetWait(2) { live.activity.last?.contains("Camera control is off") == true }
        check("cameraCues.controlOff", sent("GotoPreset") == gotos && piano.cameraProblem?.contains("Camera control is off") == true)
        store.editShow { $0.cameraSettings.enabled = true }
        links.sync()
        _ = await presetWait(5) { actions.onCamera(cam1.id)?.isEmpty == false && actions.onCamera(cam2.id)?.isEmpty == false }

        // ptz stop stops a moving camera.
        links.link(for: cam1.id)?.drive(pan: 0.5, tilt: 0)
        try? await Task.sleep(nanoseconds: 300_000_000)
        let stopsBefore = sent("Stop")
        live.perform(.cameraStop(cam1.id), source: "test")
        let stopped = await presetWait(2) { sent("Stop") > stopsBefore }
        check("cameraCues.ptzStop", stopped)

        // MARK: Slides, macros and remotes

        // A slide's camera action runs when the slide goes live (the slide has nothing else on it).
        var song = Presentation(name: "Camera Cue Test Song", kind: .song, groups: [
            SlideGroup(name: "Verse 1", color: SlideGroup.defaultColor(for: "Verse"), slides: [Slide.text("Verse words")]),
            SlideGroup(name: "Chorus", color: SlideGroup.defaultColor(for: "Chorus"), slides: [Slide.text("Chorus words"), Slide.text("More chorus")]),
        ])
        song.groups[0].slides[0].actions = [.cameraPreset(camera: cam2.id, preset: 6, thenSwitch: false, after: nil)]
        store.update(song)
        made.append(song.id)
        gotos = sent("GotoPreset")
        live.trigger(Live.Cue(presentationID: song.id, index: 0))
        check("cameraCues.fromSlide", await presetWait(3) { sent("GotoPreset") == gotos + 1 } && lastGoto() == token(6))
        live.perform(.clear(.slide), source: "test")

        // A macro step.
        let macro = Macro(name: "Piano shot test", actions: [.cameraPreset(camera: cam1.id, preset: 4, thenSwitch: false, after: nil)])
        store.editShow { $0.macros.append(macro) }
        gotos = sent("GotoPreset")
        live.perform(.macro(macro.id), source: "test")
        check("cameraCues.fromMacro", await presetWait(3) { sent("GotoPreset") == gotos + 1 } && lastGoto() == token(4))

        // A remote (TCP's words), even with "then switch": moving a camera the operator set up is allowed from a remote.
        switched = []
        gotos = sent("GotoPreset")
        check("cameraCues.fromRemote", TextCommand.outcome("preset Pulpit on Camera 1 then switch after 0.1", source: "TCP") == .ok
              && TextCommand.outcome("preset Nowhere on Camera 1", source: "UDP") == .unknown)
        _ = await presetWait(3) { switched == ["Camera 1"] }
        check("cameraCues.fromRemoteSwitches", sent("GotoPreset") == gotos + 1 && switched == ["Camera 1"])
        check("cameraCues.remoteHelp", RemoteCommands.text.contains { $0.title == "Cameras" && $0.entries.contains { $0.command.hasPrefix("preset") } }
              && RemoteCommands.text.flatMap(\.entries).contains { $0.command.hasPrefix("ptz stop") })

        // The real switch: the camera's switch macro. A switch macro that says "then switch" itself only moves its
        // camera, so it can't run itself over and over.
        cues.switchHook = nil
        let switchMacro = Macro(name: "Camera 1 switch test", actions: [.stageMessage("Camera 1 is up"),
                                                                       .cameraPreset(camera: cam1.id, preset: 2, thenSwitch: true, after: 0)])
        store.editShow { s in
            s.macros.append(switchMacro)
            if let i = s.cameras.firstIndex(where: { $0.id == cam1.id }) { s.cameras[i].switchMacroID = switchMacro.id }
        }
        gotos = sent("GotoPreset")
        live.perform(.cameraPreset(camera: cam1.id, preset: 3, thenSwitch: true, after: 0.1), source: "test")
        let macroRan = await presetWait(3) { live.stageMessage == "Camera 1 is up" }
        try? await Task.sleep(nanoseconds: 1_500_000_000)
        check("cameraCues.switchMacro", macroRan && live.lastMacroID == switchMacro.id)
        check("cameraCues.switchMacroNoLoop", sent("GotoPreset") == gotos + 2 && cues.pending.isEmpty)

        // The same through a macro the switch macro runs: still only one switch, however deep the "then switch" is.
        let inner = Macro(name: "Piano shot inner test", actions: [.cameraPreset(camera: cam1.id, preset: 2, thenSwitch: true, after: 0)])
        let outer = Macro(name: "Camera 1 nested switch test", actions: [.stageMessage("Camera 1 nested"), .macro(inner.id)])
        store.editShow { s in
            s.macros += [inner, outer]
            if let i = s.cameras.firstIndex(where: { $0.id == cam1.id }) { s.cameras[i].switchMacroID = outer.id }
        }
        let logAt = live.activity.count
        gotos = sent("GotoPreset")
        live.perform(.cameraPreset(camera: cam1.id, preset: 3, thenSwitch: true, after: 0.1), source: "test")
        let nestedRan = await presetWait(3) { live.stageMessage == "Camera 1 nested" }
        try? await Task.sleep(nanoseconds: 2_500_000_000)
        let switches = live.activity.suffix(max(0, live.activity.count - logAt)).filter { $0.contains("switching to Camera 1") }.count
        check("cameraCues.switchMacroNestedNoLoop", nestedRan && switches == 1 && sent("GotoPreset") == gotos + 2 && cues.pending.isEmpty)

        // From a remote: the switch macro still switches, but the video input fallback is refused, as "camera <name>"
        // is from a remote; the camera still moves.
        live.perform(.hideStageMessage, source: "test")
        gotos = sent("GotoPreset")
        check("cameraCues.remoteMacroSwitch", TextCommand.outcome("preset Pulpit on Camera 1 then switch after 0.1", source: "TCP") == .ok)
        check("cameraCues.remoteMacroSwitchRan", await presetWait(3) { live.stageMessage == "Camera 1 nested" } && sent("GotoPreset") >= gotos + 1)
        try? await Task.sleep(nanoseconds: 1_000_000_000)
        store.editShow { s in
            if let i = s.cameras.firstIndex(where: { $0.id == cam1.id }) { s.cameras[i].switchMacroID = nil; s.cameras[i].inputID = "camera:TEST-DEVICE" }
        }
        let inputBefore = live.videoInput
        gotos = sent("GotoPreset")
        check("cameraCues.remoteFallbackAccepted", TextCommand.outcome("preset Pulpit on Camera 1 then switch after 0.1", source: "TCP") == .ok)
        let refusedLogged = await presetWait(3) { live.activity.last?.contains("a remote can't put its video input on screen") == true }
        check("cameraCues.remoteFallbackRefused", refusedLogged && sent("GotoPreset") == gotos + 1 && live.videoInput == inputBefore
              && live.videoInput?.path != "camera:TEST-DEVICE")
        store.editShow { s in if let i = s.cameras.firstIndex(where: { $0.id == cam1.id }) { s.cameras[i].inputID = nil } }
        // With no switch macro, the camera's video input goes on the video input layer.
        let withInput = Camera(name: "X", inputID: "camera:TEST-DEVICE")
        check("cameraCues.inputFallback", CameraCues.inputRef(withInput)?.kind == .camera && CameraCues.inputRef(withInput)?.path == "camera:TEST-DEVICE"
              && CameraCues.inputRef(Camera(name: "Y", inputID: "ndi:HOST (Cam)"))?.kind == .ndi && CameraCues.inputRef(Camera(name: "Z")) == nil)

        // MARK: The connector

        var asked: [String] = []
        func run(_ name: String, _ input: [String: Any], yes: Bool = true) async -> AssistantTools.Outcome {
            await AssistantTools.run(name, input, confirm: { q in asked.append(q); return yes })
        }
        // The owner's example: the chorus of a song recalls the Piano preset on Camera 1, then switches to it. The
        // chorus's first slide already has a lighting cue; it stays, first, as it was.
        let lights = Action.sendOSC(host: "127.0.0.1", port: Lightkey.port, address: Lightkey.address(page: "Worship", cue: "Chorus"), args: [])
        store.editSlide(song.groups[1].slides[0].id, in: song.id) { $0.actions = [lights] }
        ui.mode = .program
        asked = []
        let gotosBefore = sent("GotoPreset")
        var out = await run("slide_actions", ["presentation": song.name, "slide": 2, "add": ["preset Piano on Camera 1 then switch"]])
        var chorus = store.presentation(song.id)?.groups[1].slides[0].actions ?? []
        check("cameraCues.tool.ownersExample", !out.isError && chorus == [lights, .cameraPreset(camera: cam1.id, preset: 2, thenSwitch: true, after: nil)]
              && out.text.contains("Camera 1 to Piano, then switch after 1 s") && asked.isEmpty && sent("GotoPreset") == gotosBefore)
        // A second camera action for the same camera replaces the first; the lighting cue stays.
        out = await run("slide_actions", ["presentation": song.name, "slide": 2, "add": ["preset Pulpit on Camera 1"]])
        chorus = store.presentation(song.id)?.groups[1].slides[0].actions ?? []
        check("cameraCues.tool.oneActionPerCamera", chorus == [lights, .cameraPreset(camera: cam1.id, preset: 3, thenSwitch: false, after: nil)])
        // Undo puts the slide back as it was before each of Claude's changes: the Piano action, then only the lighting
        // cue. (Claude's own undo steps are taken directly: the test's own edits would otherwise come first.)
        let slideNow = { store.presentation(song.id)?.groups[1].slides[0].actions ?? [] }
        func undoClaude() {
            let n = store.connectorUndoCount
            guard n > undoCount else { return }
            store.revertConnectorChange(to: store.connectorUndo[n - 1].snapshot)
            store.dropConnectorUndo(since: n - 1)
        }
        undoClaude()
        let afterOne = slideNow()
        undoClaude()
        check("cameraCues.tool.undoable", afterOne == [lights, .cameraPreset(camera: cam1.id, preset: 2, thenSwitch: true, after: nil)] && slideNow() == [lights])
        out = await run("slide_actions", ["presentation": song.name, "slide": 2, "add": ["preset Balcony on Camera 1"]])
        check("cameraCues.tool.unknownSaysWhy", out.isError && out.text.contains("Not understood") && out.text.contains("Piano"))
        // live: in Edit Claude may move a camera without asking; in Show the operator is asked, and a no moves nothing.
        asked = []
        gotos = sent("GotoPreset")
        out = await run("live", ["command": "preset Piano on Camera 1"])
        _ = await presetWait(2) { sent("GotoPreset") == gotos + 1 }
        check("cameraCues.tool.liveEdit", !out.isError && asked.isEmpty && sent("GotoPreset") == gotos + 1)
        ui.mode = .operate
        asked = []
        gotos = sent("GotoPreset")
        out = await run("live", ["command": "preset Piano on Camera 1"], yes: false)
        try? await Task.sleep(nanoseconds: 300_000_000)
        check("cameraCues.tool.liveShowAsks", asked.contains { $0.contains("Camera 1 to Piano") } && sent("GotoPreset") == gotos)
        // A macro that moves a camera asks too, naming the macro.
        asked = []
        gotos = sent("GotoPreset")
        out = await run("live", ["command": "macro \(macro.name)"], yes: false)
        try? await Task.sleep(nanoseconds: 300_000_000)
        check("cameraCues.tool.liveShowAsksMacro", asked.contains { $0.contains(macro.name) && $0.contains("Camera 1 to") } && sent("GotoPreset") == gotos)
        ui.mode = .program
        out = await run("live", ["command": "preset Nowhere on Camera 1"])
        check("cameraCues.tool.liveWhy", out.isError && out.text.contains("Its presets"))
        out = await run("create_macro", ["name": "Piano shot", "commands": ["preset Piano on Camera 1 then switch after 2"]])
        check("cameraCues.tool.macro", !out.isError && store.show.macros.first { $0.name == "Piano shot" }?.actions
              == [.cameraPreset(camera: cam1.id, preset: 2, thenSwitch: true, after: 2)])

        // MARK: How it looks

        // The chorus's first slide as Edit shows it: a lighting cue, then the camera action; the editor's fields; an
        // action whose preset is gone, in amber; the chips on a thumbnail. CUESCREENS_CAMERACUESHOTS=<folder> saves them.
        out = await run("slide_actions", ["presentation": song.name, "slide": 2, "add": ["preset Piano on Camera 1 then switch"]])
        let chorusID = song.groups[1].slides[0].id
        let wasPresentation = ui.presentationID, wasSlide = ui.selectedSlideID
        defer { ui.presentationID = wasPresentation; ui.selectedSlideID = wasSlide }
        ui.presentationID = song.id
        ui.selectedSlideID = chorusID
        var edited = Action.cameraPreset(camera: cam1.id, preset: 2, thenSwitch: true, after: nil)
        var gone = missing
        let chorusSlide = store.presentation(song.id)?.groups[1].slides[0] ?? Slide.text("")
        var amberSlide = chorusSlide
        amberSlide.actions.append(missing)
        let thumb = ZStack(alignment: .bottomLeading) {
            RoundedRectangle(cornerRadius: 4).fill(Color.black)
            Text("Chorus words").font(Signal.sans(11, .semibold)).foregroundStyle(.white).frame(maxWidth: .infinity, maxHeight: .infinity)
            SlideActionBadges(presentationID: song.id, slide: amberSlide).padding(4)
        }.frame(width: 220, height: 124)
        let views: [(String, AnyView, NSSize)] = [
            ("slide-panel-actions", AnyView(SlidePanel()), NSSize(width: 380, height: 900)),
            ("camera-action-editor", AnyView(ActionEditor(action: Binding(get: { edited }, set: { edited = $0 }))), NSSize(width: 360, height: 260)),
            ("camera-action-missing-preset", AnyView(ActionEditor(action: Binding(get: { gone }, set: { gone = $0 }))), NSSize(width: 360, height: 240)),
            ("camera-action-steps", AnyView(StepList(actions: .constant(amberSlide.actions), numbered: false)), NSSize(width: 420, height: 170)),
            ("thumbnail-chips", AnyView(thumb), NSSize(width: 250, height: 150)),
        ]
        let shots = ProcessInfo.processInfo.environment["CUESCREENS_CAMERACUESHOTS"].map { URL(fileURLWithPath: $0) }
        var drawn = 0
        for (name, v, size) in views {
            let host = NSHostingView(rootView: v.padding(12).frame(width: size.width, height: size.height, alignment: .topLeading)
                .background(Signal.bg).environment(\.colorScheme, .dark))
            host.frame = NSRect(origin: .zero, size: size)
            let window = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.contentView = host
            host.layoutSubtreeIfNeeded()
            try? await Task.sleep(nanoseconds: 400_000_000)
            host.layoutSubtreeIfNeeded()
            if host.fittingSize.width > 0 { drawn += 1 }
            if let shots, let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) {
                host.cacheDisplay(in: host.bounds, to: rep)
                try? FileManager.default.createDirectory(at: shots, withIntermediateDirectories: true)
                try? rep.representation(using: .png, properties: [:])?.write(to: shots.appendingPathComponent("\(name).png"))
            }
            window.close()
        }
        check("cameraCues.viewsDraw", drawn == views.count)
    }
}
#endif
