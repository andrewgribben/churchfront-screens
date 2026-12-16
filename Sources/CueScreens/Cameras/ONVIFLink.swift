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
    private var sentAt = Date.distantPast
    private var sending = false
    private var stopTries = 0
    private var stopEchoed = true
    private var focusing = false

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
        sent = nil; sending = false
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
                    self.pump()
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

    func stop() {
        // Leave the camera still: a last stop if it was moving.
        if let c = client, let p = profile?.token, !(sent?.isStop ?? true) || !want.isStop {
            Task { try? await c.stop(profile: p) }
        }
        if let c = client, focusing, let v = profile?.videoSource {
            Task { try? await c.focusStop(videoSource: v) }
        }
        want = Motion(); focusing = false
        generation += 1
        timer?.cancel(); timer = nil
        client = nil; profile = nil
        isOnline = false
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
        for p in presets {
            if let t = Int(p.token), t >= 0, t < 100_000, t - slotOffset >= 0 { out[t - slotOffset] = p } else { other.append(p) }
        }
        var next = (out.keys.max() ?? 0) + 1
        for p in other.sorted(by: { ($0.name, $0.token) < ($1.name, $1.token) }) { out[next] = p; next += 1 }
        return out
    }

    func readPresets(_ done: ((Result<[PresetSlot: String], CameraProblem>) -> Void)?) {
        guard let c = client, let p = profile?.token else { done?(.failure(Self.notConnected)); return }
        lastPresetRead = Date()
        let gen = generation, offset = slotOffset
        Task { [weak self] in
            let result: Result<[ONVIFPreset], Error>
            do { result = .success(try await c.presets(profile: p)) } catch { result = .failure(error) }
            self?.queue.async {
                guard let self, gen == self.generation else { return }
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
        run({ c, p in try await c.gotoPreset(profile: p.token, token: t) }) { err in
            done?(err.map { CameraProblem("\($0)") })
        }
    }

    /// Saves into `slot`. Refuses a slot in use unless `replacing`. Afterwards the camera's list is read back:
    /// some cameras (the Tenveo) accept a preset they then don't list. A new slot that isn't listed is removed
    /// again and the save reported as failed; a replaced one is left alone (removing it would lose the old preset).
    func savePreset(_ slot: PresetSlot, name: String, replacing: Bool, _ done: @escaping (Result<PresetSlot, CameraProblem>) -> Void) {
        guard slot >= 0, slot + slotOffset < 100_000 else { done(.failure(CameraProblem("There is no preset slot \(slot)."))); return }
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
            let problem = err.map { CameraProblem("\($0)") }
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
        want = Motion()
        pump()
        if focusing { focus(0) }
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
        Task { [weak self] in
            var ok = true
            do {
                if m.isStop { try await c.stop(profile: p) }
                else { try await c.continuousMove(profile: p, pan: m.pan, tilt: m.tilt, zoom: m.zoom, timeout: Self.deadMan) }
            } catch { ok = false }
            self?.queue.async {
                guard let self, gen == self.generation else { return }
                self.sending = false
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

    func home() { run { c, p in try await c.gotoHome(profile: p.token) } }

    // MARK: Focus

    func focus(_ speed: Double) {
        let s = Self.clamp(speed)
        if s == 0 {
            guard focusing else { return }
            focusing = false
            run { c, p in
                guard let v = p.videoSource else { return }
                try await c.focusStop(videoSource: v)
            }
            return
        }
        let first = !focusing
        focusing = true
        let speed = s * Self.fullFocusSpeed
        run { c, p in
            guard let v = p.videoSource else { return }
            // Pulling focus by hand means manual focus; autofocus would undo it.
            if first, try await c.autoFocusIsOn(videoSource: v) == true { try await c.setAutoFocus(videoSource: v, on: false) }
            try await c.focusMove(videoSource: v, speed: speed)
        }
    }

    func autoFocus(_ on: Bool) {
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

    // MARK: Helpers

    private static let notConnected = CameraProblem("The camera isn't connected.")

    /// Runs one request against the connected camera; `done` (on `queue`) gets the error, if any.
    private func run(_ work: @escaping (ONVIFClient, ONVIFProfile) async throws -> Void, done: ((Error?) -> Void)? = nil) {
        guard let c = client, let p = profile else { done?(ONVIFError.network("not connected")); return }
        let gen = generation
        Task { [weak self] in
            var err: Error?
            do { try await work(c, p) } catch { err = error }
            self?.queue.async {
                guard let self, gen == self.generation else { return }
                done?(err)
            }
        }
    }
}
