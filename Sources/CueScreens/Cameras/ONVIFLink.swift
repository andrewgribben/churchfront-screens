// Adapted from Churchfront Video (our own fork, /Volumes/External/Development/churchfront-video, branch
// onvif/all-together, Sources/CueATEM/ONVIF/ONVIFLink.swift), Apache-2.0 like this app.
// Changed here: it takes a host, port and login instead of Video's camera settings; presets are numbered by the
// joystick's slots and may be saved to any slot (saving over asks the caller first); focus can be pulled by hand;
// a test copy is turned away before it connects to a camera that isn't on this Mac.

import Foundation

/// A PTZ camera driven over ONVIF: pan, tilt and zoom as continuous moves, stop, home, focus, and the camera's own
/// presets (listed, recalled, saved, removed).
///
/// Everything here runs on `queue`; requests go out on Swift tasks and their results come back to `queue`.
final class ONVIFLink: PTZLink, @unchecked Sendable {   // state is only touched on `queue`
    let host: String
    let port: UInt16
    /// Slot n is the camera's preset token "n + slotOffset". 0 means joystick button n is ONVIF preset n.
    let slotOffset: Int
    private let queue: DispatchQueue
    private let login: () -> ONVIFCredential?

    var onState: ((Bool) -> Void)?
    var onPresets: (([PresetSlot: String]) -> Void)?
    var onModel: ((String) -> Void)?
    var onProblem: ((CameraProblem?) -> Void)?
    private(set) var isOnline = false { didSet { if isOnline != oldValue { onState?(isOnline) } } }
    private(set) var presets: [PresetSlot: String] = [:]

    /// How often the camera is asked whether it's moving, to know it's still there.
    static var heartbeat: TimeInterval = 5
    /// After this many unanswered checks in a row the camera counts as gone, and the link connects again.
    static let missesBeforeGone = 2
    /// A continuous move lasts this long unless renewed: if Screens stops talking to the camera mid-move (the Mac
    /// sleeps, the network drops), the camera stops by itself.
    static let deadMan: TimeInterval = 2
    /// How fast the camera turns at an ONVIF velocity v (0…1): about fullSpeedDegrees · v^speedCurve degrees a
    /// second, as measured from the picture on the church's two Tenveo PTZ cameras in Churchfront Video:
    ///
    ///     v       0.05   0.1    0.2    0.3    0.4
    ///     curve   0.07   0.17   0.41   0.69   1.00   frame widths a second of a 40° view (3.24 · v^1.28)
    static let fullSpeedDegrees = 130.0
    static let speedCurve = 1.28
    /// The focus speed the cameras take at full speed (the Tenveo's range is -7…7).
    static var fullFocusSpeed = 7.0
    /// ONVIF's focus move has no timeout of its own, so the link stops a focus pull that hasn't been asked for
    /// again within this time: a caller holding focus calls `focus` again to keep it going.
    nonisolated(unsafe) static var focusDeadMan: TimeInterval = 2
    /// The highest preset slot these cameras keep. The church's Tenveo cameras answer a save to 128 or above as
    /// done and then don't list it, so the engine refuses those slots before sending anything.
    static let maxSlot: PresetSlot = 127

    /// The ONVIF velocity (-1…1) for a speed in degrees a second.
    static func velocity(degrees d: Double) -> Double {
        guard d != 0, d.isFinite else { return 0 }
        let v = pow(min(1, abs(d) / fullSpeedDegrees), 1 / speedCurve)
        return d < 0 ? -v : v
    }

    /// For tests: how requests reach the camera (the pretend camera). Nil means the network.
    nonisolated(unsafe) static var sessionConfiguration: (() -> URLSessionConfiguration)?

    private var client: ONVIFClient?
    private var profile: ONVIFProfile?
    /// Bumped on every start and stop, so replies from an older connection are ignored.
    private var generation = 0
    private var timer: DispatchSourceTimer?
    private var misses = 0
    private var lastBeat = Date.distantPast
    private var lastPresetRead = Date.distantPast
    /// The camera's preset tokens by slot.
    private var tokens: [PresetSlot: String] = [:]

