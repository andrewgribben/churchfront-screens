// Adapted from Churchfront Video (our own fork, /Volumes/External/Development/churchfront-video, branch
// onvif/all-together, Sources/CueVideo/Tracker.swift: AutoTracker and its steering), Apache-2.0 like this app.
// Changed here: ONVIF cameras only, which can't say where they point, so the camera's motion is worked out from the
// speeds sent (Video's "speeds only" path) and the measured ONVIF speed curve in ONVIFLink; no position polling, no
// stage scan or following by name, no framing changes, no tuning log; any move by hand (zoom included) ends it; a
// picture that stops, or stops changing while the camera turns, ends it; it starts only from Show's button.

import Foundation
import Observation
import Combine
import CoreGraphics
import CoreVideo

/// Follow a person: a camera follows one person around the stage from its own small picture, framing them as a Close,
/// Waist or Full shot the way a broadcast operator would (`ShotSize`).
///
/// The church's decisions: only the operator starts it, with Show's Cameras tab (`OperatorTap` can be made nowhere
/// else); never a slide, macro, remote or Claude. Because the operator started it, it may move the camera that is on
/// air. Anything may stop it: Stop all camera movement, `ptz stop`, Claude's camera_stop or camera_tracking, moving
/// that camera by hand or sending it to a preset, camera control turned off, or the camera going away.
///
/// The cameras can't report where they point, so everything is worked out from the picture. If the picture stops
/// coming the camera is held still at once, and following ends a few seconds later; if the picture stops changing
/// while the camera is being turned (a frozen stream), following ends. The camera's own two-second limit on every move
/// (`ONVIFLink.deadMan`) stops it if this Mac stops talking to it.
@MainActor
@Observable
final class CameraTracking {
    static let shared = CameraTracking()

    enum Phase: String { case looking, following, searching, lost }

    /// What Show and Claude see of a camera that is following someone.
    struct State: Equatable {
        var size: ShotSize
        var phase: Phase
        var started: Date
        /// The person being followed, on the picture (0 to 1, top left), for the outline.
        var outline: CGRect?
    }

    /// The cameras following someone now.
    private(set) var states: [UUID: State] = [:]
    /// Why following last ended on each camera, for its card and Claude. `problem`: it ended by itself (the picture,
    /// no one found, the camera), not because someone stopped it.
    private(set) var ended: [UUID: (text: String, at: Date, problem: Bool)] = [:]
    /// Why the operator's last press couldn't start following, for the card's state.
    private(set) var refused: [UUID: (text: String, at: Date)] = [:]

    // Timings.
    /// No new picture for this long: the camera is held still.
    static let holdAfterNoPicture: TimeInterval = 0.6
    /// No new picture for this long: following ends.
    static var endAfterNoPicture: TimeInterval = 3
    /// The picture unchanged for this long while the camera is being turned: following ends.
    static var endAfterFrozen: TimeInterval = 1.2
    /// No one found for this long after starting: following ends.
    static var endIfNoOneAfter: TimeInterval = 4
    /// Out of sight for this long: following ends, so it never picks up someone else much later.
    static var endAfterLost: TimeInterval = 30

    private struct Session {
        let camera: UUID
        var phase: Phase = .looking
        var target: TrackedPerson?
        var size: ShotSize
        var holdScale: Double
        var eye: CGPoint?          // smoothed
        var scale: Double?         // smoothed
        var lead = 0.0             // smoothed lead-room offset
        var started = Date()
        var lastSeen = Date()
        var lastFrame: Date?
        var panning = false, tilting = false, zooming = false
        /// Pan and tilt last sent, in hundredths of a degree a second (right and up), and zoom (-1 to 1).
        var sentPan = 0.0, sentTilt = 0.0, sentZoom = 0.0
        /// Since when the camera has been told to pan, tilt or zoom (nil while still).
        var movingSince: Date?
        /// The angle of view, in degrees across, as worked out so far (`learnView`). It starts narrow on purpose: a
        /// view thought narrower than it is only makes the camera slow to follow, one thought wider makes it overshoot.
        var fov = CameraTracking.startView
        var lastRawScale: Double?
        /// How many pictures have measured the view so far: until there are enough, the camera's own turning is only
        /// partly allowed for when telling whether they walk (a wrong view would read the camera's turn as walking).
        var viewSamples = 0
        /// When the pan last changed direction, for spotting the camera hunting back and forth.
        var flips: [Date] = []
        var lastPanSign = 0
        /// Pictures looked at, so the costlier look of each person is worked out only every few.
        var pictures = 0
        var sentLog: [(at: Date, pan: Double, tilt: Double)] = []
        var lastEye: (p: CGPoint, at: Date)?
        var imgVX = 0.0, imgVY = 0.0         // the person's motion in the picture, frames a second
        var moveX = 0.0, moveY = 0.0         // their real motion (right and up), frames a second
        var zoomWrongSince: Date?
        var zoomEnded = Date.distantPast
        var zoomDir = 0
        var walkW = 0.0, walkSpeed = 0.0, walkWY = 0.0, walkSpeedY = 0.0
        var squareSpan: Double?, turn = 0, turnSince = Date()
        var gallery: [Appearance] = []
        var galleryAt = Date.distantPast
        var ownLook: Double?, otherLook: Double?
        var aloneSince: Date?
        var headAt: Date?
        /// A frozen picture: what the last picture showed, and since when it has shown exactly that.
        var signature: [Double] = []
        var sameSince: Date?
        /// The camera has been moved off any preset it was sent to.
        var movedOffPreset = false
        /// Everyone in the last picture looked at, where they show on screen, so a click on the picture can pick one.
        var seen: [TrackedPerson] = []
    }

