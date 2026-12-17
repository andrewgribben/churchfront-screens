// Development self-tests: compiled into debug builds only, never into a release.
#if DEBUG
import Foundation
import AppKit
import CoreGraphics

/// Follow a person, part of the bugfix suite, against the pretend ONVIF camera inside the app and a pretend RTSP picture
/// on 127.0.0.1, with scripted people in place of Vision (a plain picture has no one in it): the steering arithmetic
/// from Video; starting only from Show's buttons (no command word, slide, macro or Claude can, and Edit mode or camera
/// control off refuse); following turns the camera toward the person, on air too; Close, Waist and Full reframe; the
/// dead-man checks (no picture holds then ends it, a frozen picture while turning ends it, no one found ends it); and
/// everything that stops it: Stop all camera movement, ptz stop, ptz follow off, moving by hand, a preset, Claude's
/// camera_tracking and camera_stop, camera control off, leaving Show, and practice (which also refuses a start and lets
/// nothing reach the camera). Nothing reaches a real camera.
extension BugfixSelfTest {
    /// Only these checks: CUESCREENS_TRACKINGTEST=<report.json> (Tools/dev/run_selftests.sh TRACKING).
    @MainActor static func trackingRunIfAsked() {
        guard let out = ProcessInfo.processInfo.environment["CUESCREENS_TRACKINGTEST"] else { return }
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            var r: [String: Any] = [:]
            func check(_ name: String, _ ok: Bool) { r[name] = ok }
            await cameraTracking(check)
            r["activity"] = Array(Live.shared.activity.suffix(80))
            r["trace"] = trace
            r["failed"] = r.filter { ($0.value as? Bool) == false }.map(\.key).sorted()
            if let d = try? JSONSerialization.data(withJSONObject: r, options: [.prettyPrinted, .sortedKeys]) { try? d.write(to: URL(fileURLWithPath: out)) }
            NSApp.terminate(nil)
        }
    }

    /// Scripted people for the tracker, in a small pretend world measured in degrees: the person stands at an angle
    /// on the stage, the camera turns at the speeds the tracker sends and zooms as it is told, so the person slides
    /// across the picture, and grows or shrinks, as a real one would. The camera's real angle of view (`view`) is
    /// the test's to set; the tracker has to work it out. Each picture moves the person a hair, as a real picture's
    /// noise does, unless `frozen` (then the picture shows exactly the same thing, whatever the camera does).
    final class ScriptedPeople: @unchecked Sendable {
        private let lock = NSLock()
        /// Where the person is (degrees right and up), and where the camera points.
        private var person: (x: Double, y: Double)?
        private var camX = 0.0, camY = 0.0
        private var panSpeed = 0.0, tiltSpeed = 0.0, zoomSpeed = 0.0   // degrees a second; zoom -1 to 1
        /// The camera's real angle of view across, in degrees; it narrows by half in about 1.4 s at full zoom in.
        private(set) var view: Double
        /// The person's eyes-to-shoulders drop as a share of the picture's height at a 40° view.
        private let size40: Double
        private var goal: (x: Double, y: Double)?
        private var walkSpeed = 0.0                 // degrees a second
        private var frozen = false
        private var still: [TrackedPerson] = []
        private var n = 0
        private var pictures = 0
        private var at = Date()

        init(view: Double = 40, size40: Double = 0.21) { self.view = view; self.size40 = size40 }

        /// The time this world goes by: the clock, or a test's stepped one (`useClock`).
        private var clock: () -> Date = { Date() }
        func useClock(_ c: @escaping () -> Date) {
            lock.lock(); defer { lock.unlock() }
            clock = c
            at = c()
        }

        var seen: Int { lock.lock(); defer { lock.unlock() }; return pictures }
        var realView: Double { lock.lock(); defer { lock.unlock() }; return view }

        /// Puts the person where they'd be seen at `p` in the picture now (nil: no one there).
        func place(_ p: CGPoint?, frozen f: Bool = false) {
            lock.lock(); defer { lock.unlock() }
            advance()
            person = p.map(world)
            goal = nil
            frozen = false
            still = f ? seenNow() : []
            frozen = f
        }

        /// The person walks to where `p` in the picture is now, at `speed` frame widths a second (of the view now).
        func walk(to p: CGPoint, speed: Double = 0.4) {
            lock.lock(); defer { lock.unlock() }
            advance()
            goal = world(p)
            walkSpeed = speed * view
            frozen = false
        }

        /// The tracker sent a speed (pan and tilt in hundredths of a degree a second, zoom -1 to 1).
        func turning(pan: Double, tilt: Double, zoom: Double) {
            lock.lock(); defer { lock.unlock() }
            advance()
            panSpeed = pan / 100; tiltSpeed = tilt / 100; zoomSpeed = zoom
        }

        private func world(_ p: CGPoint) -> (x: Double, y: Double) {
            (camX + (Double(p.x) - 0.5) * view, camY - (Double(p.y) - 0.5) * view * 9 / 16)
        }

        private func advance() {
            let now = clock(), dt = now.timeIntervalSince(at)
            at = now
            camX += panSpeed * dt; camY += tiltSpeed * dt
            view = max(3, min(65, view * exp(-zoomSpeed * 0.5 * dt)))
            if let g = goal, let p = person {
                let step = walkSpeed * dt, dx = g.x - p.x
                person = abs(dx) <= step ? g : (p.x + (dx > 0 ? step : -step), p.y)
            }
        }

        private func seenNow() -> [TrackedPerson] {
            guard let w = person else { return [] }
            n += 1
            let wobble = CGFloat(n % 3) * 0.0005
            let eye = CGPoint(x: 0.5 + (w.x - camX) / view + wobble, y: 0.5 - (w.y - camY) / (view * 9 / 16))
            let scale = size40 * 40 / view
            let core = CGRect(x: eye.x - scale * 0.4, y: eye.y - scale * 0.6, width: scale * 0.8, height: scale * 3)
            var p = TrackedPerson(box: core.insetBy(dx: -scale * 0.2, dy: 0), core: core, eye: eye, scale: scale)
            p.hipsInShot = true
            return [p]
        }

        func people() -> [TrackedPerson] {
            lock.lock(); defer { lock.unlock() }
            pictures += 1
            advance()
            return frozen ? still : seenNow()
        }
    }

    @MainActor static var trace: [String] = []
    nonisolated(unsafe) static var seenForNote: () -> Int = { 0 }
    @MainActor static func note(_ s: String) {
        let t = CameraTracking.shared
        let st = t.states.values.first.map { "\($0.phase) \($0.size)" } ?? "none"
        trace.append(s + " seen \(seenForNote()) at \(String(format: "%.2f", Date().timeIntervalSince1970.truncatingRemainder(dividingBy: 100))) | " + st + " | " + (t.states.keys.first.map { t.describeForTests($0) } ?? "") + " | " + t.sentForTests.suffix(4).map { String(format: "%.0f,%.0f,%.2f", $0.pan, $0.tilt, $0.zoom) }.joined(separator: " "))
    }

    @MainActor static func cameraTracking(_ check: (String, Bool) -> Void) async {
        let store = Store.shared, ui = UIState.shared, live = Live.shared
        let cues = CameraCues.shared, actions = CameraPresetActions.shared, links = CameraLinks.shared
        let tracking = CameraTracking.shared
        let wasShow = store.show, wasMode = ui.mode, wasInput = live.videoInput
        let timings = (CameraTracking.endAfterNoPicture, CameraTracking.endAfterFrozen, CameraTracking.endIfNoOneAfter)
        let script = ScriptedPeople()
        let rtsp = PretendRTSPCamera(codec: .h264)
        defer {
            tracking.resetForTests()
            (CameraTracking.endAfterNoPicture, CameraTracking.endAfterFrozen, CameraTracking.endIfNoOneAfter) = timings
            cues.resetForTests(); links.resetForTests(); actions.resetForTests()
            ONVIFLink.sessionConfiguration = nil
            rtsp.stop()
            live.perform(.clear(.videoInput), source: "test")
            if let wasInput { live.playVideoInput(wasInput) }
            ui.mode = wasMode
            store.editShow { $0 = wasShow }
            links.sync()
        }
        func wait(_ s: Double, _ done: () -> Bool) async -> Bool { await presetWait(s, done) }

        // MARK: The steering's arithmetic, as in Video

        check("tracking.speed.settledTwitch", CameraTracking.cameraSpeed(raw: 12, correcting: false) == 0)
        check("tracking.speed.correctingSlowest", CameraTracking.cameraSpeed(raw: 5, correcting: true) == 20 && CameraTracking.cameraSpeed(raw: -5, correcting: true) == -20)
        check("tracking.ramp", CameraTracking.ramp(from: 0, to: 2500, dt: 0.07) == 140 && CameraTracking.ramp(from: 1000, to: 2500, dt: 0.1) == 1200
              && CameraTracking.ramp(from: 1000, to: 300, dt: 0.1) == 300 && CameraTracking.ramp(from: 1000, to: 0, dt: 0.1) == 0
              && CameraTracking.ramp(from: 1000, to: -2000, dt: 0.1) == -200)
        check("tracking.speed.rounded", CameraTracking.cameraSpeed(raw: 1234, correcting: true) == 1230 && CameraTracking.cameraSpeed(raw: 50000, correcting: true) == 2500)
        var w = 0.0
        for _ in 0..<10 { w = CameraTracking.walkWeight(w, moving: 1, dt: 0.05, rise: 0.5) }
        check("tracking.walk.builds", abs(w - 1) < 0.001)
        for _ in 0..<6 { w = CameraTracking.walkWeight(w, moving: 0, dt: 0.05, rise: 0.5) }
        check("tracking.walk.fades", w > 0.4 && w < 0.6)
        let eased = CameraTracking.easeRate(from: 0, to: 2, dt: 0.1, urgent: false, speed: 1)
        check("tracking.ease.limited", eased > 0 && eased <= 0.15 + 1e-9)
        check("tracking.edge", CameraTracking.edgeUrgency(core: CGRect(x: 0.4, y: 0.2, width: 0.2, height: 0.5), eyeX: 0.5, right: true) == 0
              && CameraTracking.edgeUrgency(core: CGRect(x: 0.8, y: 0.2, width: 0.2, height: 0.5), eyeX: 0.9, right: true) == 1)
        check("tracking.lead", CameraTracking.leadTarget(walkVX: 0.3, facing: 0, leadRoom: 0.1) == -0.1
              && CameraTracking.leadTarget(walkVX: 0, facing: 1, leadRoom: 0.1) < 0)
        let log: [(at: Date, pan: Double, tilt: Double)] = [(Date(timeIntervalSince1970: 0), 100, 0), (Date(timeIntervalSince1970: 1), 300, 0)]
        check("tracking.sentSpeed", CameraTracking.sentSpeed(log, from: Date(timeIntervalSince1970: 0.5), to: Date(timeIntervalSince1970: 1.5)).pan == 200)
        check("tracking.shots", ShotSize.classify(scale: 0.36, anklesInShot: false, hipsInShot: false) == .close
              && ShotSize.classify(scale: 0.21, anklesInShot: false, hipsInShot: true) == .waist
              && ShotSize.classify(scale: 0.09, anklesInShot: true, hipsInShot: true) == .full
              && ShotSize.named("Waist") == .waist && ShotSize.named("shoulders up") == .close && ShotSize.allCases.map(\.word) == ["Close", "Waist", "Full"])
        check("tracking.identity.clearLook", IdentityMatch.choose([.init(position: 0.05, appearance: 0.9), .init(position: 0.1, appearance: 0.2)],
                                                                 reach: 0.4, gone: 0, model: .init(own: 0.2, others: 0.9)) == .take(1, sure: true))
        check("tracking.identity.noneNear", IdentityMatch.choose([.init(position: 0.8, appearance: nil)], reach: 0.3, gone: 2, model: .init()) == .wait)
        check("tracking.vision.plainPicture", PeopleFinder.detect(testImage(red: 120)).isEmpty)
        check("tracking.curve", abs(ONVIFLink.velocity(degrees: ONVIFLink.fullSpeedDegrees) - 1) < 1e-9 && ONVIFLink.velocity(degrees: -10) < 0)

        // MARK: Nothing but Show's buttons starts it

        check("tracking.words.noStart", CameraCueWords.parse(head: "ptz", rest: "follow Camera 1") == []
              && CameraCueWords.why("ptz follow Camera 1")?.contains("only by the operator") == true)
        let toolSchema = (CameraTrackingTool.definition["input_schema"] as? [String: Any])?["properties"] as? [String: Any]
        let actionEnum = (toolSchema?["action"] as? [String: Any])?["enum"] as? [String]
        check("tracking.tool.noStartAction", actionEnum == ["status", "stop"] && AssistantTools.definitions.contains { $0["name"] as? String == "camera_tracking" })

        // MARK: A pretend camera with a picture

        guard await rtsp.start() else { check("tracking.pictureStarts", false); return }
        PretendONVIFCamera.reset()
        ONVIFLink.sessionConfiguration = { PretendONVIFCamera.configuration() }
        links.resetForTests(); actions.resetForTests(); cues.resetForTests(); tracking.resetForTests()
        links.factory = { c in ONVIFLink(host: c.host, port: UInt16(clamping: c.port), login: { PretendONVIFCamera.login }) }
        CameraTracking.detectorForTests = { _ in script.people() }
        CameraTracking.onSendForTests = { script.turning(pan: $0, tilt: $1, zoom: $2) }
        seenForNote = { script.seen }
        CameraTracking.endAfterNoPicture = 2
        CameraTracking.endIfNoOneAfter = 1.5
        let cam = Camera(name: "Camera 1", host: "127.0.0.1", port: 8080, inputID: "camera:test:tracking-one", pictureStream: rtsp.url)
        store.editShow { s in s.cameras = [cam]; s.cameraSettings.enabled = true }
        links.sync()
        CustomKeys.refreshMenus()
        check("tracking.online", await wait(5) { links.status[cam.id]?.online == true })

        // Edit mode, or camera control off, refuses.
        ui.mode = .program
        check("tracking.refused.edit", tracking.start(cam.id, size: .waist, by: .forTests)?.contains("Show mode") == true && !tracking.isFollowing(cam.id))
        ui.mode = .operate
        check("tracking.refusal.none", tracking.refusal(cam.id) == nil)

        // Following: the person right of the mark turns the camera right, through the camera's own link.
        script.place(CGPoint(x: 0.5, y: 0.29))
        let movesBefore = PretendONVIFCamera.sent("ContinuousMove").count
        check("tracking.starts", tracking.start(cam.id, size: .waist, by: .forTests) == nil && tracking.isFollowing(cam.id))
        check("tracking.found", await wait(4) { tracking.states[cam.id]?.phase == .following })
        check("tracking.outline", tracking.states[cam.id]?.outline != nil)
        check("tracking.picturesSeen", script.seen > 0 && RTSPFeedHub.shared.users(rtsp.url) >= 1)
        script.walk(to: CGPoint(x: 0.8, y: 0.29))
        let turnedRight = await wait(4) { tracking.sentForTests.contains { $0.camera == cam.id && $0.pan > 0 } }
        check("tracking.turnsToward", turnedRight)
        check("tracking.reachesCamera", await wait(3) { PretendONVIFCamera.sent("ContinuousMove").count > movesBefore })
        // Close reframes the same person.
        tracking.start(cam.id, size: .close, by: .forTests)
        check("tracking.reframe", tracking.states[cam.id]?.size == .close)
        note("reframed")
        // On air, it carries on: the operator started it.
        live.playVideoInput(MediaRef(path: "camera:test:tracking-one", kind: .camera, loop: true, muted: true))
        _ = await wait(3) { CameraOnAir.state(cam) == .onAir }
        note("before move")
        tracking.sentForTests = []
        // They walk off to the left, past the edge of the picture as it stands: the camera keeps up.
        script.walk(to: CGPoint(x: -1.5, y: 0.29), speed: 0.3)
        note("onAir")
        check("tracking.onAirFollows", await wait(4) { tracking.sentForTests.contains { $0.pan < 0 } } && tracking.isFollowing(cam.id))
        // Walking steadily, they stay in the picture: the camera keeps up from the picture alone.
        var inFrame = true
        for _ in 0..<12 {
            try? await Task.sleep(nanoseconds: 250_000_000)
            if let o = tracking.states[cam.id]?.outline, o.midX < 0.1 || o.midX > 0.9 { inFrame = false }
        }
        note("walked")
        check("tracking.keepsUpWithWalking", inFrame && tracking.states[cam.id]?.phase == .following)

        // Claude reads it, can't start it, and can stop it.
        let status = await AssistantTools.run("camera_tracking", ["action": "status"], confirm: { _ in false })
        check("tracking.claude.status", !status.isError && status.text.contains("\"following\":true") && status.text.contains("close"))
        let cams = await AssistantTools.run("get_cameras", [:], confirm: { _ in false })
        check("tracking.claude.getCameras", cams.text.contains("follow_a_person"))
        let start = await AssistantTools.run("camera_tracking", ["action": "start", "camera": "Camera 1"], confirm: { _ in true })
        check("tracking.claude.cantStart", start.isError && start.text.contains("Only the operator"))
        let stopsBefore = PretendONVIFCamera.sent("Stop").count
        let stop = await AssistantTools.run("camera_tracking", ["action": "stop", "camera": "Camera 1"], confirm: { _ in false })
        check("tracking.claude.stops", !stop.isError && !tracking.isFollowing(cam.id) && tracking.ended[cam.id]?.text == "Claude stopped it")
        check("tracking.stopLeavesStill", await wait(3) { PretendONVIFCamera.sent("Stop").count > stopsBefore })
        check("tracking.pictureReleased", RTSPFeedHub.shared.users(rtsp.url) == 0)
        let again = await AssistantTools.run("camera_tracking", ["action": "stop"], confirm: { _ in false })
        check("tracking.claude.stopNothing", !again.isError && again.text.contains("No camera"))

        // Everything that stops it.
        func follow() async -> Bool {
            script.place(CGPoint(x: 0.6, y: 0.29))
            tracking.start(cam.id, size: .waist, by: .forTests)
            return await wait(4) { tracking.states[cam.id]?.phase == .following }
        }
        var stoppers: [String: Bool] = [:]
        if await follow() { CameraStopAll.run(source: "Show"); stoppers["stopAll"] = !tracking.isFollowing(cam.id) && tracking.ended[cam.id]?.text == "Stop all camera movement" && tracking.ended[cam.id]?.problem == false }
        if await follow() { live.perform(.cameraStop(cam.id), source: "test"); stoppers["ptzStopCamera"] = !tracking.isFollowing(cam.id) }
        if await follow(), let a = CameraCueWords.parse(head: "ptz", rest: "follow off Camera 1"), a == [.cameraStop(cam.id)] {
            for x in a { live.perform(x, source: "test") }
            stoppers["ptzFollowOff"] = !tracking.isFollowing(cam.id)
        }
        if await follow() { live.perform(.cameraStop(nil), source: "test"); stoppers["ptzStopAll"] = !tracking.isFollowing(cam.id) }
        if await follow() { CameraMotion.drive(cam.id, pan: 1, tilt: 0); CameraMotion.drive(cam.id, pan: 0, tilt: 0); stoppers["handMove"] = tracking.ended[cam.id]?.text == "it was moved by hand" }
        if await follow() { CameraMotion.zoom(cam.id, 1); CameraMotion.zoom(cam.id, 0); stoppers["handZoom"] = !tracking.isFollowing(cam.id) }
        if await follow() { cues.run(camera: cam.id, preset: 2, thenSwitch: false, after: nil, source: "Show"); stoppers["preset"] = tracking.ended[cam.id]?.text == "it was sent to a preset" }
        if await follow() {
            _ = await AssistantTools.run("camera_stop", ["camera": "Camera 1"], confirm: { _ in false })
            stoppers["claudeCameraStop"] = !tracking.isFollowing(cam.id)
        }
        if await follow() {
            try? await Task.sleep(nanoseconds: 600_000_000)   // the menu catches up with the camera following
            if let item = menuItem("Stop Following a Person"), let menu = item.menu, let i = menu.items.firstIndex(of: item) { menu.performActionForItem(at: i) }
            stoppers["menu"] = !tracking.isFollowing(cam.id)
            note("menu found \(menuItem("Stop Following a Person") != nil) enabled \(menuItem("Stop Following a Person")?.isEnabled == true)")
        }
        if await follow() {
            store.editShow { $0.cameraSettings.enabled = false }
            stoppers["controlOff"] = await wait(2) { !tracking.isFollowing(cam.id) }
            store.editShow { $0.cameraSettings.enabled = true }
            links.sync()
            _ = await wait(5) { links.status[cam.id]?.online == true }
        }
        for k in ["stopAll", "ptzStopCamera", "ptzFollowOff", "ptzStopAll", "handMove", "handZoom", "preset", "claudeCameraStop", "menu", "controlOff"] {
            check("tracking.stoppedBy.\(k)", stoppers[k] == true)
        }

        // MARK: The dead-man checks

        // No one in the picture: it ends by itself.
        script.place(nil)
        tracking.start(cam.id, size: .waist, by: .forTests)
        check("tracking.noOne", await wait(4) { !tracking.isFollowing(cam.id) } && tracking.ended[cam.id]?.text == "no one was found in its picture")
        // The picture stops coming: the camera is held still, then following ends.
        if await follow() {
            tracking.sentForTests = []
            script.walk(to: CGPoint(x: 3, y: 0.29), speed: 0.3)
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            _ = await wait(3) { tracking.sentForTests.last.map { $0.pan > 0 } == true }
            let stops = PretendONVIFCamera.sent("Stop").count
            note("before picture stops")
            rtsp.setSending(false)
            try? await Task.sleep(nanoseconds: 1_000_000_000)
            note("picture stopped")
            check("tracking.noPicture.holds", await wait(2) { PretendONVIFCamera.sent("Stop").count > stops } && tracking.isFollowing(cam.id))
            check("tracking.noPicture.ends", await wait(4) { !tracking.isFollowing(cam.id) } && tracking.ended[cam.id]?.text == "its picture stopped" && tracking.ended[cam.id]?.problem == true)
            rtsp.setSending(true)
        } else { check("tracking.noPicture.holds", false) }
        // The picture freezes while the camera turns.
        if await follow() {
            script.place(CGPoint(x: 0.85, y: 0.29), frozen: true)
            check("tracking.frozen.ends", await wait(5) { !tracking.isFollowing(cam.id) } && tracking.ended[cam.id]?.text == "its picture stopped changing while it moved")
        } else { check("tracking.frozen.ends", false) }
        // Standing still on the mark, the camera rests: identical pictures then are no problem.
        script.place(CGPoint(x: 0.5, y: 0.29), frozen: true)
        tracking.start(cam.id, size: .waist, by: .forTests)
        _ = await wait(4) { tracking.states[cam.id]?.phase == .following }
        try? await Task.sleep(nanoseconds: 2_500_000_000)
        check("tracking.stillOnMarkCarriesOn", tracking.isFollowing(cam.id))
        tracking.stop(cam.id, why: "the operator stopped it")

        // Show's clicks and toggles (CameraTrackingClicksSelfTest).
        await trackingClicks(check, cam: cam)

        /// Follows with a pretend world of its own (its own angle of view and person).
        func use(_ sc: ScriptedPeople) {
            CameraTracking.detectorForTests = { _ in sc.people() }
            CameraTracking.onSendForTests = { sc.turning(pan: $0, tilt: $1, zoom: $2) }
            seenForNote = { sc.seen }
        }

        // MARK: A frozen picture while only the zoom moves

        // On the mark at a waist-up size, then Close: only the zoom moves. The picture freezes mid-zoom: following
        // ends rather than zooming on to the end of the lens.
        let zoomWorld = ScriptedPeople(view: 40)
        use(zoomWorld)
        zoomWorld.place(CGPoint(x: 0.5, y: 0.29))
        tracking.sentForTests = []
        tracking.start(cam.id, size: .close, by: .forTests)
        let zooming = await wait(6) { tracking.sentForTests.contains { $0.zoom > 0 } }
        check("tracking.zoom.holdsSize", zooming && !tracking.sentForTests.contains { $0.pan != 0 })
        zoomWorld.place(CGPoint(x: 0.5, y: 0.29), frozen: true)
        check("tracking.frozen.zoomEnds", await wait(5) { !tracking.isFollowing(cam.id) } && tracking.ended[cam.id]?.text == "its picture stopped changing while it moved")
        let stopsAfter = PretendONVIFCamera.sent("Stop").count
        try? await Task.sleep(nanoseconds: 300_000_000)
        check("tracking.frozen.zoomStopped", PretendONVIFCamera.sent("Stop").count >= stopsAfter && !tracking.isFollowing(cam.id))

        // MARK: Speed: capped and ramped, even for someone running across

        let runWorld = ScriptedPeople(view: 40)
        use(runWorld)
        runWorld.place(CGPoint(x: 0.5, y: 0.29))
        tracking.start(cam.id, size: .waist, by: .forTests)
        _ = await wait(4) { tracking.states[cam.id]?.phase == .following }
        tracking.sentForTests = []
        runWorld.walk(to: CGPoint(x: 6, y: 0.29), speed: 1.2)   // 48°/s: far faster than anyone walks
        try? await Task.sleep(nanoseconds: 3_500_000_000)
        let pans = tracking.sentForTests.filter { $0.camera == cam.id }.map(\.pan)
        let steps = zip(pans, pans.dropFirst()).map { $1 - $0 }
        note("run maxPan \(pans.map(abs).max() ?? 0) maxStep \(steps.max() ?? 0)")
        check("tracking.speed.capped", !pans.isEmpty && pans.allSatisfy { abs($0) <= CameraTracking.maxSpeed })
        check("tracking.speed.ramped", steps.allSatisfy { $0 <= CameraTracking.maxRamp * 0.3 + 10 })
        tracking.stop(cam.id, why: "the operator stopped it")

        // MARK: The angle of view, worked out from the picture

        // Zoomed in tight (10°): the start guess of 20° is too wide, which would overshoot; it learns the view and
        // brings them to the middle without hunting.
        // Stepped: 24 pictures a second (an idle Mac's rate from the pretend camera) on a test clock, fed straight to the tracker, so what it learns doesn't
        // depend on how many pictures a busy Mac (the whole suite running) gets through.
        final class StepClock: @unchecked Sendable { var t = Date() }
        for (name, view) in [("tele", 10.0), ("wide", 55.0)] {
            let clock = StepClock()
            CameraTracking.clockForTests = { clock.t }
            CameraTracking.feedPausedForTests = true
            // Sized to need no zoom at Waist, so only the turning teaches the view.
            let w = ScriptedPeople(view: view, size40: 0.21 * view / 40)
            w.useClock { clock.t }
            use(w)
            w.place(CGPoint(x: 0.5, y: 0.29))
            tracking.start(cam.id, size: .waist, by: .forTests)
            func step(_ n: Int, each: () -> Void = {}) async {
                for _ in 0..<n {
                    clock.t = clock.t.addingTimeInterval(1.0 / 24)
                    tracking.stepForTests(cam.id, w.people())
                    each()
                    await Task.yield()
                }
            }
            await step(48)
            let found = tracking.states[cam.id]?.phase == .following
            tracking.sentForTests = []
            w.place(CGPoint(x: 0.75, y: 0.29))
            var lowest = 1.0, flips = 0, lastSign = 0
            var xs: [Double] = []
            // Ten seconds: 240 pictures, looked at every quarter of a second.
            for _ in 0..<40 {
                await step(6)
                if let o = tracking.states[cam.id]?.outline { let x = Double(o.midX); xs.append(x); lowest = min(lowest, x) }
                let p = tracking.sentForTests.last?.pan ?? 0
                let sign = p > 0 ? 1 : (p < 0 ? -1 : 0)
                if sign != 0, lastSign != 0, sign != lastSign { flips += 1 }
                if sign != 0 { lastSign = sign }
            }
            let settled = found && xs.suffix(4).allSatisfy { abs($0 - 0.5) < 0.1 }
            let learned = tracking.viewForTests(cam.id) ?? 0
            note("view \(name) real \(view) now \(String(format: "%.1f", w.realView)) learned \(String(format: "%.1f", learned)) lowest \(String(format: "%.2f", lowest)) flips \(flips) last \(xs.suffix(3).map { String(format: "%.2f", $0) })")
            check("tracking.view.\(name).settles", settled)
            check("tracking.view.\(name).noOvershoot", lowest > 0.4 && flips <= 2)
            // One short move teaches only part of the view: it has to move the right way from the start guess, and land
            // within a factor of two.
            let rightWay = view < CameraTracking.startView ? learned < CameraTracking.startView - 1 : learned > CameraTracking.startView + 1
            check("tracking.view.\(name).learned", rightWay && learned > w.realView / 2 && learned < w.realView * 2)
            tracking.stop(cam.id, why: "the operator stopped it")
            CameraTracking.clockForTests = nil
            CameraTracking.feedPausedForTests = false
        }

        // MARK: Leaving Show ends it

        let showWorld = ScriptedPeople(view: 40)
        use(showWorld)
        showWorld.place(CGPoint(x: 0.5, y: 0.29))
        tracking.start(cam.id, size: .waist, by: .forTests)
        _ = await wait(4) { tracking.states[cam.id]?.phase == .following }
        ui.mode = .program
        check("tracking.leavingShowEnds", await wait(2) { !tracking.isFollowing(cam.id) } && tracking.ended[cam.id]?.text == "Show mode was left")
        ui.mode = .operate

        // MARK: Practice: no start, and turning it on ends following with nothing reaching the camera

        let practiceWorld = ScriptedPeople(view: 40)
        use(practiceWorld)
        practiceWorld.place(CGPoint(x: 0.5, y: 0.29))
        let practiceLog = CameraPractice.shared
        let movesBeforeRefusal = PretendONVIFCamera.sent("ContinuousMove").count
        store.editShow { $0.cameraSettings.practice = true }
        _ = await wait(2) { live.activity.contains { $0.contains("Camera practice is on") } }
        let practiceWhy = tracking.start(cam.id, size: .waist, by: .forTests)
        try? await Task.sleep(nanoseconds: 800_000_000)
        check("tracking.practice.refusesStart", practiceWhy?.contains("Practice is on") == true && !tracking.isFollowing(cam.id)
              && PretendONVIFCamera.sent("ContinuousMove").count == movesBeforeRefusal)
        store.editShow { $0.cameraSettings.practice = false }
        _ = await wait(2) { live.activity.contains { $0.contains("Camera practice is off") } }

        // Following, and turning toward someone walking off to the right, when practice comes on.
        check("tracking.practice.offStarts", tracking.start(cam.id, size: .waist, by: .forTests) == nil)
        _ = await wait(4) { tracking.states[cam.id]?.phase == .following }
        practiceWorld.walk(to: CGPoint(x: 0.95, y: 0.29), speed: 0.3)
        let practiceMovesBefore = PretendONVIFCamera.sent("ContinuousMove").count
        _ = await wait(3) { PretendONVIFCamera.sent("ContinuousMove").count > practiceMovesBefore }
        let practiceStopsBefore = PretendONVIFCamera.sent("Stop").count
        let entriesBefore = practiceLog.entries.count
        store.editShow { $0.cameraSettings.practice = true }
        check("tracking.practice.onEnds", await wait(2) { !tracking.isFollowing(cam.id) }
              && tracking.ended[cam.id]?.text == CameraTracking.practiceStopped && tracking.ended[cam.id]?.problem == false)
        check("tracking.practice.onStopsCamera", await wait(3) { PretendONVIFCamera.sent("Stop").count > practiceStopsBefore })
        let movesAfter = PretendONVIFCamera.sent("ContinuousMove").count
        try? await Task.sleep(nanoseconds: 1_500_000_000)
        let written = practiceLog.entries.dropFirst(entriesBefore).map(\.text)
        trace.append("practice entries after following: \(written)")
        check("tracking.practice.nothingSent", PretendONVIFCamera.sent("ContinuousMove").count == movesAfter
              && !written.contains { $0.contains("would have moved") || $0.contains("would have zoomed") })
        store.editShow { $0.cameraSettings.practice = false }
    }

    @MainActor static func menuItem(_ title: String) -> NSMenuItem? {
        func items(_ menu: NSMenu?) -> [NSMenuItem] { (menu?.items ?? []).flatMap { [$0] + items($0.submenu) } }
        return items(NSApp.mainMenu).first { $0.title == title }
    }
}
#endif