    // Motion: pan, tilt and zoom together, latest wins.
    struct Motion: Equatable {
        var pan = 0.0, tilt = 0.0, zoom = 0.0
        var isStop: Bool { pan == 0 && tilt == 0 && zoom == 0 }
    }
    private var want = Motion()
    private var sent: Motion?
    /// The motion the camera last took, kept through renewals (unlike `sent`): an axis that was moving and isn't
    /// in the next move is stopped on its own first.
    private var moving = Motion()
    private var sentAt = Date.distantPast
    private var sending = false
    private var stopTries = 0
    private var stopEchoed = true
    // Focus: one request at a time, latest wins, like pan, tilt and zoom, so a stop is never overtaken by the
    // move before it.
    private var focusWant = 0.0
    private var focusSent: Double? = 0
    private var focusAskedAt = Date.distantPast
    private var focusSending = false
    private var focusStopTries = 0
    private var focusStopEchoed = true
    /// Asked when the link connects: true holds back every command it would send then (practice mode, set by
    /// `CameraLinks`), so connecting never sends anything.
    var holdsCommands: (() -> Bool)?
    /// The move and focus requests on their way, so a teardown's stops go out after them.
    private var moveTask: Task<Void, Never>?
    private var focusTask: Task<Void, Never>?
    /// A preset recall or Home has set the camera moving by itself since the last stop: the next stop asked for is
    /// sent even though the last move this link sent was a stop.
    private var presetMoving = false
    /// Recalls and Homes sent and not yet answered. A stop asked for meanwhile may reach the camera before the
    /// recall does, so it is sent again once they are all answered.
    private var presetsInFlight = 0
    private var stoppedDuringPreset = false

    /// `login` is asked each time the link connects, so a login saved later is used on the next try.
    init(host: String, port: UInt16 = 8080, slotOffset: Int = 0, queue: DispatchQueue = .main, login: @escaping () -> ONVIFCredential?) {
        self.host = host.trimmingCharacters(in: .whitespaces)
        self.port = port
        self.slotOffset = slotOffset
        self.queue = queue
        self.login = login
    }

    deinit { timer?.cancel() }

    // MARK: Connecting

    func start() {
        generation += 1
        timer?.cancel(); timer = nil
        let gen = generation
        guard !host.isEmpty else { onProblem?(CameraProblem("The camera has no address.")); return }
        guard CameraAddressGuard.allows(host: host) else {
            // Not retried: the answer won't change while this copy runs.
            isOnline = false
            onProblem?(CameraProblem(CameraAddressGuard.refusal(host: host)))
            return
        }
        let c = ONVIFClient(host: host, port: port, credential: login(), configuration: Self.sessionConfiguration?())
        client = c
        profile = nil
        // Connecting sends a stop only when Screens itself had a move on its way or a stop not yet through before
        // this (re)connect. A plain connect (a new link, Check camera, a saved login, camera control turned on, the
        // camera coming back) sends nothing, so it never cuts off a move someone is making on the joystick.
        let owesStop = sending || !stopEchoed || (sent.map { !$0.isStop } ?? false)
        sent = owesStop ? nil : Motion(); sending = false
        if !owesStop { stopEchoed = true }
        Task { [weak self] in
            do {
                let info = try await c.connect()
                let profiles = try await c.profiles()
                guard let p = profiles.first(where: { $0.ptzConfiguration != nil }) ?? profiles.first else {
                    throw ONVIFError.badReply("no media profile")
                }
                self?.queue.async {
                    guard let self, gen == self.generation else { return }
                    self.profile = p
                    self.misses = 0
                    self.lastBeat = Date()
                    self.isOnline = true
                    self.onProblem?(nil)
                    self.onModel?([info.manufacturer, info.model].filter { !$0.isEmpty }.joined(separator: " "))
                    self.readPresets(nil)
                    self.watch(gen)
                    if self.holdsCommands?() != true {
                        self.pump()
                        self.focusPump()
                    }
                }
            } catch {
                self?.queue.async {
                    guard let self, gen == self.generation else { return }
                    self.isOnline = false
                    self.onProblem?(CameraProblem("\(error)"))
                    // Without a login there's little point trying often; a saved login restarts the link anyway.
                    let wait: TimeInterval = (error as? ONVIFError) == .notAuthorized ? 30 : 5
                    self.queue.asyncAfter(deadline: .now() + wait) { [weak self] in
                        guard let self, gen == self.generation else { return }
                        self.start()
                    }
                }
            }
        }
    }