    /// The angle of view to start from, in degrees across. These cameras can't say how far they are zoomed, so the
    /// view is worked out while following (`learnView`): from how the picture moves when the camera turns, and from how
    /// much bigger or smaller the person gets when tracking zooms. The cameras go from about 60° wide to about 3°.
    nonisolated static let startView = 20.0
    /// Pictures that have measured the view before the camera's own turning is fully allowed for.
    static let viewSamplesToTrust = 15.0
    static let viewRange = 3.0...65.0
    /// The fastest tracking ever turns a camera, in hundredths of a degree a second: 25°/s, about three times a
    /// brisk walk across the stage from the back of the room, and a fifth of the camera's full speed. The joystick
    /// keeps the full range.
    static let maxSpeed = 2500.0
    /// How fast tracking may speed a camera up, in hundredths of a degree a second, each second: from still to 25°/s
    /// takes 1.25 s. Slowing down is never held back.
    static let maxRamp = 2000.0
    /// The fastest a person can seem to move across the picture between two pictures, in frame widths a second. A
    /// jump faster than this (a moment's wrong person, a guessed outline) is taken at this speed.
    static let maxPictureSpeed = 1.5
    /// Out of sight this long, the camera is held still rather than coasting on at its last speed.
    static let coastFor = 0.3
    /// The picture and Vision run about this far behind the camera.
    static let latency = 0.45
    /// How hard the camera pulls toward the framing mark.
    static let correction = 1.2
    /// Picture speed (frames a second) that counts as walking.
    static let walkThreshold = 0.12
    /// How far off the size (as a log ratio) before the zoom holds it, and for how long.
    static let zoomThreshold = 0.3
    static let zoomWait = 1.5

    @ObservationIgnored private var sessions: [UUID: Session] = [:]
    @ObservationIgnored private var feeds: [UUID: (url: String, sub: AnyCancellable)] = [:]
    @ObservationIgnored private var busy: Set<UUID> = []
    @ObservationIgnored private var timer: Timer?
    @ObservationIgnored private var attached = false
    /// Concurrent, so two cameras following at once each get their pictures looked at; `busy` keeps one picture per
    /// camera in flight and skips the rest.
    /// Below the screens' own work in priority.
    @ObservationIgnored private let vision = DispatchQueue(label: "cuescreens.tracking", qos: .utility, attributes: .concurrent)

    /// For tests: who is in a picture, instead of Vision. Nil: Vision.
    @ObservationIgnored nonisolated(unsafe) static var detectorForTests: ((CVPixelBuffer) -> [TrackedPerson])?
    /// For tests: what the tracker sent each camera (pan, tilt in hundredths of a degree a second; zoom -1 to 1).
    @ObservationIgnored var sentForTests: [(camera: UUID, pan: Double, tilt: Double, zoom: Double)] = []
    /// For tests: told each pan and tilt speed sent, as it is sent.
    @ObservationIgnored nonisolated(unsafe) static var onSendForTests: ((Double, Double, Double) -> Void)?
    /// For tests: the time the tracker goes by, so a test can feed pictures at fixed steps instead of as fast as a
    /// busy Mac decodes them. Nil: the clock.
    @ObservationIgnored nonisolated(unsafe) static var clockForTests: (() -> Date)?
    /// For tests: the picture stream's frames are ignored; only `stepForTests` feeds the tracker.
    @ObservationIgnored nonisolated(unsafe) static var feedPausedForTests = false
    /// The time now, as the tracker reads it.
    nonisolated static var now: Date { clockForTests?() ?? Date() }

    private init() {}

    /// Hooks tracking to Stop all camera movement. Called once at launch.
    func attach() {
        guard !attached else { return }
        attached = true
        CameraCues.shared.alsoOnStopAll.append { CameraTracking.shared.stopAll(why: "Stop all camera movement") }
    }

    func isFollowing(_ id: UUID) -> Bool { states[id] != nil }

    // MARK: Starting and stopping

    /// Why a camera can't follow someone now, or nil when it can. Checked before every start.
    func refusal(_ id: UUID) -> String? {
        let show = Store.shared.show
        guard show.cameraSettings.enabled else { return "Camera control is off." }
        guard let c = show.camera(id) else { return "That camera is no longer in this library." }
        guard UIState.shared.mode == .operate else { return "Follow a person starts in Show mode." }
        if let why = Self.practiceRefusal() { return why }
        guard CameraWords.picture(c) != nil else { return "\(c.name) has no picture address, and following works from its picture." }
        guard CameraLinks.shared.link(for: id) != nil, CameraLinks.shared.status[id]?.online == true else {
            return "\(c.name) isn't answering."
        }
        return nil
    }

    /// Why practice keeps cameras from following, or nil when it doesn't. Practice sends nothing to any camera, and
    /// following would fill its log with fifteen moves a second, so following neither starts nor carries on while
    /// practice is on.
    static func practiceRefusal() -> String? {
        CameraPractice.isOn ? "Practice is on (Edit > Cameras), so nothing is sent to the cameras and none can follow a person." : nil
    }

    /// What the card and the activity log say when practice ends following.
    static let practiceStopped = "practice was turned on"

