// Development self-tests: compiled into debug builds only, never into a release.
#if DEBUG
import AppKit
import AVFoundation
import Foundation
import SwiftUI

/// Recording and streaming controls, part of the bugfix suite: the record and stream actions and the commands and
/// OSC addresses that make them, recording quality, record when streaming (with a stream that fails, against a
/// closed local port, never a real service), the schedule, the Presentation API's capture, and the connector.
/// Recordings go to a temporary folder and are deleted after.
extension BugfixSelfTest {
    /// CUESCREENS_RECORDINGTEST=<report.json>: these checks and the recordings folder's on their own, a quicker run than BUGFIX.
    @MainActor static func recordingRunIfAsked() {
        guard let out = ProcessInfo.processInfo.environment["CUESCREENS_RECORDINGTEST"] else { return }
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 1_000_000_000)
            var r: [String: Any] = [:]
            func check(_ name: String, _ ok: Bool) { r[name] = ok }
            recordingsFolder(check)
            await recordingControls(check)
            r["failed"] = r.filter { ($0.value as? Bool) == false }.map(\.key).sorted()
            if let d = try? JSONSerialization.data(withJSONObject: r, options: [.prettyPrinted, .sortedKeys]) { try? d.write(to: URL(fileURLWithPath: out)) }
            NSApp.terminate(nil)
        }
    }

    @MainActor static func recordingControls(_ check: (String, Bool) -> Void) async {
        let store = Store.shared, b = Broadcast.shared, live = Live.shared
        let fm = FileManager.default
        let originalShow = store.show
        let saved = (folder: LibraryLocation.chosenRecordings, withStream: b.recordWithStream, quality: b.recordQuality,
                     destination: b.destination, server: b.customServer, screen: b.screenID, audio: b.audioDeviceID, enabled: b.enabled)
        let tmp = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("cs-recording-\(UUID().uuidString)")
        try? fm.createDirectory(at: tmp, withIntermediateDirectories: true)
        let screen = ScreenConfig(name: "Stream recording test")
        store.editShow { $0.screens.append(screen) }
        LibraryLocation.setRecordings(tmp)
        b.screenID = screen.id
        b.audioDeviceID = nil
        b.enabled = false
        b.recordWithStream = false
        // The top bar's one button: every pairing of stream and recording shows as one state.
        typealias L = GoLiveControl.Look
        check("golive.one.idle", GoLiveControl.look(streaming: false, failed: false, recording: false) == L.idle)
        check("golive.one.live", GoLiveControl.look(streaming: true, failed: false, recording: false) == L.live)
        check("golive.one.recording", GoLiveControl.look(streaming: false, failed: false, recording: true) == L.recording)
        check("golive.one.both", GoLiveControl.look(streaming: true, failed: false, recording: true) == L.liveRecording)
        check("golive.one.failed", GoLiveControl.look(streaming: false, failed: true, recording: false) == L.failed(recording: false))
        check("golive.one.failedRecording", GoLiveControl.look(streaming: false, failed: true, recording: true) == L.failed(recording: true))
        // A failure left over from an earlier stream doesn't hide a new one going live.
        check("golive.one.liveAfterFailure", GoLiveControl.look(streaming: true, failed: true, recording: false) == L.live)
        // In a top bar too narrow for everything (900, below the window's smallest, so it overflows whatever the
        // library shows), neither end runs off the window: the broadcast button and Settings stay whole and only the
        // middle gives way.
        // Draws a view off screen at a size, as the snapshot does.
        func draw<V: View>(_ v: V, _ size: CGSize) async -> NSBitmapImageRep? {
            let w = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless], backing: .buffered, defer: false)
            w.isReleasedWhenClosed = false
            w.appearance = NSAppearance(named: .darkAqua)
            w.contentView = NSHostingView(rootView: v.frame(width: size.width, height: size.height).background(Signal.chrome).preferredColorScheme(.dark))
            w.contentView?.layoutSubtreeIfNeeded()
            await wait(0.4)
            defer { w.close() }
            guard let cv = w.contentView, let rep = cv.bitmapImageRepForCachingDisplay(in: cv.bounds) else { return nil }
            cv.cacheDisplay(in: cv.bounds, to: rep)
            return rep
        }
        // True when a region (in points, top-left origin) of one drawing matches a region of another pixel for pixel.
        func same(_ a: NSBitmapImageRep, _ ax: CGFloat, _ ay: CGFloat, _ b: NSBitmapImageRep, _ bx: CGFloat, _ by: CGFloat, _ w: CGFloat, _ h: CGFloat) -> Bool {
            let k = CGFloat(a.pixelsWide) / a.size.width
            guard k == CGFloat(b.pixelsWide) / b.size.width else { return false }
            for y in stride(from: 0, to: Int(h * k), by: 1) {
                for x in stride(from: 0, to: Int(w * k), by: 1) {
                    guard let p = a.colorAt(x: Int(ax * k) + x, y: Int(ay * k) + y), let q = b.colorAt(x: Int(bx * k) + x, y: Int(by * k) + y) else { return false }
                    if abs(p.redComponent - q.redComponent) + abs(p.greenComponent - q.greenComponent) + abs(p.blueComponent - q.blueComponent) > 0.05 { return false }
                }
            }
            return true
        }
        let buttonSize = NSHostingView(rootView: GoLiveControl()).fittingSize
        if let button = await draw(GoLiveControl(), buttonSize),
           let narrow = await draw(Toolbar(), CGSize(width: 900, height: 48)),
           let wide = await draw(Toolbar(), CGSize(width: 2000, height: 48)) {
            // The broadcast button sits whole at the left end, 12 in, centred in the bar.
            check("golive.bar.narrow.buttonShows", same(button, 0, 0, narrow, 12, (48 - buttonSize.height) / 2, buttonSize.width, buttonSize.height))
            // Settings, at the right end, is where it is in a wide window.
            check("golive.bar.narrow.settingsShows", same(wide, 2000 - 40, 0, narrow, 900 - 40, 0, 40, 48))
        } else {
            check("golive.bar.narrow.drawn", false)
        }

        let sched = RecordingScheduler.shared
        sched.stop()                       // the checks below tick it by hand
        defer {
            sched.start()
            if b.streaming { b.stopStreaming() }
            if b.recording { b.stopRecording() }
            b.clearStreamFailure()
            if let f = saved.folder { UserDefaults.standard.set(f, forKey: LibraryLocation.recordingsKey) } else { LibraryLocation.setRecordings(nil) }
            b.recordWithStream = saved.withStream; b.recordQuality = saved.quality
            b.destination = saved.destination; b.customServer = saved.server; b.screenID = saved.screen; b.audioDeviceID = saved.audio
            b.enabled = saved.enabled
            store.editShow { $0 = originalShow }
            RecordingScheduler.shared.forget()
        }
        func wait(_ seconds: Double) async { try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000)) }
        func until(_ seconds: Double, _ ok: () -> Bool) async -> Bool {
            for _ in 0..<Int(seconds * 10) { if ok() { return true }; await wait(0.1) }
            return ok()
        }

        // Commands and OSC addresses.
        let P = CommandParser.parse
        check("rec.parseOn", P("record on") == [.record(true)] && P("record") == [.record(true)] && P("rec 1") == [.record(true)]
              && P("start recording") == [.record(true)] && P("Record Start") == [.record(true)])
        check("rec.parseOff", P("record off") == [.record(false)] && P("stop recording") == [.record(false)] && P("rec stop") == [.record(false)])
        check("rec.parseToggle", P("record toggle") == [.record(nil)] && P("toggle recording") == [.record(nil)])
        check("rec.parseStream", P("stream start") == [.stream(true)] && P("go live") == [.stream(true)] && P("stream stop") == [.stream(false)]
              && P("end stream") == [.stream(false)] && P("stream toggle") == [.stream(nil)] && P("stream start 1") == [.stream(true)])
        let modeBefore = UIState.shared.mode
        _ = P("stream toggle 1")
        await wait(0.1)
        check("rec.streamCommandKeepsMode", UIState.shared.mode == modeBefore && !b.enabled)
        func osc(_ address: String, _ args: [OSCArg] = []) -> [Action] {
            NetworkControl.oscCommands(OSCMessage(address: address, args: args)).lazy.map(P).first { !$0.isEmpty } ?? []
        }
        check("rec.osc", osc("/record/on") == [.record(true)] && osc("/record/off") == [.record(false)] && osc("/record/toggle") == [.record(nil)]
              && osc("/record/on", [.int(1)]) == [.record(true)] && osc("/stream/toggle") == [.stream(nil)] && osc("/stream/start", [.int(1)]) == [.stream(true)]
              && osc("/cuescreens/record/stop") == [.record(false)])
        let presentations = store.presentations.count
        check("rec.goesLive", CommandParser.goesLive("go live") && CommandParser.goesLive("stream toggle") && CommandParser.goesLive("start stream")
              && !CommandParser.goesLive("stream stop") && !CommandParser.goesLive("record on") && !CommandParser.goesLive("bible John 3:16")
              && !CommandParser.goesLive("go to live") && store.presentations.count == presentations)

        // The actions as stored, and what Claude adding one needs a yes for.
        let actions: [Action] = [.record(true), .record(false), .record(nil), .stream(true), .stream(nil)]
        let round = (try? JSONDecoder().decode([Action].self, from: JSONEncoder().encode(actions))) ?? []
        check("rec.actionCodable", round == actions)
        check("rec.streamSendsOff", Action.stream(true).destination != nil && Action.stream(nil).destination != nil
              && Action.stream(false).destination == nil && Action.record(true).destination == nil)
        check("rec.titles", Action.record(true).title == "Start recording" && Action.stream(true).title == "Go live" && Action.record(nil).category == .broadcast)

        // The schedule's arithmetic.
        let cal = Calendar.current
        var r = ScheduledRecording(weekday: 1, hour: 10, minute: 25, minutes: 90)
        check("rec.lengthMinutes", r.length == 90)
        r.stopsAtTime = true; r.stopHour = 11; r.stopMinute = 45
        check("rec.lengthUntil", r.length == 80 && r.text == "Sunday 10:25 to 11:45")
        check("rec.lengthOvernight", ScheduledRecording(hour: 23, minute: 0, stopsAtTime: true, stopHour: 1, stopMinute: 0).length == 120)
        let sunday = cal.nextDate(after: Date(), matching: DateComponents(hour: 10, minute: 30, weekday: 1), matchingPolicy: .nextTime)!
        r = ScheduledRecording(weekday: 1, hour: 10, minute: 25, minutes: 90)
        let occ = r.occurrence(at: sunday)
        check("rec.occurrence", occ.map { cal.component(.minute, from: $0.start) == 25 && $0.stop.timeIntervalSince($0.start) == 90 * 60 } ?? false
              && r.occurrence(at: sunday.addingTimeInterval(-10 * 60)) == nil && r.occurrence(at: sunday.addingTimeInterval(90 * 60)) == nil)
        let decoded = try? JSONDecoder().decode(ScheduledRecording.self, from: Data(#"{"weekday": 9, "hour": 30, "minutes": 0}"#.utf8))
        check("rec.decodeClamps", decoded?.weekday == 7 && decoded?.hour == 23 && decoded?.minutes == 1 && decoded?.enabled == true)
        let services = [ServiceTime(weekday: 1, hour: 10, minute: 30), ServiceTime(weekday: 1, hour: 0, minute: 2)]
        let fromServices = ScheduledRecording.adding(forServices: services, to: [])
        check("rec.fromServiceTimes", fromServices.count == 2 && fromServices[0].weekday == 1 && fromServices[0].hour == 10 && fromServices[0].minute == 25
              && fromServices[0].length == 90 && fromServices[1].weekday == 7 && fromServices[1].hour == 23 && fromServices[1].minute == 57
              && ScheduledRecording.adding(forServices: services, to: fromServices).count == 2)
        check("rec.qualityNames", Broadcast.RecordQuality.named("medium") == .standard && Broadcast.RecordQuality.named("small") == .low
              && Broadcast.RecordQuality.named("HIGH") == .high && Broadcast.RecordQuality.low.height == 720 && Broadcast.RecordQuality.high.kbps > Broadcast.RecordQuality.standard.kbps)
        check("rec.driveMovies", LibraryLocation.driveMovies(for: URL(fileURLWithPath: NSHomeDirectory() + "/Documents/Churchfront Screens")) == nil
              && LibraryLocation.driveMovies(for: URL(fileURLWithPath: "/Volumes/No Such Drive \(UUID().uuidString)/Library")) == nil
              && (!fm.fileExists(atPath: "/Volumes/External/Movies")
                  || LibraryLocation.driveMovies(for: URL(fileURLWithPath: "/Volumes/External/Churchfront Screens"))?.path == "/Volumes/External/Movies"))

        // A recording at each size, from an action.
        func recorded(_ q: Broadcast.RecordQuality) async -> (CGSize, Double)? {
            b.recordQuality = q
            live.perform(.record(true), source: "self-test")
            guard b.recording, let url = b.recordingURL else { return nil }
            await wait(1.5)
            live.perform(.record(false), source: "self-test")
            guard await until(5, { (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize).map { $0 > 0 } == true }) else { return nil }
            await wait(0.5)
            let asset = AVURLAsset(url: url)
            guard let track = try? await asset.loadTracks(withMediaType: .video).first,
                  let size = try? await track.load(.naturalSize), let rate = try? await track.load(.estimatedDataRate) else { return nil }
            return (size, Double(rate))
        }
        let small = await recorded(.low)
        check("rec.smallIs720p", small?.0 == CGSize(width: 1280, height: 720))
        check("rec.recordingStopped", !b.recording && b.recordingStarter == nil)
        let full = await recorded(.standard)
        check("rec.standardIs1080p", full?.0 == CGSize(width: 1920, height: 1080))
        check("rec.inChosenFolder", ((try? fm.contentsOfDirectory(atPath: tmp.path)) ?? []).filter { $0.hasSuffix(".mov") }.count == 2)
        // Started in the same second as the last: a second file, not a failure.
        try? b.startRecording(ask: false); let first = b.recordingURL; b.stopRecording()
        try? b.startRecording(ask: false); let second = b.recordingURL; b.stopRecording()
        check("rec.sameSecondNames", first != nil && second != nil && first != second)
        // Quitting finishes the file before the app goes, so it plays.
        try? b.startRecording(ask: false)
        let quitURL = b.recordingURL
        await wait(1.2)
        b.finishForQuit()
        var quitDuration: Double? = nil
        if let quitURL { quitDuration = try? await AVURLAsset(url: quitURL).load(.duration).seconds }
        check("rec.quitFinishesFile", !b.recording && (quitDuration ?? 0) > 0.5)
        live.perform(.record(nil), source: "self-test")
        let toggledOn = b.recording && b.recordingStarter == .operatorOrControl
        live.perform(.record(nil), source: "self-test")
        check("rec.toggle", toggledOn && !b.recording)

        // Record when streaming. The stream goes to a closed port on this Mac, so ffmpeg fails at once.
        if Broadcast.ffmpeg != nil {
            b.destination = .custom
            b.customServer = "rtmp://127.0.0.1:9/selftest"
            b.recordWithStream = true
            try? b.startStreaming()
            check("rec.withStreamStarts", b.streaming && b.recording && b.recordingStarter == .stream)
            b.stopStreaming()
            check("rec.withStreamStops", !b.streaming && !b.recording && b.streamFailure == nil)

            try? b.startRecording(ask: false)
            try? b.startStreaming()
            check("rec.runningLeftAlone", b.streaming && b.recording && b.recordingStarter == .operatorOrControl)
            b.stopStreaming()
            check("rec.runningGoesOn", !b.streaming && b.recording)
            b.stopRecording()

            try? b.startStreaming()
            let failed = await until(8) { !b.streaming }
            check("rec.streamFailure", failed && b.streamFailure?.hasPrefix("The stream server refused the connection.") == true)
            check("rec.readableFailure", Broadcast.readableFailure("[out#0/flv @ 0x1] Error muxing a packet\n[out#0/flv @ 0x1] Error writing trailer: Broken pipe")
                  == "The connection to the stream server dropped. (Error muxing a packet)" && Broadcast.readableFailure("") == "ffmpeg stopped.")
            check("rec.failureKeepsRecording", b.recording && b.recordingStarter == .stream)
            let apiFailed = PresentationAPI.statusValue("capture/status") as? [String: Any]
            check("rec.apiActiveWhileRecording", apiFailed?["status"] as? String == "active")
            b.clearStreamFailure()
            check("rec.dismissKeepsRecording", b.streamFailure == nil && b.recording)
            b.stopRecording()
            try? b.startStreaming()
            _ = await until(8) { !b.streaming }
            live.perform(.stream(false), source: "self-test")
            check("rec.endAfterFailure", b.streamFailure == nil && !b.recording)
            b.recordWithStream = false
            try? b.startStreaming()
            check("rec.offDoesntRecord", b.streaming && !b.recording)
            b.stopStreaming()
        } else {
            check("rec.ffmpegForStreamChecks", false)
        }

        // The schedule: starts once, stops at its time, leaves a recording it didn't start alone.
        sched.forget()
        let now = Date()
        let c = cal.dateComponents([.weekday, .hour, .minute], from: now.addingTimeInterval(-60))
        let due = ScheduledRecording(weekday: c.weekday!, hour: c.hour!, minute: c.minute!, minutes: 3)
        sched.tick(now: now, schedule: [ScheduledRecording(enabled: false, weekday: due.weekday, hour: due.hour, minute: due.minute, minutes: 3)])
        check("rec.scheduleDisabled", !b.recording)
        sched.tick(now: now, schedule: [due])
        let stopAt = b.recordingStopsAt
        check("rec.scheduleStarts", b.recording && b.recordingStarter == .schedule && stopAt != nil && stopAt! > now)
        check("rec.clockShowsRecording", ClockModel.items(now: now).contains { $0.id == "recording" && $0.kind == .recording })
        b.stopRecording()
        sched.tick(now: now.addingTimeInterval(5), schedule: [due])
        check("rec.scheduleOnce", !b.recording)
        sched.forget()
        try? b.startRecording(ask: false)
        sched.tick(now: now, schedule: [due])
        check("rec.scheduleLeavesRunning", b.recording && b.recordingStarter == .operatorOrControl)
        sched.tick(now: (stopAt ?? now).addingTimeInterval(1), schedule: [due])
        check("rec.scheduleDoesntStopOthers", b.recording)
        b.stopRecording()
        sched.forget()
        sched.tick(now: now, schedule: [due])
        sched.tick(now: (stopAt ?? now).addingTimeInterval(1), schedule: [due])
        check("rec.scheduleStops", !b.recording)
        store.editShow { $0.recordSchedule = [ScheduledRecording(weekday: cal.component(.weekday, from: now.addingTimeInterval(3600)),
                                                                   hour: cal.component(.hour, from: now.addingTimeInterval(3600)), minute: 0)] }
        check("rec.clockShowsNext", ClockModel.items(now: now).contains { $0.id == "recordSchedule" && $0.group == .next })

        // The Presentation API's capture is the recording.
        func api(_ path: String) -> HTTPResponse { PresentationAPI.serve(HTTPRequest(method: "GET", path: path, query: [:], headers: [:], body: Data())) }
        let started = api("/v1/capture/start")
        let active = (try? JSONSerialization.jsonObject(with: api("/v1/capture/status").body)) as? [String: Any]
        check("rec.apiStart", started.status == 204 && b.recording && active?["status"] as? String == "active")
        let stopped = api("/v1/capture/stop")
        let inactive = (try? JSONSerialization.jsonObject(with: api("/v1/capture/status").body)) as? [String: Any]
        check("rec.apiStop", stopped.status == 204 && !b.recording && inactive?["status"] as? String == "inactive")
        check("rec.apiOther", api("/v1/capture/settings").status == 404 && !b.streaming)
        LibraryLocation.setRecordings(tmp.appendingPathComponent("Unplugged/Recordings"))
        _ = api("/v1/capture/start")
        let failedStatus = (try? JSONSerialization.jsonObject(with: api("/v1/capture/status").body)) as? [String: Any]
        check("rec.apiError", !b.recording && failedStatus?["status"] as? String == "error" && b.recordFailure != nil)
        LibraryLocation.setRecordings(tmp)

        // The connector: settings, the broadcast tool and the live tool.
        let yes: (String) async -> Bool = { _ in true }
        let no: (String) async -> Bool = { _ in false }
        _ = await AssistantTools.run("set_object", ["kind": "setting", "id": "recording", "object": ["value": ["recordWithStream": true, "quality": "Small"]]], confirm: yes)
        check("rec.toolSettingSet", b.recordWithStream && b.recordQuality == .low)
        let got = await AssistantTools.run("get_object", ["kind": "setting", "id": "recording"], confirm: yes)
        check("rec.toolSettingGet", got.text.contains("\"recordWithStream\":true") && got.text.contains(tmp.lastPathComponent))
        let tool = await AssistantTools.run("broadcast", ["action": "status", "record_quality": "High", "record_with_stream": false,
                                                         "schedule": [["weekday": "Sunday", "time": "10:25", "until": "11:45"], ["weekday": 4, "time": "19:00", "minutes": 60]]], confirm: yes)
        let sch = store.show.recordSchedule
        check("rec.toolSchedule", !tool.isError && sch.count == 2 && sch[0].text == "Sunday 10:25 to 11:45" && sch[1].weekday == 4 && sch[1].length == 60
              && b.recordQuality == .high && !b.recordWithStream && tool.text.contains("next_scheduled_recording"))
        let bad = await AssistantTools.run("broadcast", ["schedule": [["weekday": "Funday", "time": "10:25"]]], confirm: yes)
        check("rec.toolScheduleBad", bad.isError && store.show.recordSchedule.count == 2)
        _ = await AssistantTools.run("set_object", ["kind": "setting", "id": "recordSchedule", "object": ["value": [["weekday": 1, "hour": 9, "minute": 0, "minutes": 45]]]], confirm: yes)
        check("rec.objectSchedule", store.show.recordSchedule.count == 1 && store.show.recordSchedule[0].length == 45)
        store.editShow { $0.serviceTimes = [ServiceTime(weekday: 1, hour: 10, minute: 30)] }
        _ = await AssistantTools.run("broadcast", ["schedule_from_service_times": true], confirm: yes)
        check("rec.toolFromServices", store.show.recordSchedule.contains { $0.hour == 10 && $0.minute == 25 } && store.show.recordSchedule.count == 2)
        let rec = await AssistantTools.run("live", ["command": "record on"], confirm: no)
        let recOn = b.recording
        _ = await AssistantTools.run("broadcast", ["action": "record_toggle"], confirm: yes)
        check("rec.toolRecord", !rec.isError && recOn && !b.recording)
        let refused = await AssistantTools.run("live", ["command": "go live"], confirm: no)
        check("rec.toolAsksToGoLive", !b.streaming && refused.text.contains("said no"))
        let toggleRefused = await AssistantTools.run("broadcast", ["action": "stream_start"], confirm: no)
        check("rec.toolStreamAsks", !b.streaming && toggleRefused.text.contains("said no"))

        // Claude adding a slide action that goes live needs a yes; one that records doesn't.
        let p = Presentation(name: "Recording action test", kind: .announcement, groups: [SlideGroup(name: "A", color: .white, slides: [.text("One")])])
        store.update(p)
        func firstActions() -> [Action] { store.presentation(p.id)?.ordered().first?.slide.actions ?? [] }
        _ = await AssistantTools.run("slide_actions", ["presentation": p.name, "slide": 1, "add": ["record on"]], confirm: no)
        let keptRecord = firstActions().contains(.record(true))
        _ = await AssistantTools.run("slide_actions", ["presentation": p.name, "slide": 1, "add": ["go live"]], confirm: no)
        let refusedStream = !firstActions().contains(.stream(true)) && keptRecord
        check("rec.slideActionRecord", keptRecord)
        check("rec.slideActionStreamAsks", refusedStream)
        store.delete(p.id)

        for f in (try? fm.contentsOfDirectory(at: tmp, includingPropertiesForKeys: nil)) ?? [] { try? fm.removeItem(at: f) }
        try? fm.removeItem(at: tmp)
    }
}
#endif