    func stop() { stop(then: nil) }

    /// Leaves the camera still and disconnects. A move or focus request still on its way is let land first, so
    /// the stops always come after it; then the stop is sent twice, a moment apart (each tried again once if it
    /// fails), and `done` runs on `queue` once they have gone, or straight away when nothing was moving.
    func stop(then done: (() -> Void)?) {
        let c = client, p = profile
        let mayMove = sending || !want.isStop || (sent.map { !$0.isStop || !stopEchoed } ?? false)
        let mayFocus = focusSending || focusWant != 0 || (focusSent.map { $0 != 0 } ?? true) || !focusStopEchoed
        let pending = [moveTask, focusTask].compactMap { $0 }
        want = Motion(); sent = nil; moving = Motion(); sending = false; stopEchoed = true
        focusWant = 0; focusSent = 0; focusSending = false; focusStopEchoed = true
        moveTask = nil; focusTask = nil
        generation += 1
        timer?.cancel(); timer = nil
        client = nil; profile = nil
        isOnline = false
        let q = queue
        guard let c, let p, mayMove || (mayFocus && p.videoSource != nil) else {
            if let done { q.async { done() } }
            return
        }
        let video = mayFocus ? p.videoSource : nil
        Task {
            await Self.waitAtMost(Self.inFlightWait, for: pending)
            for round in 0..<2 {
                if mayMove {
                    if (try? await c.stop(profile: p.token)) == nil { try? await c.stop(profile: p.token) }
                }
                if let v = video {
                    if (try? await c.focusStop(videoSource: v)) == nil { try? await c.focusStop(videoSource: v) }
                }
                if round == 0 { try? await Task.sleep(nanoseconds: 300_000_000) }
            }
            if let done { q.async { done() } }
        }
    }

    /// How long a teardown waits for a move or focus request still on its way before it sends the stops anyway. A
    /// camera answers in well under this; one that hangs must not hold back the stop (a focus move has no timeout).
    static let inFlightWait: UInt64 = 1_000_000_000

    /// Waits for every task, or for `ns`, whichever comes first. The tasks keep running after a timeout.
    private static func waitAtMost(_ ns: UInt64, for tasks: [Task<Void, Never>]) async {
        guard !tasks.isEmpty else { return }
        final class Once: @unchecked Sendable {
            let lock = NSLock(); var k: CheckedContinuation<Void, Never>?
            init(_ k: CheckedContinuation<Void, Never>) { self.k = k }
            func resume() { lock.lock(); let k = self.k; self.k = nil; lock.unlock(); k?.resume() }
        }
        await withCheckedContinuation { (k: CheckedContinuation<Void, Never>) in
            let once = Once(k)
            Task { for t in tasks { await t.value }; once.resume() }
            Task { try? await Task.sleep(nanoseconds: ns); once.resume() }
        }
    }