    /// Practice was turned on: every camera stops following at once, before its next picture. No stop is sent from
    /// here, since the practice gate would only write it down: `CameraLinks.practiceChanged` stops the real links.
    func practiceStarted() {
        for id in Array(sessions.keys) { stop(id, why: Self.practiceStopped, leaveStill: false) }
    }

    /// Starts following the person nearest the middle of the camera's picture, framed as `size`; on a camera already
    /// following, changes the shot. Only Show's Follow a person buttons can make an `OperatorTap`. Returns why it
    /// didn't start, or nil.
    @discardableResult
    func start(_ id: UUID, size: ShotSize, by tap: OperatorTap) -> String? {
        if sessions[id] != nil {
            reframe(id, size)
            return nil
        }
        if let why = refusal(id) {
            Live.shared.log("Follow a person: \(why)")
            refused[id] = (why, Date())
            return why
        }
        guard let c = Store.shared.show.camera(id), let picture = CameraWords.picture(c) else { return "No picture." }
        attach()
        sessions[id] = Session(camera: id, size: size, holdScale: size.scale)
        states[id] = State(size: size, phase: .looking, started: Date())
        ended[id] = nil
        refused[id] = nil
        let hub = RTSPFeedHub.shared
        hub.retain(picture.url, login: picture.login)
        let feed = hub.feed(picture.url, login: picture.login)
        let sub = feed.pixelBuffers.sink { [weak self] pb in self?.frame(pb, id) }
        feeds[id] = (picture.url, sub)
        if timer == nil {
            timer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { _ in
                MainActor.assumeIsolated { CameraTracking.shared.tick() }
            }
        }
        Live.shared.log("\(tap.source): \(c.name) is following a person (\(size.longName))")
        return nil
    }

    /// Close, Waist or Full pressed in Show: the lit one (the shot it is following with now) stops following; any
    /// other starts following at that shot, or changes the shot of a camera already following. Returns why it
    /// didn't start, or nil.
    @discardableResult
    func press(_ id: UUID, size: ShotSize, by tap: OperatorTap) -> String? {
        if states[id]?.size == size {
            stop(id, why: "the operator stopped it")
            return nil
        }
        return start(id, size: size, by: tap)
    }

    /// The person under a point on the picture as Show draws it (0 to 1 from the top left, the picture turned the
    /// right way up for a camera that hangs upside down, as Vision's places already are), or nil when no one is
    /// there. Of two people overlapping there, the one whose head and body are nearer the point.
    nonisolated static func person(at p: CGPoint, in people: [TrackedPerson]) -> TrackedPerson? {
        people.filter { $0.box.insetBy(dx: -0.01, dy: -0.01).contains(p) || $0.core.contains(p) }
            .min { hypot($0.core.midX - p.x, $0.core.midY - p.y) < hypot($1.core.midX - p.x, $1.core.midY - p.y) }
    }

    /// A click on a person in Show's picture of a camera that is following someone: it follows the clicked person
    /// instead, keeping the shot, and learns them afresh from that picture (as at first sight). Does nothing when the
    /// camera isn't following anyone (the shot buttons start it) or no one is under the click. Returns whether it
    /// switched.
    @discardableResult
    func follow(_ id: UUID, personAt p: CGPoint, by tap: OperatorTap) -> Bool {
        guard var s = sessions[id], let pick = Self.person(at: p, in: s.seen) else { return false }
        let now = Date()
        s.target = pick
        s.eye = pick.eye
        s.scale = pick.scale
        s.lastSeen = now
        s.phase = .following
        s.gallery = pick.appearance.map { [$0] } ?? []
        s.galleryAt = pick.appearance == nil ? .distantPast : now
        s.ownLook = nil; s.otherLook = nil; s.aloneSince = nil; s.headAt = nil
        s.lastEye = nil; s.imgVX = 0; s.imgVY = 0; s.moveX = 0; s.moveY = 0
        s.walkW = 0; s.walkSpeed = 0; s.walkWY = 0; s.walkSpeedY = 0
        s.squareSpan = nil; s.turn = 0; s.turnSince = now; s.lead = 0
        sessions[id] = s
        publish(id, s)
        Live.shared.log("\(tap.source): \(Store.shared.show.camera(id)?.name ?? "The camera") is following the person clicked (\(s.size.longName))")
        return true
    }

    /// Frames the followed person as another shot size, now.
    private func reframe(_ id: UUID, _ size: ShotSize) {
        guard var s = sessions[id], s.size != size else { return }
        s.size = size
        s.holdScale = size.scale
        // A size picked on purpose reframes now, without the usual wait.
        s.zoomWrongSince = .distantPast
        s.zoomEnded = .distantPast
        s.zoomDir = 0
        sessions[id] = s
        states[id]?.size = size
        Live.shared.log("Show: \(Store.shared.show.camera(id)?.name ?? "The camera") now frames them \(size.longName)")
    }

    /// Stops following on one camera and leaves it still. `why` is what the card and the activity log say.
    func stop(_ id: UUID, why: String) { stop(id, why: why, leaveStill: true) }

    private func stop(_ id: UUID, why: String, leaveStill: Bool, problem: Bool = false) {
        guard sessions.removeValue(forKey: id) != nil else { return }
        states[id] = nil
        busy.remove(id)
        if let f = feeds.removeValue(forKey: id) { f.sub.cancel(); RTSPFeedHub.shared.release(f.url) }
        if leaveStill { CameraLinks.shared.link(for: id)?.stopMoving() }
        Self.onSendForTests?(0, 0, 0)
        let name = Store.shared.show.camera(id)?.name ?? "The camera"
        ended[id] = (why, Date(), problem)
        Live.shared.log("\(name) stopped following: \(why)")
        if sessions.isEmpty { timer?.invalidate(); timer = nil }
    }

