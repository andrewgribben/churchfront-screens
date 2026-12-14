import AVFoundation
import SwiftUI

/// Record and stream, for the operator.
struct BroadcastTool: View {
    var b = Broadcast.shared
    var store = Store.shared
    @State private var key = ""
    @State private var confirmLive = false
    @State private var error: String?
    @State private var tick = Date()
    private let clock = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Picker("Screen", selection: Binding(get: { b.screen?.id }, set: { b.screenID = $0 })) {
                ForEach(store.show.screens.filter { $0.role == .audience }) { Text($0.name).tag(Optional($0.id)) }
            }
            .disabled(b.recording || b.streaming)
            // The sound input is set in Settings, Audio; here it's shown, with the way there.
            HStack(spacing: 6) {
                Text("Sound").foregroundStyle(Signal.inkMuted)
                Text(b.audioDeviceID.flatMap { id in Broadcast.audioDevices.first { $0.uniqueID == id }?.localizedName } ?? (b.audioDeviceID == nil ? "None" : "Not connected"))
                    .font(Signal.sans(12, .semibold)).lineLimit(1)
                Spacer(minLength: 0)
                OpenSettingsButton(title: "Change", page: .audio)
            }
            if let id = b.audioDeviceID {
                AudioChannelPicker(deviceID: id)
            }
            if b.audioDeviceID != nil && (b.recording || b.streaming) {
                LevelMeter(levels: b.inputLevels).frame(height: 12).help("The sound going into the recording or stream")
            }

            Hairline()
            HStack {
                PillButton(title: b.recording ? "Stop recording" : "Record", active: b.recording) {
                    do { b.recording ? b.stopRecording() : try b.startRecording(); error = nil } catch { self.error = error.localizedDescription }
                }
                Spacer()
                if let t = b.recordStarted, b.recording { Text(elapsed(t)).font(Signal.mono(13)).foregroundStyle(Signal.program) }
            }
            if b.recording, let note = recordingNote {
                Text(note).font(Signal.sans(11)).foregroundStyle(Signal.inkMuted)
            }
            HStack(spacing: 6) {
                Text("\(b.recordQuality.rawValue) quality" + (b.recordWithStream ? ", records when streaming" : ""))
                    .font(Signal.sans(11)).foregroundStyle(Signal.inkSubtle).lineLimit(1)
                Spacer(minLength: 0)
                OpenSettingsButton(title: "Change", page: .library)
            }
            if let u = b.recordingURL, !b.recording {
                Button("Show the last recording") { NSWorkspace.shared.activateFileViewerSelecting([u]) }.buttonStyle(.signalLink).font(Signal.sans(11))
            }

            Hairline()
            Picker("Stream to", selection: Binding(get: { b.destination }, set: { b.destination = $0 })) {
                ForEach(Broadcast.Destination.allCases) { Text($0.rawValue).tag($0) }
            }
            .disabled(b.streaming)
            if b.destination == .custom {
                TextField("rtmp://server/app", text: Binding(get: { b.customServer }, set: { b.customServer = $0 })).disabled(b.streaming)
            }
            HStack {
                SecureField(b.hasStreamKey ? "Stream key saved" : "Stream key", text: $key)
                Button("Save") { b.setStreamKey(key); key = "" }.disabled(key.isEmpty)
            }
            .disabled(b.streaming)
            HStack {
                if b.streaming {
                    PillButton(title: "End stream", active: true) { b.stopStreaming() }
                } else if confirmLive {
                    PillButton(title: "Go live now", prominent: true) {
                        confirmLive = false
                        do { try b.startStreaming(); error = nil } catch { self.error = error.localizedDescription }
                    }
                    PillButton(title: "Cancel", quiet: true) { confirmLive = false }
                } else {
                    PillButton(title: "Go live") { confirmLive = true }
                }
                Spacer()
                if let t = b.streamStarted, b.streaming { (Text("Live ").font(Signal.sans(13, .semibold)) + Text(elapsed(t)).font(Signal.mono(13))).foregroundStyle(Signal.program) }
            }
            scheduleRow
            if Broadcast.ffmpeg == nil {
                Text("Streaming needs ffmpeg on this Mac (brew install ffmpeg).").font(Signal.sans(11)).foregroundStyle(Signal.warning)
            }
            if let e = error ?? b.lastError { Text(e).font(Signal.sans(11)).foregroundStyle(Signal.warning).fixedSize(horizontal: false, vertical: true) }
        }
        .font(Signal.bodySm)
        .onReceive(clock) { tick = $0 }
    }

    private var recordingNote: String? {
        b.recordingStarter == .stream ? "Started with the stream; stops when it ends." : nil
    }

    /// The next scheduled go-live, or the scheduled stream's end, with the way to the schedule.
    @ViewBuilder private var scheduleRow: some View {
        let sched = GoLiveScheduler.shared
        HStack(spacing: 6) {
            Image(systemName: "calendar.badge.clock").foregroundStyle(Signal.inkSubtle)
            Group {
                if b.streaming, b.streamStarter == .schedule, let ends = b.streamEndsAt {
                    Text("Live on schedule; ends at \(ClockModel.clock(ends))")
                } else if let (start, s) = sched.next(after: tick) {
                    Text("Goes live " + start.formatted(.dateTime.weekday(.abbreviated).hour().minute()) + (s.endsAtTime ? String(format: " to %d:%02d", s.endHour, s.endMinute) : ", \(s.length) min"))
                } else {
                    Text("No scheduled go-live")
                }
            }
            .font(Signal.sans(11)).foregroundStyle(Signal.inkSubtle).lineLimit(1)
            Spacer(minLength: 0)
            OpenSettingsButton(title: "Schedule", page: .library)
        }
    }

    private func elapsed(_ t: Date) -> String {
        let s = max(0, Int(tick.timeIntervalSince(t)))
        return String(format: "%d:%02d:%02d", s / 3600, s / 60 % 60, s % 60)
    }
}