    /// Asks the camera whether it's moving every few seconds (to know it's there), renews a move before its dead
    /// man's timeout, and reads the presets now and then (the joystick may have changed them).
    private func watch(_ gen: Int) {
        timer?.cancel()
        let t = DispatchSource.makeTimerSource(queue: queue)
        t.schedule(deadline: .now() + 0.5, repeating: 0.5)
        t.setEventHandler { [weak self] in
            guard let self, gen == self.generation else { return }
            if !self.want.isStop, Date().timeIntervalSince(self.sentAt) > Self.deadMan / 2 { self.sent = nil; self.pump() }
            if self.focusWant != 0, Date().timeIntervalSince(self.focusAskedAt) > Self.focusDeadMan { self.focusWant = 0; self.focusPump() }
            if Date().timeIntervalSince(self.lastBeat) >= Self.heartbeat { self.beat(gen) }
            if Date().timeIntervalSince(self.lastPresetRead) >= 30 { self.readPresets(nil) }
        }
        timer = t
        t.resume()
    }

    private func beat(_ gen: Int) {
        guard let c = client, let p = profile?.token else { return }
        lastBeat = Date()
        Task { [weak self] in
            let ok = (try? await c.status(profile: p)) != nil
            self?.queue.async {
                guard let self, gen == self.generation else { return }
                if ok { self.misses = 0; self.isOnline = true; return }
                self.misses += 1
                if self.misses >= Self.missesBeforeGone {
                    self.isOnline = false
                    self.onProblem?(CameraProblem("The camera stopped answering."))
                    self.start()   // gone: connect again from scratch
                }
            }
        }
    }

    // MARK: Presets

    /// Presets by slot: a numeric token t is slot t - offset. Presets with tokens that aren't numbers (or would be
    /// below slot 0) are numbered after the others, in name order, so they can still be recalled.
    static func numbered(_ presets: [ONVIFPreset], slotOffset: Int) -> [PresetSlot: ONVIFPreset] {
        var out: [PresetSlot: ONVIFPreset] = [:]
        var other: [ONVIFPreset] = []
        // "7" and "07" are the same slot; if a camera lists both, the second is numbered with the others below
        // rather than hidden.
        for p in presets {
            if let n = slot(of: p.token, slotOffset: slotOffset), out[n] == nil { out[n] = p } else { other.append(p) }
        }
        var next = (out.keys.max() ?? 0) + 1
        for p in other.sorted(by: { ($0.name, $0.token) < ($1.name, $1.token) }) { out[next] = p; next += 1 }
        return out
    }

    /// The slot a numeric token stands for, or nil for a token that isn't a number.
    static func slot(of token: String, slotOffset: Int) -> PresetSlot? {
        guard let t = Int(token), t >= 0, t < 100_000, t - slotOffset >= 0 else { return nil }
        return t - slotOffset
    }

    func readPresets(_ done: ((Result<[PresetSlot: String], CameraProblem>) -> Void)?) {
        guard let c = client, let p = profile?.token else { done?(.failure(Self.notConnected)); return }
        lastPresetRead = Date()
        let gen = generation, offset = slotOffset, q = queue
        Task { [weak self] in
            let result: Result<[ONVIFPreset], Error>
            do { result = .success(try await c.presets(profile: p)) } catch { result = .failure(error) }
            q.async {
                // The link was stopped or reconnected meanwhile: the answer belongs to the old connection, but the
                // caller still hears back, so nothing waits for ever.
                guard let self, gen == self.generation else { done?(.failure(Self.restarted)); return }
                switch result {
                case .success(let list):
                    let n = Self.numbered(list, slotOffset: offset)
                    self.tokens = n.mapValues(\.token)
                    self.presets = n.mapValues(\.name)
                    self.onPresets?(self.presets)
                    done?(.success(self.presets))
                case .failure(let e):
                    done?(.failure(CameraProblem("\(e)")))
                }
            }
        }
    }

    /// The token for a slot: the one the camera listed, or for a new one, the slot's own token.
    private func token(_ slot: PresetSlot) -> String { tokens[slot] ?? String(slot + slotOffset) }

    func recall(_ slot: PresetSlot, _ done: ((CameraProblem?) -> Void)?) {
        guard slot >= 0 else { done?(CameraProblem("There is no preset \(slot).")); return }
        let t = token(slot)
        presetRun({ c, p in try await c.gotoPreset(profile: p.token, token: t) }) { err in
            done?(err.map { CameraProblem("\($0)") })
        }
    }

