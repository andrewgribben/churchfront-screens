// Development self-tests: compiled into debug builds only, never into a release.
#if DEBUG
import Foundation
import AppKit

/// Edit > Cameras, part of the bugfix suite: the tab shows only while camera control is on; one link per camera that
/// follows the library; a camera is left still on teardown and at quit, its stops sent after a move still on its way;
/// a typed port that isn't one keeps the old port; and Claude's camera tools move freely in Edit, ask first in Show,
/// always stop, and look through a snapshot. Everything talks to the pretend cameras inside the app; nothing is sent
/// to a real camera.
extension BugfixSelfTest {
    /// Only these checks: CUESCREENS_CAMERATABTEST=<report.json> (Tools/dev/run_selftests.sh CAMERATAB).
    @MainActor static func cameraTabRunIfAsked() {
        guard let out = ProcessInfo.processInfo.environment["CUESCREENS_CAMERATABTEST"] else { return }
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            var r: [String: Any] = [:]
            func check(_ name: String, _ ok: Bool) { r[name] = ok }
            await camerasTab(check)
            r["failed"] = r.filter { ($0.value as? Bool) == false }.map(\.key).sorted()
            if let d = try? JSONSerialization.data(withJSONObject: r, options: [.prettyPrinted, .sortedKeys]) { try? d.write(to: URL(fileURLWithPath: out)) }
            NSApp.terminate(nil)
        }
    }

    @MainActor static func camerasTab(_ check: (String, Bool) -> Void) async {
        let store = Store.shared, ui = UIState.shared, links = CameraLinks.shared
        let wasShow = store.show, wasMode = ui.mode, wasTab = ui.editTab
        let wasConfig = ONVIFLink.sessionConfiguration
        ONVIFLink.sessionConfiguration = { PretendONVIFCamera.configuration() }
        PretendONVIFCamera.reset()
        links.factory = { cam in ONVIFLink(host: cam.host, port: UInt16(clamping: cam.port), login: { PretendONVIFCamera.login }) }
        defer {
            links.resetForTests()
            ONVIFLink.sessionConfiguration = wasConfig
            store.editShow { $0 = wasShow }
            ui.mode = wasMode; ui.editTab = wasTab
            PretendONVIFCamera.reset()
        }
        func wait(_ seconds: Double, _ done: () -> Bool) async {
            let end = Date().addingTimeInterval(seconds)
            while Date() < end, !done() { try? await Task.sleep(nanoseconds: 20_000_000) }
        }
        func pause(_ s: Double) async { try? await Task.sleep(nanoseconds: UInt64(s * 1_000_000_000)) }
        func run(_ tool: String, _ input: [String: Any], yes: Bool = true, asked: inout [String]) async -> AssistantTools.Outcome {
            var q: [String] = []
            let o = await AssistantTools.run(tool, input, confirm: { s in q.append(s); return yes })
            asked = q
            return o
        }

        // The tab: in the row only while camera control is on, and opened by its words then.
        store.editShow { $0.cameraSettings.enabled = false; $0.cameras = [] }
        check("cameraTab.hiddenWhenOff", !UIState.EditTab.visible.contains(.cameras) && UIState.EditTab.visible.contains(.slides))
        ui.mode = .program; ui.editTab = .slides
        CamerasTabState.open(nil)
        check("cameraTab.notOpenedWhenOff", ui.editTab == .slides)
        store.editShow { $0.cameraSettings.enabled = true }
        check("cameraTab.shownWhenOn", UIState.EditTab.visible.contains(.cameras) && UIState.EditTab.named("cameras") == .cameras
              && UIState.EditTab.named("ptz") == .cameras && UIState.EditTab.cameras.isComponent)
        _ = CommandParser.parse("edit cameras")
        await wait(1) { ui.editTab == .cameras }
        check("cameraTab.editCamerasCommand", ui.mode == .program && ui.editTab == .cameras)
        check("cameraTab.draggableOrder", ui.editTabOrder.contains(.cameras)
              && TabOrder.move(.cameras, onto: .slides, in: ui.editTabOrder).first == .cameras)
        // Move left and right step over a hidden tab to the next one shown.
        let withHidden: [UIState.EditTab] = [.slides, .cameras, .design]
        let shown: [UIState.EditTab] = [.slides, .design]
        let stepped = TabOrder.step(.slides, by: 1, in: withHidden, shown: shown)
        check("cameraTab.tabs.stepSkipsHidden", stepped.filter(shown.contains) == [.design, .slides] && stepped.contains(.cameras)
              && TabOrder.step(.design, by: 1, in: withHidden, shown: shown) == withHidden)

        // A link per camera with an address, once camera control is on. Changing the name keeps the connection;
        // changing the port makes a new one.
        store.editShow { s in s.addCamera(host: "127.0.0.1"); s.addCamera() }
        let cam = store.show.cameras[0], noAddress = store.show.cameras[1]
        await wait(3) { links.status[cam.id]?.online == true && !(links.status[cam.id]?.presets.isEmpty ?? true) }
        check("cameraTab.link.online", links.status[cam.id]?.online == true && links.status[cam.id]?.presets.keys.contains(33) == true)
        check("cameraTab.link.noAddressNoLink", links.link(for: noAddress.id) == nil && links.status[noAddress.id] == nil)
        let first = links.link(for: cam.id)
        store.editShow { $0.cameras[0].name = "Pulpit"; $0.cameras[0].speed = 0.6 }
        await pause(0.2)
        check("cameraTab.link.keptOnRename", first != nil && links.link(for: cam.id) === first)
        store.editShow { $0.cameras[0].port = 8081 }
        await pause(0.2)
        check("cameraTab.link.remadeOnPort", links.link(for: cam.id) != nil && links.link(for: cam.id) !== first)
        await wait(3) { links.status[cam.id]?.online == true }
        _ = CommandParser.parse("edit camera Pulpit")
        await wait(1) { CamerasTabState.shared.cameraID == cam.id }
        check("cameraTab.editCameraByName", CamerasTabState.shared.cameraID == cam.id && ui.editTab == .cameras)

        // Check camera connects again from the start.
        let before = links.link(for: cam.id)
        links.restart(cam.id)
        check("cameraTab.check.newConnection", links.link(for: cam.id) !== before && links.status[cam.id]?.online == false)
        await wait(3) { links.status[cam.id]?.online == true }
        check("cameraTab.check.answers", links.status[cam.id]?.online == true)

        // A network error reads as what to check; the engine's own sentences are kept.
        check("cameraTab.words.plain", CameraWords.plain("Couldn't reach the camera: The operation couldn’t be completed. (NSURLErrorDomain error -1001.)").hasPrefix("check its address")
              && CameraWords.plain("The camera stopped answering.") == "The camera stopped answering.")

        // A typed port that isn't a port keeps the one it had.
        check("cameraTab.port.keptOnBadInput", CameraSetupInspector.port("80a") == nil && CameraSetupInspector.port("0") == nil
              && CameraSetupInspector.port("70000") == nil && CameraSetupInspector.port(" 8080 ") == 8080)

        // The move pad and arrow keys: held moves at the camera's speed, let go stops (twice).
        PretendONVIFCamera.with { PretendONVIFCamera.requests = [] }
        CameraMotion.drive(cam.id, pan: -1, tilt: 0)
        await wait(1) { !PretendONVIFCamera.sent("ContinuousMove").isEmpty }
        // Speed 0.6, squared by the link's fine-control curve: 0.36.
        check("cameraTab.move.atCameraSpeed", PretendONVIFCamera.sent("ContinuousMove").first?.contains("<tt:PanTilt x=\"-0.360\" y=\"0.000\"/>") == true)
        CameraMotion.stop(cam.id)
        await wait(1.5) { PretendONVIFCamera.sent("Stop").count >= 2 }
        check("cameraTab.move.letGoStops", PretendONVIFCamera.sent("Stop").count >= 2)
        CameraMotion.home(cam.id)
        await wait(1) { !PretendONVIFCamera.sent("GotoHomePosition").isEmpty }
        check("cameraTab.home", !PretendONVIFCamera.sent("GotoHomePosition").isEmpty)

        // Teardown: a move still on its way lands before the stops, which then go out twice; nothing moving, no stop.
        let link = links.realLink(for: cam.id) as? ONVIFLink
        await pause(1)
        PretendONVIFCamera.with { PretendONVIFCamera.requests = []; PretendONVIFCamera.slow["ContinuousMove"] = 0.7 }
        CameraMotion.drive(cam.id, pan: 1, tilt: 0)
        await wait(1) { !PretendONVIFCamera.sent("ContinuousMove").isEmpty }
        var stopped = false
        link?.stop(then: { stopped = true })
        await pause(0.35)
        check("cameraTab.teardown.stopWaitsForMove", link != nil && PretendONVIFCamera.sent("Stop").isEmpty && !stopped)
        await wait(3) { stopped }
        check("cameraTab.teardown.stopsAfterMove", stopped && PretendONVIFCamera.sent("Stop").count >= 2)
        PretendONVIFCamera.with { PretendONVIFCamera.slow = [:] }
        links.restart(cam.id)
        await wait(3) { links.status[cam.id]?.online == true }
        let idle = links.realLink(for: cam.id) as? ONVIFLink
        await pause(1)   // a new connection leaves the camera still once (two stops) as it connects
        PretendONVIFCamera.with { PretendONVIFCamera.requests = [] }
        var idleDone = false
        idle?.stop(then: { idleDone = true })
        await wait(1) { idleDone }
        check("cameraTab.teardown.stillCameraLeftAlone", idleDone && PretendONVIFCamera.sent("Stop").isEmpty)
        links.restart(cam.id)
        await wait(3) { links.status[cam.id]?.online == true }

        // A focus pull that hangs doesn't hold back the teardown's stops for longer than the in-flight wait.
        let hung = links.realLink(for: cam.id) as? ONVIFLink
        await pause(1)
        PretendONVIFCamera.with { PretendONVIFCamera.requests = []; PretendONVIFCamera.slow["Move"] = 6 }
        CameraMotion.focus(cam.id, 0.5)
        await wait(2) { !PretendONVIFCamera.sent("Move").isEmpty }
        let tornAt = Date()
        var hungDone = false
        hung?.stop(then: { hungDone = true })
        await wait(3) { hungDone }
        check("cameraTab.teardown.hungFocusCapped", hung != nil && hungDone && Date().timeIntervalSince(tornAt) < 2.5
              && PretendONVIFCamera.sent("Stop").count >= 2)
        PretendONVIFCamera.with { PretendONVIFCamera.slow = [:] }
        links.restart(cam.id)
        await wait(3) { links.status[cam.id]?.online == true }
        await pause(1)

        // Keys held on the picture: let go when their key-up can't arrive, and "+" and "=" (or "-" and "_") are one key.
        func heldStops(_ name: String, _ press: (CameraKeyHold) -> Void, _ release: (CameraKeyHold) -> Void) async {
            let h = CameraKeyHold(cameraID: cam.id)
            PretendONVIFCamera.with { PretendONVIFCamera.requests = [] }
            press(h)
            await wait(1) { !PretendONVIFCamera.sent("ContinuousMove").isEmpty }
            let moved = !PretendONVIFCamera.sent("ContinuousMove").isEmpty && !h.held.isEmpty
            release(h)
            await wait(1.5) { PretendONVIFCamera.sent("Stop").count >= 2 }
            check(name, moved && h.held.isEmpty && PretendONVIFCamera.sent("Stop").count >= 2)
            h.end()
            await pause(0.3)
        }
        await heldStops("cameraTab.keys.resignKeyStops", { $0.press(.rightArrow, up: false) },
                        { _ in NotificationCenter.default.post(name: NSWindow.didResignKeyNotification, object: nil) })
        await heldStops("cameraTab.keys.resignActiveStops", { $0.press(.downArrow, up: false) },
                        { _ in NotificationCenter.default.post(name: NSApplication.didResignActiveNotification, object: nil) })
        await heldStops("cameraTab.keys.commandStops", { $0.press(.leftArrow, up: false) }, { $0.modifiersChanged([.command]) })
        await heldStops("cameraTab.keys.plusUpAsEquals", { $0.press("+", up: false, modifiers: [.shift]) }, { $0.press("=", up: true) })
        await heldStops("cameraTab.keys.minusUpAsUnderscore", { $0.press("-", up: false) }, { $0.press("_", up: true, modifiers: [.shift]) })
        await heldStops("cameraTab.keys.clickOutsideStops", { $0.press(.upArrow, up: false) }, { $0.clicked(inside: false) })
        let keys = CameraKeyHold(cameraID: cam.id)
        var dropped = 0
        keys.dropFocus = { dropped += 1 }
        keys.clicked(inside: true)
        let keptInside = dropped == 0
        keys.clicked(inside: false)
        keys.press(.rightArrow, up: false, modifiers: [.command])
        keys.modifiersChanged([.shift])
        check("cameraTab.keys.clickOutsideDropsFocus", keptInside && dropped == 1)
        check("cameraTab.keys.commandKeyNotAMove", keys.held.isEmpty)
        keys.end()

        // Removing a camera leaves it still and drops its link; turning camera control off drops them all.
        store.editShow { s in s.addCamera(host: "localhost") }
        let third = store.show.cameras[2]
        await wait(3) { links.status[third.id]?.online == true }
        PretendONVIFCamera.with { PretendONVIFCamera.requests = [] }
        CameraMotion.drive(third.id, pan: 0, tilt: 1)
        await wait(1) { !PretendONVIFCamera.sent("ContinuousMove").isEmpty }
        store.editShow { $0.cameras.removeAll { $0.id == third.id } }
        await wait(2) { PretendONVIFCamera.sent("Stop").count >= 2 }
        check("cameraTab.removed.stoppedAndDropped", links.link(for: third.id) == nil && links.status[third.id] == nil
              && PretendONVIFCamera.sent("Stop").count >= 2)

        // Claude's tools: listed; in Edit they move without asking; in Show they ask first, and a no sends nothing.
        let names = Set(AssistantTools.listed.compactMap { $0["name"] as? String })
        check("cameraTab.tools.listed", ["camera_move", "camera_stop", "camera_focus", "camera_home", "camera_snapshot"].allSatisfy(names.contains))
        var asked: [String] = []
        ui.mode = .program
        PretendONVIFCamera.with { PretendONVIFCamera.requests = [] }
        let moved = await run("camera_move", ["camera": "Pulpit", "direction": "up_left", "seconds": 0.3], asked: &asked)
        await wait(1.5) { PretendONVIFCamera.sent("Stop").count >= 2 }
        check("cameraTab.tools.moveInEdit", !moved.isError && asked.isEmpty && moved.text.contains("Pulpit")
              && PretendONVIFCamera.sent("ContinuousMove").first?.contains("<tt:PanTilt x=\"-0.360\" y=\"0.360\"/>") == true
              && PretendONVIFCamera.sent("Stop").count >= 2)
        check("cameraTab.tools.noUndoStep", !store.changes.contains { $0.name.contains("camera_move") })
        ui.mode = .operate
        PretendONVIFCamera.with { PretendONVIFCamera.requests = [] }
        let declined = await run("camera_move", ["camera": "Pulpit", "zoom": "in"], yes: false, asked: &asked)
        await pause(0.3)
        check("cameraTab.tools.showAsksFirst", declined.declined && asked.count == 1 && asked[0].contains("Pulpit")
              && PretendONVIFCamera.sent("ContinuousMove").isEmpty)
        let allowed = await run("camera_home", ["camera": "Pulpit"], asked: &asked)
        await wait(1) { !PretendONVIFCamera.sent("GotoHomePosition").isEmpty }
        check("cameraTab.tools.showAllowed", !allowed.isError && asked.count == 1 && !PretendONVIFCamera.sent("GotoHomePosition").isEmpty)
        let stopAll = await run("camera_stop", [:], asked: &asked)
        check("cameraTab.tools.stopNeverAsks", !stopAll.isError && asked.isEmpty)
        ui.mode = .program
        PretendONVIFCamera.with { PretendONVIFCamera.requests = [] }
        let near = await run("camera_focus", ["camera": cam.id.uuidString, "mode": "near", "seconds": 0.2], asked: &asked)
        await wait(1.5) { PretendONVIFCamera.sent("Stop").count >= 1 }
        check("cameraTab.tools.focusNear", !near.isError && PretendONVIFCamera.sent("Move").count >= 1)
        let auto = await run("camera_focus", ["camera": "Pulpit", "mode": "auto"], asked: &asked)
        await wait(1) { PretendONVIFCamera.sent("SetImagingSettings").last?.contains("AUTO") == true }
        check("cameraTab.tools.focusAuto", !auto.isError && PretendONVIFCamera.sent("SetImagingSettings").last?.contains("AUTO") == true)
        let which = await run("camera_home", [:], asked: &asked)
        check("cameraTab.tools.whichCamera", which.isError && which.text.contains("Pulpit") && which.text.contains("Camera 2"))
        let noAddr = await run("camera_move", ["camera": "Camera 2", "direction": "left"], asked: &asked)
        check("cameraTab.tools.noAddressRefused", noAddr.isError && noAddr.text.contains("no address"))
        PretendONVIFCamera.with { PretendONVIFCamera.silent = true }
        links.restart(cam.id)
        await pause(0.4)
        let silent = await run("camera_move", ["camera": "Pulpit", "direction": "left"], asked: &asked)
        check("cameraTab.tools.notAnsweringRefused", silent.isError && silent.text.contains("isn't answering")
              && PretendONVIFCamera.sent("ContinuousMove").isEmpty)
        PretendONVIFCamera.with { PretendONVIFCamera.silent = false }
        links.restart(cam.id)
        await wait(3) { links.status[cam.id]?.online == true }
        store.editShow { $0.cameraSettings.enabled = false }
        let off = await run("camera_move", ["camera": "Pulpit", "direction": "left"], asked: &asked)
        check("cameraTab.tools.offRefused", off.isError && off.text.contains("off"))
        await pause(0.2)
        check("cameraTab.off.linksDropped", links.link(for: cam.id) == nil && links.status.isEmpty)
        store.editShow { $0.cameraSettings.enabled = true }
        await wait(3) { links.status[cam.id]?.online == true }

        // A snapshot: a JPEG from the camera's picture stream, handed back as an image.
        let pretend = PretendRTSPCamera(codec: .h264)
        if await pretend.start() {
            store.editShow { $0.cameras[0].pictureStream = pretend.url }
            let snap = await run("camera_snapshot", ["camera": "Pulpit", "width": 320], asked: &asked)
            let img = snap.image.flatMap { NSImage(data: $0) }
            check("cameraTab.tools.snapshot", !snap.isError && asked.isEmpty && snap.image?.starts(with: [0xFF, 0xD8]) == true
                  && Int(img?.representations.first?.pixelsWide ?? 0) == 320)
            pretend.stop()
            check("cameraTab.snapshot.closesStream", RTSPFeedHub.shared.users(pretend.url) == 0)
        } else {
            check("cameraTab.tools.snapshot", false)
        }

        // Quitting waits for each camera's stops, with a limit when a camera doesn't answer.
        PretendONVIFCamera.with { PretendONVIFCamera.slow["ContinuousMove"] = 5; PretendONVIFCamera.requests = [] }
        CameraMotion.drive(cam.id, pan: 1, tilt: 0)
        await wait(1) { !PretendONVIFCamera.sent("ContinuousMove").isEmpty }
        var quitDone = false
        let quitStart = Date()
        links.shutDown(limit: 0.6) { quitDone = true }
        await wait(2) { quitDone }
        check("cameraTab.quit.limited", quitDone && Date().timeIntervalSince(quitStart) < 1.2 && !links.hasLinks)
        PretendONVIFCamera.with { PretendONVIFCamera.slow = [:] }
    }
}
#endif
