import Foundation
import Observation

/// Practice mode: "Practice: don't send anything to the cameras". While it is on, every camera command from every
/// route (the Cameras tab, presets, slide and macro actions, remotes, Claude's tools, Stop) is written to the activity
/// log and shown as what would have been sent ("Would have sent Camera 1 to Piano") instead of reaching the camera.
/// A slide's switch to a camera still happens, so a service's camera actions can be rehearsed on a Sunday morning
/// without a camera moving.
///
/// It is enforced in one place: `CameraLinks.link(for:)` hands out each camera's link wrapped in a `PracticeGate`,
/// which checks the switch on every command, so no route can go round it. Reading from a camera (whether it answers,
/// its presets, its focus mode, its picture) carries on, so the Cameras tab still shows what is there.
@MainActor
@Observable
final class CameraPractice {
    static let shared = CameraPractice()

    /// One thing that would have been sent.
    struct Entry: Identifiable, Equatable {
        let id = UUID()
        let at: Date
        let camera: UUID?
        let text: String
    }

    /// What would have been sent, newest last; the last `keep` are kept while the app runs.
    private(set) var entries: [Entry] = []
    static let keep = 40

    /// What each camera's moves last said, so a held key or a joystick renewing the same move is written once.
    @ObservationIgnored private var lastSaid: [UUID: [Kind: String]] = [:]

    enum Kind { case move, zoom, focus }

    private init() {}

    /// Whether practice is on in this library.
    static var isOn: Bool { Store.shared.show.cameraSettings.practice }

    /// The words at the front of every practice line in the activity log.
    static let logPrefix = "Practice"

    /// Writes one thing that would have been sent, to the list and the activity log.
    func record(_ camera: UUID?, _ text: String) {
        entries.append(Entry(at: Date(), camera: camera, text: text))
        if entries.count > Self.keep { entries.removeFirst(entries.count - Self.keep) }
        Live.shared.log("\(Self.logPrefix): \(text)")
    }

    /// Writes a move only when it says something new for that camera (a held key renews the same move every second).
    func recordMove(_ camera: UUID, _ kind: Kind, _ text: String) {
        guard lastSaid[camera]?[kind] != text else { return }
        lastSaid[camera, default: [:]][kind] = text
        record(camera, text)
    }

    /// The camera has been told to stop: the next move is new again.
    func forgetMoves(_ camera: UUID) { lastSaid[camera] = nil }

    /// Practice turned on or off: every move is new again, so one still held is written down afresh.
    func forgetAllMoves() { lastSaid = [:] }

    /// The newest thing that would have been sent, for the banner.
    var latest: Entry? { entries.last }

    /// For tests.
    func resetForTests() { entries = []; lastSaid = [:] }

    // MARK: Words

    static func name(_ camera: UUID) -> String { Store.shared.show.camera(camera)?.name ?? "the camera" }

    /// "left", "up and right", or nil when still.
    nonisolated static func direction(pan: Double, tilt: Double) -> String? {
        let h = pan < -0.001 ? "left" : pan > 0.001 ? "right" : nil
        let v = tilt > 0.001 ? "up" : tilt < -0.001 ? "down" : nil
        switch (v, h) {
        case (nil, nil): return nil
        case (let v?, nil): return v
        case (nil, let h?): return h
        case (let v?, let h?): return "\(v) and \(h)"
        }
    }
}

/// A camera's link as `CameraLinks` hands it out. With practice off every call goes straight to the camera's real link;
/// with it on, anything that would move or change the camera is written down (`CameraPractice`) and not sent, and
/// its `done` is answered as if the camera had taken it, so a slide's recall still goes on to its wait and switch.
/// Saving or deleting a preset is refused instead: pretending it worked would leave Screens listing a preset the
/// camera doesn't have. Reading (presets, focus mode, whether it answers) always goes through.
///
/// Like every link, it is used on the main queue (`CameraLinks` hands it out to main-actor code only).
final class PracticeGate: PTZLink {
    let camera: UUID
    /// The camera's real link.
    let real: PTZLink

    init(camera: UUID, real: PTZLink) { self.camera = camera; self.real = real }

    private var practicing: Bool { MainActor.assumeIsolated { CameraPractice.isOn } }
    private var name: String { MainActor.assumeIsolated { CameraPractice.name(camera) } }
    private func note(_ text: String) { let c = camera; MainActor.assumeIsolated { CameraPractice.shared.record(c, text) } }
    private func noteMove(_ kind: CameraPractice.Kind, _ text: String) {
        let c = camera
        MainActor.assumeIsolated { CameraPractice.shared.recordMove(c, kind, text) }
    }