    /// Sends a recall or Home. A move or stop still on its way lands first, and the second stop a let-go would send
    /// a moment later is dropped, so neither cuts the new move short. A stop asked for while it is on its way is
    /// sent again once the camera has answered it, so the stop always comes last.
    private func presetRun(_ work: @escaping (ONVIFClient, ONVIFProfile) async throws -> Void, done: ((Error?) -> Void)? = nil) {
        let before = moveTask
        stopEchoed = true
        presetMoving = true
        stoppedDuringPreset = false
        presetsInFlight += 1
        run({ c, p in
            await before?.value
            try await work(c, p)
        }) { [weak self] err in
            if let self {
                self.presetsInFlight = max(0, self.presetsInFlight - 1)
                if self.presetsInFlight == 0, self.stoppedDuringPreset {
                    self.stoppedDuringPreset = false
                    self.presetMoving = true   // the stop already sent may have come before the recall: send it again
                    self.stopMoving()
                }
            }
            done?(err)
        }
    }

    /// Saves into `slot`. Refuses a slot in use unless `replacing`. Afterwards the camera's list is read back:
    /// some cameras (the Tenveo) accept a preset they then don't list. A new slot that isn't listed is removed
    /// again and the save reported as failed; a replaced one is left alone (removing it would lose the old preset).
    func savePreset(_ slot: PresetSlot, name: String, replacing: Bool, _ done: @escaping (Result<PresetSlot, CameraProblem>) -> Void) {
        guard (0...Self.maxSlot).contains(slot) else {
            done(.failure(CameraProblem("Presets can be saved in slots 0 to \(Self.maxSlot) only; the camera doesn't keep slot \(slot).")))
            return
        }
        let shown = String((name.isEmpty ? "\(slot)" : name).prefix(32))
        var result: Result<PresetSlot, CameraProblem> = .failure(CameraProblem("The camera didn't answer."))
        let offset = slotOffset
        run({ c, p in
            let before = Self.numbered(try await c.presets(profile: p.token), slotOffset: offset)
            let existing = before[slot]?.token
            if existing != nil, !replacing {
                result = .failure(CameraProblem("Preset \(slot) is already on the camera, so it wasn't written over."))
                return
            }
            let t = existing ?? String(slot + offset)
            let kept = try await c.setPreset(profile: p.token, token: t, name: shown, replacing: existing != nil)
            let after = try await c.presets(profile: p.token)
            // A camera may keep the preset under a token of its own choosing. One that stands for another slot
            // isn't what was asked for: a new one there is removed again, and one that was already there (the
            // camera wrote over another preset) is left and reported.
            if kept != t, Self.slot(of: kept, slotOffset: offset) != slot {
                let wasThere = before.values.contains { $0.token == kept }
                if !wasThere, after.contains(where: { $0.token == kept }) { try? await c.removePreset(profile: p.token, token: kept) }
                result = .failure(CameraProblem(wasThere
                    ? "The camera saved over its preset \(kept) instead of slot \(slot). Check that preset on the camera."
                    : "The camera put the preset in \(kept) instead of slot \(slot), so it was removed again."))
                return
            }
            if after.contains(where: { $0.token == kept || $0.token == t }) {
                result = .success(slot)
            } else if existing == nil {
                try? await c.removePreset(profile: p.token, token: kept)
                result = .failure(CameraProblem("The camera took preset \(slot) but doesn't list it, so it wasn't kept."))
            } else {
                result = .failure(CameraProblem("The camera doesn't list preset \(slot) after saving over it. Check it on the camera."))
            }
        }) { [weak self] err in
            if let err, case .failure = result { result = .failure(CameraProblem("\(err)")) }
            guard let self else { done(result); return }
            self.readPresets { _ in done(result) }
        }
    }

