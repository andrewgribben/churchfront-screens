// Development self-tests: compiled into debug builds only, never into a release.
#if DEBUG
import Foundation
import AppKit

/// The ONVIF camera engine against the pretend camera inside the app (no network), part of the bugfix suite:
/// a test copy never reaches a camera that isn't on this Mac; moves, stop, home, focus and presets send what the
/// cameras expect; a camera is never left moving; a preset in use is written over only when asked; a save counts
/// only once the camera lists it; and a camera that stops answering shows as not answering.
extension BugfixSelfTest {
    /// The camera checks on their own: CUESCREENS_CAMERASTEST=<report.json>. They are also part of BUGFIX.
    @MainActor static func camerasRunIfAsked() {
        guard let out = ProcessInfo.processInfo.environment["CUESCREENS_CAMERASTEST"] else { return }
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 1_000_000_000)
            var r: [String: Any] = [:]
            func check(_ name: String, _ ok: Bool) { r[name] = ok }
            await camerasEngine(check)
            cameraOnAirRules(check)
            r["failed"] = r.filter { ($0.value as? Bool) == false }.map(\.key).sorted()
            if let d = try? JSONSerialization.data(withJSONObject: r, options: [.prettyPrinted, .sortedKeys]) { try? d.write(to: URL(fileURLWithPath: out)) }
            NSApp.terminate(nil)
        }
    }

    static func camerasEngine(_ check: (String, Bool) -> Void) async {
        let real = "192.168.68.20"

        // The guard: a test copy talks only to this Mac unless the agreed switch is set; the installed app to anything.
        check("cameras.guard.testCopyRefusesRealCamera", !CameraAddressGuard.allows(host: real, testCopy: true, environment: [:]))
        check("cameras.guard.switchAllowsRealCamera", CameraAddressGuard.allows(host: real, testCopy: true, environment: [CameraAddressGuard.allowRealCamerasKey: "1"])
              && !CameraAddressGuard.allows(host: real, testCopy: true, environment: [CameraAddressGuard.allowRealCamerasKey: "yes"]))
        check("cameras.guard.installedAppAllows", CameraAddressGuard.allows(host: real, testCopy: false, environment: [:]))
        check("cameras.guard.thisMacAllowed", ["127.0.0.1", "localhost", "::1", "[::1]"].allSatisfy { CameraAddressGuard.allows(host: $0, testCopy: true, environment: [:]) }
              && !CameraAddressGuard.allows(host: "", testCopy: false, environment: [:]))
        check("cameras.guard.loopbackLiteralsOnly", ["127.0.0.1", "127.1.2.3", "::1", "0:0:0:0:0:0:0:1", "localhost", " LOCALHOST "].allSatisfy { CameraAddressGuard.isLoopbackLiteral($0) }
              && !["127.0.0.1.example.net", "127.evil.example", "127.0.0.1x", "localhost.example.net", "::2", "128.0.0.1", "127.0.0", "192.168.68.20"].contains { CameraAddressGuard.isLoopbackLiteral($0) }
              && !CameraAddressGuard.allows(host: "127.0.0.1.example.net", testCopy: true, environment: [:]))
        check("cameras.guard.selfTestIsTestCopy", TestCopy.isTestCopy && !CameraAddressGuard.allows(host: real))

        // Nothing at all reaches a real address from this (test) copy, through the client or the link.
        PretendONVIFCamera.reset()
        let refusedClient = ONVIFClient(host: real, port: 8080, credential: PretendONVIFCamera.login, configuration: PretendONVIFCamera.configuration())
        var refusal: ONVIFError?
        do { try await refusedClient.connect() } catch { refusal = error as? ONVIFError }
        check("cameras.guard.clientSendsNothing", refusal == .notThisMac(real) && PretendONVIFCamera.requestCount == 0)
        ONVIFLink.sessionConfiguration = { PretendONVIFCamera.configuration() }
        defer { ONVIFLink.sessionConfiguration = nil }
        let refusedLink = ONVIFLink(host: real, login: { PretendONVIFCamera.login })
        var problem: CameraProblem?
        refusedLink.onProblem = { problem = $0 }
        refusedLink.start()
        refusedLink.drive(pan: 1, tilt: 0)
        refusedLink.recall(1, nil)
        await camWait(0.5) { false }
        check("cameras.guard.linkSendsNothing", PretendONVIFCamera.requestCount == 0 && !refusedLink.isOnline
              && (problem?.description.contains("test copy") ?? false) && (problem?.description.contains(real) ?? false))
        refusedLink.stop()

        // XML from a camera is size-limited, and the login never carries the password.
        let big = Data(("<a>" + String(repeating: "x", count: ONVIFXML.maxBytes) + "</a>").utf8)
        let deep = Data((String(repeating: "<a>", count: 40) + String(repeating: "</a>", count: 40)).utf8)
        let many = Data(("<a>" + String(repeating: "<b/>", count: ONVIFXML.maxElements + 1) + "</a>").utf8)
        let bomb = Data(#"<?xml version="1.0"?><!DOCTYPE a [<!ENTITY x "xxxxxxxx">]><a>&x;&x;</a>"#.utf8)
        check("cameras.xml.limits", (try? ONVIFXML.parse(big)) == nil && (try? ONVIFXML.parse(deep)) == nil
              && (try? ONVIFXML.parse(many)) == nil && (try? ONVIFXML.parse(bomb)) == nil)
        check("cameras.soap.digest", ONVIFSOAP.passwordDigest(nonce: Data(0..<16), created: "2026-12-16T00:00:00.000Z", password: "secret") == "tr6GTTTWclAhzKpphd9J2XfWkQM=")
        let header = ONVIFSOAP.usernameToken(user: "a<b>&\"c'", password: "s3cret&<pw>", created: Date())
        check("cameras.soap.loginHeader", !header.contains("s3cret") && header.contains("<wsse:Username>a&lt;b&gt;&amp;&quot;c&apos;</wsse:Username>"))

        // The client: on this Mac, every service stays on the camera's own address, the password never goes out,
        // and a wrong login is reported as such.
        PretendONVIFCamera.reset()
        let client = ONVIFClient(host: "127.0.0.1", port: 8080, credential: PretendONVIFCamera.login, configuration: PretendONVIFCamera.configuration())
        let info = try? await client.connect()
        let presetList = (try? await client.presets(profile: "ProfileToken0")) ?? []
        check("cameras.client.connects", info?.model == "PTZCamera" && Set(presetList.map(\.token)) == ["1", "2", "3", "4", "5", "6", "7", "8", "33"])
        check("cameras.client.ownAddressOnly", PretendONVIFCamera.with { PretendONVIFCamera.requests.allSatisfy { $0.host == "127.0.0.1" } && !PretendONVIFCamera.requests.contains { $0.body.contains("pretend&") } })
        let wrong = ONVIFClient(host: "127.0.0.1", port: 8080, credential: ONVIFCredential(user: "operator", password: "wrong"), configuration: PretendONVIFCamera.configuration())
        var wrongError: ONVIFError?
        do { try await wrong.connect() } catch { wrongError = error as? ONVIFError }
        check("cameras.client.wrongLogin", wrongError == .notAuthorized)

        // A login never shows its password when printed, logged or dumped.
        let secret = ONVIFCredential(user: "operator", password: "s3cret-pw")
        var dumped = ""
        dump(secret, to: &dumped)
        check("cameras.credential.hidden", !"\(secret)".contains("s3cret") && !String(reflecting: secret).contains("s3cret")
              && !dumped.contains("s3cret") && "\(secret)".contains("operator"))

        // A redirect is never followed: nothing reaches the address it names, from a test copy or with the login.
        PretendONVIFCamera.reset()
        PretendONVIFCamera.with { PretendONVIFCamera.redirectTo = "http://\(real):8080/onvif/ptz_service" }
        let redirected = ONVIFClient(host: "127.0.0.1", port: 8080, credential: PretendONVIFCamera.login, configuration: PretendONVIFCamera.configuration())
        var redirectFailed = false
        do { try await redirected.connect() } catch { redirectFailed = true }
        check("cameras.client.noRedirects", redirectFailed && PretendONVIFCamera.requestCount > 0
              && PretendONVIFCamera.with { PretendONVIFCamera.requests.allSatisfy { $0.host == "127.0.0.1" } })

        // A reply is bounded while it arrives: one bigger than any ONVIF reply is given up at the limit, and one that
        // never ends is given up when the whole-reply time runs out.
        PretendONVIFCamera.reset()
        PretendONVIFCamera.with { PretendONVIFCamera.oversizedReply = true }
        var oversizedError: ONVIFError?
        do { try await client.connect() } catch { oversizedError = error as? ONVIFError }
        check("cameras.client.oversizedReply", oversizedError == .badReply("too big"))
        PretendONVIFCamera.reset()
        PretendONVIFCamera.with { PretendONVIFCamera.endlessReply = true }
        let endless = ONVIFClient(host: "127.0.0.1", port: 8080, credential: PretendONVIFCamera.login, configuration: PretendONVIFCamera.configuration(), replyLimit: 1.5)
        let endlessStart = Date()
        var endlessFailed = false
        do { try await endless.connect() } catch { endlessFailed = true }
        check("cameras.client.endlessReply", endlessFailed && Date().timeIntervalSince(endlessStart) < 6)
        PretendONVIFCamera.reset()

        // The link, connected to the pretend camera.
        func connectedLink(tokens: [String]? = nil) async -> ONVIFLink {
            if let tokens { PretendONVIFCamera.reset(presetTokens: tokens) } else { PretendONVIFCamera.reset() }
            let l = ONVIFLink(host: "127.0.0.1", login: { PretendONVIFCamera.login })
            l.start()
            await camWait(3) { l.isOnline && !l.presets.isEmpty }
            return l
        }
        var link = await connectedLink()
        check("cameras.link.online", link.isOnline && Set(link.presets.keys) == [1, 2, 3, 4, 5, 6, 7, 8, 33])

        // Moves go out with the two-second dead man's timeout and are renewed while held; letting go sends a stop
        // twice.
        link.drive(pan: 1, tilt: 0)
        await camWait(2.6) { false }
        let moves = PretendONVIFCamera.sent("ContinuousMove")
        check("cameras.move.sentWithDeadMan", !moves.isEmpty && moves.allSatisfy { $0.contains("<tptz:Timeout>PT2.0S</tptz:Timeout>") }
              && moves.first?.contains("<tt:PanTilt x=\"1.000\" y=\"0.000\"/>") == true)
        check("cameras.move.heldIsRenewed", moves.count >= 2)
        link.stopMoving()
        await camWait(1.5) { PretendONVIFCamera.sent("Stop").count >= 2 }
        check("cameras.stop.sentTwice", PretendONVIFCamera.sent("Stop").count >= 2)

        // Zoom. A zoom on its own goes without pan and tilt: the church's Tenveo cameras ignore a zoom sent with a
        // PanTilt of 0, 0. A pan keeps both axes in its request. Letting go sends a Stop of both, then a Stop of the
        // zoom alone (the Tenveo keeps zooming after a Stop of both).
        let zoomAlone = ONVIFClient.continuousMoveBody(profile: "P", pan: 0, tilt: 0, zoom: 0.2, timeout: 2)
        let panAndZoom = ONVIFClient.continuousMoveBody(profile: "P", pan: 0.3, tilt: 0, zoom: 0, timeout: 2)
        check("cameras.zoom.requestHasNoPanTilt", zoomAlone.contains("<tptz:Velocity><tt:Zoom x=\"0.200\"/></tptz:Velocity>")
              && !zoomAlone.contains("PanTilt"))
        check("cameras.zoom.panKeepsBothAxes", panAndZoom.contains("<tt:PanTilt x=\"0.300\" y=\"0.000\"/><tt:Zoom x=\"0.000\"/>"))
        let movesBeforeZoom = PretendONVIFCamera.sent("ContinuousMove").count
        let stopsBeforeZoom = PretendONVIFCamera.sent("Stop").count
        link.zoom(-0.2)
        await camWait(1) { PretendONVIFCamera.sent("ContinuousMove").count > movesBeforeZoom }
        let zoomMove = PretendONVIFCamera.sent("ContinuousMove").dropFirst(movesBeforeZoom).first ?? ""
        check("cameras.zoom.pressSendsZoomAlone", zoomMove.contains("<tptz:Velocity><tt:Zoom x=\"-0.200\"/></tptz:Velocity>"))
        link.zoom(0)
        await camWait(1.5) { PretendONVIFCamera.sent("Stop").count >= stopsBeforeZoom + 4 }
        let zoomStops = Array(PretendONVIFCamera.sent("Stop").dropFirst(stopsBeforeZoom))
        func isStop(_ b: String, panTilt: Bool, zoom: Bool) -> Bool {
            b.contains("<tptz:PanTilt>\(panTilt)</tptz:PanTilt><tptz:Zoom>\(zoom)</tptz:Zoom>")
        }
        check("cameras.zoom.releaseStopsZoomAlone", zoomStops.count >= 4
              && isStop(zoomStops[0], panTilt: true, zoom: true) && isStop(zoomStops[1], panTilt: false, zoom: true)
              && isStop(zoomStops[2], panTilt: true, zoom: true) && isStop(zoomStops[3], panTilt: false, zoom: true))
        // A zoom let go while a pan goes on: the zoom is stopped on its own before the pan's next move.
        link.drive(pan: 1, tilt: 0); link.zoom(0.5)
        await camWait(1) { PretendONVIFCamera.sent("ContinuousMove").contains { $0.contains("<tt:PanTilt x=\"1.000\" y=\"0.000\"/><tt:Zoom x=\"0.500\"/>") } }
        let before = PretendONVIFCamera.requests(after: 0).count
        link.zoom(0)
        await camWait(1) { PretendONVIFCamera.requests(after: before).contains { $0.operation == "ContinuousMove" } }
        let after = PretendONVIFCamera.requests(after: before).filter { $0.operation == "Stop" || $0.operation == "ContinuousMove" }
        check("cameras.zoom.letGoWhilePanning", after.count >= 2 && after[0].operation == "Stop" && isStop(after[0].body, panTilt: false, zoom: true)
              && after[1].operation == "ContinuousMove" && after[1].body.contains("<tt:PanTilt x=\"1.000\" y=\"0.000\"/><tt:Zoom x=\"0.000\"/>"))
        link.stopMoving()
        await camWait(1.5) { false }

        // A stop that doesn't get through is tried again.
        link.zoom(0.5)
        await camWait(1) { PretendONVIFCamera.sent("ContinuousMove").contains { $0.contains("<tt:Zoom x=\"0.500\"/>") } }
        let stopsBefore = PretendONVIFCamera.sent("Stop").count
        PretendONVIFCamera.with { PretendONVIFCamera.failsStop = true }
        link.stopMoving()
        await camWait(1.5) { PretendONVIFCamera.sent("Stop").count >= stopsBefore + 3 }
        check("cameras.stop.retried", PretendONVIFCamera.sent("Stop").count >= stopsBefore + 3)
        PretendONVIFCamera.with { PretendONVIFCamera.failsStop = false }

        // Home and preset recall.
        link.home()
        var recalled: CameraProblem?? = .none
        link.recall(33) { recalled = .some($0) }
        var missing: CameraProblem?? = .none
        link.recall(150) { missing = .some($0) }
        await camWait(2) { recalled != nil && missing != nil }
        check("cameras.home", !PretendONVIFCamera.sent("GotoHomePosition").isEmpty)
        check("cameras.recall", recalled == .some(nil) && PretendONVIFCamera.sent("GotoPreset").contains { $0.contains("<tptz:PresetToken>33</tptz:PresetToken>") })
        check("cameras.recall.missingReported", (missing ?? nil) != nil)

        // Saving: any slot; a slot in use only when replacing; the list is read back.
        func save(_ l: ONVIFLink, _ slot: Int, _ name: String, replacing: Bool = false) async -> Result<Int, CameraProblem>? {
            var r: Result<Int, CameraProblem>?
            l.savePreset(slot, name: name, replacing: replacing) { r = $0 }
            await camWait(3) { r != nil }
            return r
        }
        let setsBefore = PretendONVIFCamera.sent("SetPreset").count
        let taken = await save(link, 5, "Pulpit")
        check("cameras.save.slotInUseRefused", { if case .failure = taken { return true } else { return false } }()
              && PretendONVIFCamera.sent("SetPreset").count == setsBefore && PretendONVIFCamera.presetTokens.contains("5"))
        let saved = await save(link, 127, "Piano")
        check("cameras.save.anySlot", saved == .success(127) && link.presets[127] == "Piano"
              && PretendONVIFCamera.sent("SetPreset").last?.contains("<tptz:PresetToken>127</tptz:PresetToken>") == true)
        // Slots the cameras don't keep (128 and up, or below 0) are refused before anything is sent.
        let sentBefore = PretendONVIFCamera.requestCount
        let tooHigh = await save(link, 128, "Too high")
        let negative = await save(link, -1, "Negative")
        check("cameras.save.slotLimit", { if case .failure(let p) = tooHigh { return p.description.contains("0 to 127") } else { return false } }()
              && { if case .failure = negative { return true } else { return false } }() && PretendONVIFCamera.requestCount == sentBefore)
        let over = await save(link, 5, "Pulpit", replacing: true)
        check("cameras.save.replaceWhenAsked", over == .success(5) && link.presets[5] == "Pulpit"
              && PretendONVIFCamera.sent("SetPreset").last?.contains("<tptz:PresetToken>5</tptz:PresetToken>") == true)

        // A camera that takes a new preset and then doesn't list it: the save fails and that one slot is cleared.
        PretendONVIFCamera.with { PretendONVIFCamera.forgetsNewPresets = true }
        let forgotten = await save(link, 126, "Font")
        let removes = PretendONVIFCamera.sent("RemovePreset")
        check("cameras.save.readBack", { if case .failure(let p) = forgotten { return p.description.contains("doesn't list") } else { return false } }()
              && removes.count == 1 && removes[0].contains("<tptz:PresetToken>126</tptz:PresetToken>") && link.presets[126] == nil)
        PretendONVIFCamera.with { PretendONVIFCamera.forgetsNewPresets = false }

        // Delete, then the list read back.
        var deleted: CameraProblem?? = .none
        link.deletePreset(127) { deleted = .some($0) }
        await camWait(3) { deleted != nil }
        check("cameras.delete", deleted == .some(nil) && link.presets[127] == nil && !PretendONVIFCamera.presetTokens.contains("127"))
        var deleteMissing: CameraProblem?? = .none
        link.deletePreset(150) { deleteMissing = .some($0) }
        await camWait(1) { deleteMissing != nil }
        check("cameras.delete.missingRefused", (deleteMissing ?? nil) != nil && PretendONVIFCamera.sent("RemovePreset").count == 2)

        // A camera that keeps a preset under a token of its own: in another slot, it is removed and the save fails;
        // the same slot written another way ("060" for 60) counts as that slot.
        PretendONVIFCamera.with { PretendONVIFCamera.assignsToken = ["60": "61", "62": "062"] }
        let elsewhere = await save(link, 60, "Elsewhere")
        check("cameras.save.cameraTokenElsewhere", { if case .failure(let p) = elsewhere { return p.description.contains("61") } else { return false } }()
              && PretendONVIFCamera.sent("RemovePreset").last?.contains("<tptz:PresetToken>61</tptz:PresetToken>") == true
              && !PretendONVIFCamera.presetTokens.contains("61") && link.presets[61] == nil)
        let sameSlot = await save(link, 62, "Same slot")
        check("cameras.save.cameraTokenSameSlot", sameSlot == .success(62) && link.presets[62] == "Same slot")
        PretendONVIFCamera.with { PretendONVIFCamera.assignsToken = [:] }
        check("cameras.slots.leadingZero", ONVIFLink.numbered(["7", "07", "8"].map { ONVIFPreset(token: $0, name: $0) }, slotOffset: 0).mapValues(\.token) == [7: "7", 8: "8", 9: "07"]
              && ONVIFLink.slot(of: "07", slotOffset: 0) == 7)

        // Focus by hand turns autofocus off, then moves; letting go stops it. Focus once on manual goes back to manual.
        link.focus(0.5)
        await camWait(2) { !PretendONVIFCamera.sent("Move").isEmpty }
        check("cameras.focus.manual", PretendONVIFCamera.sent("SetImagingSettings").contains { $0.contains("MANUAL") }
              && PretendONVIFCamera.sent("Move").first?.contains("<tt:Speed>3.50</tt:Speed>") == true)
        link.focus(0)
        await camWait(1) { PretendONVIFCamera.sent("Stop").contains { $0.contains("<timg:Stop>") } }
        check("cameras.focus.stop", PretendONVIFCamera.sent("Stop").contains { $0.contains("<timg:Stop>") })
        link.autoFocus(true)
        await camWait(1) { PretendONVIFCamera.with { PretendONVIFCamera.autoFocus } }
        check("cameras.focus.auto", PretendONVIFCamera.with { PretendONVIFCamera.autoFocus })

        // The focus requests in the order the camera got them: "move" or "stop".
        func focusOrder() -> [String] {
            PretendONVIFCamera.with { PretendONVIFCamera.requests.compactMap { $0.body.contains("<timg:Move>") ? "move" : $0.body.contains("<timg:Stop>") ? "stop" : nil } }
        }
        func endsStopped(_ order: [String]) -> Bool {
            guard let lastMove = order.lastIndex(of: "move") else { return true }
            return order[(lastMove + 1)...].filter { $0 == "stop" }.count >= 2
        }
        // A quick tap on a camera on autofocus (three requests before the move): the stop still comes after the move.
        PretendONVIFCamera.with { PretendONVIFCamera.requests = []; PretendONVIFCamera.slow = ["GetImagingSettings": 0.3, "Move": 0.3] }
        link.focus(-0.5)
        link.focus(0)
        await camWait(3) { endsStopped(focusOrder()) && focusOrder().contains("move") }
        check("cameras.focus.tapEndsStopped", focusOrder().contains("move") && endsStopped(focusOrder()))
        PretendONVIFCamera.with { PretendONVIFCamera.slow = [:] }
        // A focus pull nobody renews stops by itself.
        ONVIFLink.focusDeadMan = 0.5
        PretendONVIFCamera.with { PretendONVIFCamera.requests = [] }
        link.focus(0.3)
        await camWait(3) { focusOrder().contains("move") && endsStopped(focusOrder()) }
        check("cameras.focus.deadMan", focusOrder().contains("move") && endsStopped(focusOrder()))
        ONVIFLink.focusDeadMan = 2
        // A focus stop that doesn't get through is tried again.
        PretendONVIFCamera.with { PretendONVIFCamera.requests = [] }
        link.focus(0.3)
        await camWait(1) { focusOrder().contains("move") }
        PretendONVIFCamera.with { PretendONVIFCamera.failsStop = true }
        link.focus(0)
        await camWait(2) { focusOrder().filter { $0 == "stop" }.count >= 3 }
        check("cameras.focus.stopRetried", focusOrder().filter { $0 == "stop" }.count >= 3)
        PretendONVIFCamera.with { PretendONVIFCamera.failsStop = false }
        await camWait(1) { false }

        // Stopping the link while it moves leaves the camera still.
        link.drive(pan: 0, tilt: -0.5)
        await camWait(1) { PretendONVIFCamera.sent("ContinuousMove").contains { $0.contains("y=\"-0.250\"") } }
        let stopsAtEnd = PretendONVIFCamera.sent("Stop").count
        link.stop()
        await camWait(1) { PretendONVIFCamera.sent("Stop").count > stopsAtEnd }
        check("cameras.link.stopLeavesStill", PretendONVIFCamera.sent("Stop").count > stopsAtEnd && !link.isOnline)

        // Joystick button 0 is slot 0; a token that isn't a number still gets a slot.
        link = await connectedLink(tokens: ["0", "1", "31", "home"])
        check("cameras.slots.zeroAndOthers", link.presets[0] == "0" && link.presets[31] == "31" && link.presets[32] == "home")
        check("cameras.slots.offset", ONVIFLink.numbered(["0", "1", "5"].map { ONVIFPreset(token: $0, name: $0) }, slotOffset: 1).mapValues(\.token) == [0: "1", 4: "5", 5: "0"])

        // The still-there check: a camera that stops answering shows as not answering.
        ONVIFLink.heartbeat = 0.3
        var states: [Bool] = []
        link.onState = { states.append($0) }
        PretendONVIFCamera.with { PretendONVIFCamera.silent = true }
        await camWait(4) { !link.isOnline }
        check("cameras.stillThere.goneShows", !link.isOnline && states.last == false)
        PretendONVIFCamera.with { PretendONVIFCamera.silent = false }
        link.stop()
        ONVIFLink.heartbeat = 5

        // A request on its way when the link stops or reconnects still finishes, with a plain failure: a save, a
        // delete, a recall and a list read never wait for ever.
        link = await connectedLink()
        PretendONVIFCamera.with { PretendONVIFCamera.slow = ["SetPreset": 0.8, "RemovePreset": 0.8, "GotoPreset": 0.8, "GetPresets": 0.8] }
        var savedAnswer: Result<PresetSlot, CameraProblem>?
        var deletedAnswer: CameraProblem?? = .none
        var recallAnswer: CameraProblem?? = .none
        var readAnswer: Result<[PresetSlot: String], CameraProblem>?
        link.savePreset(60, name: "Mid save", replacing: false) { savedAnswer = $0 }
        link.deletePreset(1) { deletedAnswer = .some($0) }
        link.recall(2) { recallAnswer = .some($0) }
        link.readPresets { readAnswer = $0 }
        await camWait(0.2) { false }
        link.start()                                   // reconnects, as after missed heartbeats or a new login
        await camWait(6) { savedAnswer != nil && deletedAnswer != nil && recallAnswer != nil && readAnswer != nil }
        func restarted(_ p: CameraProblem?) -> Bool { p?.description.contains("restarted") == true }
        check("cameras.restart.pendingFinish", savedAnswer != nil && deletedAnswer != nil && recallAnswer != nil && readAnswer != nil)
        // A save the camera finished and listed in its own read-back is a save; otherwise it says the link restarted.
        check("cameras.restart.plainFailure", { switch savedAnswer {
                case .failure(let p)?: return restarted(p)
                case .success(let n)?: return n == 60 && PretendONVIFCamera.presetTokens.contains("60")
                case nil: return false } }()
              && (restarted(deletedAnswer ?? nil) || (deletedAnswer == .some(nil) && !PretendONVIFCamera.presetTokens.contains("1")))
              && restarted(recallAnswer ?? nil)
              && { if case .failure(let p)? = readAnswer { return restarted(p) } else { return false } }())
        // And when it stops for good (camera removed, camera control off, quitting).
        await camWait(3) { link.isOnline }
        var stoppedAnswer: CameraProblem?? = .none
        link.recall(3) { stoppedAnswer = .some($0) }
        await camWait(0.2) { false }
        link.stop()
        await camWait(4) { stoppedAnswer != nil }
        check("cameras.stop.pendingFinish", restarted(stoppedAnswer ?? nil))
        PretendONVIFCamera.with { PretendONVIFCamera.slow = [:] }

        // Tracking speeds follow the measured curve.
        func degrees(_ v: Double) -> Double { ONVIFLink.fullSpeedDegrees * pow(v, ONVIFLink.speedCurve) }
        check("cameras.speedCurve", [0.05, 0.1, 0.2, 0.4, 1.0].allSatisfy { abs(ONVIFLink.velocity(degrees: degrees($0)) - $0) < 1e-9 && abs(ONVIFLink.velocity(degrees: -degrees($0)) + $0) < 1e-9 }
              && ONVIFLink.velocity(degrees: 0) == 0 && ONVIFLink.velocity(degrees: 10_000) == 1 && ONVIFLink.velocity(degrees: .infinity) == 0)
        PretendONVIFCamera.reset()

        // A camera hung upside down, and the camera screens' words (CameraUpsideDownSelfTest).
        await camerasUpsideDown(check)
        // Upside down never turns the camera's video input on the screens (CameraUpsideDownSelfTest).
        await videoInputUnturned(check)
        // Dragging and scrolling a camera's picture in Show (CameraPictureDriveSelfTest).
        await cameraPictureDrive(check)
    }

    /// Lets the main queue run (the link answers there) until `done` or the time is up.
    private static func camWait(_ seconds: Double, _ done: () -> Bool) async {
        let end = Date().addingTimeInterval(seconds)
        while Date() < end, !done() { try? await Task.sleep(nanoseconds: 20_000_000) }
    }
}
#endif
