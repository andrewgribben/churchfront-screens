// Development self-tests: compiled into debug builds only, never into a release.
#if DEBUG
import AppKit
import AVFoundation
import Foundation
import SwiftUI

/// The top bar's broadcast button, recording quality, record when streaming, and recording and the stream as
/// actions, commands, OSC addresses and the Presentation API's capture, and going live by the clock, part of the
/// bugfix suite. Streams
/// go to a closed port on this Mac and fail at once; never a real service. Recordings go to a temporary folder and
/// are deleted after.
extension BugfixSelfTest {
    @MainActor static func recordingControls(_ check: (String, Bool) -> Void) async {
        let store = Store.shared, b = Broadcast.shared
        let fm = FileManager.default
        let saved = (folder: LibraryLocation.chosenRecordings, withStream: b.recordWithStream, quality: b.recordQuality,
                     destination: b.destination, server: b.customServer, screen: b.screenID, audio: b.audioDeviceID, enabled: b.enabled)
        let tmp = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("cs-recording-\(UUID().uuidString)")
        try? fm.createDirectory(at: tmp, withIntermediateDirectories: true)
        let originalShow = store.show
        let screen = ScreenConfig(name: "Stream recording test")
        store.editShow { $0.screens.append(screen) }
        LibraryLocation.setRecordings(tmp)
        b.screenID = screen.id
        b.audioDeviceID = nil
        b.enabled = false
        b.recordWithStream = false
        let sched = GoLiveScheduler.shared
        sched.stop()                       // the checks below tick it by hand
        sched.forget()
        let savedKeyLookup = b.keyLookup
        b.keyLookup = { _ in nil }         // never this Mac's real stream keys
        defer {
            if b.streaming { b.stopStreaming() }
            if b.recording { b.stopRecording() }
            b.clearStreamFailure()
            if let f = saved.folder { UserDefaults.standard.set(f, forKey: LibraryLocation.recordingsKey) } else { LibraryLocation.setRecordings(nil) }
            b.recordWithStream = saved.withStream; b.recordQuality = saved.quality
            b.destination = saved.destination; b.customServer = saved.server; b.screenID = saved.screen; b.audioDeviceID = saved.audio
            b.enabled = saved.enabled
            b.keyLookup = savedKeyLookup
            store.editShow { $0 = originalShow }
            sched.forget()
            sched.start()
            try? fm.removeItem(at: tmp)
        }
        func wait(_ seconds: Double) async { try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000)) }
        func until(_ seconds: Double, _ ok: () -> Bool) async -> Bool {
            for _ in 0..<Int(seconds * 10) { if ok() { return true }; await wait(0.1) }
            return ok()
        }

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

        // In a top bar too narrow for everything (900, below the window's smallest), neither end runs off the window:
        // the broadcast button and Settings stay whole and only the middle gives way.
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
            check("golive.bar.narrow.buttonShows", same(button, 0, 0, narrow, 12, (48 - buttonSize.height) / 2, buttonSize.width, buttonSize.height))
            check("golive.bar.narrow.settingsShows", same(wide, 2000 - 40, 0, narrow, 900 - 40, 0, 40, 48))
        } else {
            check("golive.bar.narrow.drawn", false)
        }

        // The go-live schedule's arithmetic.
        let cal = Calendar.current
        var r = ScheduledGoLive(weekday: 1, hour: 10, minute: 25, minutes: 90)
        check("golive.sched.lengthMinutes", r.length == 90)
        r.endsAtTime = true; r.endHour = 11; r.endMinute = 45
        check("golive.sched.lengthUntil", r.length == 80 && r.text == "Sunday 10:25 to 11:45")
        check("golive.sched.lengthOvernight", ScheduledGoLive(hour: 23, minute: 0, endsAtTime: true, endHour: 1, endMinute: 0).length == 120)
        let sunday = cal.nextDate(after: Date(), matching: DateComponents(hour: 10, minute: 30, weekday: 1), matchingPolicy: .nextTime)!
        r = ScheduledGoLive(weekday: 1, hour: 10, minute: 25, minutes: 90)
        let occ = r.occurrence(at: sunday)
        check("golive.sched.occurrence", occ.map { cal.component(.minute, from: $0.start) == 25 && $0.end.timeIntervalSince($0.start) == 90 * 60 } ?? false
              && r.occurrence(at: sunday.addingTimeInterval(-10 * 60)) == nil && r.occurrence(at: sunday.addingTimeInterval(90 * 60)) == nil)
        let decoded = try? JSONDecoder().decode(GoLiveSchedule.self, from: Data(#"{"warningMinutes": 99, "entries": [{"weekday": 9, "hour": 30, "minutes": 0}]}"#.utf8))
        check("golive.sched.decodeClamps", decoded?.warningMinutes == 15 && decoded?.entries.first?.weekday == 7 && decoded?.entries.first?.hour == 23
              && decoded?.entries.first?.minutes == 1 && decoded?.entries.first?.enabled == true)
        check("golive.sched.defaultWarning", (try? JSONDecoder().decode(GoLiveSchedule.self, from: Data("{}".utf8)))?.warningMinutes == 2)
        let services = [ServiceTime(weekday: 1, hour: 10, minute: 30), ServiceTime(weekday: 1, hour: 0, minute: 2)]
        let fromServices = ScheduledGoLive.adding(forServices: services, to: [])
        check("golive.sched.fromServiceTimes", fromServices.count == 2 && fromServices[0].weekday == 1 && fromServices[0].hour == 10 && fromServices[0].minute == 25
              && fromServices[0].length == 90 && fromServices[1].weekday == 7 && fromServices[1].hour == 23 && fromServices[1].minute == 57
              && ScheduledGoLive.adding(forServices: services, to: fromServices).count == 2)
        check("golive.one.countdown", GoLiveControl.look(streaming: false, failed: false, recording: false, countdown: true) == L.countdown(recording: false)
              && GoLiveControl.look(streaming: false, failed: false, recording: true, countdown: true) == L.countdown(recording: true)
              && GoLiveControl.look(streaming: true, failed: false, recording: false, countdown: true) == L.live
              && GoLiveControl.countdown(to: Date(timeIntervalSince1970: 105), now: Date(timeIntervalSince1970: 0)) == "1:45")
        check("rec.qualityNames", Broadcast.RecordQuality.named("medium") == .standard && Broadcast.RecordQuality.named("small") == .low
              && Broadcast.RecordQuality.named("HIGH") == .high && Broadcast.RecordQuality.low.height == 720 && Broadcast.RecordQuality.high.kbps > Broadcast.RecordQuality.standard.kbps)

        // A recording at each size.
        func recorded(_ q: Broadcast.RecordQuality) async -> (CGSize, Double)? {
            b.recordQuality = q
            try? b.startRecording(ask: false)
            guard b.recording, let url = b.recordingURL else { return nil }
            await wait(1.5)
            b.stopRecording()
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
        await wait(1.1)                    // a new second, so the next file has its own name
        let full = await recorded(.standard)
        check("rec.standardIs1080p", full?.0 == CGSize(width: 1920, height: 1080))
        check("rec.inChosenFolder", ((try? fm.contentsOfDirectory(atPath: tmp.path)) ?? []).filter { $0.hasSuffix(".mov") }.count == 2)
        // Quitting finishes the file before the app goes, so it plays.
        await wait(1.1)
        try? b.startRecording(ask: false)
        let quitURL = b.recordingURL
        await wait(1.2)
        b.finishForQuit()
        var quitDuration: Double? = nil
        if let quitURL { quitDuration = try? await AVURLAsset(url: quitURL).load(.duration).seconds }
        check("rec.quitFinishesFile", !b.recording && (quitDuration ?? 0) > 0.5)
        // The connector: settings, and record_toggle.
        _ = try? BroadcastTools.run(["action": "status", "record_with_stream": true, "record_quality": "small"])
        let setOK = b.recordWithStream && b.recordQuality == .low
        let text = (try? BroadcastTools.run(["action": "status", "record_with_stream": false, "record_quality": "Standard"]))?.text ?? ""
        let status = (try? JSONSerialization.jsonObject(with: Data(text.utf8))) as? [String: Any]
        check("rec.toolSettingSet", setOK && !b.recordWithStream && b.recordQuality == .standard)
        check("rec.toolSettingGet", status?["record_with_stream"] as? Bool == false && (status?["record_quality"] as? String)?.hasPrefix("Standard") == true
              && (try? BroadcastTools.run(["action": "status", "record_quality": "enormous"])) == nil)
        await wait(1.1)
        _ = try? BroadcastTools.run(["action": "record_toggle"])
        let toggledOn = b.recording && b.recordingStarter == .operatorOrControl
        _ = try? BroadcastTools.run(["action": "record_toggle"])
        check("rec.toggle", toggledOn && !b.recording)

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
        check("rec.streamCommandKeepsMode", UIState.shared.mode == modeBefore && !b.streaming)
        func osc(_ address: String, _ args: [OSCArg] = []) -> [Action] {
            NetworkControl.oscCommands(OSCMessage(address: address, args: args)).lazy.map(P).first { !$0.isEmpty } ?? []
        }
        check("rec.osc", osc("/record/on") == [.record(true)] && osc("/record/off") == [.record(false)] && osc("/record/toggle") == [.record(nil)]
              && osc("/record/on", [.int(1)]) == [.record(true)] && osc("/stream/toggle") == [.stream(nil)] && osc("/stream/start", [.int(1)]) == [.stream(true)])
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

        // The Presentation API's capture is the recording, never the stream.
        func api(_ path: String) -> HTTPResponse { PresentationAPI.serve(HTTPRequest(method: "GET", path: path, query: [:], headers: [:], body: Data())) }
        func captureStatus() -> [String: Any]? { (try? JSONSerialization.jsonObject(with: api("/v1/capture/status").body)) as? [String: Any] }
        await wait(1.1)
        let started = api("/v1/capture/start")
        let active = captureStatus()
        check("rec.apiStart", started.status == 204 && b.recording && active?["status"] as? String == "active")
        let stopped = api("/v1/capture/stop")
        let inactive = captureStatus()
        check("rec.apiStop", stopped.status == 204 && !b.recording && inactive?["status"] as? String == "inactive")
        check("rec.apiOther", api("/v1/capture/settings").status == 404 && !b.streaming)
        LibraryLocation.setRecordings(tmp.appendingPathComponent("Unplugged/Recordings"))
        _ = api("/v1/capture/start")
        let failedStatus = captureStatus()
        check("rec.apiError", !b.recording && failedStatus?["status"] as? String == "error" && b.recordFailure != nil)
        LibraryLocation.setRecordings(tmp)

        // The connector's live tool records at once; going live from it, or the broadcast tool, asks first.
        let yes: (String) async -> Bool = { _ in true }
        let no: (String) async -> Bool = { _ in false }
        await wait(1.1)
        let rec = await AssistantTools.run("live", ["command": "record on"], confirm: no)
        let recOn = b.recording
        _ = await AssistantTools.run("broadcast", ["action": "record_toggle"], confirm: yes)
        check("rec.toolRecord", !rec.isError && recOn && !b.recording && b.recordFailure == nil)
        let refused = await AssistantTools.run("live", ["command": "go live"], confirm: no)
        check("rec.toolAsksToGoLive", !b.streaming && refused.text.contains("said no"))
        let toggleRefused = await AssistantTools.run("broadcast", ["action": "stream_start"], confirm: no)
        check("rec.toolStreamAsks", !b.streaming && toggleRefused.text.contains("said no"))

        // The connector and the go-live schedule: setting it asks first, and never goes live there and then.
        let tool = await AssistantTools.run("broadcast", ["action": "status", "warning_minutes": 3,
                                                         "schedule": [["weekday": "Sunday", "time": "10:25", "until": "11:45"], ["weekday": 4, "time": "19:00", "minutes": 60]]], confirm: yes)
        var sch = store.show.goLiveSchedule
        check("golive.toolSchedule", !tool.isError && sch.entries.count == 2 && sch.entries[0].text == "Sunday 10:25 to 11:45" && sch.entries[1].weekday == 4
              && sch.entries[1].length == 60 && sch.warningMinutes == 3 && tool.text.contains("next_go_live"))
        let bad = await AssistantTools.run("broadcast", ["schedule": [["weekday": "Funday", "time": "10:25"]]], confirm: yes)
        check("golive.toolScheduleBad", bad.isError && store.show.goLiveSchedule.entries.count == 2)
        let badWarning = await AssistantTools.run("broadcast", ["warning_minutes": 0], confirm: yes)
        check("golive.toolWarningBad", badWarning.isError && store.show.goLiveSchedule.warningMinutes == 3)
        let refusedSchedule = await AssistantTools.run("broadcast", ["schedule": [["weekday": 2, "time": "08:00", "minutes": 30]]], confirm: no)
        check("golive.toolScheduleAsks", refusedSchedule.isError && store.show.goLiveSchedule.entries.count == 2
              && !store.show.goLiveSchedule.entries.contains { $0.weekday == 2 })
        _ = await AssistantTools.run("set_object", ["kind": "setting", "id": "goLiveSchedule", "object": ["value": ["entries": [["weekday": 1, "hour": 9, "minute": 0, "minutes": 45]]]]], confirm: yes)
        sch = store.show.goLiveSchedule
        check("golive.objectSchedule", sch.entries.count == 1 && sch.entries[0].length == 45 && sch.warningMinutes == 3)
        _ = await AssistantTools.run("set_object", ["kind": "setting", "id": "goLiveSchedule", "object": ["value": ["entries": [["weekday": 3, "hour": 7, "minute": 0, "minutes": 45]]]]], confirm: no)
        check("golive.objectScheduleAsks", store.show.goLiveSchedule.entries.count == 1 && store.show.goLiveSchedule.entries[0].weekday == 1)
        let readBack = await AssistantTools.run("get_object", ["kind": "setting", "id": "goLiveSchedule"], confirm: no)
        check("golive.objectRead", !readBack.isError && readBack.text.contains("warningMinutes"))
        store.editShow { $0.serviceTimes = [ServiceTime(weekday: 1, hour: 10, minute: 30)] }
        _ = await AssistantTools.run("broadcast", ["schedule_from_service_times": true], confirm: yes)
        check("golive.toolFromServices", store.show.goLiveSchedule.entries.contains { $0.hour == 10 && $0.minute == 25 } && store.show.goLiveSchedule.entries.count == 2)
        check("golive.toolNeverStarts", !b.streaming && sched.pending == nil)
        store.editShow { $0.goLiveSchedule = GoLiveSchedule(); $0.serviceTimes = originalShow.serviceTimes }

        // Claude adding a macro that goes live needs a yes; one that records doesn't.
        func actionJSON(_ a: Action) -> Any { (try? JSONSerialization.jsonObject(with: JSONEncoder().encode(a))) ?? [:] }
        let recordMacro: [String: Any] = ["name": "Recording action test", "actions": [actionJSON(.record(true))]]
        let keptRecord = await AssistantTools.run("set_object", ["kind": "macro", "object": recordMacro], confirm: no)
        check("rec.macroActionRecord", !keptRecord.isError && store.show.macros.contains { $0.name == "Recording action test" })
        let streamMacro: [String: Any] = ["name": "Stream action test", "actions": [actionJSON(.stream(true))]]
        var streamAsked = ""
        let refusedStream = await AssistantTools.run("set_object", ["kind": "macro", "object": streamMacro]) { q in streamAsked = q; return false }
        check("rec.macroActionStreamAsks", refusedStream.isError && streamAsked.contains("the live stream")
              && !store.show.macros.contains { $0.name == "Stream action test" } && !b.streaming)
        store.editShow { $0.macros.removeAll { $0.name == "Recording action test" || $0.name == "Stream action test" } }
        await wait(1.1)       // the next recording mustn't start in the same second as the last

        // Record when streaming. The stream goes to a closed port on this Mac, so ffmpeg fails at once.
        if Broadcast.ffmpeg != nil {
            b.destination = .custom
            b.customServer = "rtmp://127.0.0.1:9/selftest"
            b.recordWithStream = true
            await wait(1.1)
            try? b.startStreaming()
            check("rec.withStreamStarts", b.streaming && b.recording && b.recordingStarter == .stream)
            b.stopStreaming()
            check("rec.withStreamStops", !b.streaming && !b.recording && b.streamFailure == nil)

            await wait(1.1)
            try? b.startRecording(ask: false)
            try? b.startStreaming()
            check("rec.runningLeftAlone", b.streaming && b.recording && b.recordingStarter == .operatorOrControl)
            b.stopStreaming()
            check("rec.runningGoesOn", !b.streaming && b.recording)
            b.stopRecording()

            await wait(1.1)
            try? b.startStreaming()
            let failed = await until(8) { !b.streaming }
            check("rec.streamFailure", failed && b.streamFailure?.hasPrefix("The stream server refused the connection.") == true)
            check("rec.readableFailure", Broadcast.readableFailure("[out#0/flv @ 0x1] Error muxing a packet\n[out#0/flv @ 0x1] Error writing trailer: Broken pipe")
                  == "The connection to the stream server dropped. (Error muxing a packet)" && Broadcast.readableFailure("") == "ffmpeg stopped.")
            check("rec.failureKeepsRecording", b.recording && b.recordingStarter == .stream)
            check("rec.apiActiveWhileRecording", captureStatus()?["status"] as? String == "active")
            b.clearStreamFailure()
            check("rec.dismissKeepsRecording", b.streamFailure == nil && b.recording)
            b.stopRecording()
            await wait(1.1)
            try? b.startStreaming()
            _ = await until(8) { !b.streaming }
            b.endStream()
            check("rec.endAfterFailure", b.streamFailure == nil && !b.recording)
            b.recordWithStream = false
            try? b.startStreaming()
            check("rec.offDoesntRecord", b.streaming && !b.recording)
            b.stopStreaming()
        } else {
            check("rec.ffmpegForStreamChecks", false)
        }

        // Going live by the clock. Every stream here goes to a closed port on this Mac and fails; never a real service.
        if Broadcast.ffmpeg != nil {
            b.destination = .custom
            b.customServer = "rtmp://127.0.0.1:9/selftest"
            b.recordWithStream = false
            b.clearStreamFailure()
            let now = Date()
            // A go-live five minutes ahead, with the default 2 minute warning.
            let ahead = now.addingTimeInterval(5 * 60)
            let c5 = cal.dateComponents([.weekday, .hour, .minute], from: ahead)
            let entry = ScheduledGoLive(weekday: c5.weekday!, hour: c5.hour!, minute: c5.minute!, minutes: 30)
            let start = entry.nextStart(after: now)!
            let end = start.addingTimeInterval(30 * 60)
            let plan = GoLiveSchedule(warningMinutes: 2, entries: [entry])

            sched.tick(now: start.addingTimeInterval(-150), schedule: plan)
            check("golive.sched.noWarningEarly", sched.pending == nil && !b.streaming)
            sched.tick(now: start.addingTimeInterval(-120), schedule: plan)
            check("golive.sched.warns", sched.pending?.goLiveAt == start && sched.pending?.end == end && !b.streaming && sched.pendingProblem == nil)
            check("golive.sched.nextIsPending", sched.next(after: start.addingTimeInterval(-100), in: plan)?.0 == start)
            check("golive.sched.clockShowsNext", ClockModel.items(now: start.addingTimeInterval(-100)).contains { $0.id == "goLiveSchedule" && $0.group == .next })
            sched.tick(now: start.addingTimeInterval(-1), schedule: plan)
            check("golive.sched.notBeforeStart", !b.streaming && sched.pending != nil)
            sched.tick(now: start, schedule: plan)
            check("golive.sched.goesLive", b.streaming && b.streamStarter == .schedule && b.streamEndsAt == end && sched.pending == nil)
            check("golive.sched.clockShowsRunning", ClockModel.items(now: start.addingTimeInterval(1)).contains { $0.id == "goLiveRunning" })
            sched.tick(now: start.addingTimeInterval(2), schedule: plan)
            check("golive.sched.once", sched.run != nil)
            sched.tick(now: end, schedule: plan)
            check("golive.sched.endsItsOwn", !b.streaming && b.streamFailure == nil && sched.run == nil)
            b.stopStreaming(); b.clearStreamFailure()

            // Cancel skips this time only; the next one is a week later.
            sched.forget()
            sched.tick(now: start.addingTimeInterval(-60), schedule: plan)
            let warned = sched.pending != nil
            sched.cancel()
            sched.tick(now: start, schedule: plan)
            sched.tick(now: start.addingTimeInterval(5), schedule: plan)
            let following = sched.next(after: start.addingTimeInterval(-30), in: plan)?.0
            check("golive.sched.cancel", warned && !b.streaming && sched.pending == nil
                  && following.map { $0.timeIntervalSince(start) > 6 * 86400 } == true)

            // Go live now on the warning: live early, ending at the scheduled end.
            sched.forget()
            sched.tick(now: start.addingTimeInterval(-90), schedule: plan)
            sched.goLiveNow(now: start.addingTimeInterval(-89))
            check("golive.sched.goLiveNow", b.streaming && b.streamStarter == .schedule && b.streamEndsAt == end)
            b.stopStreaming(); b.clearStreamFailure()
            sched.tick(now: start.addingTimeInterval(-88), schedule: plan)
            check("golive.sched.operatorEndedLetsGo", sched.run == nil)

            // Already live at the start: left alone, and not ended at the end.
            sched.forget()
            try? b.startStreaming()
            sched.tick(now: start.addingTimeInterval(-120), schedule: plan)
            sched.tick(now: start, schedule: plan)
            check("golive.sched.alreadyLive", b.streaming && b.streamStarter == .operatorOrControl && sched.run == nil)
            sched.tick(now: end, schedule: plan)
            check("golive.sched.doesntEndOperators", b.streaming && b.streamStarter == .operatorOrControl)
            b.stopStreaming(); b.clearStreamFailure()

            // Gone live on schedule, then the operator goes live by hand after it failed: the end leaves theirs.
            sched.forget()
            sched.tick(now: start.addingTimeInterval(-120), schedule: plan)
            sched.tick(now: start, schedule: plan)
            _ = await until(8) { !b.streaming }
            b.clearStreamFailure()
            try? b.startStreaming()
            sched.tick(now: start.addingTimeInterval(30), schedule: plan)
            sched.tick(now: end, schedule: plan)
            check("golive.sched.takenOver", b.streaming && b.streamStarter == .operatorOrControl)
            b.stopStreaming(); b.clearStreamFailure()

            // A stream that fails is tried again a few times, then left failed; the end clears it.
            sched.forget()
            sched.tick(now: start.addingTimeInterval(-120), schedule: plan)
            sched.tick(now: start, schedule: plan)
            var t = start
            var starts = b.streaming ? 1 : 0
            for _ in 0..<6 {
                _ = await until(8) { !b.streaming }
                t = t.addingTimeInterval(1); sched.tick(now: t, schedule: plan)             // sees the failure
                t = t.addingTimeInterval(GoLiveScheduler.retryDelay + 1); sched.tick(now: t, schedule: plan)
                if b.streaming { starts += 1 }
            }
            check("golive.sched.retries", starts == 1 + GoLiveScheduler.retries && sched.run?.gaveUp == true && !b.streaming && b.streamFailure != nil)
            sched.tick(now: end, schedule: plan)
            check("golive.sched.endClearsFailure", b.streamFailure == nil && sched.run == nil)

            // First seen after its start (the app opened late): still the whole warning before going live.
            sched.forget()
            let late = start.addingTimeInterval(60)
            sched.tick(now: late, schedule: plan)
            check("golive.sched.lateGetsWarning", !b.streaming && sched.pending.map { abs($0.goLiveAt.timeIntervalSince(late) - 120) < 1 } == true)
            sched.tick(now: late.addingTimeInterval(120), schedule: plan)
            check("golive.sched.lateGoesLive", b.streaming && b.streamStarter == .schedule)
            b.stopStreaming(); b.clearStreamFailure()

            // A time turned off, or removed, while counting down: no go-live.
            sched.forget()
            sched.tick(now: start.addingTimeInterval(-60), schedule: plan)
            var off = plan; off.entries[0].enabled = false
            sched.tick(now: start, schedule: off)
            check("golive.sched.turnedOff", sched.pending == nil && !b.streaming)

            // No stream key (the self-tests read none): the warning says so, and nothing is tried.
            sched.forget()
            b.destination = .youtube
            sched.tick(now: start.addingTimeInterval(-60), schedule: plan)
            let problem = sched.pendingProblem
            check("golive.sched.noKeyWarns", problem?.contains("stream key") == true)
            if problem != nil {
                sched.tick(now: sched.pending?.goLiveAt ?? start, schedule: plan)
                check("golive.sched.noKeyDoesntTry", !b.streaming && b.streamFailure == nil && sched.run == nil
                      && sched.skipped?.reason.contains("stream key") == true)
                check("golive.sched.noKeyStatus", BroadcastTools.scheduleStatus()["scheduled_go_live_skipped"] as? String == sched.skipped?.reason)
                sched.dismissSkipped()
            }
            // No address for a custom destination, the same.
            b.destination = .custom
            b.customServer = ""
            check("golive.sched.noAddress", b.goLiveProblem != nil)
            b.customServer = "rtmp://127.0.0.1:9/selftest"
            sched.forget()
        } else {
            check("golive.sched.ffmpegForChecks", false)
        }
    }
}
#endif
