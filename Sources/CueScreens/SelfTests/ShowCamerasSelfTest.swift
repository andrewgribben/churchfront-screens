// Development self-tests: compiled into debug builds only, never into a release.
#if DEBUG
import Foundation
import AppKit

/// Show > Cameras, part of the bugfix suite, against the pretend ONVIF camera inside the app: the tab is in Show's row
/// only while camera control is on, opens by its words and is lockable (never hidden) by the Show profile; a preset
/// button sends the camera even when it is on air; the state in words follows a recall, its travel time and a waiting
/// switch; Stop all camera movement (the button, Command-period's menu item, `ptz stop` and Claude's camera_stop)
/// stops every camera, drops a waiting switch and ends what Follow a person adds; Command-period is in the menu only
/// while camera control is on and no command can take it. Nothing reaches a real camera.
extension BugfixSelfTest {
    /// Only these checks: CUESCREENS_SHOWCAMERASTEST=<report.json> (Tools/dev/run_selftests.sh SHOWCAMERAS).
    @MainActor static func showCamerasRunIfAsked() {
        guard let out = ProcessInfo.processInfo.environment["CUESCREENS_SHOWCAMERASTEST"] else { return }
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            var r: [String: Any] = [:]
            func check(_ name: String, _ ok: Bool) { r[name] = ok }
            await showCameras(check)
            r["failed"] = r.filter { ($0.value as? Bool) == false }.map(\.key).sorted()
            if let d = try? JSONSerialization.data(withJSONObject: r, options: [.prettyPrinted, .sortedKeys]) { try? d.write(to: URL(fileURLWithPath: out)) }
            NSApp.terminate(nil)
        }
    }

    @MainActor static func showCameras(_ check: (String, Bool) -> Void) async {
        let store = Store.shared, ui = UIState.shared, live = Live.shared
        let cues = CameraCues.shared, actions = CameraPresetActions.shared, links = CameraLinks.shared
        let wasShow = store.show, wasMode = ui.mode, wasShowTab = ui.showTab, wasOrder = ui.showTabOrder
        let wasInput = live.videoInput, wasExtras = cues.alsoOnStopAll
        defer {
            cues.resetForTests(); links.resetForTests(); actions.resetForTests()
            cues.alsoOnStopAll = wasExtras
            ONVIFLink.sessionConfiguration = nil
            live.perform(.clear(.videoInput), source: "test")
            if let wasInput { live.playVideoInput(wasInput) }
            ui.mode = wasMode; ui.showTab = wasShowTab; ui.showTabOrder = wasOrder
            store.editShow { $0 = wasShow }
            links.sync()
        }
        func settled(_ s: Double = 0.3) async { try? await Task.sleep(nanoseconds: UInt64(s * 1_000_000_000)) }
        func menuItem(_ title: String) -> NSMenuItem? {
            func items(_ menu: NSMenu?) -> [NSMenuItem] { (menu?.items ?? []).flatMap { [$0] + items($0.submenu) } }
            return items(NSApp.mainMenu).first { $0.title == title }
        }

        // MARK: The tab in Show's row

        store.editShow { $0.cameraSettings.enabled = false; $0.cameras = [] }
        ui.mode = .operate
        check("showCameras.hiddenWhenOff", !UIState.ShowTab.visible.contains(.cameras) && !UIState.ShowTab.cameras.available)
        ui.showTab = .messages
        _ = CommandParser.parse("show cameras"); await settled()
        check("showCameras.refusedWhenOff", ui.showTab == .messages)
        KeyMap.openTool(.cameras)
        check("showCameras.openToolRefusedWhenOff", ui.showTab == .messages)
        store.editShow { $0.cameraSettings.enabled = true }
        check("showCameras.shownWhenOn", UIState.ShowTab.visible.contains(.cameras) && UIState.ShowTab.named("cameras") == .cameras
              && UIState.ShowTab.named("ptz") == .cameras && UIState.ShowTab.named("camera") == .cameras)
        _ = CommandParser.parse("show cameras"); await settled()
        check("showCameras.command", ui.mode == .operate && ui.showTab == .cameras)
        check("showCameras.draggable", TabOrder.move(.cameras, onto: .messages, in: UIState.ShowTab.allCases).first == .cameras)
        // An operator's order saved before the tab existed keeps its tabs where they were and gets Cameras at the end.
        let older: [UIState.ShowTab] = [.sync, .messages, .timers, .props, .macros]
        check("showCameras.orderFromOlder", TabOrder.merged(older) == older + [.cameras])
        // Lockable by the Show profile, never hidden; open as a church finds it.
        check("showCameras.gate", UIState.ShowTab.cameras.gate == .cameras && ShowGate.cameras.states == [.open, .locked]
              && ShowProfile().state(.cameras) == .open && ShowGate.cameras.title == "Cameras")
        check("showCameras.lockedNote", LockedNote.reason(.cameras).contains("Stop all camera movement"))
        // Turned off while open: the panel shows Messages.
        store.editShow { $0.cameraSettings.enabled = false }
        check("showCameras.offFallsBack", !ui.showTab.available)
        store.editShow { $0.cameraSettings.enabled = true }

        // MARK: Two pretend cameras, one on air

        PretendONVIFCamera.reset()
        ONVIFLink.sessionConfiguration = { PretendONVIFCamera.configuration() }
        links.resetForTests(); actions.resetForTests(); cues.resetForTests()
        links.factory = { c in ONVIFLink(host: c.host, port: UInt16(clamping: c.port), login: { PretendONVIFCamera.login }) }
        let cam1 = Camera(name: "Camera 1", host: "127.0.0.1", port: 8080, inputID: "camera:test:show-cameras-one")
        let cam2 = Camera(name: "Camera 2", host: "127.0.0.1", port: 8081, inputID: "camera:test:show-cameras-two")
        store.editShow { s in
            s.cameras = [cam1, cam2]; s.cameraSettings.enabled = true
            s.cameraPresets = [CameraPreset(cameraID: cam1.id, slot: 2, name: "Piano", travelSeconds: 0.6),
                               CameraPreset(cameraID: cam2.id, slot: 4, name: "Pulpit", travelSeconds: 0.4)]
        }
        links.sync()
        let online = await presetWait(5) { actions.onCamera(cam1.id)?.isEmpty == false && actions.onCamera(cam2.id)?.isEmpty == false }
        check("showCameras.online", online)
        check("showCameras.words.ready", CameraShowWords.state(cam1).text == "Ready")
        check("showCameras.rows", actions.rows(cam1.id).contains { $0.slot == 2 && $0.name == "Piano" && $0.onCamera == true })

        live.playVideoInput(MediaRef(path: "camera:test:show-cameras-two", kind: .camera, loop: true, muted: true))
        let onAir = await presetWait(3) { CameraOnAir.state(cam2) == .onAir }
        check("showCameras.onAir", onAir && CameraOnAir.state(cam1) != .onAir)

        // A preset button on the camera that is on air still sends it (the church's decision), as "only move it".
        let gotoBefore = PretendONVIFCamera.sent("GotoPreset").count
        cues.run(camera: cam2.id, preset: 4, thenSwitch: false, after: nil, source: "Show")
        let sentOnAir = await presetWait(3) { PretendONVIFCamera.sent("GotoPreset").count > gotoBefore && actions.sentTo[cam2.id]?.slot == 4 }
        check("showCameras.onAirRecallMoves", sentOnAir)
        check("showCameras.words.going", CameraShowWords.state(cam2).text == "Going to Pulpit" && CameraShowWords.ticking(cam2))
        _ = await presetWait(2) { !CameraShowWords.ticking(cam2) }
        check("showCameras.words.at", CameraShowWords.state(cam2).text == "At Pulpit" && !CameraShowWords.ticking(cam2))

        // A slide's "then switch": the waiting switch counts down in the words.
        var switched: [String] = []
        cues.switchHook = { switched.append($0.name) }
        cues.run(camera: cam1.id, preset: 2, thenSwitch: true, after: 5, source: "test")
        let waiting = await presetWait(3) { cues.pending[cam1.id] != nil }
        let w = CameraShowWords.state(cam1)
        check("showCameras.words.pending", waiting && w.text.contains("Piano") && w.text.contains("on air in") && w.tone == .moving)

        // Moving by hand forgets where the preset put it.
        CameraMotion.drive(cam2.id, pan: 1, tilt: 0)
        CameraMotion.stop(cam2.id)
        check("showCameras.words.handMoveForgets", actions.sentTo[cam2.id] == nil && CameraShowWords.state(cam2).text == "Ready")

        // MARK: Stop all camera movement

        var followStopped = 0
        cues.alsoOnStopAll = [{ followStopped += 1 }]
        cues.run(camera: cam2.id, preset: 4, thenSwitch: false, after: nil, source: "Show")
        _ = await presetWait(3) { actions.sentTo[cam2.id] != nil }
        let stopsBefore = PretendONVIFCamera.sent("Stop").count
        CameraStopAll.run(source: "Show")
        check("showCameras.stopAll.dropsSwitch", cues.pending.isEmpty && actions.sentTo.isEmpty && followStopped == 1)
        let stopped = await presetWait(3) { PretendONVIFCamera.sent("Stop").count >= stopsBefore + 2 }
        check("showCameras.stopAll.stopsEveryCamera", stopped)
        await settled(5.5)
        check("showCameras.stopAll.noLateSwitch", switched.isEmpty)
        check("showCameras.stopAll.logged", live.activity.suffix(5).contains { $0.contains("every camera stopped") })

        // The command words and Claude's camera_stop do the same.
        cues.run(camera: cam1.id, preset: 2, thenSwitch: true, after: 5, source: "test")
        _ = await presetWait(3) { cues.pending[cam1.id] != nil }
        live.perform(.cameraStop(nil), source: "test")
        check("showCameras.ptzStopAll", cues.pending.isEmpty && followStopped == 2)
        cues.run(camera: cam1.id, preset: 2, thenSwitch: true, after: 5, source: "test")
        _ = await presetWait(3) { cues.pending[cam1.id] != nil }
        let o = await AssistantTools.run("camera_stop", [:], confirm: { _ in false })
        check("showCameras.claudeStopAll", !o.isError && cues.pending.isEmpty && followStopped == 3)

        // A recall still being sent, and one queued behind it, when Stop all comes: the queued one is never sent, the
        // stop is sent again once the camera has answered the first, and the tab never says it got there.
        func ops() -> [(op: String, body: String)] { PretendONVIFCamera.with { PretendONVIFCamera.requests.map { ($0.operation, $0.body) } } }
        func token(_ n: Int) -> String { "<tptz:PresetToken>\(n)</tptz:PresetToken>" }
        await settled(1)
        PretendONVIFCamera.with { PretendONVIFCamera.slow["GotoPreset"] = 0.8 }
        let start = ops().count
        cues.run(camera: cam1.id, preset: 2, thenSwitch: false, after: nil, source: "Show")
        cues.run(camera: cam1.id, preset: 5, thenSwitch: false, after: nil, source: "Show")
        _ = await presetWait(2) { ops().dropFirst(start).contains { $0.op == "GotoPreset" } }
        CameraStopAll.run(source: "Show")
        await settled(2.5)
        PretendONVIFCamera.with { PretendONVIFCamera.slow = [:] }
        let after = Array(ops().dropFirst(start))
        let gotos = after.enumerated().filter { $0.element.op == "GotoPreset" }
        let stopsAfterGoto = gotos.first.map { g in after.dropFirst(g.offset + 1).filter { $0.op == "Stop" }.count } ?? 0
        check("showCameras.stopAll.queuedRecallDropped", gotos.count == 1 && gotos.first?.element.body.contains(token(2)) == true
              && !after.contains { $0.op == "GotoPreset" && $0.body.contains(token(5)) })
        check("showCameras.stopAll.stopResentAfterRecall", stopsAfterGoto >= 3
              && after.lastIndex(where: { $0.op == "Stop" }) ?? -1 > gotos.last?.offset ?? Int.max)
        check("showCameras.stopAll.neverSaysAt", actions.sentTo[cam1.id] == nil && !CameraShowWords.state(cam1).text.hasPrefix("At ")
              && !CameraShowWords.state(cam1).text.hasPrefix("Going"))

        // Letting go of a move by hand and recalling straight after: the let-go's second stop doesn't cut the recall
        // short, and the let-go doesn't drop the recall.
        CameraMotion.drive(cam1.id, pan: 1, tilt: 0)
        await settled(0.3)
        let beforeLetGo = ops().count
        CameraMotion.letGo(cam1.id)
        cues.run(camera: cam1.id, preset: 2, thenSwitch: false, after: nil, source: "Show")
        await settled(1.5)
        let tail = Array(ops().dropFirst(beforeLetGo))
        let lastGoto = tail.lastIndex { $0.op == "GotoPreset" }
        check("showCameras.letGoThenRecall", lastGoto != nil && !tail.dropFirst((lastGoto ?? 0) + 1).contains { $0.op == "Stop" }
              && actions.sentTo[cam1.id]?.slot == 2)

        // The words stop redrawing once they settle.
        let sentAt = actions.sentTo[cam1.id]?.at ?? Date()
        let settlesAt = CameraShowWords.settles(cam1, now: sentAt)
        check("showCameras.words.settle", settlesAt.map { CameraShowWords.redraws(until: $0, now: sentAt).last! > $0 } == true
              && CameraShowWords.settles(cam1) == nil
              && CameraShowWords.settles(cam1, now: Date().addingTimeInterval(120)) == nil)

        // Command-period while Ask Claude works stops Claude and the cameras; from the menu by key it also cancels a
        // text box being edited, and a click doesn't.
        final class Typing: NSTextView { var cancelled = 0; override func cancelOperation(_ sender: Any?) { cancelled += 1 } }
        let box = Typing(frame: .zero)
        let key = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command, timestamp: 0, windowNumber: 0, context: nil,
                                   characters: ".", charactersIgnoringModifiers: ".", isARepeat: false, keyCode: 47)
        let stopsBeforeKey = followStopped
        CameraStopAll.fromMenu(event: key, responder: box)
        CameraStopAll.fromMenu(event: nil, responder: box)
        check("showCameras.key.cancelsTyping", box.cancelled == 1 && followStopped == stopsBeforeKey + 2)
        CameraStopAll.withClaude()
        check("showCameras.key.withClaude", followStopped == stopsBeforeKey + 3 && AskClaude.shared.question == nil)

        // Camera control off: Stop all does nothing and says nothing.
        store.editShow { $0.cameraSettings.enabled = false }
        CameraStopAll.run(source: "Show")
        check("showCameras.stopAll.offDoesNothing", followStopped == stopsBeforeKey + 3)

        // MARK: Command-period

        check("showCameras.key.reserved", KeyMap.problem(KeyMap.Combo(key: ".", modifiers: .command), for: .timers)?.contains("Stop All Camera Movement") == true)
        check("showCameras.key.helpOff", !CameraStopAll.helpRows.contains { $0.0 == "Command Period" })
        await settled(0.5)
        check("showCameras.menu.offAbsent", menuItem(CameraStopAll.title) == nil && menuItem("Turn On Camera Control…") != nil)
        store.editShow { $0.cameraSettings.enabled = true }
        CustomKeys.refreshMenus()
        await settled(0.8)
        let item = menuItem(CameraStopAll.title)
        check("showCameras.menu.onCommandPeriod", item?.keyEquivalent == "." && item?.keyEquivalentModifierMask.intersection([.command, .shift, .option, .control]) == .command)
        check("showCameras.key.helpOn", CameraStopAll.helpRows.contains { $0.0 == "Command Period" } && HelpView.keyRows.contains { $0.0 == "Command Period" })
        cues.run(camera: cam1.id, preset: 2, thenSwitch: true, after: 5, source: "test")
        _ = await presetWait(3) { cues.pending[cam1.id] != nil }
        if let item, let menu = item.menu, let i = menu.items.firstIndex(of: item) { menu.performActionForItem(at: i) }
        await settled()
        check("showCameras.menu.stops", cues.pending.isEmpty && followStopped == stopsBeforeKey + 4)
    }
}
#endif