/// Record and stream for the assistant.
@MainActor
enum BroadcastTools {
    typealias Outcome = AssistantTools.Outcome

    nonisolated(unsafe) static let definitions: [[String: Any]] = [[
        "name": "broadcast", "eager_input_streaming": true,
        "description": """
            Record or stream a screen (the Stream screen unless another is named). status; record_start and record_stop \
            (a .mov in the recordings folder: Movies/\(LibraryLocation.folderName) unless the operator chose another in Settings, \
            Library and Backups; status gives it, and record_start fails if that folder's drive isn't there); stream_start \
            and stream_stop (YouTube, Facebook or a custom RTMP address, with the stream key saved in Settings or the Record \
            tab). destination sets where going live sends (in Broadcast mode too, where it becomes the one destination on); \
            status gives destination, stream_to (the servers it would send to, never the key) or cant_stream, and while \
            streaming stream_stats (frames in, encoded and dropped, out_kbps) and audio_running (rate, seconds read, \
            failed reads, peak dB). Going live ends only when stream_stop is called. Start a stream only when the operator asks to go live. \
            Sound: audio picks the input; audio_channels picks which of its channels both the recording and the stream \
            take (status lists each input's channel count): a stereo pair as "13-14" (left 13, right 14) or "1,4", or \
            mono as "mono 3" or "mono 3,4" (mixed into the middle). Saved with that input. Cameras: status lists each \
            camera's id, name and the size and rate it runs at; camera with camera_format sets one camera's format, \
            as "1920x1080@60", "1280x720@30" or "best" (the best it has up to 1080p60, the default). \
            Recording settings (kept on this Mac): record_with_stream starts a recording whenever a stream starts and \
            stops it when the stream ends (a recording already running is left alone); record_quality is the file's \
            own quality, separate from the stream's: High (1080p, 20 Mbps), Standard (1080p, 12 Mbps, the default) or \
            Small (720p, 5 Mbps); recordings_folder is an existing folder, or "default". record_toggle starts or stops. \
            Scheduled going live (in the show): schedule replaces the list, each {weekday (1 Sunday to 7, or a name), \
            time "10:25", and minutes (90) or until "11:45", enabled}; schedule_from_service_times adds one going live \
            5 minutes before each service time, for 90 minutes; warning_minutes (1 to 15, 2 by default) is how long \
            before each the operator window counts down with Cancel and Go live now. At the time it goes live to the \
            saved destination (the recording follows through record_with_stream) and at the end it ends only a stream \
            it started; one already live is left alone. Setting a schedule asks the operator first. status gives the \
            schedule, next_go_live, and any countdown or skipped go-live and why.
            Slides, macros and remotes start and stop recording with the live commands record on|off|toggle and the \
            stream with stream start|stop|toggle (OSC /record/on, /record/off, /record/toggle, /stream/toggle).
            """,
        "input_schema": ["type": "object", "properties": [
            "action": ["type": "string", "enum": ["status", "record_start", "record_stop", "record_toggle", "stream_start", "stream_stop"]],
            "record_with_stream": ["type": "boolean"],
            "record_quality": ["type": "string", "enum": Broadcast.RecordQuality.allCases.map(\.rawValue)],
            "recordings_folder": ["type": "string", "description": "An existing folder, or default"],
            "schedule": ["type": "array", "items": ["type": "object", "properties": [
                "weekday": ["type": ["integer", "string"]], "time": ["type": "string"], "minutes": ["type": "integer"],
                "until": ["type": "string"], "enabled": ["type": "boolean"]]]],
            "schedule_from_service_times": ["type": "boolean"],
            "warning_minutes": ["type": "integer", "description": "Minutes of warning before each scheduled go-live, 1 to 15"],
            "screen": ["type": "string"],
            "destination": ["type": "string", "enum": ["YouTube", "Facebook", "Custom RTMP"]],
            "server": ["type": "string", "description": "RTMP address, for Custom RTMP"],
            "audio": ["type": "string", "description": "Audio input name, or none"],
            "audio_channels": ["type": "string", "description": "Channels of the audio input: \"13-14\" (stereo pair), \"mono 3\" or \"mono 3,4\""],
            "camera": ["type": "string", "description": "A camera's id or name, for camera_format"],
            "camera_format": ["type": "string", "description": "WIDTHxHEIGHT@FPS, e.g. 1920x1080@60, or best"],
        ], "required": ["action"]],
    ]]

