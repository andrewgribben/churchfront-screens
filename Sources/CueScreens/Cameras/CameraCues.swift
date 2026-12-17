import Foundation
import Observation

/// The camera action on slides, macros, remotes and the connector (`Action.cameraPreset`): a camera to one of its
/// presets, then, if asked, a wait while it gets there and a switch to it.
///
/// The church's decisions: the action moves the camera even when it is on air; the wait is the preset's travel time
/// (else the camera's, 1 s to start with) unless the action gives its own; the latest action wins (a newer action on
/// the same camera, or any newer action that switches, takes the place of a switch still waiting); Clear all and
/// Clear to logo cancel a waiting switch but leave the camera moving where it was sent. The switch runs the camera's
/// switch macro, else puts its video input on the video input layer. A preset the camera doesn't have does nothing
/// and says so in the activity log (and Edit shows the action in amber, `problem`).
@MainActor
@Observable
final class CameraCues {
    static let shared = CameraCues()

    /// A switch waiting for its camera to arrive. At most one per camera.
    struct Pending: Equatable {
        var camera: UUID
        var preset: PresetSlot
        var switchAt: Date
        var token: Int
    }

    /// The switches waiting now, by camera.
    private(set) var pending: [UUID: Pending] = [:]

    /// Each camera's latest action, so an older one that is still waiting for the camera's answer, or for its
    /// switch, knows it has been replaced.
    @ObservationIgnored private var latest: [UUID: Int] = [:]
    @ObservationIgnored private var counter = 0
    /// Bumped by Clear all and a newer switching action: anything older that would switch does not.
    @ObservationIgnored private var switchGeneration = 0

    /// For tests: how the switch is made (instead of running the macro or the video input). Nil: the real switch.
    @ObservationIgnored var switchHook: ((Camera) -> Void)?

    private init() {}

    // MARK: Running

    /// Whether an action from this source waits for its camera to finish fading out of the screens: slides and macros
    /// (their actions run as "macro") and Claude ("assistant"). The operator's own presses never wait.
    nonisolated static func waitsForFade(_ source: String) -> Bool { source == "macro" || source == "assistant" }