    func deletePreset(_ slot: PresetSlot, _ done: @escaping (CameraProblem?) -> Void) {
        guard let t = tokens[slot] else { done(CameraProblem("The camera has no preset \(slot).")); return }
        var gone = false
        run({ c, p in
            try await c.removePreset(profile: p.token, token: t)
            gone = !(try await c.presets(profile: p.token)).contains { $0.token == t }
        }) { [weak self] err in
            // A delete the camera finished and confirmed before a restart is a delete.
            let restartedOnly = (err as? CameraProblem) == Self.restarted
            let problem = restartedOnly && gone ? nil : err.map { CameraProblem("\($0)") }
                ?? (gone ? nil : CameraProblem("The camera still lists preset \(slot)."))
            guard let self else { done(problem); return }
            self.readPresets { _ in done(problem) }
        }
    }

    // MARK: Moving

    func drive(pan: Double, tilt: Double) {
        // The joystick sends -1…1 with a curve for fine control near the middle; ONVIF takes -1…1 as is.
        want.pan = Self.clamp(pan * abs(pan))
        want.tilt = Self.clamp(tilt * abs(tilt))
        pump()
    }

    func driveRaw(pan: Int, tilt: Int) {
        // Hundredths of a degree a second to -1…1, on the measured curve (see fullSpeedDegrees).
        want.pan = Self.velocity(degrees: Double(pan) / 100)
        want.tilt = Self.velocity(degrees: Double(tilt) / 100)
        pump()
    }

    func zoom(_ speed: Double) {
        want.zoom = Self.clamp(speed)
        pump()
    }

    func stopMoving() {
        if presetMoving { presetMoving = false; sent = nil }
        if presetsInFlight > 0 { stoppedDuringPreset = true }
        want = Motion()
        pump()
        focusWant = 0
        focusPump()
    }

    private static func clamp(_ x: Double) -> Double { x.isFinite ? min(1, max(-1, x)) : 0 }

    /// Sends the wanted motion when nothing is on its way. A stop is sent twice, a moment apart, and a stop that
    /// fails is tried again, so the camera is never left moving.
    private func pump() {
        guard !sending, let c = client, let p = profile?.token else { return }
        let m = want
        if m == sent {
            guard m.isStop, !stopEchoed else { return }
            stopEchoed = true   // the second stop
        } else if m.isStop {
            stopEchoed = false
        }
        sending = true
        let gen = generation
        let before = moving
        moveTask = Task { [weak self] in
            var ok = true
            do {
                if m.isStop { try await c.stop(profile: p) }
                else {
                    // A zoom let go while panning, or a pan let go while zooming: the move that follows doesn't
                    // stop it on every camera (the Tenveo ignores a zoom of 0 and keeps zooming), so it is stopped
                    // on its own first.
                    let panEnds = (before.pan != 0 || before.tilt != 0) && m.pan == 0 && m.tilt == 0
                    let zoomEnds = before.zoom != 0 && m.zoom == 0
                    if panEnds || zoomEnds { try? await c.stop(profile: p, panTilt: panEnds, zoom: zoomEnds) }
                    try await c.continuousMove(profile: p, pan: m.pan, tilt: m.tilt, zoom: m.zoom, timeout: Self.deadMan)
                }
            } catch { ok = false }
            self?.queue.async {
                guard let self, gen == self.generation else { return }
                self.sending = false
                if ok { self.moving = m.isStop ? Motion() : m }
                if ok || !m.isStop || self.stopTries >= 3 {
                    self.sent = m
                    self.sentAt = Date()
                    self.stopTries = 0
                } else {
                    self.stopTries += 1          // a stop that didn't go through: again shortly
                    self.queue.asyncAfter(deadline: .now() + 0.2) { [weak self] in self?.pump() }
                    return
                }
                if self.want != m { self.pump() }
                else if m.isStop, !self.stopEchoed {
                    self.queue.asyncAfter(deadline: .now() + 0.3) { [weak self] in self?.pump() }
                }
            }
        }
    }

    func home() { presetRun { c, p in try await c.gotoHome(profile: p.token) } }

    // MARK: Focus