    func stopAll(why: String) { for id in Array(sessions.keys) { stop(id, why: why) } }

    /// The camera was moved some other way (by hand, a preset, home, Claude): following ends without sending its own
    /// stop, which would cut that move short.
    func movedElsewhere(_ id: UUID, how: String) {
        stop(id, why: how, leaveStill: false)
    }

    // MARK: Pictures

    /// A new picture: looked at on the tracking queue, straight from the decoder's buffer (no conversion on the main
    /// thread). The look of each person, the costliest part, is worked out every third picture.
    private func frame(_ pb: CVPixelBuffer, _ id: UUID) {
        guard !Self.feedPausedForTests else { return }
        guard sessions[id] != nil, !busy.contains(id) else { return }  // still on the last picture: skip this one
        busy.insert(id)
        sessions[id]?.pictures += 1
        let looks = (sessions[id]?.pictures ?? 0) % 3 == 1
        let detector = Self.detectorForTests
        let upsideDown = Store.shared.show.camera(id)?.upsideDown == true
        vision.async {
            let people = detector?(pb) ?? PeopleFinder.detect(pb, looks: looks, upsideDown: upsideDown)
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    let t = CameraTracking.shared
                    t.busy.remove(id)
                    t.update(id, people)
                }
            }
        }
    }

    /// For tests: one picture with these people in it, looked at now, on this thread (with `feedPausedForTests`).
    func stepForTests(_ id: UUID, _ people: [TrackedPerson]) {
        guard sessions[id] != nil else { return }
        sessions[id]?.pictures += 1
        update(id, people)
    }

    private func update(_ id: UUID, _ people: [TrackedPerson]) {
        guard var s = sessions[id] else { return }
        let now = Self.now
        s.lastFrame = now
        s.seen = people
        // A picture that shows exactly what the last one did: a frozen stream, if the camera is meant to be turning.
        let sig = people.flatMap { [Double($0.eye.x), Double($0.eye.y), Double($0.box.minX), Double($0.box.maxY)] }
        if !people.isEmpty, sig == s.signature { if s.sameSince == nil { s.sameSince = now } } else { s.sameSince = nil }
        s.signature = sig

        if s.target == nil {
            // First sight: the person nearest the middle.
            let mid = CGPoint(x: 0.5, y: 0.5)
            let pick = people.first { $0.box.contains(mid) } ?? people.min { dist($0.core.trackingCenter, mid) < dist($1.core.trackingCenter, mid) }
            if let pick {
                s.target = pick
                s.eye = pick.eye
                s.scale = pick.scale
                s.lastSeen = now
                s.phase = .following
                if let look = pick.appearance { s.gallery = [look]; s.galleryAt = now }
                sessions[id] = s
                publish(id, s)
                return
            }
            sessions[id] = s
            return
        }

        // Keep hold of the same person: by where they were and by what they look like.
        let last = s.target!
        let gone = now.timeIntervalSince(s.lastSeen)
        let reach = min(0.5, 0.2 + max(last.core.width, last.core.height) * 0.6 + gone * 0.15)
        let candidates = people.map { p in
            IdentityMatch.Candidate(position: dist(p.core.trackingCenter, last.core.trackingCenter),
                                    appearance: s.gallery.isEmpty ? nil : p.appearance?.distance(to: s.gallery))
        }
        let choice = IdentityMatch.choose(candidates, reach: reach, gone: gone, model: .init(own: s.ownLook, others: s.otherLook))
        if case let .take(i, sure) = choice {
            var next = people[i]
            // Arms up or across the body can hide the landmarks for a moment, leaving only an outline whose middle
            // shifts with the arms. For that moment keep the head where it was last really seen.
            if next.outline, !last.outline || s.headAt != nil {
                if s.headAt == nil { s.headAt = now }
                if now.timeIntervalSince(s.headAt!) < 0.8 { next.eye = last.eye; next.core = last.core; next.outline = last.outline }
            } else { s.headAt = nil }
            learn(&s, next, candidates, i, sure: sure, reach: reach, gone: gone, now: now)
            s.target = next
            s.lastSeen = now
            s.phase = .following
            let o = s.eye ?? next.eye
            s.eye = CGPoint(x: o.x + (next.eye.x - o.x) * 0.5, y: o.y + (next.eye.y - o.y) * 0.4)
            if let n = next.scale { s.scale = s.scale.map { $0 + (n - $0) * 0.08 } ?? n }
            steer(&s, next, now: now)
        } else {
            if gone > Self.coastFor { hold(&s) }
            s.phase = gone > 5 ? .lost : .searching
        }
        sessions[id] = s
        publish(id, s)
    }

    private func publish(_ id: UUID, _ s: Session) {
        guard var st = states[id] else { return }
        st.phase = s.phase
        st.size = s.size
        let box = s.phase == .following ? s.target?.box : nil
        // Rounded, so a person standing still doesn't redraw the card fifteen times a second.
        st.outline = box.map { b in
            func r(_ v: CGFloat) -> CGFloat { (v * 100).rounded() / 100 }
            return CGRect(x: r(b.minX), y: r(b.minY), width: r(b.width), height: r(b.height))
        }
        if st != states[id] { states[id] = st }
    }

    /// Learns what the followed person looks like, only from pictures where it's certain who they are: their look
    /// confirmed it, or they've been the only person around for a second. Two people crossing never teaches it the
    /// wrong one.
    private func learn(_ s: inout Session, _ next: TrackedPerson, _ candidates: [IdentityMatch.Candidate], _ i: Int,
                       sure: Bool, reach: Double, gone: Double, now: Date) {
        let alone = candidates.filter { $0.position < reach * 1.5 }.count == 1
        if !alone { s.aloneSince = nil } else if s.aloneSince == nil { s.aloneSince = now }
        let settled = gone < 0.7 && (s.aloneSince.map { now.timeIntervalSince($0) > 1 } ?? false)
        guard sure || settled, let look = next.appearance else { return }
        if let d = candidates[i].appearance { s.ownLook = s.ownLook.map { $0 + (d - $0) * 0.2 } ?? d }
        if sure {
            for (j, c) in candidates.enumerated() where j != i && c.position < reach * 1.5 {
                if let d = c.appearance { s.otherLook = s.otherLook.map { $0 + (d - $0) * 0.2 } ?? d }
            }
        }
        guard now.timeIntervalSince(s.galleryAt) > 0.7 else { return }
        s.galleryAt = now
        // The first look is kept for good; the rest are the most recent.
        if s.gallery.count >= 6 { s.gallery.remove(at: 1) }
        s.gallery.append(look)
    }

    // MARK: Steering

    /// Pan, tilt and zoom toward the framing for the shot size.
    private func steer(_ s: inout Session, _ person: TrackedPerson, now: Date) {
        guard let eye = s.eye else { return }
        let size = s.size
        let ey = size.eyeLine - eye.y          // eyes above the line: tilt up
        let fovX = s.fov, fovY = s.fov * 9 / 16

        // How fast they're really moving: their motion in the picture plus the camera's own motion when that picture
        // was taken (from the speeds sent, since the camera can't say). In frames a second, right and up.
        let dtFrame = min(0.3, max(0.03, s.lastEye.map { now.timeIntervalSince($0.at) } ?? 0.07))
        if let last = s.lastEye {
            let dt = now.timeIntervalSince(last.at)
            if dt > 0.02, dt < 0.6 {
                let m = Self.maxPictureSpeed
                let vx = max(-m, min(m, (person.eye.x - last.p.x) / dt)), vy = max(-m, min(m, (person.eye.y - last.p.y) / dt))
                s.imgVX += (vx - s.imgVX) * 0.35
                s.imgVY += (vy - s.imgVY) * 0.35
            } else { s.imgVX = 0; s.imgVY = 0 }
        }
        s.lastEye = (person.eye, now)
        // The camera acknowledges a move within a few hundredths of a second and is turning about 0.1 s after it, so
        // its speed when the picture was taken is the average sent over the 0.3 s before then.
        let ta = now.addingTimeInterval(-Self.latency + 0.05)
        let v = Self.sentSpeed(s.sentLog, from: ta.addingTimeInterval(-0.4), to: ta.addingTimeInterval(-0.1))
        learnView(&s, person, cameraDegrees: v.pan / 100, now: now)
        let sure = min(1, Double(s.viewSamples) / Self.viewSamplesToTrust)
        let camRX = sure * v.pan / 100 / fovX, camRY = sure * v.tilt / 100 / fovY
        s.moveX += ((s.imgVX + camRX) - s.moveX) * 0.2
        s.moveY += ((camRY - s.imgVY) - s.moveY) * 0.2
        // Which way their whole body is turned: shoulders narrower than usual for them and the head the same way, held
        // a moment. A head turn alone leaves the shoulders square, so it doesn't count.
        if let span = person.shoulderSpan { s.squareSpan = max(span, (s.squareSpan ?? span) * 0.995) }
        let turnNow = Self.bodyTurn(facing: person.facing, span: person.shoulderSpan, square: s.squareSpan)
        if turnNow != s.turn { s.turn = turnNow; s.turnSince = now }
        let bodyDir = now.timeIntervalSince(s.turnSince) > 0.3 ? s.turn : 0

        // Walking, as a steady speed the camera keeps up with, eased in and out by how sure it is they're walking, so
        // the camera doesn't go fast, slow, fast as their measured speed wobbles.
        func walking(_ v: Double, _ w: inout Double, _ speed: inout Double, _ min: Double, toward: Int) -> Double {
            let d = v > min ? 1 : (v < -min ? -1 : 0)
            w = Self.walkWeight(w, moving: d, dt: dtFrame, rise: Self.walkConfirm(direction: d, bodyTurn: toward))
            if w == 0 { speed = 0; return 0 }
            if d != 0, (d > 0) == (w > 0) { speed += (v - speed) * 0.15 }
            guard (speed > 0) == (w > 0) else { return 0 }
            let a = abs(w)
            return speed * a * a * (3 - 2 * a)
        }
        let walkVX = walking(s.moveX, &s.walkW, &s.walkSpeed, Self.walkThreshold, toward: bodyDir)
        let walkVY = walking(s.moveY, &s.walkWY, &s.walkSpeedY, Self.walkThreshold * 1.25, toward: 0)
        let walkingX = abs(s.walkW) > 0.3, walkingY = abs(s.walkWY) > 0.3

        // Lead room only when they're really walking; standing, which way they face only nudges it. Eased.
        s.lead += (Self.leadTarget(walkVX: abs(s.walkW) > 0.5 ? walkVX : 0, facing: bodyDir, leadRoom: size.leadRoom) - s.lead) * 0.06
        let ex = eye.x - (0.5 + s.lead)        // right of the mark: pan right

        // How close their head and torso are to the side they're heading for: near the edge the camera corrects harder.
        let urgency = Self.edgeUrgency(core: person.core, eyeX: eye.x, right: ex > 0)

        // Move while they're off the mark or walking; settle once they stand still on it.
        if abs(ex) > size.deadX || walkingX || urgency > 0 { s.panning = true }
        else if abs(ex) < size.deadX * 0.5 && !walkingX { s.panning = false }
        if abs(ey) > size.deadY || walkingY { s.tilting = true }
        else if abs(ey) < size.deadY * 0.5 && !walkingY { s.tilting = false }

        // The speed to ask for, in frames a second: their own speed plus a pull toward the mark (stronger near the
        // edge), every change eased so the camera glides instead of lurching.
        func rate(_ e: Double, _ move: Double, _ on: Bool, _ prev: Double) -> Double {
            let kp = min(2.5, min(1.6, Self.correction) * (1 + 1.5 * urgency))
            let want = on ? move + kp * e : 0
            return Self.easeRate(from: prev, to: want, dt: dtFrame, urgent: urgency > 0.3, speed: 1)
        }
        let rx = rate(ex, walkVX, s.panning, s.sentPan / 100 / fovX)
        let ry = rate(ey, walkVY, s.tilting, s.sentTilt / 100 / fovY)
        let pan = Self.ramp(from: s.sentPan, to: Self.cameraSpeed(raw: rx * fovX * 100, correcting: s.panning), dt: dtFrame)
        let tilt = Self.ramp(from: s.sentTilt, to: Self.cameraSpeed(raw: ry * fovY * 100, correcting: s.tilting), dt: dtFrame)
        noteHunting(&s, pan, now: now)

        // Hold the shot size as they come nearer or move away, calmly: only when it has been clearly wrong for a
        // moment, slowly, with a rest after each zoom and no reversing soon after, so a nod never sets it hunting.
        var zoom = 0.0
        if let sc = s.scale, person.scale != nil {
            let r = log(s.holdScale / sc)      // positive: they look too small, zoom in
            let dir = r > 0 ? 1 : -1
            if s.zooming {
                if abs(r) < 0.08 || dir != s.zoomDir { s.zooming = false; s.zoomEnded = now; s.zoomWrongSince = nil }
            } else if abs(r) > Self.zoomThreshold {
                if s.zoomWrongSince == nil { s.zoomWrongSince = now }
                let settled = now.timeIntervalSince(s.zoomEnded) > 2
                let reversing = dir != s.zoomDir && now.timeIntervalSince(s.zoomEnded) < 5
                if now.timeIntervalSince(s.zoomWrongSince!) > Self.zoomWait, settled, !reversing { s.zooming = true; s.zoomDir = dir }
            } else {
                s.zoomWrongSince = nil
            }
            if s.zooming {
                let v = min(0.45, max(0.04, abs(r) * 0.3))  // faster when far off, gentle near the size
                zoom = ((r > 0 ? v : -v) * 50).rounded() / 50
            }
        } else if s.zooming {
            s.zooming = false; s.zoomEnded = now
        }
        send(&s, pan, tilt, zoom)
    }

    private func hold(_ s: inout Session) {
        s.panning = false; s.tilting = false; s.zooming = false
        send(&s, 0, 0, 0)
    }

    private func send(_ s: inout Session, _ pan: Double, _ tilt: Double, _ zoom: Double) {
        // A picture looked at as practice came on: nothing goes out, not even to the practice log.
        guard !CameraPractice.isOn else { return }
        let link = CameraLinks.shared.link(for: s.camera)
        let now = Self.now
        let wasStill = s.sentPan == 0 && s.sentTilt == 0 && s.sentZoom == 0
        if pan != s.sentPan || tilt != s.sentTilt {
            s.sentPan = pan; s.sentTilt = tilt
            s.sentLog.append((now, pan, tilt))
            if s.sentLog.count > 40 { s.sentLog.removeFirst(s.sentLog.count - 40) }
            link?.driveRaw(pan: Int(pan), tilt: Int(tilt))
            sentForTests.append((s.camera, pan, tilt, s.sentZoom))
        }
        if zoom != s.sentZoom {
            s.sentZoom = zoom
            link?.zoom(max(-1, min(1, zoom)))
            sentForTests.append((s.camera, s.sentPan, s.sentTilt, zoom))
        }
        if s.sentPan != 0 || s.sentTilt != 0 || s.sentZoom != 0 || !wasStill { Self.onSendForTests?(s.sentPan, s.sentTilt, s.sentZoom) }
        // Pan, tilt and zoom all count as moving, for the frozen-picture check: a zoom on a frozen picture would
        // otherwise run on to the end of the lens.
        if s.sentPan == 0, s.sentTilt == 0, s.sentZoom == 0 { s.movingSince = nil }
        else if wasStill || s.movingSince == nil { s.movingSince = now }
        if sentForTests.count > 400 { sentForTests.removeFirst(sentForTests.count - 400) }
        // Once tracking has turned it, the camera is no longer at the preset it was sent to.
        if !s.movedOffPreset, pan != 0 || tilt != 0 || zoom != 0 {
            s.movedOffPreset = true
            CameraPresetActions.shared.forgetSent(s.camera)
        }
    }

    // MARK: The angle of view

    /// Works out the camera's angle of view while following, since these cameras can't report their zoom:
    /// - When tracking zooms, the person grows or shrinks in the picture by just as much as the view narrows or widens.
    /// - When the camera turns and they stand still, they slide across the picture the other way, at the turning speed
    ///   over the view. Each picture nudges the view part of the way toward what it shows.
    private func learnView(_ s: inout Session, _ person: TrackedPerson, cameraDegrees deg: Double, now: Date) {
        let zoomedLately = s.sentZoom != 0 || now.timeIntervalSince(s.zoomEnded) < Self.latency + 0.3
        if zoomedLately, let prev = s.lastRawScale, let sc = person.scale, sc > 0.005 {
            s.fov *= max(0.9, min(1.1, prev / sc))
        } else if abs(deg) > 0.25, abs(s.imgVX) > 0.02, deg * s.imgVX < 0 {
            let seen = max(Self.viewRange.lowerBound, min(Self.viewRange.upperBound, -deg / s.imgVX))
            s.fov = exp(log(s.fov) + 0.12 * (log(seen) - log(s.fov)))
            s.viewSamples += 1
        }
        s.lastRawScale = person.scale
        s.fov = max(Self.viewRange.lowerBound, min(Self.viewRange.upperBound, s.fov))
    }

    /// The pan changing direction three times in four seconds is the camera hunting: the view is narrower than
    /// thought, so take it as narrower, which calms every move after.
    private func noteHunting(_ s: inout Session, _ pan: Double, now: Date) {
        let sign = pan > 0 ? 1 : (pan < 0 ? -1 : 0)
        guard sign != 0 else { return }
        if s.lastPanSign != 0, sign != s.lastPanSign {
            s.flips = s.flips.filter { now.timeIntervalSince($0) < 4 } + [now]
            if s.flips.count >= 3 {
                s.fov = max(Self.viewRange.lowerBound, s.fov * 0.7)
                s.flips = []
            }
        }
        s.lastPanSign = sign
    }

    // MARK: The dead-man check

    /// Four times a second: holds a camera whose picture has stopped, and ends following when the picture has gone,
    /// frozen while the camera turns, no one was found, they've been out of sight too long, or the camera can't be
    /// followed any more (camera control off, the camera removed or not answering).
    func tick(now: Date = CameraTracking.now) {
        let show = Store.shared.show
        for id in Array(sessions.keys) {
            guard var s = sessions[id] else { continue }
            let name = show.camera(id)?.name ?? "The camera"
            if !show.cameraSettings.enabled { stop(id, why: "camera control was turned off"); continue }
            // Its toggles and the words saying what it does are in Show: leaving Show ends it.
            if UIState.shared.mode != .operate { stop(id, why: "Show mode was left"); continue }
            if Self.practiceRefusal() != nil { stop(id, why: Self.practiceStopped, leaveStill: false); continue }
            if show.camera(id) == nil { movedElsewhere(id, how: "it was removed from the library"); continue }
            if CameraLinks.shared.link(for: id) == nil || CameraLinks.shared.status[id]?.online != true {
                stop(id, why: "\(name) stopped answering", leaveStill: true, problem: true); continue
            }
            let quiet = now.timeIntervalSince(s.lastFrame ?? s.started)
            if quiet > Self.endAfterNoPicture { stop(id, why: "its picture stopped", leaveStill: true, problem: true); continue }
            if quiet > Self.holdAfterNoPicture, s.sentPan != 0 || s.sentTilt != 0 || s.sentZoom != 0 {
                hold(&s)
                s.phase = .searching
            }
            if let same = s.sameSince, let moving = s.movingSince,
               now.timeIntervalSince(max(same, moving.addingTimeInterval(Self.latency))) > Self.endAfterFrozen {
                sessions[id] = s
                stop(id, why: "its picture stopped changing while it moved", leaveStill: true, problem: true); continue
            }
            if s.target == nil, now.timeIntervalSince(s.started) > Self.endIfNoOneAfter {
                sessions[id] = s
                stop(id, why: "no one was found in its picture", leaveStill: true, problem: true); continue
            }
            if s.target != nil, now.timeIntervalSince(s.lastSeen) > Self.endAfterLost {
                sessions[id] = s
                stop(id, why: "it lost sight of them for \(Int(Self.endAfterLost)) seconds", leaveStill: true, problem: true); continue
            }
            sessions[id] = s
            publish(id, s)
        }
    }

    // MARK: The steering's arithmetic (from Video, tested on its own)

    /// The average speed sent (camera units, right and up) between two times: each speed held from when it was sent
    /// until the next.
    static func sentSpeed(_ log: [(at: Date, pan: Double, tilt: Double)], from: Date, to: Date) -> (pan: Double, tilt: Double) {
        let span = to.timeIntervalSince(from)
        guard span > 0 else { return (0, 0) }
        var pan = 0.0, tilt = 0.0
        for (i, e) in log.enumerated() {
            let start = max(from, e.at)
            let end = min(to, i + 1 < log.count ? log[i + 1].at : to)
            guard end > start else { continue }
            let w = end.timeIntervalSince(start)
            pan += e.pan * w; tilt += e.tilt * w
        }
        return (pan / span, tilt / span)
    }

    /// Where lead room puts the mark, off the middle (negative: left of it, leaving room on the right): the full lead
    /// ahead of someone walking; a little toward where someone standing faces.
    static func leadTarget(walkVX: Double, facing: Int, leadRoom: Double) -> Double {
        if walkVX != 0 { return walkVX > 0 ? -leadRoom : leadRoom }
        return Double(-facing) * leadRoom * 0.35
    }

    /// Which way someone's whole body is turned: their head's way, when their shoulders show under 70% of their
    /// squared-up width. 0 when square on or unclear.
    static func bodyTurn(facing: Int, span: Double?, square: Double?) -> Int {
        guard facing != 0, let span, let square, square > 0 else { return 0 }
        return span < square * 0.7 ? facing : 0
    }

    /// How sure it is someone is walking, -1 to 1 (the sign is the direction), after one picture: clear movement one
    /// way builds it to full in `rise` seconds; none, or the other way, lets it fade over `fall` seconds first.
    static func walkWeight(_ w: Double, moving: Int, dt: Double, rise: Double, fall: Double = 0.6) -> Double {
        let dir = w > 0 ? 1 : (w < 0 ? -1 : 0)
        if moving != 0, dir == 0 || dir == moving { return max(-1, min(1, w + Double(moving) * dt / rise)) }
        let faded = w - Double(dir) * dt / fall
        return dir > 0 ? max(0, faded) : min(0, faded)
    }

    /// The next camera speed (frames a second) on the way from `prev` to `want`: at most 1.5 frames a second more each
    /// second (3 near the edge of the frame, or when slowing), and only part of the way each picture.
    static func easeRate(from prev: Double, to want: Double, dt: Double, urgent: Bool, speed k: Double) -> Double {
        let slowing = abs(want) < abs(prev) || want * prev < 0
        let limit = (slowing || urgent ? 3.0 : 1.5) * max(1, k) * dt
        // Slows a little more readily than it speeds up, so it doesn't coast past someone stopping.
        let step = min(limit, max(abs(want - prev) * (slowing ? 0.5 : 0.35), 0.005))
        return prev + max(-step, min(step, want - prev))
    }

    /// A speed for the camera in hundredths of a degree a second (20 is its slowest, `maxSpeed` the most tracking asks). Settled, anything under 15 is no
    /// move, so it doesn't twitch; correcting, anything that isn't nothing is at least the slowest speed, or a small
    /// correction zoomed in tight would round to nothing and never be made.
    static func cameraSpeed(raw: Double, correcting: Bool) -> Double {
        if abs(raw) < (correcting ? 1 : 15) { return 0 }
        return (min(maxSpeed, max(20, abs(raw))) / 10).rounded() * 10 * (raw < 0 ? -1 : 1)
    }

    /// The speed to send next on the way from `from` to `to` (both in hundredths of a degree a second): slowing down
    /// or stopping at once; speeding up, or turning the other way (from still), by at most `maxRamp` a second.
    static func ramp(from: Double, to: Double, dt: Double) -> Double {
        let sameWay = from != 0 && (to > 0) == (from > 0)
        if to == 0 || (sameWay && abs(to) <= abs(from)) { return to }
        let base = sameWay ? from : 0
        let step = maxRamp * min(0.3, max(0.03, dt))
        let next = to > base ? min(to, base + step) : max(to, base - step)
        return (next / 10).rounded() * 10
    }

    /// Seconds of steady movement before it counts as a walk: sooner the way they're turned.
    static func walkConfirm(direction: Int, bodyTurn: Int) -> Double {
        direction != 0 && direction == bodyTurn ? 0.25 : 0.5
    }

    /// How close someone is to the side of the frame they're heading for: 0 comfortable, 1 touching.
    static func edgeUrgency(core: CGRect, eyeX: CGFloat, right: Bool) -> Double {
        let gap = core.width < 0.5 ? (right ? 1 - core.maxX : core.minX)
                                   : (right ? 1 - eyeX : eyeX) - 0.1
        return min(1, max(0, (0.2 - Double(gap)) / 0.2))
    }

    private func dist(_ a: CGPoint, _ b: CGPoint) -> Double { hypot(a.x - b.x, a.y - b.y) }

    #if DEBUG
    /// For tests: a session's inner state in words.
    func describeForTests(_ id: UUID) -> String {
        guard let s = sessions[id] else { return "no session" }
        return String(format: "fov %.1f frameAge %.2f eye %.3f,%.3f target %.3f sent %.0f,%.0f,%.2f panning %d walkW %.2f moveX %.2f imgVX %.2f lead %.3f busy %d",
                      s.fov, Date().timeIntervalSince(s.lastFrame ?? s.started), s.eye?.x ?? -1, s.eye?.y ?? -1, s.target?.eye.x ?? -1,
                      s.sentPan, s.sentTilt, s.sentZoom, s.panning ? 1 : 0, s.walkW, s.moveX, s.imgVX, s.lead, busy.contains(id) ? 1 : 0)
    }
    #endif

    /// For tests: the angle of view worked out so far.
    func viewForTests(_ id: UUID) -> Double? { sessions[id]?.fov }

    /// For tests: ends every session without sending anything and forgets why each ended.
    func resetForTests() {
        for id in Array(sessions.keys) { movedElsewhere(id, how: "test") }
        ended = [:]; refused = [:]
        sentForTests = []
        Self.detectorForTests = nil
        Self.onSendForTests = nil
        Self.clockForTests = nil
        Self.feedPausedForTests = false
    }
}
