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
/// camera_tracking and camera_stop, camera control off. Nothing reaches a real camera.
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

    /// Scripted people for the tracker, in a small pretend world: the person stands at a place on the stage (in frame
    /// widths, as seen when following started), and the camera turns at the speeds the tracker sends, so the person
    /// slides across the picture as a real one would. Each picture moves them a hair, as a real picture's noise does,
    /// unless `frozen` (then the picture shows exactly the same thing, whatever the camera does).
    final class ScriptedPeople: @unchecked Sendable {
        private let lock = NSLock()
        private var place: CGPoint? = CGPoint(x: 0.5, y: 0.29)
        private var frozen = false
        /// What a frozen picture shows.
        private var still: CGPoint?
        private var n = 0
        private var pictures = 0
        /// Where the camera points (frame widths and heights from where it started), and how fast it is turning.
        private var camX = 0.0, camY = 0.0
        private var panSpeed = 0.0, tiltSpeed = 0.0
        private var at = Date()
        private var goal: CGPoint?
        private var walkSpeed = 0.4

        /// Puts the person where they'd be seen at `p` in the picture now.
        func place(_ p: CGPoint?, frozen f: Bool = false) {
            lock.lock(); defer { lock.unlock() }
            advance()
            place = p.map { CGPoint(x: $0.x + camX, y: $0.y - camY) }
            goal = nil
            frozen = f
            still = p
        }

        /// The person walks across the stage, at `speed` frame widths a second, to where `p` in the picture is now.
        func walk(to p: CGPoint, speed: Double = 0.4) {
            lock.lock(); defer { lock.unlock() }
            advance()
            goal = CGPoint(x: p.x + camX, y: p.y - camY)
            walkSpeed = speed
            frozen = false
        }
        var seen: Int { lock.lock(); defer { lock.unlock() }; return pictures }

        /// The tracker sent a speed (hundredths of a degree a second; a 40° view is a frame width).
        func turning(pan: Double, tilt: Double) {
            lock.lock(); defer { lock.unlock() }
            advance()
            panSpeed = pan / 100 / CameraTracking.fov
            tiltSpeed = tilt / 100 / (CameraTracking.fov * 9 / 16)
        }

        private func advance() {
            let now = Date(), dt = now.timeIntervalSince(at)
            at = now
            camX += panSpeed * dt; camY += tiltSpeed * dt
            if let g = goal, let p = place {
                let step = walkSpeed * dt, dx = g.x - p.x
                place = abs(dx) <= step ? g : CGPoint(x: p.x + (dx > 0 ? step : -step), y: p.y)
            }
        }

        func people(_ img: CGImage) -> [TrackedPerson] {
            lock.lock(); defer { lock.unlock() }
            pictures += 1
            guard let w = place else { return [] }
            advance()
            n += 1
            let wobble = CGFloat(n % 3) * 0.0005
            let eye = frozen ? still ?? w : CGPoint(x: w.x - camX + wobble, y: w.y + camY)
            // A waist-up shot: eyes to shoulders 0.21 of the frame height, hips in shot.
            let core = CGRect(x: eye.x - 0.08, y: eye.y - 0.12, width: 0.16, height: 0.6)
            var p = TrackedPerson(box: core.insetBy(dx: -0.04, dy: 0), core: core, eye: eye, scale: 0.21)
            p.hipsInShot = true
            return [p]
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
        check("tracking.speed.rounded", CameraTracking.cameraSpeed(raw: 1234, correcting: true) == 1230 && CameraTracking.cameraSpeed(raw: 50000, correcting: true) == 10000)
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
        CameraTracking.detectorForTests = { script.people($0) }
        CameraTracking.onSendForTests = { script.turning(pan: $0, tilt: $1) }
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
            check("tracking.frozen.ends", await wait(5) { !tracking.isFollowing(cam.id) } && tracking.ended[cam.id]?.text == "its picture stopped changing while it turned")
        } else { check("tracking.frozen.ends", false) }
        // Standing still on the mark, the camera rests: identical pictures then are no problem.
        script.place(CGPoint(x: 0.5, y: 0.29), frozen: true)
        tracking.start(cam.id, size: .waist, by: .forTests)
        _ = await wait(4) { tracking.states[cam.id]?.phase == .following }
        try? await Task.sleep(nanoseconds: 2_500_000_000)
        check("tracking.stillOnMarkCarriesOn", tracking.isFollowing(cam.id))
        tracking.stop(cam.id, why: "the operator stopped it")
    }

    @MainActor static func menuItem(_ title: String) -> NSMenuItem? {
        func items(_ menu: NSMenu?) -> [NSMenuItem] { (menu?.items ?? []).flatMap { [$0] + items($0.submenu) } }
        return items(NSApp.mainMenu).first { $0.title == title }
    }
}
#endif