    // MARK: Reading: always the real link

    var onState: ((Bool) -> Void)? { get { real.onState } set { real.onState = newValue } }
    var onPresets: (([PresetSlot: String]) -> Void)? { get { real.onPresets } set { real.onPresets = newValue } }
    var onModel: ((String) -> Void)? { get { real.onModel } set { real.onModel = newValue } }
    var onProblem: ((CameraProblem?) -> Void)? { get { real.onProblem } set { real.onProblem = newValue } }
    var isOnline: Bool { real.isOnline }
    var presets: [PresetSlot: String] { real.presets }

    func start() { real.start() }
    func readPresets(_ done: ((Result<[PresetSlot: String], CameraProblem>) -> Void)?) { real.readPresets(done) }
    func readAutoFocus(_ done: @escaping (Bool?) -> Void) { real.readAutoFocus(done) }

    // Disconnecting sends a stop only if Screens had the camera moving, which it can't have while practising.
    func stop() { real.stop() }
    func stop(then done: (() -> Void)?) { real.stop(then: done) }

    // MARK: Commands: written down instead while practising

    func drive(pan: Double, tilt: Double) {
        guard practicing else { real.drive(pan: pan, tilt: tilt); return }
        let d = CameraPractice.direction(pan: pan, tilt: tilt)
        noteMove(.move, d.map { "would have moved \(name) \($0)" } ?? "would have stopped \(name) moving")
    }

    func driveRaw(pan: Int, tilt: Int) {
        guard practicing else { real.driveRaw(pan: pan, tilt: tilt); return }
        let d = CameraPractice.direction(pan: Double(pan), tilt: Double(tilt))
        noteMove(.move, d.map { "would have moved \(name) \($0)" } ?? "would have stopped \(name) moving")
    }

    func zoom(_ speed: Double) {
        guard practicing else { real.zoom(speed); return }
        noteMove(.zoom, speed > 0 ? "would have zoomed \(name) in" : speed < 0 ? "would have zoomed \(name) out" : "would have stopped \(name) zooming")
    }

    func focus(_ speed: Double) {
        guard practicing else { real.focus(speed); return }
        noteMove(.focus, speed < 0 ? "would have focused \(name) nearer" : speed > 0 ? "would have focused \(name) further" : "would have stopped \(name) focusing")
    }

    func stopMoving() {
        guard practicing else { real.stopMoving(); return }
        let c = camera
        MainActor.assumeIsolated { CameraPractice.shared.forgetMoves(c) }
        note("would have stopped \(name)")
    }

    func home() {
        guard practicing else { real.home(); return }
        note("would have sent \(name) home")
    }

    func autoFocus(_ on: Bool) {
        guard practicing else { real.autoFocus(on); return }
        note("would have turned \(name)'s autofocus \(on ? "on" : "off")")
    }

    func focusOnce() {
        guard practicing else { real.focusOnce(); return }
        note("would have focused \(name) once")
    }

    func recall(_ slot: PresetSlot, _ done: ((CameraProblem?) -> Void)?) {
        guard practicing else { real.recall(slot, done); return }
        let c = camera
        note("would have sent \(name) to \(MainActor.assumeIsolated { CameraCues.presetName(c, slot) })")
        if let done { DispatchQueue.main.async { done(nil) } }
    }

    func savePreset(_ slot: PresetSlot, name presetName: String, replacing: Bool, _ done: @escaping (Result<PresetSlot, CameraProblem>) -> Void) {
        guard practicing else { real.savePreset(slot, name: presetName, replacing: replacing, done); return }
        note("would have saved \(name)'s position as preset \(slot)")
        let why = CameraProblem(Self.notSaved(name, slot))
        DispatchQueue.main.async { done(.failure(why)) }
    }

    func deletePreset(_ slot: PresetSlot, _ done: @escaping (CameraProblem?) -> Void) {
        guard practicing else { real.deletePreset(slot, done); return }
        note("would have deleted preset \(slot) from \(name)")
        let why = CameraProblem(Self.notDeleted(name, slot))
        DispatchQueue.main.async { done(why) }
    }

    static func notSaved(_ camera: String, _ slot: PresetSlot) -> String {
        "Practice is on, so nothing was sent to \(camera): preset \(slot) wasn't saved. Turn practice off in Edit > Cameras to save presets."
    }

    static func notDeleted(_ camera: String, _ slot: PresetSlot) -> String {
        "Practice is on, so nothing was sent to \(camera): preset \(slot) wasn't deleted. Turn practice off in Edit > Cameras to delete presets."
    }
}
