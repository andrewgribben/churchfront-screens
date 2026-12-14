// Development self-tests: compiled into debug builds only, never into a release.
#if DEBUG
import AppKit
import AVFoundation
import Foundation
import SwiftUI

/// The top bar's broadcast button, recording quality, record when streaming, and recording and the stream as
/// actions, commands, OSC addresses and the Presentation API's capture, part of the bugfix suite. Streams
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
        let screen = ScreenConfig(name: "Stream recording test")
        store.editShow { $0.screens.append(screen) }
        LibraryLocation.setRecordings(tmp)
        b.screenID = screen.id
        b.audioDeviceID = nil
        b.enabled = false
        b.recordWithStream = false
        defer {
            if b.streaming { b.stopStreaming() }
            if b.recording { b.stopRecording() }
            b.clearStreamFailure()
            if let f = saved.folder { UserDefaults.standard.set(f, forKey: LibraryLocation.recordingsKey) } else { LibraryLocation.setRecordings(nil) }
            b.recordWithStream = saved.withStream; b.recordQuality = saved.quality
            b.destination = saved.destination; b.customServer = saved.server; b.screenID = saved.screen; b.audioDeviceID = saved.audio
            b.enabled = saved.enabled
            store.editShow { $0.screens.removeAll { $0.id == screen.id } }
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
    }
}
#endif
