// Development self-tests: compiled into debug builds only, never into a release.
#if DEBUG
import Foundation
import AppKit
import CoreGraphics
import SwiftUI

/// Camera presets (Edit > Cameras and camera_preset) against the pretend ONVIF camera inside the app, part of the
/// bugfix suite: presets are the camera's own numbered slots, shared with the joystick; the dialpad's 0 to 9 are
/// offered first; a slot the camera has is written over only when asked (and Claude's save over and delete ask the
/// operator); every save and delete is checked against the camera's list read back; names, travel times and
/// pictures are kept in show.json for every service; recall moves freely in Edit and asks first in Show. Nothing
/// here reaches a real camera.
extension BugfixSelfTest {
    /// The preset checks on their own: CUESCREENS_CAMERAPRESETSTEST=<report.json>. They are also part of BUGFIX.
    @MainActor static func cameraPresetsRunIfAsked() {
        guard let out = ProcessInfo.processInfo.environment["CUESCREENS_CAMERAPRESETSTEST"] else { return }
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 1_000_000_000)
            var r: [String: Any] = [:]
            func check(_ name: String, _ ok: Bool) { r[name] = ok }
            await cameraPresets(check)
            r["failed"] = r.filter { ($0.value as? Bool) == false }.map(\.key).sorted()
            if let d = try? JSONSerialization.data(withJSONObject: r, options: [.prettyPrinted, .sortedKeys]) { try? d.write(to: URL(fileURLWithPath: out)) }
            NSApp.terminate(nil)
        }
    }

    @MainActor static func cameraPresets(_ check: (String, Bool) -> Void) async {
        let store = Store.shared, ui = UIState.shared
        let actions = CameraPresetActions.shared, links = CameraLinks.shared
        let wasShow = store.show, wasMode = ui.mode, undoCount = store.connectorUndoCount
        defer {
            store.dropConnectorUndo(since: undoCount)
            links.resetForTests(); actions.resetForTests()
            ONVIFLink.sessionConfiguration = nil
            ui.mode = wasMode
            store.editShow { $0 = wasShow }
            links.sync()
        }
        func json(_ s: String) -> [String: Any] { (try? JSONSerialization.jsonObject(with: Data(s.utf8))) as? [String: Any] ?? [:] }
        func sent(_ op: String) -> Int { PretendONVIFCamera.sent(op).count }

        // MARK: The stored notes

        let camA = UUID(), gone = UUID()
        let odd = """
        {"cameras":[{"id":"\(camA)","name":"Camera 1","host":"127.0.0.1"}],
         "cameraPresets":[
          {"cameraID":"\(camA)","slot":2,"name":"  Piano\\nleft  ","travelSeconds":99,"picture":"Camera presets/../../show.json"},
          {"cameraID":"\(camA)","slot":2,"name":"Twice"},
          {"cameraID":"\(camA)","slot":500,"name":"Too high"},
          {"cameraID":"\(gone)","slot":1,"name":"No camera"},
          {"cameraID":"\(camA)","name":"No slot"},
          {"cameraID":"\(camA)","slot":4,"travelSeconds":-3,"picture":"Camera presets/\(camA)/4-abc.jpg"}]}
        """
        let decoded = try? JSONDecoder().decode(ShowConfig.self, from: Data(odd.utf8))
        let kept = decoded?.cameraPresets ?? []
        check("cameraPresets.decodeSettles", kept.map(\.slot) == [2, 4] && kept[0].name == "Piano left"
              && kept[0].travelSeconds == Camera.travelRange.upperBound && kept[0].picture == nil
              && kept[1].travelSeconds == 0 && kept[1].picture == "Camera presets/\(camA)/4-abc.jpg")
        check("cameraPresets.oldShowNone", (try? JSONDecoder().decode(ShowConfig.self, from: Data("{}".utf8)))?.cameraPresets.isEmpty == true)
        check("cameraPresets.pictureStaysInFolder", !CameraPresetPictures.isOurs("Camera presets/../show.json")
              && !CameraPresetPictures.isOurs("/etc/passwd.jpg") && !CameraPresetPictures.isOurs("Media/x.jpg")
              && CameraPresetPictures.isOurs("Camera presets/\(camA)/2-1a2b3c4d.jpg"))
        check("cameraPresets.nameLimit", CameraPreset.cleanName(String(repeating: "a", count: 200)).count == CameraPreset.nameLimit)

        // The dialpad's 0 to 9 first, then the next free number; a typed number only when the cameras keep it.
        check("cameraPresets.suggestDialpadFirst", CameraPresetSlots.suggested(used: [1, 2, 3, 4, 5, 6, 7, 8, 33]) == 0
              && CameraPresetSlots.suggested(used: Set(0...9).union([10, 11, 31])) == 12
              && CameraPresetSlots.suggested(used: Set(CameraPresetSlots.all)) == nil)
        check("cameraPresets.parseSlot", CameraPresetSlots.parse(" 12 ") == 12 && CameraPresetSlots.parse("0") == 0
              && CameraPresetSlots.parse("127") == 127 && CameraPresetSlots.parse("128") == nil && CameraPresetSlots.parse("-1") == nil
              && CameraPresetSlots.parse("piano") == nil)

        // Rows: every slot the camera lists and every slot Screens has notes on; a number the camera gives as the
        // name reads as "Preset 2"; a note for a slot the camera doesn't list says so.
        var rowsShow = ShowConfig()
        rowsShow.cameras = [Camera(id: camA, name: "Camera 1")]
        rowsShow.cameraPresets = [CameraPreset(cameraID: camA, slot: 2, name: "Piano"), CameraPreset(cameraID: camA, slot: 40, name: "Old")]
        let rows = rowsShow.cameraPresetRows(camA, onCamera: [1: "1", 2: "2", 7: "Font"])
        check("cameraPresets.rows", rows.map(\.slot) == [1, 2, 7, 40] && rows.map(\.name) == ["Preset 1", "Piano", "Font", "Old"]
              && rows.map(\.onCamera) == [true, true, true, false])
        check("cameraPresets.rowsUnread", rowsShow.cameraPresetRows(camA, onCamera: nil).map(\.onCamera) == [nil, nil])
        check("cameraPresets.findByNumberOrName", rowsShow.cameraPresetSlot(camA, "piano", onCamera: nil) == 2
              && rowsShow.cameraPresetSlot(camA, "Preset 7", onCamera: nil) == 7 && rowsShow.cameraPresetSlot(camA, "7", onCamera: nil) == 7
              && rowsShow.cameraPresetSlot(camA, "Font", onCamera: [7: "Font"]) == 7 && rowsShow.cameraPresetSlot(camA, "Pulpit", onCamera: nil) == nil)

        // MARK: Against the pretend camera

        PretendONVIFCamera.reset()                    // the church's Camera 2 as measured: 1 to 8 and 33
        ONVIFLink.sessionConfiguration = { PretendONVIFCamera.configuration() }
        links.resetForTests()
        links.factory = { c in ONVIFLink(host: c.host, port: UInt16(clamping: c.port), login: { PretendONVIFCamera.login }) }
        // A small picture stands in for the camera's stream (the real stream is checked below with the pretend RTSP camera).
        var stills = 0
        actions.takeStill = { _ in stills += 1; return .success(testJPEG(red: 40)) }
        let cam = Camera(name: "Camera 1", host: "127.0.0.1")
        store.editShow { s in s.cameras = [cam]; s.cameraSettings.enabled = true; s.cameraPresets = [] }
        links.sync()
        let online = await presetWait(4) { actions.onCamera(cam.id)?.isEmpty == false }
        check("cameraPresets.listFromCamera", online && Set(actions.onCamera(cam.id)?.keys ?? [:].keys) == [1, 2, 3, 4, 5, 6, 7, 8, 33]
              && actions.rows(cam.id).map(\.slot) == [1, 2, 3, 4, 5, 6, 7, 8, 33])
        check("cameraPresets.suggestsZero", actions.suggestedSlot(cam.id) == 0)

        // Save to a free number: written once, read back, named in Screens, picture taken and kept in the library.
        var before = (set: sent("SetPreset"), get: sent("GetPresets"))
        var r = await actions.save(cam.id, slot: 0, name: "Piano", replacing: false)
        var p0 = store.show.cameraPreset(cam.id, slot: 0)
        let pic0 = p0?.picture.flatMap { CameraPresetPictures.url($0) }
        check("cameraPresets.save", (try? r.get()) != nil && PretendONVIFCamera.presetTokens.contains("0")
              && sent("SetPreset") == before.set + 1 && sent("GetPresets") > before.get
              && p0?.name == "Piano" && p0?.savedAt != nil && actions.onCamera(cam.id)?[0] != nil)
        check("cameraPresets.savePicture", stills == 1 && pic0.map { FileManager.default.fileExists(atPath: $0.path) } == true
              && pic0?.path.hasPrefix(store.root.appendingPathComponent(CameraPresetPictures.folder).path) == true)
        check("cameraPresets.saveSendsName", PretendONVIFCamera.sent("SetPreset").last?.contains("Piano") == true)
        check("cameraPresets.changeNamed", ChangeEntry.describe(wasShow, store.show).contains("camera presets"))

        // A number the camera has is never written over without a yes.
        before = (sent("SetPreset"), sent("GetPresets"))
        r = await actions.save(cam.id, slot: 2, name: "Pulpit", replacing: false)
        check("cameraPresets.inUseRefused", (try? r.get()) == nil && sent("SetPreset") == before.set
              && store.show.cameraPreset(cam.id, slot: 2) == nil
              && actions.note[cam.id]?.problem == true && actions.note[cam.id]?.text.contains("Save over") == true)

        // Save over, once agreed: written, read back, the new picture replaces the old file.
        r = await actions.save(cam.id, slot: 2, name: "Pulpit", replacing: true)
        check("cameraPresets.saveOver", (try? r.get()) != nil && sent("SetPreset") == before.set + 1
              && PretendONVIFCamera.sent("SetPreset").last?.contains("<tptz:PresetToken>2</tptz:PresetToken>") == true
              && store.show.cameraPreset(cam.id, slot: 2)?.name == "Pulpit")
        r = await actions.save(cam.id, slot: 0, name: "", replacing: true)
        p0 = store.show.cameraPreset(cam.id, slot: 0)
        check("cameraPresets.saveOverKeepsNameNewPicture", (try? r.get()) != nil && p0?.name == "Piano" && p0?.picture != nil
              && p0?.picture.flatMap { CameraPresetPictures.url($0) } != pic0
              && pic0.map { FileManager.default.fileExists(atPath: $0.path) } == true)   // kept for Undo until the next launch

        // A camera that takes a preset and then doesn't list it: the save fails and nothing is kept.
        PretendONVIFCamera.with { PretendONVIFCamera.forgetsNewPresets = true }
        r = await actions.save(cam.id, slot: 50, name: "Lost", replacing: false)
        PretendONVIFCamera.with { PretendONVIFCamera.forgetsNewPresets = false }
        check("cameraPresets.readBackFails", (try? r.get()) == nil && store.show.cameraPreset(cam.id, slot: 50) == nil
              && !PretendONVIFCamera.presetTokens.contains("50") && actions.note[cam.id]?.problem == true)

        // Slots the cameras don't keep are refused before anything is sent.
        before = (sent("SetPreset"), sent("GetPresets"))
        r = await actions.save(cam.id, slot: 128, name: "", replacing: false)
        check("cameraPresets.slotRange", (try? r.get()) == nil && sent("SetPreset") == before.set)

        // No picture never stops a save.
        actions.takeStill = { _ in .failure(CameraProblem("No picture from Camera 1 within 6 seconds.")) }
        r = await actions.save(cam.id, slot: 9, name: "Choir", replacing: false)
        check("cameraPresets.saveWithoutPicture", (try? r.get())?.contains("No picture was kept") == true
              && store.show.cameraPreset(cam.id, slot: 9)?.picture == nil && store.show.cameraPreset(cam.id, slot: 9)?.name == "Choir")
        actions.takeStill = { _ in stills += 1; return .success(testJPEG(red: 40)) }

        // Rename and travel time are Screens' only: nothing goes to the camera.
        before = (sent("SetPreset"), sent("GetPresets"))
        let removesBefore = sent("RemovePreset")
        actions.rename(cam.id, slot: 3, to: "  Lectern ")
        actions.setTravel(cam.id, slot: 3, seconds: 2.5)
        check("cameraPresets.renameScreensOnly", store.show.cameraPreset(cam.id, slot: 3)?.name == "Lectern"
              && store.show.cameraPreset(cam.id, slot: 3)?.travelSeconds == 2.5
              && sent("SetPreset") == before.set && sent("RemovePreset") == removesBefore)
        actions.setTravel(cam.id, slot: 3, seconds: nil)
        actions.setTravel(cam.id, slot: 4, seconds: 40)
        check("cameraPresets.travel", store.show.cameraPreset(cam.id, slot: 3)?.travelSeconds == nil
              && store.show.cameraPreset(cam.id, slot: 4)?.travelSeconds == Camera.travelRange.upperBound
              && (try? actions.rename(cam.id, slot: 77, to: "x").get()) == nil)

        // Recall: the camera's own slot; a slot it doesn't have sends nothing.
        let gotos = sent("GotoPreset")
        r = await actions.recall(cam.id, slot: 3)
        check("cameraPresets.recall", (try? r.get()) != nil && sent("GotoPreset") == gotos + 1
              && PretendONVIFCamera.sent("GotoPreset").last?.contains("<tptz:PresetToken>3</tptz:PresetToken>") == true)
        r = await actions.recall(cam.id, slot: 99)
        check("cameraPresets.recallMissing", (try? r.get()) == nil && sent("GotoPreset") == gotos + 1)

        // Delete: from the camera, checked by reading back; Screens' notes go (the picture file stays for Undo).
        let pic9 = store.show.cameraPreset(cam.id, slot: 0)?.picture.flatMap { CameraPresetPictures.url($0) }
        r = await actions.delete(cam.id, slot: 0)
        check("cameraPresets.delete", (try? r.get()) != nil && !PretendONVIFCamera.presetTokens.contains("0")
              && store.show.cameraPreset(cam.id, slot: 0) == nil && actions.onCamera(cam.id)?[0] == nil
              && pic9.map { FileManager.default.fileExists(atPath: $0.path) } == true)

        // A slot deleted on the joystick: its notes stay, marked, and deleting it then only forgets them.
        PretendONVIFCamera.with { PretendONVIFCamera.presets.removeAll { $0.token == "3" } }
        await actions.refresh(cam.id)
        check("cameraPresets.goneFromCamera", actions.rows(cam.id).first { $0.slot == 3 }?.onCamera == false)
        let removes = sent("RemovePreset")
        r = await actions.delete(cam.id, slot: 3)
        check("cameraPresets.forgetGone", (try? r.get()) != nil && sent("RemovePreset") == removes && store.show.cameraPreset(cam.id, slot: 3) == nil)

        // A new save into a slot whose preset went on the joystick starts fresh: no old name, picture or travel time.
        actions.rename(cam.id, slot: 5, to: "Pulpit")
        actions.setTravel(cam.id, slot: 5, seconds: 4)
        store.editShow { s in s.editCameraPreset(cam.id, slot: 5) { $0.picture = "\(CameraPresetPictures.folder)/\(cam.id.uuidString)/5-old.jpg" } }
        PretendONVIFCamera.with { PretendONVIFCamera.presets.removeAll { $0.token == "5" } }
        await actions.refresh(cam.id)
        actions.takeStill = { _ in .failure(CameraProblem("No picture.")) }
        r = await actions.save(cam.id, slot: 5, name: "", replacing: false)
        let fresh = store.show.cameraPreset(cam.id, slot: 5)
        check("cameraPresets.freshSaveResets", (try? r.get()) != nil && fresh?.name == "" && fresh?.picture == nil && fresh?.travelSeconds == nil)
        actions.takeStill = { _ in stills += 1; return .success(testJPEG(red: 40)) }

        // One request at a time per camera: two saves into the same free slot (Claude and the save sheet) can't both
        // write; the second finds it taken and says so.
        let setBeforeRace = sent("SetPreset")
        async let first = actions.save(cam.id, slot: 20, name: "First", replacing: false)
        async let second = actions.save(cam.id, slot: 20, name: "Second", replacing: false)
        let (ra, rb) = await (first, second)
        let wins = [ra, rb].filter { (try? $0.get()) != nil }.count
        check("cameraPresets.oneAtATime", wins == 1 && sent("SetPreset") == setBeforeRace + 1
              && store.show.cameraPreset(cam.id, slot: 20)?.name == ((try? ra.get()) != nil ? "First" : "Second"))

        // The link restarting in the middle of a save (a new login, missed heartbeats): the save still finishes, and
        // the camera's buttons come back.
        PretendONVIFCamera.with { PretendONVIFCamera.slow = ["SetPreset": 1.0] }
        let midSave = Task { await actions.save(cam.id, slot: 21, name: "Mid", replacing: false) }
        await presetWait(0.3) { false }
        links.restart(cam.id)
        var midDone = false
        Task { _ = await midSave.value; midDone = true }
        await presetWait(8) { midDone }
        PretendONVIFCamera.with { PretendONVIFCamera.slow = [:] }
        let midResult = await midSave.value
        check("cameraPresets.restartMidSave", midDone && actions.busy[cam.id] == nil
              && { if case .failure(let p) = midResult { return p.description.contains("restarted") } else { return PretendONVIFCamera.presetTokens.contains("21") } }())
        await presetWait(4) { actions.onCamera(cam.id) != nil }

        // A save from the tab lands after waiting for the camera, long after the click, and is still the operator's
        // own step: taking it back removes its notes and leaves its picture file in place.
        r = await actions.save(cam.id, slot: 22, name: "Choir left", replacing: false, byOperator: true)
        let opPic = store.show.cameraPreset(cam.id, slot: 22)?.picture.flatMap { CameraPresetPictures.url($0) }
        let opStep = store.changes.last
        let isOwnStep = opStep?.who == .you && opStep?.name.contains("camera presets") == true
            && opStep?.before.show.cameraPreset(cam.id, slot: 22) == nil
        if isOwnStep, let e = opStep { store.revert(e) }   // Take back, as from Changes today
        check("cameraPresets.operatorSaveUndoStep", (try? r.get()) != nil && isOwnStep && store.show.cameraPreset(cam.id, slot: 22) == nil
              && !store.show.cameras.isEmpty && opPic.map { FileManager.default.fileExists(atPath: $0.path) } == true)

        // MARK: The connector

        var asked: [String] = []
        func call(_ input: [String: Any], yes: Bool = true) async -> AssistantTools.Outcome {
            await AssistantTools.run("camera_preset", input, confirm: { q in asked.append(q); return yes })
        }
        asked = []
        ui.mode = .program
        var out = await call(["action": "list", "camera": "camera 1"])
        let listed = (json(out.text)["presets"] as? [[String: Any]]) ?? []
        check("cameraPresets.tool.list", !out.isError && listed.contains { $0["preset"] as? Int == 2 && $0["name"] as? String == "Pulpit" && $0["joystick_button"] as? Int == 2 })
        let cams = (json(await AssistantTools.run("get_cameras", [:], confirm: { _ in true }).text)["cameras"] as? [[String: Any]]) ?? []
        check("cameraPresets.tool.getCameras", (cams.first?["presets"] as? [[String: Any]])?.isEmpty == false
              && cams.first?["next_free_preset"] as? Int == 0 && cams.first?["presets_read"] as? Bool == true)

        // Save with no number takes the dialpad's first free one; a number in use is refused with the way to do it.
        before = (sent("SetPreset"), sent("GetPresets"))
        out = await call(["action": "save", "camera": "Camera 1", "name": "Font", "travel_seconds": 3])
        check("cameraPresets.tool.saveSuggested", !out.isError && store.show.cameraPreset(cam.id, slot: 0)?.name == "Font"
              && store.show.cameraPreset(cam.id, slot: 0)?.travelSeconds == 3 && sent("SetPreset") == before.set + 1 && asked.isEmpty)
        out = await call(["action": "save", "camera": "Camera 1", "preset": "2", "name": "x"])
        check("cameraPresets.tool.saveInUseRefused", out.isError && out.text.contains("save_over") && sent("SetPreset") == before.set + 1)

        // Save over and delete ask the operator; a no sends nothing.
        asked = []
        out = await call(["action": "save_over", "camera": "Camera 1", "preset": "Pulpit"], yes: false)
        check("cameraPresets.tool.saveOverAsks", asked.count == 1 && asked[0].contains("joystick button 2") && !out.isError
              && sent("SetPreset") == before.set + 1)
        out = await call(["action": "save_over", "camera": "Camera 1", "preset": "Pulpit"])
        check("cameraPresets.tool.saveOverYes", !out.isError && sent("SetPreset") == before.set + 2)
        // Undo after save_over puts back the notes before it, and their picture is still there to show.
        let overNotes = store.show.cameraPreset(cam.id, slot: 2)
        _ = await AssistantTools.run("undo", [:], confirm: { _ in true })
        let undoneOver = store.show.cameraPreset(cam.id, slot: 2)
        check("cameraPresets.tool.undoSaveOver", undoneOver != nil && undoneOver?.picture != overNotes?.picture
              && undoneOver?.picture.flatMap { CameraPresetPictures.url($0) }.map { FileManager.default.fileExists(atPath: $0.path) } == true)
        let removesTool = sent("RemovePreset")
        asked = []
        out = await call(["action": "delete", "camera": "Camera 1", "preset": "Font"], yes: false)
        check("cameraPresets.tool.deleteAsks", asked.count == 1 && sent("RemovePreset") == removesTool && store.show.cameraPreset(cam.id, slot: 0) != nil)
        out = await call(["action": "delete", "camera": "Camera 1", "preset": "0"])
        check("cameraPresets.tool.deleteYes", !out.isError && sent("RemovePreset") == removesTool + 1 && store.show.cameraPreset(cam.id, slot: 0) == nil)
        // Undo after delete puts back the notes and their picture (the camera's slot stays deleted, and says so).
        _ = await AssistantTools.run("undo", [:], confirm: { _ in true })
        let undoneDelete = store.show.cameraPreset(cam.id, slot: 0)
        check("cameraPresets.tool.undoDelete", undoneDelete?.name == "Font"
              && undoneDelete?.picture.flatMap { CameraPresetPictures.url($0) }.map { FileManager.default.fileExists(atPath: $0.path) } == true
              && actions.rows(cam.id).first { $0.slot == 0 }?.onCamera == false)

        // Rename and travel by name; a missing preset and a bad time are refused.
        out = await call(["action": "rename", "camera": "Camera 1", "preset": "Pulpit", "name": "Lectern"])
        let renamed = !out.isError && store.show.cameraPreset(cam.id, slot: 2)?.name == "Lectern"
        out = await call(["action": "set_travel", "camera": "Camera 1", "preset": "Lectern", "travel_seconds": 4.5])
        let travelled = !out.isError && store.show.cameraPreset(cam.id, slot: 2)?.travelSeconds == 4.5
        let badTime = await call(["action": "set_travel", "camera": "Camera 1", "preset": "2", "travel_seconds": 30])
        let missing = await call(["action": "recall", "camera": "Camera 1", "preset": "Pulpit"])
        check("cameraPresets.tool.renameTravel", renamed && travelled && badTime.isError && missing.isError)

        // Recall: free in Edit, asks first in Show (a no leaves the camera where it is).
        asked = []
        let gotoTool = sent("GotoPreset")
        out = await call(["action": "recall", "camera": "Camera 1", "preset": "Lectern"])
        check("cameraPresets.tool.recallEditFree", !out.isError && asked.isEmpty && sent("GotoPreset") == gotoTool + 1)
        ui.mode = .operate
        out = await call(["action": "recall", "camera": "Camera 1", "preset": "Lectern"], yes: false)
        check("cameraPresets.tool.recallShowAsks", asked.count == 1 && asked[0].contains("Camera 1") && sent("GotoPreset") == gotoTool + 1)
        out = await call(["action": "recall", "camera": "Camera 1", "preset": "Lectern"])
        check("cameraPresets.tool.recallShowYes", !out.isError && sent("GotoPreset") == gotoTool + 2)
        ui.mode = .program

        // Undo from the connector puts Screens' notes back (the camera's slots are the camera's).
        let noteBefore = store.show.cameraPreset(cam.id, slot: 2)
        _ = await call(["action": "rename", "camera": "Camera 1", "preset": "2", "name": "Altar"])
        _ = await AssistantTools.run("undo", [:], confirm: { _ in true })
        check("cameraPresets.tool.undoNotes", store.show.cameraPreset(cam.id, slot: 2)?.name == noteBefore?.name)

        // set_object never rewrites the notes around camera_preset.
        let notes = store.show.cameraPresets
        _ = await AssistantTools.run("set_object", ["kind": "camera", "id": cam.id.uuidString, "object": ["name": "Camera One"]], confirm: { _ in true })
        check("cameraPresets.setObjectLeavesNotes", store.show.cameraPresets == notes && store.show.cameras.first?.name == "Camera One")
        store.editShow { s in if !s.cameras.isEmpty { s.cameras[0].name = "Camera 1" } }

        // Camera control off: nothing at all.
        store.editShow { $0.cameraSettings.enabled = false }
        let sentOff = PretendONVIFCamera.requestCount
        out = await call(["action": "recall", "camera": "Camera 1", "preset": "2"])
        let offRefused = out.isError && out.text.contains("Camera control is off")
        r = await actions.recall(cam.id, slot: 2)
        check("cameraPresets.offSendsNothing", offRefused && (try? r.get()) == nil
              && PretendONVIFCamera.sent("GotoPreset").count == gotoTool + 2 && PretendONVIFCamera.requestCount >= sentOff)
        store.editShow { $0.cameraSettings.enabled = true }
        links.sync()
        await presetWait(4) { actions.onCamera(cam.id) != nil }

        // A camera that isn't answering: refused with its name, nothing sent.
        PretendONVIFCamera.with { PretendONVIFCamera.silent = true }
        links.restart(cam.id)
        r = await actions.recall(cam.id, slot: 2)
        check("cameraPresets.notAnswering", (try? r.get()) == nil && actions.note[cam.id]?.text.contains("isn't answering") == true)
        PretendONVIFCamera.with { PretendONVIFCamera.silent = false }

        // A removed camera takes its notes with it; its pictures go at the next launch's sweep, as do pictures
        // nothing refers to, while the pictures still in use stay.
        let inUsePic = store.show.cameraPresets.compactMap(\.picture).first.flatMap { CameraPresetPictures.url($0) }
        let strayDir = store.root.appendingPathComponent("\(CameraPresetPictures.folder)/\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: strayDir, withIntermediateDirectories: true)
        try? testJPEG(red: 9).write(to: strayDir.appendingPathComponent("1-gone.jpg"))
        let stray = store.root.appendingPathComponent("\(CameraPresetPictures.folder)/\(cam.id.uuidString)/99-unused.jpg")
        try? testJPEG(red: 9).write(to: stray)
        CameraPresetPictures.sweep(store.show)
        check("cameraPresets.sweep", !FileManager.default.fileExists(atPath: strayDir.path) && !FileManager.default.fileExists(atPath: stray.path)
              && inUsePic.map { FileManager.default.fileExists(atPath: $0.path) } == true)
        store.editShow { $0.cameras = [] }
        check("cameraPresets.cameraRemoved", store.show.cameraPresets.isEmpty)
        CameraPresetPictures.sweep(store.show)
        check("cameraPresets.cameraRemovedPictures", !FileManager.default.fileExists(atPath: store.root.appendingPathComponent("\(CameraPresetPictures.folder)/\(cam.id.uuidString)").path))

        // MARK: The picture, from a real RTSP stream (the pretend camera's red picture)

        check("cameraPresets.jpegWidth", CameraStill.jpeg(testImage(red: 200), width: 32).flatMap { NSImage(data: $0) }.map { Int($0.representations.first?.pixelsWide ?? 0) } == 32)
        let rtsp = PretendRTSPCamera(codec: .h264)
        if await rtsp.start() {
            let streamCam = Camera(name: "Camera 2", host: "127.0.0.1", pictureStream: rtsp.url)
            let shot = await CameraStill.takeJPEG(streamCam, width: 320, rightWayUp: false)
            let img = (try? shot.get()).flatMap { NSImage(data: $0) }
            check("cameraPresets.stillFromStream", img != nil && RTSPFeedHub.shared.users(rtsp.url) == 0)
            rtsp.stop()
        } else {
            check("cameraPresets.stillFromStream", false)
        }
        let nowhere = await CameraStill.takeJPEG(Camera(name: "Camera 3"), width: 320, rightWayUp: false)
        check("cameraPresets.stillNoAddress", (try? nowhere.get()) == nil)

        // MARK: The views draw

        store.editShow { s in s.cameras = [cam]; s.cameraSettings.enabled = true }
        links.sync()
        await presetWait(4) { actions.onCamera(cam.id) != nil }
        // A few presets as a church would have them, with pictures.
        var shade: UInt8 = 60
        actions.takeStill = { _ in shade &+= 45; return .success(CameraStill.jpeg(testScene(shade), width: 320) ?? Data()) }
        await actions.save(cam.id, slot: 0, name: "Wide", replacing: false)
        await actions.save(cam.id, slot: 2, name: "Piano", replacing: true)
        await actions.save(cam.id, slot: 9, name: "Choir", replacing: false)
        actions.rename(cam.id, slot: 4, to: "Band")
        actions.setTravel(cam.id, slot: 2, seconds: 3)
        await actions.recall(cam.id, slot: 2)
        var pick: PresetSlot? = 2
        let views: [(String, AnyView, NSSize)] = [
            ("presets-list", AnyView(CameraPresetsList(cameraID: cam.id, selection: Binding(get: { pick }, set: { pick = $0 }))), NSSize(width: 900, height: 820)),
            ("save-button", AnyView(CameraPresetSaveButton(cameraID: cam.id)), NSSize(width: 360, height: 60)),
            ("preset-inspector", AnyView(CameraPresetInspector(cameraID: cam.id, slot: Binding(get: { pick }, set: { pick = $0 }))), NSSize(width: 340, height: 720)),
            ("save-sheet", AnyView(CameraPresetSaveSheet(cameraID: cam.id)), NSSize(width: 440, height: 520)),
        ]
        let shots = ProcessInfo.processInfo.environment["CUESCREENS_PRESETSHOTS"].map { URL(fileURLWithPath: $0) }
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
        check("cameraPresets.viewsDraw", drawn == views.count)
    }

    /// A made-up stage for preset pictures: a floor, a back wall and a few figures.
    static func testScene(_ shade: UInt8) -> CGImage {
        let w = 320, h = 180
        let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.setFillColor(CGColor(red: 0.15, green: 0.17, blue: 0.22, alpha: 1)); ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
        ctx.setFillColor(CGColor(red: 0.28, green: 0.22, blue: 0.16, alpha: 1)); ctx.fill(CGRect(x: 0, y: 0, width: w, height: 50))
        let x0 = CGFloat(shade % 120)
        ctx.setFillColor(CGColor(red: 0.45, green: 0.48, blue: 0.53, alpha: 1))
        for i in 0..<3 {
            let x = x0 + CGFloat(i) * 70
            ctx.fill(CGRect(x: x, y: 50, width: 18, height: 60))
            ctx.fillEllipse(in: CGRect(x: x - 1, y: 112, width: 20, height: 20))
        }
        return ctx.makeImage()!
    }

    /// Waits until `done` or the time runs out; true when it was done.
    @MainActor @discardableResult
    static func presetWait(_ seconds: Double, _ done: () -> Bool) async -> Bool {
        let end = Date().addingTimeInterval(seconds)
        while Date() < end, !done() { try? await Task.sleep(nanoseconds: 20_000_000) }
        return done()
    }

    static func testImage(red: UInt8) -> CGImage {
        let w = 64, h = 36
        var px = [UInt8](repeating: 0, count: w * h * 4)
        for i in stride(from: 0, to: px.count, by: 4) { px[i] = red; px[i + 3] = 255 }
        let ctx = CGContext(data: &px, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        return ctx.makeImage()!
    }

    @MainActor static func testJPEG(red: UInt8) -> Data { CameraStill.jpeg(testImage(red: red), width: 64) ?? Data() }
}
#endif