    /// Runs one camera action. Returns at once; the recall, the wait and the switch happen after.
    func run(camera id: UUID, preset slot: PresetSlot, thenSwitch: Bool, after: Double?, source: String) {
        let live = Live.shared
        counter += 1
        let token = counter
        latest[id] = token
        // A camera sent to a preset stops following a person: the preset is where it was asked to be.
        CameraTracking.shared.movedElsewhere(id, how: "it was sent to a preset")
        // This camera's own waiting switch is replaced; a switching action replaces every waiting switch (another
        // camera going on air later would undo this one).
        pending[id] = nil
        if thenSwitch {
            switchGeneration += 1
            if !pending.isEmpty { live.log("Camera switch replaced by a newer camera action"); pending = [:] }
        }
        let generation = switchGeneration
        // A stop between now and the recall's turn drops it.
        let mark = CameraPresetActions.shared.stopMark(id)
        let holds = Self.waitsForFade(source)
        Task { @MainActor in
            // A slide, macro or Claude never moves a camera still fading out of the screens; it waits for the fade.
            if holds {
                await CameraOnAir.untilLeft(id)
                guard self.latest[id] == token else { return }
            }
            let r = await CameraPresetActions.shared.recall(id, slot: slot, mark: mark)
            let cam = Store.shared.show.camera(id)
            let name = cam?.name ?? "The camera"
            switch r {
            case .failure(let p):
                live.log("\(source): \(p.description)" + (thenSwitch ? " No switch." : ""))
                return
            case .success(let t):
                live.log("\(source): \(t)")
            }
            guard thenSwitch, let cam else { return }
            guard self.latest[id] == token, generation == self.switchGeneration else { return }
            let wait = Self.wait(cam, slot, after: after)
            self.pending[id] = Pending(camera: id, preset: slot, switchAt: Date().addingTimeInterval(wait), token: token)
            if wait > 0 { try? await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000)) }
            guard self.pending[id]?.token == token, generation == self.switchGeneration else { return }
            self.pending[id] = nil
            self.switchTo(id, source: source, fallbackName: name)
        }
    }

    /// Puts the camera on air: its switch macro, else its video input on the video input layer.
    func switchTo(_ id: UUID, source: String, fallbackName: String = "The camera") {
        let live = Live.shared
        guard let cam = Store.shared.show.camera(id) else { live.log("\(fallbackName) is no longer in this library, so nothing switched."); return }
        if let hook = switchHook { hook(cam); return }
        if let mid = cam.switchMacroID, Store.shared.show.macros.contains(where: { $0.id == mid }) {
            live.log("\(source): switching to \(cam.name)")
            live.runSwitchMacro(mid)
        } else if let ref = Self.inputRef(cam) {
            // A remote's command may not put a capture input on screen by itself (TextCommand.capturesThisMac): from
            // the network only the camera's switch macro, which the operator set up here, switches.
            if TextCommand.networkSources.contains(source) {
                live.log("\(source): \(cam.name) moved, but it has no switch macro, and a remote can't put its video input on screen. Give it a switch macro in Settings, Video inputs.")
                return
            }
            live.log("\(source): switching to \(cam.name) (its video input)")
            live.perform(.playVideoInput(ref), source: source)
        } else {
            live.log("\(cam.name) has no switch macro or video input, so nothing switched. Pick one in Settings, Video inputs.")
        }
    }

    /// The first camera move in these actions, looking inside the macros they run too (each macro once), so Claude's
    /// question in Show also covers "macro Piano shot".
    static func firstMove(in actions: [Action], macros: [Macro]) -> (Action, viaMacro: String?)? {
        var seen = Set<UUID>()
        func look(_ list: [Action], via: String?) -> (Action, viaMacro: String?)? {
            for a in list {
                if case .cameraPreset = a { return (a, via) }
                if case .macro(let id) = a, seen.insert(id).inserted, let m = macros.first(where: { $0.id == id }),
                   let hit = look(m.actions, via: via ?? m.name) { return hit }
            }
            return nil
        }
        return look(actions, via: nil)
    }

    /// Clear all and Clear to logo: every waiting switch is dropped. The cameras go on to where they were sent.
    func cancelSwitches(_ why: String) {
        switchGeneration += 1
        guard !pending.isEmpty else { return }
        let names = pending.keys.compactMap { Store.shared.show.camera($0)?.name }.sorted()
        pending = [:]
        Live.shared.log("\(why): the switch to \(names.joined(separator: " and ")) was cancelled")
    }

    /// What else "stop every camera" ends besides the cameras' own movement. Follow a person adds its own stop here,
    /// so the Show tab's button, Command-period, `ptz stop` and Claude's camera_stop all end it too.
    @ObservationIgnored var alsoOnStopAll: [@MainActor () -> Void] = []

    /// Stops one camera (or every one) moving, and drops its waiting switch. Every camera: Show's Stop all camera
    /// movement button, Command-period, `ptz stop` and Claude's camera_stop with no camera all come here.
    func stop(_ id: UUID?, source: String) {
        let links = CameraLinks.shared
        if let id {
            latest[id] = nil
            pending[id] = nil
            CameraPresetActions.shared.stopped(id)
            CameraTracking.shared.stop(id, why: "\(source) stopped the camera")
            if let link = links.link(for: id) {
                link.stopMoving()
                Live.shared.log("\(source): \(Store.shared.show.camera(id)?.name ?? "camera") stopped")
            } else {
                Live.shared.log("\(source): \(Store.shared.show.camera(id)?.name ?? "That camera") isn't connected, so there was nothing to stop")
            }
        } else {
            latest = [:]
            pending = [:]
            CameraPresetActions.shared.stopped(nil)
            for extra in alsoOnStopAll { extra() }
            links.stopAll()
            Live.shared.log("\(source): every camera stopped")
        }
    }

    /// For tests.
    func resetForTests() {
        pending = [:]; latest = [:]; switchGeneration += 1; switchHook = nil
    }

    // MARK: Times and words

    /// How long the action waits before switching: its own time, else the preset's travel time, else the camera's.
    static func wait(_ c: Camera, _ slot: PresetSlot, after: Double?) -> Double {
        let t = after ?? Store.shared.show.cameraPreset(c.id, slot: slot)?.travelSeconds ?? c.travelSeconds
        return t.isFinite ? min(max(t, 0), afterRange.upperBound) : c.travelSeconds
    }

    /// The longest wait an action may give (a minute: longer is a mistake, not a camera's travel).
    static let afterRange = 0.0...60.0

    /// The camera's video input as a source for the video input layer: the media bin's entry for it when there is
    /// one (its name and settings), else one made from its path.
    static func inputRef(_ c: Camera) -> MediaRef? {
        guard let path = c.inputID else { return nil }
        if let m = Store.shared.show.media.first(where: { $0.path == path }) { return m }
        let kind: MediaKind = path.hasPrefix("ndi:") ? .ndi : path.hasPrefix("window:") ? .window : .camera
        return MediaRef(path: path, kind: kind, loop: true, muted: true)
    }

    /// The preset's name ("Piano", or "Preset 2"), from Screens' notes and the camera's own list.
    static func presetName(_ camera: UUID, _ slot: PresetSlot) -> String {
        CameraPresetActions.shared.rows(camera).first { $0.slot == slot }?.name ?? "Preset \(slot)"
    }

    /// "Camera 1 to Piano, then switch after 1 s", as the slide editor, the chips and Claude say it.
    static func sentence(camera: UUID, preset: PresetSlot, thenSwitch: Bool, after: Double?) -> String {
        guard let c = Store.shared.show.camera(camera) else { return "A camera that was removed, to preset \(preset)" }
        let base = "\(c.name) to \(presetName(camera, preset))"
        guard thenSwitch else { return base + ", only move it" }
        return base + ", then switch after " + CameraPresetActions.seconds(wait(c, preset, after: after))
    }

    /// Why this action would do nothing now, for Edit's amber note: the camera is gone, camera control is off, or the
    /// camera's list (when known) doesn't have the preset. Nil when it looks fine, or when the camera's list isn't
    /// known and Screens has no notes saying otherwise.
    static func problem(camera: UUID, preset: PresetSlot) -> String? {
        let show = Store.shared.show
        guard let c = show.camera(camera) else { return "That camera is no longer in this library, so this does nothing." }
        guard show.cameraSettings.enabled else { return "Camera control is off, so this does nothing. The operator turns it on in Settings, Video inputs." }
        if let on = CameraPresetActions.shared.onCamera(camera), on[preset] == nil {
            return "\(c.name) has no preset \(preset), so this does nothing. Save one there, or pick another."
        }
        return nil
    }

    /// What a waiting switch says: "Camera 1 to Piano, switching in 1 s".
    func pendingWords(_ now: Date = Date()) -> [String] {
        pending.values.sorted { $0.switchAt < $1.switchAt }.compactMap { p in
            guard let c = Store.shared.show.camera(p.camera) else { return nil }
            let left = max(0, p.switchAt.timeIntervalSince(now))
            return "\(c.name) to \(Self.presetName(p.camera, p.preset)), switching in \(String(format: "%.1f", left)) s"
        }
    }
}

