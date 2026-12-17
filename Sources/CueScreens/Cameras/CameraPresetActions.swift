import Foundation
import Observation

/// What a person or Claude does with a camera's presets: recall, save to a number, save over, rename, set the
/// travel time, delete. One place for the Cameras tab, the connector and (later) slide actions, so each says the
/// same thing and keeps show.json and the camera in step.
///
/// The slots are the camera's own, shared with the joystick: Screens writes into a slot the camera already lists only
/// when asked to save over it (a person agreed), reads the camera's list back after every save and delete, and keeps
/// its name, picture and travel time for each slot in show.json. Recall moves the camera even when it is on air (the
/// church's decision); asking first is the caller's (the tab's buttons are a person's own choice, and Claude asks in
/// Show).
@MainActor
@Observable
final class CameraPresetActions {
    static let shared = CameraPresetActions()

    /// What is happening on a camera now ("Saving preset 2…"), for the tab. Nil when nothing is.
    private(set) var busy: [UUID: String] = [:]
    /// The last thing that happened on each camera, for the tab: what was done, or why it wasn't.
    private(set) var note: [UUID: Note] = [:]

    struct Note: Equatable {
        var text: String
        var problem: Bool
        var at = Date()
    }

    /// The preset each camera was last sent to by Screens, and when: Show's Cameras tab says "Going to Piano" for the
    /// travel time, then "At Piano". Forgotten when Screens moves the camera any other way (the joystick can't be
    /// seen, so after a joystick move the words may be out of date until the next recall).
    private(set) var sentTo: [UUID: Sent] = [:]

    struct Sent: Equatable {
        var slot: PresetSlot
        var at = Date()
    }

    /// The camera was moved by hand or sent home from Screens: it is no longer where its last preset put it.
    func forgetSent(_ id: UUID?) {
        if let id { sentTo[id] = nil } else { sentTo = [:] }
    }

    /// Bumped by every stop asked for (one camera's, or every camera's): a recall from before it that is still
    /// waiting its turn is dropped, and one already sent doesn't count as arrived.
    @ObservationIgnored private var stops: [UUID: Int] = [:]
    @ObservationIgnored private var allStops = 0

    /// Where this camera's stops stand now: a recall carries it, and is dropped if a stop comes after.
    func stopMark(_ id: UUID) -> Int { allStops + (stops[id] ?? 0) }

    /// A person, a slide or Claude stopped this camera (nil: every camera). Recalls asked for before now are dropped
    /// or, once sent, forgotten, so the camera doesn't move afterwards and the tab never says it got there.
    func stopped(_ id: UUID?) {
        if let id { stops[id, default: 0] += 1 } else { allStops += 1 }
        forgetSent(id)
    }

    /// How a still for a preset's picture is taken (tests give their own). A picture that can't be taken never stops
    /// a save: the preset is kept without one.
    @ObservationIgnored var takeStill: (Camera) async -> Result<Data, CameraProblem> = { await CameraStill.takeJPEG($0, width: 320, rightWayUp: false) }

    private init() {}

    /// The request each camera is working on, newest last: one save, delete or recall at a time per camera, so a
    /// save from Claude and one from the save sheet can't both find the same slot free and write over each other.
    /// The second waits, and the camera is asked again whether the slot is free.
    @ObservationIgnored private var tails: [UUID: Task<Void, Never>] = [:]

    private func oneAtATime(_ id: UUID, _ body: @escaping @MainActor () async -> Outcome) async -> Outcome {
        let previous = tails[id]
        let task = Task { @MainActor () -> Outcome in
            await previous?.value
            return await body()
        }
        tails[id] = Task { _ = await task.value }
        return await task.value
    }

    /// Writes Screens' notes. An operator's change (from the Cameras tab) is the operator's own undo step even though
    /// it lands after waiting for the camera, long after the click.
    private func editNotes(byOperator: Bool, _ body: (inout ShowConfig) -> Void) {
        if byOperator { Store.asOperator { Store.shared.editShow(body) } } else { Store.shared.editShow(body) }
    }