    static func run(_ input: [String: Any]) throws -> Outcome {
        let b = Broadcast.shared
        if let name = input["screen"] as? String, let s = Store.shared.show.screens.first(where: { $0.name.caseInsensitiveCompare(name) == .orderedSame }) { b.screenID = s.id }
        if let name = input["destination"] as? String {
            guard let d = Broadcast.Destination.allCases.first(where: { $0.rawValue.caseInsensitiveCompare(name) == .orderedSame }) else {
                throw AssistantTools.ToolError(message: "destination is YouTube, Facebook or Custom RTMP.")
            }
            guard !b.streaming || d == b.destination else { throw AssistantTools.ToolError(message: "End the stream before changing where it goes.") }
            b.send(to: d)
        }
        if let srv = input["server"] as? String { b.customServer = srv }
        if let a = input["audio"] as? String {
            if a.lowercased() == "none" { b.audioDeviceID = nil }
            else if let d = Broadcast.audioDevices.first(where: { $0.localizedName.caseInsensitiveCompare(a) == .orderedSame })
                        ?? Broadcast.audioDevices.first(where: { $0.localizedName.lowercased().contains(a.lowercased()) }) { b.audioDeviceID = d.uniqueID }
            else { throw AssistantTools.ToolError(message: "No audio input called \(a). There are: \(Broadcast.audioDevices.map(\.localizedName).joined(separator: ", ")).") }
        }
        if let c = input["audio_channels"] as? String {
            guard let id = b.audioDeviceID else { throw AssistantTools.ToolError(message: "Pick the audio input first (audio).") }
            guard !b.recording && !b.streaming else { throw AssistantTools.ToolError(message: "Stop recording and streaming before changing the channels.") }
            guard let p = AudioChannelPick.parse(c) else { throw AssistantTools.ToolError(message: "Give channels as 13-14, 1,4, mono 3 or mono 3,4.") }
            let n = Broadcast.channelCount(id)
            guard p.left <= n, p.right <= n else { throw AssistantTools.ToolError(message: "That input has \(n) channels.") }
            b.channelPicks[id] = p
        }
        if let f = input["camera_format"] as? String {
            let want = (input["camera"] as? String ?? "").lowercased()
            let names = CameraFeed.displayNames()
            let all = CameraFeed.devices()
            guard let d = all.first(where: { $0.uniqueID.lowercased() == want || names[$0.uniqueID]?.lowercased() == want })
                    ?? all.first(where: { !want.isEmpty && $0.localizedName.lowercased().contains(want) }) else {
                throw AssistantTools.ToolError(message: "Say which camera (camera): " + all.map { names[$0.uniqueID] ?? $0.localizedName }.joined(separator: ", "))
            }
            if f.lowercased() == "best" {
                CameraFormats.set(nil, for: d.uniqueID)
            } else {
                let parts = f.lowercased().split(whereSeparator: { "x@ ".contains($0) }).compactMap { Double($0) }
                guard parts.count == 3 else { throw AssistantTools.ToolError(message: "Give the format as 1920x1080@60, or best.") }
                let c = CameraFormatChoice(width: Int(parts[0]), height: Int(parts[1]), fps: parts[2])
                let opts = CameraFormats.options(d)
                guard opts.contains(where: { $0.width == c.width && $0.height == c.height && $0.supports(c.fps) }) else {
                    let offered = CameraFormats.sizes(opts).map { s in "\(s.width)x\(s.height)@" + CameraFormats.rates(opts, width: s.width, height: s.height).map { CameraFormats.rateText($0).replacingOccurrences(of: " fps", with: "") }.joined(separator: "/") }
                    throw AssistantTools.ToolError(message: "That camera doesn't run at \(f). It offers: " + offered.joined(separator: ", "))
                }
                CameraFormats.set(c, for: d.uniqueID)
            }
        }
        if let v = input["record_with_stream"] as? Bool { b.recordWithStream = v }
        if let q = input["record_quality"] as? String {
            guard let quality = Broadcast.RecordQuality.named(q) else { throw AssistantTools.ToolError(message: "record_quality is High, Standard or Small.") }
            guard !b.recording || quality == b.recordQuality else { throw AssistantTools.ToolError(message: "Stop recording before changing its quality.") }
            b.recordQuality = quality
        }
        if let f = (input["recordings_folder"] as? String)?.trimmingCharacters(in: .whitespaces), !f.isEmpty {
            guard !b.recording else { throw AssistantTools.ToolError(message: "Stop recording before changing the folder.") }
            if f.lowercased() == "default" { LibraryLocation.setRecordings(nil) } else {
                let url = URL(fileURLWithPath: (f as NSString).expandingTildeInPath)
                var isDir: ObjCBool = false
                guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir), isDir.boolValue else {
                    throw AssistantTools.ToolError(message: "There's no folder at \(url.path). Give an existing folder, or default.")
                }
                LibraryLocation.setRecordings(url)
            }
        }
        if let list = input["schedule"] as? [[String: Any]] {
            let parsed = try list.map(Self.scheduled)
            Store.shared.editShow { $0.goLiveSchedule.entries = parsed }
        }
        if input["schedule_from_service_times"] as? Bool == true {
            let times = Store.shared.show.serviceTimes
            guard !times.isEmpty else { throw AssistantTools.ToolError(message: "There are no service times yet (set_object setting serviceTimes).") }
            Store.shared.editShow { $0.goLiveSchedule.entries = ScheduledGoLive.adding(forServices: $0.serviceTimes, to: $0.goLiveSchedule.entries) }
        }
        if let w = (input["warning_minutes"] as? Int) ?? (input["warning_minutes"] as? Double).map(Int.init) {
            guard GoLiveSchedule.warningRange.contains(w) else { throw AssistantTools.ToolError(message: "warning_minutes is 1 to 15.") }
            Store.shared.editShow { $0.goLiveSchedule.warningMinutes = w }
        }
        switch input["action"] as? String ?? "status" {
        case "record_start": try b.startRecording(ask: false)
        case "record_stop": b.stopRecording()
        case "record_toggle": if b.recording { b.stopRecording() } else { try b.startRecording(ask: false) }
        case "stream_start": try b.startStreaming()
        case "stream_stop": b.endStream()
        default: break
        }
        var d: [String: Any] = ["screen": b.screen?.name ?? "none", "recording": b.recording, "streaming": b.streaming,
                                "destination": b.destinationText, "broadcast_mode": b.enabled, "stream_key_saved": b.hasStreamKey,
                                "ffmpeg": Broadcast.ffmpeg ?? "not installed",
                                "audio_inputs": Broadcast.audioDevices.map { d -> [String: Any] in
                                    ["name": d.localizedName, "channels": Broadcast.channelCount(d.uniqueID),
                                     "taking": b.channels(for: d.uniqueID).text, "chosen": d.uniqueID == b.audioDeviceID]
                                },
                                "recordings_folder": LibraryLocation.recordingsFolder.path]
        if LibraryLocation.recordingsFolderMissing { d["recordings_folder_missing"] = true }
        let names = CameraFeed.displayNames()
        d["cameras"] = CameraFeed.devices().map { c -> [String: Any] in
            var e: [String: Any] = ["id": c.uniqueID, "name": names[c.uniqueID] ?? c.localizedName,
                                    "format": CameraFormats.choice(for: c.uniqueID)?.text ?? "best"]
            if let cap = CameraCaptures.existing(c.uniqueID), cap.holders > 0, let f = cap.format { e["running_at"] = f }
            return e
        }
        if let u = b.recordingURL { d["recording_file"] = u.path }
        if let e = b.lastError { d["error"] = e }
        d["record_with_stream"] = b.recordWithStream
        d["record_quality"] = b.recordQuality.rawValue + ": " + b.recordQuality.text
        if b.recording {
            d["recording_started_by"] = b.recordingStarter?.rawValue ?? "operator"
            if let t = b.recordStarted { d["recording_for_seconds"] = Int(Date().timeIntervalSince(t)) }
        }
        if b.streaming, let t = b.streamStarted {
            d["streaming_for_seconds"] = Int(Date().timeIntervalSince(t))
            d["stream_started_by"] = b.streamStarter?.rawValue ?? "operator"
            if let e = b.streamEndsAt { d["stream_ends_at"] = ClockModel.clock(e) }
        }
        if let f = b.streamFailure { d["stream_failed"] = f }
        // Where going live sends (servers only, never a key), or why it can't.
        if let servers = b.streamServers { d["stream_to"] = servers } else if let p = b.goLiveProblem { d["cant_stream"] = p }
        if b.streaming {
            var s = b.streamStats
            s["out_kbps"] = Int(b.outKbps)
            d["stream_stats"] = s
        }
        if let a = b.audioInfo {
            d["audio_running"] = ["rate": Int(a.rate), "channels": a.channels, "seconds_read": Double(a.frames) / max(1, a.rate),
                                  "failed_reads": a.failedReads, "peak_db": [Int(b.inputLevels.0), Int(b.inputLevels.1)]] as [String: Any]
        }
        d.merge(Self.scheduleStatus()) { $1 }
        return Outcome(text: AssistantTools.json(d))
    }

    /// The go-live schedule for the connector: the times, the warning, the next go-live, and any countdown or skip.
    static func scheduleStatus(now: Date = Date()) -> [String: Any] {
        let schedule = Store.shared.show.goLiveSchedule, sched = GoLiveScheduler.shared
        var d: [String: Any] = ["schedule": schedule.entries.map { ["text": $0.text, "enabled": $0.enabled, "id": $0.id.uuidString] as [String: Any] },
                                "warning_minutes": schedule.warningMinutes]
        if let (start, s) = sched.next(after: now) {
            d["next_go_live"] = start.formatted(date: .abbreviated, time: .shortened) + ", " + s.text
        }
        if let p = sched.pending { d["going_live_in_seconds"] = max(0, Int(p.goLiveAt.timeIntervalSince(now).rounded(.up))) }
        if let s = sched.skipped { d["scheduled_go_live_skipped"] = s.reason }
        if !schedule.entries.filter(\.enabled).isEmpty, let p = Broadcast.shared.goLiveProblem { d["cant_go_live"] = p }
        return d
    }

    /// One scheduled go-live from {weekday, time, minutes | until, enabled}.
    static func scheduled(_ e: [String: Any]) throws -> ScheduledGoLive {
        func hm(_ s: String) -> (Int, Int)? {
            let p = s.split(separator: ":").compactMap { Int($0.trimmingCharacters(in: .whitespaces)) }
            guard p.count == 2, (0...23).contains(p[0]), (0...59).contains(p[1]) else { return nil }
            return (p[0], p[1])
        }
        var r = ScheduledGoLive()
        if let n = (e["weekday"] as? Int) ?? (e["weekday"] as? Double).map(Int.init) {
            guard (1...7).contains(n) else { throw AssistantTools.ToolError(message: "weekday is 1 (Sunday) to 7 (Saturday).") }
            r.weekday = n
        } else if let name = (e["weekday"] as? String)?.lowercased() {
            guard let i = ScheduledGoLive.weekdays.firstIndex(where: { $0.lowercased().hasPrefix(name.prefix(3)) }) else {
                throw AssistantTools.ToolError(message: "No weekday called \(name).")
            }
            r.weekday = i + 1
        }
        guard let t = (e["time"] as? String).flatMap(hm) else { throw AssistantTools.ToolError(message: "Give each scheduled go-live a time, as \"10:25\".") }
        (r.hour, r.minute) = t
        if let u = e["until"] as? String {
            guard let s = hm(u) else { throw AssistantTools.ToolError(message: "Give until as \"11:45\".") }
            r.endsAtTime = true
            (r.endHour, r.endMinute) = s
        } else if let m = (e["minutes"] as? Int) ?? (e["minutes"] as? Double).map(Int.init) {
            guard (1...ScheduledGoLive.longest).contains(m) else { throw AssistantTools.ToolError(message: "minutes is 1 to \(ScheduledGoLive.longest).") }
            r.minutes = m
        }
        if let on = e["enabled"] as? Bool { r.enabled = on }
        return r
    }
}