#if DEBUG
import Vision

/// CUESCREENS_TRACKINGCPUTEST=<report.json>: what following costs this Mac, with real Vision on a pretend camera's
/// 1280×720, 15-a-second picture (the size of the cameras' small stream). It measures the app's own processor time
/// over 20 s with the picture open and nothing following, then 20 s with the camera following, and times one picture's
/// Vision work and one look print. The pretend picture has no one in it, so the looks are timed on their own.
extension BugfixSelfTest {
    @MainActor static func trackingCPURunIfAsked() {
        guard let out = ProcessInfo.processInfo.environment["CUESCREENS_TRACKINGCPUTEST"] else { return }
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            var r: [String: Any] = [:]
            let store = Store.shared, ui = UIState.shared, links = CameraLinks.shared, tracking = CameraTracking.shared
            store.editShow { s in for i in s.screens.indices { s.screens[i].output = .none } }
            PretendONVIFCamera.reset()
            ONVIFLink.sessionConfiguration = { PretendONVIFCamera.configuration() }
            links.factory = { c in ONVIFLink(host: c.host, port: UInt16(clamping: c.port), login: { PretendONVIFCamera.login }) }
            let rtsp = PretendRTSPCamera(codec: .h264, width: 1280, height: 720, fps: 15)
            guard await rtsp.start() else { r["error"] = "no pretend picture"; write(r, out); return }
            let cam = Camera(name: "Camera 1", host: "127.0.0.1", port: 8080, pictureStream: rtsp.url)
            store.editShow { s in s.cameras = [cam]; s.cameraSettings.enabled = true }
            links.sync()
            _ = await presetWait(5) { links.status[cam.id]?.online == true }
            ui.mode = .operate
            func cpu() -> Double {
                var u = rusage(); getrusage(RUSAGE_SELF, &u)
                return Double(u.ru_utime.tv_sec + u.ru_stime.tv_sec) + Double(u.ru_utime.tv_usec + u.ru_stime.tv_usec) / 1e6
            }
            func measure(_ seconds: Double) async -> Double {
                let c0 = cpu(), t0 = Date()
                try? await Task.sleep(nanoseconds: UInt64(seconds * 1e9))
                return (cpu() - c0) / Date().timeIntervalSince(t0) * 100
            }
            // The picture open, as Show's card has it, and nothing following.
            RTSPFeedHub.shared.retain(rtsp.url)
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            r["cpuPercentPictureOnly"] = await measure(20)
            // Following (no one is in the picture, so it is kept from giving up).
            CameraTracking.endIfNoOneAfter = 1000
            tracking.start(cam.id, size: .waist, by: .forTests)
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            r["cpuPercentFollowing"] = await measure(20)
            r["following"] = tracking.isFollowing(cam.id)
            tracking.stop(cam.id, why: "test")
            // One picture's Vision work, and one look print, timed on a decoded picture.
            if let (pb, _) = RTSPFeedHub.shared.feed(rtsp.url).latest(after: .max) {
                var t = Date()
                for _ in 0..<30 { _ = PeopleFinder.detect(pb, looks: false) }
                r["visionMsPerPicture"] = Date().timeIntervalSince(t) / 30 * 1000
                t = Date()
                for _ in 0..<30 { _ = Appearance.of(CGRect(x: 0.4, y: 0.2, width: 0.2, height: 0.6), width: 1280, height: 720) { VNImageRequestHandler(cvPixelBuffer: pb) } }
                r["lookPrintMs"] = Date().timeIntervalSince(t) / 30 * 1000
            }
            RTSPFeedHub.shared.release(rtsp.url)
            rtsp.stop()
            write(r, out)
        }
    }

    private static func write(_ r: [String: Any], _ out: String) {
        if let d = try? JSONSerialization.data(withJSONObject: r, options: [.prettyPrinted, .sortedKeys]) { try? d.write(to: URL(fileURLWithPath: out)) }
        exit(0)   // a measuring run only: nothing to save
    }
}
#endif