    // MARK: Reading

    /// The camera's presets as last read (slot and the camera's own name for it), or nil while Screens doesn't know
    /// them (not connected yet, or not answering).
    func onCamera(_ id: UUID) -> [PresetSlot: String]? {
        guard let s = CameraLinks.shared.status[id], s.online else { return nil }
        return s.presets
    }

    func rows(_ id: UUID) -> [CameraPresetRow] {
        Store.shared.show.cameraPresetRows(id, onCamera: onCamera(id))
    }

    /// The slot offered for a new preset: the joystick's 0 to 9 first, then the next free one. Nil while the camera's
    /// list isn't known, or when every slot is in use.
    func suggestedSlot(_ id: UUID) -> PresetSlot? {
        guard let on = onCamera(id) else { return nil }
        return CameraPresetSlots.suggested(used: Set(on.keys))
    }

    /// Reads the camera's presets again.
    func refresh(_ id: UUID) async {
        guard let link = CameraLinks.shared.link(for: id) else { return }
        _ = await withCheckedContinuation { (k: CheckedContinuation<Result<[PresetSlot: String], CameraProblem>, Never>) in
            link.readPresets { k.resume(returning: $0) }
        }
    }

    // MARK: Doing

    typealias Outcome = Result<String, CameraProblem>

    /// A camera that can take a preset request now, or why not.
    private func ready(_ id: UUID) -> Result<(Camera, PTZLink), CameraProblem> {
        let show = Store.shared.show
        guard show.cameraSettings.enabled else { return .failure(CameraProblem("Camera control is off. The operator turns it on in Settings, Video inputs.")) }
        guard let c = show.camera(id) else { return .failure(CameraProblem("That camera isn't in this library.")) }
        guard c.hasAddress else { return .failure(CameraProblem("\(c.name) has no address yet. Add it in Settings, Video inputs.")) }
        guard let link = CameraLinks.shared.link(for: id), link.isOnline else {
            let why = CameraLinks.shared.status[id]?.problem.map { " (\($0))" } ?? ""
            return .failure(CameraProblem("\(c.name) isn't answering\(why), so nothing was sent to it."))
        }
        return .success((c, link))
    }

    private func finish(_ id: UUID, _ r: Outcome) -> Outcome {
        busy[id] = nil
        switch r {
        case .success(let t): note[id] = Note(text: t, problem: false)
        case .failure(let p): note[id] = Note(text: p.description, problem: true)
        }
        return r
    }

    /// Sends the camera to preset `slot`. Done once the camera has taken the request, not when it gets there (these
    /// cameras can't say).
    /// `mark`: the camera's `stopMark` when the recall was asked for (now, when not given). A stop since then drops
    /// it.
    @discardableResult
    func recall(_ id: UUID, slot: PresetSlot, mark: Int? = nil) async -> Outcome {
        let mark = mark ?? stopMark(id)
        return await oneAtATime(id) { await self.recallNow(id, slot: slot, mark: mark) }
    }

    private func recallNow(_ id: UUID, slot: PresetSlot, mark: Int) async -> Outcome {
        let c: Camera, link: PTZLink
        switch ready(id) { case .failure(let p): return finish(id, .failure(p)); case .success(let v): (c, link) = v }
        let row = rows(id).first { $0.slot == slot }
        // Stopped while it waited its turn: never sent.
        guard stopMark(id) == mark else { return finish(id, .success("\(c.name) was stopped, so it didn't go to \(Self.label(row, slot))."))  }
        guard row?.onCamera == true else { return finish(id, .failure(CameraProblem("\(c.name) has no preset \(slot), so it wasn't moved."))) }
        busy[id] = "Going to \(row?.name ?? "preset \(slot)")…"
        let problem = await withCheckedContinuation { (k: CheckedContinuation<CameraProblem?, Never>) in
            link.recall(slot) { k.resume(returning: $0) }
        }
        if let problem { return finish(id, .failure(problem)) }
        // Stopped while the camera was taking it: the link sends the stop again after the recall, so the camera
        // stops short, and it is not said to be there.
        guard stopMark(id) == mark else { return finish(id, .success("\(c.name) was stopped on its way to \(Self.label(row, slot)).")) }
        if CameraPractice.isOn {
            return finish(id, .success("Practice is on, so \(c.name) wasn't sent to \(Self.label(row, slot)). Nothing was sent to the camera."))
        }
        sentTo[id] = Sent(slot: slot)
        return finish(id, .success("\(c.name) is going to \(Self.label(row, slot))."))
    }

