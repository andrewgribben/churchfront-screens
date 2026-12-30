// Development self-tests: compiled into debug builds only, never into a release.
#if DEBUG
import AppKit
import AVFoundation
import Foundation
import SwiftUI

/// Recording and streaming controls, part of the bugfix suite: the record and stream actions and the commands and
/// OSC addresses that make them, recording quality, record when streaming (with a stream that fails, against a
/// closed local port, never a real service), going live by the clock, the Presentation API's capture, and the
/// connector.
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
        // In a top bar at the window's smallest width, in Show mode and in Edit mode (each with its own controls),
        // neither end runs off the window: the broadcast button and Settings stay whole and only the middle gives way.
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
        let smallest = MainView.minWidth, ui = UIState.shared, modeWas = ui.mode
        for (mode, suffix) in [(UIState.Mode.operate, ""), (.program, ".edit")] {
            ui.mode = mode
            if let button = await draw(GoLiveControl(), buttonSize),
               let narrow = await draw(Toolbar(), CGSize(width: smallest, height: 48)),
               let wide = await draw(Toolbar(), CGSize(width: 2000, height: 48)) {
                // The broadcast button is the last control at the right end, 14 in, centred in the bar, directly
                // above the Stream panel it opens; it is whole even at the narrowest window, and no longer at the left.
                let y = (48 - buttonSize.height) / 2
                check("golive.bar.narrow.buttonShows" + suffix, same(button, 0, 0, narrow, smallest - 14 - buttonSize.width, y, buttonSize.width, buttonSize.height))
                check("golive.bar.wide.buttonRightmost" + suffix, same(button, 0, 0, wide, 2000 - 14 - buttonSize.width, y, buttonSize.width, buttonSize.height))
                check("golive.bar.notAtLeft" + suffix, !same(button, 0, 0, narrow, 12, y, buttonSize.width, buttonSize.height))
            } else {
                check("golive.bar.narrow.drawn" + suffix, false)
            }
        }
        ui.mode = modeWas
        // No time of day in the top bar: with nothing on air, its right end draws the same more than a second
        // later. The only time there is the button's own figure, while the stream or a recording runs.
        if !b.streaming, !b.recording, GoLiveScheduler.shared.pending == nil,
           let first = await draw(Toolbar(), CGSize(width: 2000, height: 48)) {
            await wait(1.2)
            if let second = await draw(Toolbar(), CGSize(width: 2000, height: 48)) {
                check("golive.bar.noTimeOfDay", same(first, 1600, 0, second, 1600, 0, 400, 48))
            } else { check("golive.bar.noTimeOfDay", false) }
        } else { check("golive.bar.noTimeOfDay", false) }
        // No thin vertical lines beside the pills (GO LIVE in each look, the Outputs switch on and off): the default
        // capsule's continuous ends used to draw them just outside the shape. Bands above and below mid height, a
        // couple of points outside each end, are the bar's background.
        func cleanEnds<V: View>(_ v: V) async -> Bool {
            let size = NSHostingView(rootView: v).fittingSize, pad: CGFloat = 6
            guard let rep = await draw(v.padding(pad), CGSize(width: size.width + 2 * pad, height: size.height + 2 * pad)),
                  let ref = rep.colorAt(x: 1, y: 1) else { return false }
            let k = CGFloat(rep.pixelsWide) / rep.size.width
            let rows = Array(Int((pad + size.height * 0.25) * k)..<Int((pad + size.height * 0.4) * k))
                + Array(Int((pad + size.height * 0.6) * k)..<Int((pad + size.height * 0.75) * k))
            let cols = Array(Int((pad - 2) * k)..<Int(pad * k)) + Array(Int((pad + size.width) * k)..<Int((pad + size.width + 2) * k))
            return cols.allSatisfy { x in rows.allSatisfy { y in
                guard let c = rep.colorAt(x: x, y: y) else { return false }
                return abs(c.redComponent - ref.redComponent) + abs(c.greenComponent - ref.greenComponent) + abs(c.blueComponent - ref.blueComponent) < 0.06
            } }
        }
        var ends: [String] = []
        for (name, look) in [("idle", GoLiveControl.Look.idle), ("live", .live), ("recording", .recording), ("failed", .failed(recording: false))] {
            if !(await cleanEnds(GoLiveControl(preview: look))) { ends.append(name) }
        }
        for on in [true, false] where !(await cleanEnds(SignalSwitch(label: "Outputs", isOn: .constant(on)))) { ends.append("outputs \(on)") }
        check("golive.bar.noLinesBesidePills", ends.isEmpty)
        if !ends.isEmpty { Live.shared.log("Lines beside: " + ends.joined(separator: ", ")) }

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
        check("golive.sched.occurrence", occ.map { cal.component(.minute, from: $0.start) == 25 && $0.end?.timeIntervalSince($0.start) == 90 * 60 } ?? false
              && r.occurrence(at: sunday.addingTimeInterval(-10 * 60)) == nil && r.occurrence(at: sunday.addingTimeInterval(90 * 60)) == nil)
        // No end: the default for a new go-live time. It runs until the operator ends it, and a late start is still
        // gone live within lateStart of the start.
        let open = ScheduledGoLive(weekday: 1, hour: 11, minute: 10)
        check("golive.noEnd.default", ScheduledGoLive().noEnd && open.noEnd && open.endMode == .none && open.end(from: sunday) == nil
              && open.text == "Sunday 11:10 until you end it")
        let openAt = cal.nextDate(after: Date(), matching: DateComponents(hour: 11, minute: 30, weekday: 1), matchingPolicy: .nextTime)!
        check("golive.noEnd.occurrence", open.occurrence(at: openAt).map { $0.end == nil && cal.component(.minute, from: $0.start) == 10 } == true
              && open.occurrence(at: openAt.addingTimeInterval(TimeInterval(ScheduledGoLive.lateStart * 60))) == nil)
        var modes = open
        modes.endMode = .after; let afterText = modes.text
        modes.endMode = .at; modes.endHour = 12; modes.endMinute = 30; let atText = modes.text
        modes.endMode = .none
        check("golive.noEnd.modes", afterText == "Sunday 11:10 for 90 min" && atText == "Sunday 11:10 to 12:30" && modes.noEnd && modes.text == open.text)
        // Schedules saved before the end was optional keep their end; a saved no-end entry stays one.
        let oldSaved = try? JSONDecoder().decode(GoLiveSchedule.self, from: Data(#"{"entries": [{"weekday": 1, "hour": 11, "minute": 10, "endsAtTime": false, "minutes": 120, "endHour": 12, "endMinute": 0, "enabled": true}, {"weekday": 1, "hour": 18, "minute": 0, "endsAtTime": true, "minutes": 90, "endHour": 19, "endMinute": 30}]}"#.utf8))
        let resaved = (try? JSONEncoder().encode(GoLiveSchedule(entries: [open]))).flatMap { try? JSONDecoder().decode(GoLiveSchedule.self, from: $0) }
        check("golive.noEnd.oldSchedulesKeepEnd", oldSaved?.entries.count == 2 && oldSaved?.entries[0].noEnd == false && oldSaved?.entries[0].length == 120
              && oldSaved?.entries[1].endMode == .at && oldSaved?.entries[1].length == 90 && resaved?.entries.first?.noEnd == true)
        check("golive.noEnd.sameTime", !GoLiveScheduler.sameTime(open, ScheduledGoLive(id: open.id, weekday: 1, hour: 11, minute: 10, minutes: 90))
              && GoLiveScheduler.sameTime(open, ScheduledGoLive(weekday: 1, hour: 11, minute: 10)))
        let decoded = try? JSONDecoder().decode(GoLiveSchedule.self, from: Data(#"{"warningMinutes": 99, "entries": [{"weekday": 9, "hour": 30, "minutes": 0}]}"#.utf8))
        check("golive.sched.decodeClamps", decoded?.warningMinutes == 15 && decoded?.entries.first?.weekday == 7 && decoded?.entries.first?.hour == 23
              && decoded?.entries.first?.minutes == 1 && decoded?.entries.first?.enabled == true)
        check("golive.sched.defaultWarning", (try? JSONDecoder().decode(GoLiveSchedule.self, from: Data("{}".utf8)))?.warningMinutes == 2)
        // A show saved with the old recording schedule loads with no go-live times: those only ever recorded.
        if var old = (try? JSONSerialization.jsonObject(with: JSONEncoder().encode(store.show))) as? [String: Any] {
            old.removeValue(forKey: "goLiveSchedule")
            old["recordSchedule"] = [["weekday": 1, "hour": 10, "minute": 25, "minutes": 90]]
            let loaded = (try? JSONSerialization.data(withJSONObject: old)).flatMap { try? JSONDecoder().decode(ShowConfig.self, from: $0) }
            let again = loaded.flatMap { try? JSONSerialization.jsonObject(with: JSONEncoder().encode($0)) as? [String: Any] }
            check("golive.sched.oldRecordScheduleDropped", loaded != nil && loaded!.goLiveSchedule.entries.isEmpty && again?["recordSchedule"] == nil)
        } else {
            check("golive.sched.oldRecordScheduleDropped", false)
        }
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

        // Ending the stream ends ffmpeg: it sees its input end and finishes, and nothing keeps sending (a file here).
        if let ff = Broadcast.ffmpeg {
            check("rec.streamArgsCopy", Streamer.arguments(targets: ["rtmp://127.0.0.1/x"]).suffix(6) == ["-map", "0", "-c", "copy", "-f", "flv", "rtmp://127.0.0.1/x"].suffix(6))
            let file = FileManager.default.temporaryDirectory.appendingPathComponent("selftest-stream-\(UUID().uuidString).ts")
            var pb: CVPixelBuffer?
            CVPixelBufferCreate(nil, 1920, 1080, kCVPixelFormatType_32BGRA, nil, &pb)
            if let pb, let s = try? Streamer(ffmpeg: ff, targets: [file.path], withSound: false, onFail: { _ in }) {
                for _ in 0..<15 { s.deliver(pb); await wait(1.0 / 30) }
                let t0 = Date()
                s.stop()
                let ended = await until(Streamer.killAfter + 2) { !s.isRunning }
                let took = Date().timeIntervalSince(t0)
                check("rec.stopEndsFFmpeg", ended)
                check("rec.stopFinishesCleanly", ended && took < Streamer.finishGrace)
            } else {
                check("rec.stopEndsFFmpeg", false)
            }
            try? FileManager.default.removeItem(at: file)
        }

        await streamEncoding(check)

        // Going live by the clock. Every stream here goes to a closed port on this Mac and fails; never a real service.
        if Broadcast.ffmpeg != nil {
            b.destination = .custom
            b.customServer = "rtmp://127.0.0.1:9/selftest"
            b.recordWithStream = false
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

            // No end: goes live on time and stays live until the operator ends it.
            sched.forget()
            var openEntry = entry; openEntry.endMode = .none
            let openPlan = GoLiveSchedule(warningMinutes: 2, entries: [openEntry])
            sched.tick(now: start.addingTimeInterval(-120), schedule: openPlan)
            check("golive.noEnd.warns", sched.pending != nil && sched.pending?.end == nil
                  && BroadcastTools.scheduleStatus(now: start.addingTimeInterval(-120))["scheduled_end"] as? String == "none: the operator ends it")
            sched.tick(now: start, schedule: openPlan)
            let openLive = b.streaming && b.streamStarter == .schedule && b.streamEndsAt == nil && sched.run?.end == nil
            check("golive.noEnd.goesLive", openLive)
            if openLive {
                check("golive.noEnd.clockRunning", ClockModel.items(now: start.addingTimeInterval(1)).contains { $0.id == "goLiveRunning" && $0.does == "Runs until you end it" })
                let status = await AssistantTools.run("broadcast", ["action": "status"], confirm: { _ in false })
                check("golive.noEnd.statusRunning", status.text.contains("when the operator ends it"))
            }
            sched.tick(now: start.addingTimeInterval(12 * 3600), schedule: openPlan)
            // The test stream fails (a closed port), so the run is either live or waiting to retry: either way not ended.
            check("golive.noEnd.notEnded", openLive && sched.run != nil && (b.streaming || b.streamFailure != nil))
            b.stopStreaming(); b.clearStreamFailure()
            sched.tick(now: start.addingTimeInterval(12 * 3600 + 1), schedule: openPlan)
            check("golive.noEnd.operatorEnds", sched.run == nil && !b.streaming)
            // A macro on the entry runs as the schedule goes live, and only then; it leaves the camera layer alone.
            let preLive = Macro(name: "Selftest pre-live")
            store.editShow { $0.macros.append(preLive) }
            var macroEntry = openEntry; macroEntry.macroID = preLive.id
            let macroPlan = GoLiveSchedule(warningMinutes: 2, entries: [macroEntry])
            sched.forget(); Live.shared.lastMacroID = nil
            sched.tick(now: start.addingTimeInterval(-60), schedule: macroPlan)
            sched.cancel()
            sched.tick(now: start, schedule: macroPlan)
            check("golive.macro.notOnCancel", Live.shared.lastMacroID == nil && !b.streaming)
            sched.forget()
            let inputBefore = Live.shared.videoInput
            sched.tick(now: start.addingTimeInterval(-120), schedule: macroPlan)
            check("golive.macro.warningSaysIt", sched.pending?.entry.macroID == preLive.id && Live.shared.lastMacroID == nil)
            sched.tick(now: start, schedule: macroPlan)
            check("golive.macro.runs", Live.shared.lastMacroID == preLive.id && sched.run != nil)
            check("golive.macro.cameraLayerKept", Live.shared.videoInput == inputBefore)
            b.stopStreaming(); b.clearStreamFailure()
            sched.forget(); Live.shared.lastMacroID = nil
            try? b.startStreaming()
            sched.tick(now: start.addingTimeInterval(-120), schedule: macroPlan)
            sched.tick(now: start, schedule: macroPlan)
            check("golive.macro.notWhenAlreadyLive", Live.shared.lastMacroID == nil && b.streamStarter == .operatorOrControl)
            b.stopStreaming(); b.clearStreamFailure()
            store.editShow { $0.macros.removeAll { $0.id == preLive.id } }
            sched.forget()

            // First seen late: within lateStart it still goes live after the warning; later than that it doesn't.
            sched.forget()
            sched.tick(now: start.addingTimeInterval(30 * 60), schedule: openPlan)
            check("golive.noEnd.lateWarns", sched.pending.map { abs($0.goLiveAt.timeIntervalSince(start) - 32 * 60) < 1 } == true)
            sched.forget()
            sched.tick(now: start.addingTimeInterval(TimeInterval(ScheduledGoLive.lateStart * 60 - 30)), schedule: openPlan)
            sched.tick(now: start.addingTimeInterval(TimeInterval(ScheduledGoLive.lateStart * 60 + 60)), schedule: openPlan)
            check("golive.noEnd.tooLate", sched.pending == nil && !b.streaming)
            sched.forget()

            // A time turned off, or removed, while counting down: no go-live.
            sched.forget()
            sched.tick(now: start.addingTimeInterval(-60), schedule: plan)
            var off = plan; off.entries[0].enabled = false
            sched.tick(now: start, schedule: off)
            check("golive.sched.turnedOff", sched.pending == nil && !b.streaming)

            // No stream key: the warning says so, and nothing is tried.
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

            // A test copy sends only to this Mac, even with a key saved and a real service set: the schedule warns
            // and nothing starts.
            b.keyLookup = { _ in "selftest-not-a-real-key" }
            b.destination = .youtube
            let refused = b.goLiveProblem
            check("safety.testCopyRefusesYouTube", refused?.contains("test copy") == true)
            b.destination = .custom
            b.customServer = "rtmp://live.restream.io/live"
            let startedReal = (try? b.startStreaming()) != nil
            check("safety.testCopyRefusesRestream", !startedReal && !b.streaming && b.goLiveProblem?.contains("test copy") == true)
            sched.forget()
            sched.tick(now: start.addingTimeInterval(-60), schedule: plan)
            check("safety.scheduleWarnsTestCopy", sched.pendingProblem?.contains("test copy") == true)
            sched.tick(now: sched.pending?.goLiveAt ?? start, schedule: plan)
            check("safety.scheduleDoesntTryReal", !b.streaming && sched.run == nil && sched.skipped != nil)
            let savedDestinations = b.destinations
            b.destinations = [.youtube, .custom]
            check("safety.broadcastModeRefusesReal", (try? b.targets()) == nil)
            b.destinations = savedDestinations
            b.keyLookup = { _ in nil }
            b.customServer = "rtmp://127.0.0.1:9/selftest"
            sched.forget()
        } else {
            check("golive.sched.ffmpegForChecks", false)
        }
        // Which copies count as test copies, and that they keep to the test keychain entries and this Mac.
        check("safety.testCopyIdentity", TestCopy.isTestCopy(bundleID: "com.churchfront.cuescreens.golivetest", environment: [:])
              && TestCopy.isTestCopy(bundleID: nil, environment: [:])
              && TestCopy.isTestCopy(bundleID: TestCopy.productionBundleID, environment: ["CUESCREENS_COPYTEST": "1"])
              && TestCopy.isTestCopy(bundleID: TestCopy.productionBundleID, environment: ["CUESCREENS_SNAPSHOT": "1"])
              && !TestCopy.isTestCopy(bundleID: TestCopy.productionBundleID, environment: ["CUESCREENS_LIBRARY": "/tmp/x"]))
        check("safety.testKeychain", TestCopy.isTestCopy && Keychain.isTest && Keychain.service == Keychain.testService
              && Keychain.service(testCopy: true) != Keychain.productionService && Keychain.service(testCopy: false) == Keychain.productionService)
        check("safety.bridgeFile", !MCPBridge.mayServe(testFile: nil, testCopy: true) && MCPBridge.mayServe(testFile: "/tmp/b.json", testCopy: true)
              && MCPBridge.mayServe(testFile: nil, testCopy: false))
        check("safety.localAddress", Broadcast.isLocalAddress("rtmp://127.0.0.1:1935/live/x") && Broadcast.isLocalAddress("rtmp://localhost/live")
              && Broadcast.isLocalAddress("rtmp://[::1]:1935/a") && !Broadcast.isLocalAddress("rtmp://live.restream.io/live/k")
              && !Broadcast.isLocalAddress("rtmps://a.rtmps.youtube.com/live2/k") && !Broadcast.isLocalAddress("rtmp://127.0.0.1.example.com/x")
              && !Broadcast.isLocalAddress("rtmp://user@live.restream.io/127.0.0.1"))
        check("safety.testCopyTarget", (try? Broadcast.checkTestCopyTarget("rtmp://live.restream.io/live/k", testCopy: true)) == nil
              && (try? Broadcast.checkTestCopyTarget("rtmp://127.0.0.1:9/x", testCopy: true)) != nil
              && (try? Broadcast.checkTestCopyTarget("rtmp://live.restream.io/live/k", testCopy: false)) != nil)
        if let d = UserDefaults(suiteName: "cuescreens.selftest.destination") {
            d.removePersistentDomain(forName: "cuescreens.selftest.destination")
            let fresh = Broadcast.savedDestination(d)
            d.set("rtmp://127.0.0.1/x", forKey: "broadcastCustomServer")
            let withCustom = Broadcast.savedDestination(d)
            d.set(Broadcast.Destination.facebook.rawValue, forKey: "broadcastDestination")
            check("golive.destinationKept", fresh == .youtube && withCustom == .custom && Broadcast.savedDestination(d) == .facebook)
            d.removePersistentDomain(forName: "cuescreens.selftest.destination")
        }
        let now = Date()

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
        let tool = await AssistantTools.run("broadcast", ["action": "status", "record_quality": "High", "record_with_stream": false, "warning_minutes": 3,
                                                         "schedule": [["weekday": "Sunday", "time": "10:25", "until": "11:45"], ["weekday": 4, "time": "19:00", "minutes": 60]]], confirm: yes)
        var sch = store.show.goLiveSchedule
        check("golive.toolSchedule", !tool.isError && sch.entries.count == 2 && sch.entries[0].text == "Sunday 10:25 to 11:45" && sch.entries[1].weekday == 4
              && sch.entries[1].length == 60 && sch.warningMinutes == 3
              && b.recordQuality == .high && !b.recordWithStream && tool.text.contains("next_go_live"))
        let bad = await AssistantTools.run("broadcast", ["schedule": [["weekday": "Funday", "time": "10:25"]]], confirm: yes)
        check("golive.toolScheduleBad", bad.isError && store.show.goLiveSchedule.entries.count == 2)
        let badWarning = await AssistantTools.run("broadcast", ["warning_minutes": 0], confirm: yes)
        check("golive.toolWarningBad", badWarning.isError && store.show.goLiveSchedule.warningMinutes == 3)
        // A go-live time from the connector needs the operator's yes; a no undoes it.
        let refusedSchedule = await AssistantTools.run("broadcast", ["schedule": [["weekday": 2, "time": "08:00", "minutes": 30]]], confirm: no)
        check("golive.toolScheduleAsks", refusedSchedule.isError && store.show.goLiveSchedule.entries.count == 2
              && !store.show.goLiveSchedule.entries.contains { $0.weekday == 2 })
        // A go-live with no minutes or until has no end, and the operator is asked in those words.
        var asked: [String] = []
        let openTool = await AssistantTools.run("broadcast", ["schedule": [["weekday": "Sunday", "time": "11:10"]]], confirm: { asked.append($0); return true })
        sch = store.show.goLiveSchedule
        let openStatus = BroadcastTools.scheduleStatus()["schedule"] as? [[String: Any]]
        check("golive.noEnd.tool", !openTool.isError && sch.entries.count == 1 && sch.entries[0].noEnd
              && asked.contains("Let Claude schedule the stream to go live Sunday 11:10 until you end it?")
              && openStatus?.first?["ends"] as? String == "by the operator" && openTool.text.contains("until you end it"))
        let withEnd = await AssistantTools.run("broadcast", ["schedule": [["weekday": "Sunday", "time": "11:10", "minutes": 120]]], confirm: yes)
        check("golive.noEnd.toolKeepsEnd", !withEnd.isError && store.show.goLiveSchedule.entries.first?.noEnd == false
              && store.show.goLiveSchedule.entries.first?.length == 120 && (BroadcastTools.scheduleStatus()["schedule"] as? [[String: Any]])?.first?["ends"] as? String == "after 120 min")
        _ = await AssistantTools.run("set_object", ["kind": "setting", "id": "goLiveSchedule", "object": ["value": ["entries": [["weekday": 1, "hour": 11, "minute": 10]]]]], confirm: yes)
        check("golive.noEnd.object", store.show.goLiveSchedule.entries.first?.noEnd == true && store.show.goLiveSchedule.entries.first?.macroID == nil)
        // A macro by name: the operator is asked with it, and status names it.
        let toolMacro = Macro(name: "Pre-live")
        store.editShow { $0.macros.append(toolMacro) }
        asked = []
        let withMacro = await AssistantTools.run("broadcast", ["schedule": [["weekday": "Sunday", "time": "11:10", "macro": "pre-live"]]], confirm: { asked.append($0); return true })
        let macroStatus = (BroadcastTools.scheduleStatus()["schedule"] as? [[String: Any]])?.first
        check("golive.macro.tool", !withMacro.isError && store.show.goLiveSchedule.entries.first?.macroID == toolMacro.id
              && store.show.goLiveSchedule.entries.first?.noEnd == true
              && asked.contains("Let Claude schedule the stream to go live Sunday 11:10 until you end it, running Pre-live?")
              && macroStatus?["macro"] as? String == "Pre-live")
        let badMacro = await AssistantTools.run("broadcast", ["schedule": [["weekday": "Sunday", "time": "11:10", "macro": "No such macro"]]], confirm: yes)
        check("golive.macro.toolBad", badMacro.isError && store.show.goLiveSchedule.entries.first?.macroID == toolMacro.id)
        asked = []
        _ = await AssistantTools.run("broadcast", ["schedule": [["weekday": "Sunday", "time": "11:10"]]], confirm: { asked.append($0); return true })
        check("golive.macro.removingAsks", store.show.goLiveSchedule.entries.first?.macroID == nil && asked.count == 1)
        let savedMacro = ScheduledGoLive(weekday: 1, hour: 11, minute: 10, macroID: toolMacro.id)
        let macroRound = (try? JSONEncoder().encode(savedMacro)).flatMap { try? JSONDecoder().decode(ScheduledGoLive.self, from: $0) }
        check("golive.macro.saved", macroRound?.macroID == toolMacro.id && macroRound?.noEnd == true)
        store.editShow { $0.macros.removeAll { $0.id == toolMacro.id } }
        _ = await AssistantTools.run("broadcast", ["schedule": [["weekday": "Sunday", "time": "10:25", "until": "11:45"], ["weekday": 4, "time": "19:00", "minutes": 60]]], confirm: yes)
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
        // Setting a schedule never goes live there and then.
        check("golive.toolNeverStarts", !b.streaming && sched.pending == nil)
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