    func focus(_ speed: Double) {
        focusWant = Self.clamp(speed)
        if focusWant != 0 { focusAskedAt = Date() }
        focusPump()
    }

    /// Sends the wanted focus speed when no focus request is on its way. Starting from still, a camera on
    /// autofocus is switched to manual first (in the same request, so nothing can come between). A stop is sent
    /// twice, a moment apart, and retried if it fails, so focus is never left running.
    private func focusPump() {
        guard !focusSending, let c = client, let v = profile?.videoSource else { return }
        let m = focusWant
        if m == focusSent {
            guard m == 0, !focusStopEchoed else { return }
            focusStopEchoed = true
        } else if m == 0 {
            focusStopEchoed = false
        }
        let fromStill = (focusSent ?? 0) == 0
        focusSending = true
        let gen = generation
        focusTask = Task { [weak self] in
            var ok = true
            do {
                if m == 0 {
                    try await c.focusStop(videoSource: v)
                } else {
                    // Pulling focus by hand means manual focus; autofocus would undo it.
                    if fromStill, try await c.autoFocusIsOn(videoSource: v) == true { try await c.setAutoFocus(videoSource: v, on: false) }
                    try await c.focusMove(videoSource: v, speed: m * Self.fullFocusSpeed)
                }
            } catch { ok = false }
            self?.queue.async {
                guard let self, gen == self.generation else { return }
                self.focusSending = false
                if ok || m != 0 || self.focusStopTries >= 3 {
                    self.focusSent = m
                    self.focusStopTries = 0
                } else {
                    self.focusStopTries += 1
                    self.queue.asyncAfter(deadline: .now() + 0.2) { [weak self] in self?.focusPump() }
                    return
                }
                if self.focusWant != m { self.focusPump() }
                else if m == 0, !self.focusStopEchoed {
                    self.queue.asyncAfter(deadline: .now() + 0.3) { [weak self] in self?.focusPump() }
                }
            }
        }
    }

    func autoFocus(_ on: Bool) {
        if on, focusWant != 0 { focusWant = 0; focusPump() }
        run { c, p in
            guard let v = p.videoSource else { return }
            try await c.setAutoFocus(videoSource: v, on: on)
        }
    }

    /// ONVIF has no one-push focus. A camera already on autofocus is left alone; one on manual focus gets
    /// autofocus for two seconds, then goes back to manual.
    func focusOnce() {
        run { c, p in
            guard let v = p.videoSource, try await c.autoFocusIsOn(videoSource: v) == false else { return }
            try await c.setAutoFocus(videoSource: v, on: true)
            try await Task.sleep(nanoseconds: 2_000_000_000)
            try await c.setAutoFocus(videoSource: v, on: false)
        }
    }

    func readAutoFocus(_ done: @escaping (Bool?) -> Void) {
        var on: Bool?
        run({ c, p in
            guard let v = p.videoSource else { return }
            on = try await c.autoFocusIsOn(videoSource: v)
        }) { _ in done(on) }
    }

    // MARK: Helpers

    private static let notConnected = CameraProblem("The camera isn't connected.")
    /// What a request on its way is told when the link stops or reconnects before it is answered.
    static let restarted = CameraProblem("The connection to the camera was restarted before it answered. Check the camera's preset list.")

    /// Runs one request against the connected camera; `done` (on `queue`) gets the error, if any.
    private func run(_ work: @escaping (ONVIFClient, ONVIFProfile) async throws -> Void, done: ((Error?) -> Void)? = nil) {
        guard let c = client, let p = profile else { done?(ONVIFError.network("not connected")); return }
        let gen = generation, q = queue
        Task { [weak self] in
            var err: Error?
            do { try await work(c, p) } catch { err = error }
            q.async {
                // Stopped or reconnected meanwhile: still answer, so a save, delete or recall always finishes. The
                // request may or may not have reached the camera, so the caller is told to check.
                guard let self, gen == self.generation else { done?(err ?? Self.restarted); return }
                done?(err)
            }
        }
    }
}
