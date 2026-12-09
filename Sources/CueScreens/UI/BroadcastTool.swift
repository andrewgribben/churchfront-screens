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
            if let u = b.recordingURL, !b.recording {
                Button("Show the last recording") { NSWorkspace.shared.activateFileViewerSelecting([u]) }.buttonStyle(.link).font(Signal.sans(11))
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
                if let t = b.streamStarted, b.streaming { Text("LIVE " + elapsed(t)).font(Signal.mono(13)).foregroundStyle(Signal.program) }
            }
            if Broadcast.ffmpeg == nil {
                Text("Streaming needs ffmpeg on this Mac (brew install ffmpeg).").font(Signal.sans(11)).foregroundStyle(Signal.warning)
            }
            if let e = error ?? b.lastError { Text(e).font(Signal.sans(11)).foregroundStyle(Signal.warning).fixedSize(horizontal: false, vertical: true) }
        }
        .font(Signal.bodySm)
        .onReceive(clock) { tick = $0 }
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
            (a .mov in the recordings folder: Movies/Churchfront Screens unless the operator chose another in Settings, \
            Library and Backups; status gives it, and record_start fails if that folder's drive isn't there); stream_start \
            and stream_stop (YouTube, Facebook or a custom RTMP address, with the stream key saved in Settings or the Record \
            tab). Going live ends only when stream_stop is called. Start a stream only when the operator asks to go live. \
            Sound: audio picks the input; audio_channels picks which of its channels both the recording and the stream \
            take (status lists each input's channel count): a stereo pair as "13-14" (left 13, right 14) or "1,4", or \
            mono as "mono 3" or "mono 3,4" (mixed into the middle). Saved with that input. Cameras: status lists each \
            camera's id, name and the size and rate it runs at; camera with camera_format sets one camera's format, \
            as "1920x1080@60", "1280x720@30" or "best" (the best it has up to 1080p60, the default).
            """,
        "input_schema": ["type": "object", "properties": [
            "action": ["type": "string", "enum": ["status", "record_start", "record_stop", "stream_start", "stream_stop"]],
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
        if let d = (input["destination"] as? String).flatMap(Broadcast.Destination.init(rawValue:)) { b.destination = d }
        if let srv = input["server"] as? String { b.customServer = srv }
        if let a = input["audio"] as? String {
            if a.lowercased() == "none" { b.audioDeviceID = nil }
            else if let d = Broadcast.audioDevices.first(where: { $0.localizedName.lowercased().contains(a.lowercased()) }) { b.audioDeviceID = d.uniqueID }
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
        switch input["action"] as? String ?? "status" {
        case "record_start": try b.startRecording(ask: false)
        case "record_stop": b.stopRecording()
        case "stream_start": try b.startStreaming()
        case "stream_stop": b.stopStreaming()
        default: break
        }
        var d: [String: Any] = ["screen": b.screen?.name ?? "none", "recording": b.recording, "streaming": b.streaming,
                                "destination": b.destination.rawValue, "stream_key_saved": b.hasStreamKey,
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
        return Outcome(text: AssistantTools.json(d))
    }
}