    /// Saves where the camera points now as preset `slot`. A slot the camera already lists is written over only with
    /// `replacing` (a person agreed: the old position can't be brought back). The camera's list is read back, and the
    /// save counts only when the camera lists it; then a picture is taken and the name kept. Saving over keeps the
    /// slot's name (unless `name` gives one) and travel time; a save into a slot the camera didn't list starts fresh,
    /// so notes left from a preset deleted on the joystick don't carry over. `byOperator`: from the Cameras tab.
    @discardableResult
    func save(_ id: UUID, slot: PresetSlot, name: String, replacing: Bool, byOperator: Bool = false) async -> Outcome {
        await oneAtATime(id) { await self.saveNow(id, slot: slot, name: name, replacing: replacing, byOperator: byOperator) }
    }

    private func saveNow(_ id: UUID, slot: PresetSlot, name: String, replacing: Bool, byOperator: Bool) async -> Outcome {
        let c: Camera, link: PTZLink
        switch ready(id) { case .failure(let p): return finish(id, .failure(p)); case .success(let v): (c, link) = v }
        guard CameraPresetSlots.all.contains(slot) else {
            return finish(id, .failure(CameraProblem("The cameras keep presets 0 to \(ONVIFLink.maxSlot) only; there is no preset \(slot).")))
        }
        guard let on = onCamera(id) else { return finish(id, .failure(CameraProblem("\(c.name)'s presets haven't been read yet. Try again in a moment."))) }
        let inUse = on[slot] != nil
        if inUse && !replacing {
            return finish(id, .failure(CameraProblem("Preset \(slot) is already on \(c.name), so it wasn't written over. Save over it instead (it asks first), or pick a free number.")))
        }
        let clean = CameraPreset.cleanName(name)
        let kept = Store.shared.show.cameraPreset(id, slot: slot)
        let finalName = clean.isEmpty && inUse ? (kept?.name ?? "") : clean
        busy[id] = inUse ? "Saving over preset \(slot)…" : "Saving preset \(slot)…"
        // The picture is taken while the camera is still where it is being saved.
        async let still = takeStill(c)
        let saved = await withCheckedContinuation { (k: CheckedContinuation<Result<PresetSlot, CameraProblem>, Never>) in
            link.savePreset(slot, name: finalName.isEmpty ? String(slot) : finalName, replacing: inUse) { k.resume(returning: $0) }
        }
        let picture = await still
        if case .failure(let p) = saved { return finish(id, .failure(p)) }
        var path: String?
        if case .success(let jpeg) = picture { path = CameraPresetPictures.write(jpeg, camera: id, slot: slot) }
        // The old picture file stays until the next launch: an undo step may still show it (CameraPresetPictures.sweep).
        editNotes(byOperator: byOperator) { s in
            s.editCameraPreset(id, slot: slot) { p in
                p.name = finalName
                p.savedAt = Date()
                p.picture = path
                if !inUse { p.travelSeconds = nil }
            }
        }
        var text = "\(c.name)'s position is saved as preset \(slot)" + (finalName.isEmpty ? "" : " (\(finalName))")
            + (inUse ? ", over the one that was there." : ".")
        if case .failure(let p) = picture { text += " No picture was kept: \(p.description)" }
        return finish(id, .success(text))
    }