// MARK: - Command words

/// The camera action's command words, for slides, macros, the live tool and every remote route:
///
///     preset <name|number> on <camera> [then switch [after <seconds>]]
///     ptz stop [<camera>]
///     ptz follow off [<camera>]     (stops Follow a person; nothing here starts it)
///
/// None starts with `camera`, which already puts a source on the video input layer.
@MainActor
enum CameraCueWords {
    /// The actions for a line that starts with `preset` or `ptz`, or nil when it is another command. An empty list
    /// means it is a camera command that names a camera or preset Screens doesn't know (`why` says which).
    static func parse(head: String, rest: String) -> [Action]? {
        switch head {
        case "preset": return parsePreset(rest).map { [$0] } ?? []
        case "ptz":
            var words = rest.split(whereSeparator: \.isWhitespace).map(String.init)
            // ptz follow off [<camera>]: stops Follow a person (and the camera), as ptz stop does. Starting it is the
            // operator's, in Show's Cameras tab, so no command word starts it.
            if words.first?.lowercased() == "follow" {
                guard words.count >= 2, ["off", "stop"].contains(words[1].lowercased()) else { return [] }
                words = ["stop"] + words.dropFirst(2)
            }
            guard words.first?.lowercased() == "stop" else { return [] }
            let name = words.dropFirst().joined(separator: " ")
            if name.isEmpty || ["all", "every", "everything", "cameras"].contains(name.lowercased()) { return [.cameraStop(nil)] }
            return Store.shared.show.camera(named: name).map { [.cameraStop($0.id)] } ?? []
        default: return nil
        }
    }