    /// Renames a preset in Screens. The camera keeps its own name for the slot (renaming on the camera would mean
    /// saving its current position over the preset).
    @discardableResult
    func rename(_ id: UUID, slot: PresetSlot, to name: String) -> Outcome {
        let show = Store.shared.show
        guard let c = show.camera(id) else { return finish(id, .failure(CameraProblem("That camera isn't in this library."))) }
        guard rows(id).contains(where: { $0.slot == slot }) else {
            return finish(id, .failure(CameraProblem("\(c.name) has no preset \(slot) to rename.")))
        }
        let clean = CameraPreset.cleanName(name)
        Store.shared.editShow { s in s.editCameraPreset(id, slot: slot) { $0.name = clean } }
        return finish(id, .success(clean.isEmpty ? "Preset \(slot) on \(c.name) has no name now." : "Preset \(slot) on \(c.name) is called \(clean)."))
    }

    /// How long a recall of this preset is given before switching, in seconds; nil for the camera's own time.
    @discardableResult
    func setTravel(_ id: UUID, slot: PresetSlot, seconds: Double?) -> Outcome {
        let show = Store.shared.show
        guard let c = show.camera(id) else { return finish(id, .failure(CameraProblem("That camera isn't in this library."))) }
        guard rows(id).contains(where: { $0.slot == slot }) else {
            return finish(id, .failure(CameraProblem("\(c.name) has no preset \(slot).")))
        }
        Store.shared.editShow { s in s.editCameraPreset(id, slot: slot) { $0.travelSeconds = seconds } }
        let t = Store.shared.show.cameraPreset(id, slot: slot)?.travelSeconds ?? c.travelSeconds
        return finish(id, .success("Preset \(slot) on \(c.name) is given \(Self.seconds(t)) to get there."))
    }

    /// Removes preset `slot` from the camera (the joystick's button for it then does nothing) and Screens' notes on
    /// it, after reading the camera's list back to check it went. A slot the camera no longer lists only loses
    /// Screens' notes.
    @discardableResult
    func delete(_ id: UUID, slot: PresetSlot, byOperator: Bool = false) async -> Outcome {
        await oneAtATime(id) { await self.deleteNow(id, slot: slot, byOperator: byOperator) }
    }

    private func deleteNow(_ id: UUID, slot: PresetSlot, byOperator: Bool) async -> Outcome {
        let show = Store.shared.show
        guard let c = show.camera(id) else { return finish(id, .failure(CameraProblem("That camera isn't in this library."))) }
        let row = rows(id).first { $0.slot == slot }
        guard let row else { return finish(id, .failure(CameraProblem("\(c.name) has no preset \(slot)."))) }
        if row.onCamera != false {
            let link: PTZLink
            switch ready(id) { case .failure(let p): return finish(id, .failure(p)); case .success(let v): link = v.1 }
            busy[id] = "Deleting preset \(slot)…"
            let problem = await withCheckedContinuation { (k: CheckedContinuation<CameraProblem?, Never>) in
                link.deletePreset(slot) { k.resume(returning: $0) }
            }
            if let problem { return finish(id, .failure(problem)) }
        }
        // Its picture file stays until the next launch, for Undo (CameraPresetPictures.sweep).
        editNotes(byOperator: byOperator) { s in s.cameraPresets.removeAll { $0.cameraID == id && $0.slot == slot } }
        return finish(id, .success("Preset \(slot) (\(row.name)) is deleted from \(c.name)."))
    }

    // MARK: Words

    static func label(_ row: CameraPresetRow?, _ slot: PresetSlot) -> String {
        guard let row, row.hasOwnName else { return "preset \(slot)" }
        return "preset \(slot) (\(row.name))"
    }

    static func seconds(_ t: Double) -> String {
        t == t.rounded() ? "\(Int(t)) s" : String(format: "%.1f s", t)
    }

    /// For tests: forgets what happened and puts the picture taker back.
    func resetForTests() {
        busy = [:]; note = [:]; tails = [:]; sentTo = [:]; stops = [:]
        takeStill = { await CameraStill.takeJPEG($0, width: 320, rightWayUp: false) }
    }
}