    /// The parts of `preset <preset> on <camera> [then switch [after N]]`, before names are looked up.
    struct Parts: Equatable {
        var preset: String
        var camera: String
        var thenSwitch: Bool
        var after: Double?
    }

    /// Splits the words after `preset`. Every " on " is tried as the split, so a preset or camera name with "on" in
    /// it still works; the first split whose camera Screens knows wins, else the last split.
    static func parts(_ rest: String, knows: (String) -> Bool = { _ in true }) -> Parts? {
        var body = rest.trimmingCharacters(in: .whitespaces)
        var thenSwitch = false
        var after: Double?
        let tail = #"\s+(?:then\s+|and\s+)?switch(?:\s+to\s+it)?(?:\s+after\s+([0-9]+(?:\.[0-9]+)?)\s*(?:s|sec|secs|second|seconds)?)?$"#
        if let r = body.range(of: tail, options: [.regularExpression, .caseInsensitive]) {
            thenSwitch = true
            let t = String(body[r])
            if let n = t.range(of: #"[0-9]+(?:\.[0-9]+)?"#, options: .regularExpression), let v = Double(t[n]) { after = v }
            body = String(body[..<r.lowerBound]).trimmingCharacters(in: .whitespaces)
        }
        var splits: [Parts] = []
        var from = body.startIndex
        while let r = body.range(of: " on ", options: .caseInsensitive, range: from..<body.endIndex) {
            let p = String(body[..<r.lowerBound]).trimmingCharacters(in: .whitespaces)
            let c = String(body[r.upperBound...]).trimmingCharacters(in: .whitespaces)
            if !p.isEmpty, !c.isEmpty { splits.append(Parts(preset: p, camera: c, thenSwitch: thenSwitch, after: after)) }
            from = r.upperBound
        }
        return splits.first { knows($0.camera) } ?? splits.last
    }

    static func parsePreset(_ rest: String) -> Action? {
        let show = Store.shared.show
        guard let p = parts(rest, knows: { show.camera(named: $0) != nil }), let cam = show.camera(named: p.camera),
              let slot = show.cameraPresetSlot(cam.id, p.preset, onCamera: CameraPresetActions.shared.onCamera(cam.id)) else { return nil }
        if let a = p.after, !CameraCues.afterRange.contains(a) { return nil }
        return .cameraPreset(camera: cam.id, preset: slot, thenSwitch: p.thenSwitch, after: p.after)
    }

    /// Why a `preset` or `ptz` line wasn't understood, in words Claude or an operator can act on; nil for any other
    /// line, or one that was.
    static func why(_ line: String) -> String? {
        let t = line.trimmingCharacters(in: .whitespaces)
        guard let first = t.split(whereSeparator: \.isWhitespace).first else { return nil }
        let head = first.lowercased()
        let rest = String(t.dropFirst(first.count)).trimmingCharacters(in: .whitespaces)
        let show = Store.shared.show
        let cams = show.cameras.map(\.name)
        let known = cams.isEmpty ? "There are no cameras in this library." : "Cameras: \(cams.joined(separator: ", "))."
        switch head {
        case "ptz":
            guard parse(head: head, rest: rest)?.isEmpty == true else { return nil }
            let lower = rest.lowercased()
            if lower.hasPrefix("follow") {
                let tail = lower.dropFirst("follow".count).trimmingCharacters(in: .whitespaces)
                if !(tail.hasPrefix("off") || tail.hasPrefix("stop")) {
                    return "Follow a person is started only by the operator, with Close, Waist or Full in Show's Cameras tab. ptz follow off [<camera>] stops it."
                }
                let name = rest.split(whereSeparator: \.isWhitespace).dropFirst(2).joined(separator: " ")
                return "No camera called \(name). \(known)"
            }
            if !lower.hasPrefix("stop") { return "ptz takes stop: ptz stop [<camera>], or ptz follow off [<camera>]." }
            return "No camera called \(rest.dropFirst(4).trimmingCharacters(in: .whitespaces)). \(known)"
        case "preset":
            guard parsePreset(rest) == nil else { return nil }
            guard let p = parts(rest, knows: { show.camera(named: $0) != nil }) else {
                return "Say it as: preset <name or number> on <camera> [then switch [after <seconds>]]."
            }
            if let a = p.after, !CameraCues.afterRange.contains(a) { return "The wait is 0 to 60 seconds." }
            guard let cam = show.camera(named: p.camera) else { return "No camera called \(p.camera). \(known)" }
            let rows = CameraPresetActions.shared.rows(cam.id)
            let list = rows.isEmpty ? "none known yet (is it answering?)" : rows.map { $0.hasOwnName ? "\($0.slot) \($0.name)" : "\($0.slot)" }.joined(separator: ", ")
            return "\(cam.name) has no preset called \(p.preset). Its presets: \(list). A number (0 to \(ONVIFLink.maxSlot)) always works."
        default: return nil
        }
    }

    /// The command words for an action, so it can be read back and typed again.
    static func words(_ a: Action) -> String? {
        let show = Store.shared.show
        switch a {
        case .cameraPreset(let id, let slot, let sw, let after):
            guard let c = show.camera(id) else { return nil }
            // The name when it reads back as this slot; else the number (a preset named "2" or "Preset 4" would
            // read back as another slot, because numbers are tried first).
            let row = CameraPresetActions.shared.rows(id).first { $0.slot == slot }
            let onCam = CameraPresetActions.shared.onCamera(id)
            let preset = row.flatMap { r in r.hasOwnName && show.cameraPresetSlot(id, r.name, onCamera: onCam) == slot ? r.name : nil } ?? String(slot)
            var s = "preset \(preset) on \(c.name)"
            if sw { s += " then switch" + (after.map { " after " + CameraPresetActions.seconds($0).replacingOccurrences(of: " s", with: "") } ?? "") }
            return s
        case .cameraStop(let id):
            return "ptz stop" + (id.flatMap { show.camera($0)?.name }.map { " " + $0 } ?? "")
        default: return nil
        }
    }
}

extension Action {
    /// For a camera action that would do nothing now, why (Edit shows it in amber); nil for every other action.
    @MainActor var cameraProblem: String? {
        if case .cameraPreset(let c, let p, _, _) = self { return CameraCues.problem(camera: c, preset: p) }
        if case .cameraStop(let id?) = self, Store.shared.show.camera(id) == nil { return "That camera is no longer in this library." }
        return nil
    }
}
