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
            if b.recording, b.recordingStarter == .stream {
                Text("Started with the stream; stops when it ends.").font(Signal.sans(11)).foregroundStyle(Signal.inkMuted)
            }
            HStack(spacing: 6) {
                Text("\(b.recordQuality.rawValue) quality" + (b.recordWithStream ? ", records when streaming" : ""))
                    .font(Signal.sans(11)).foregroundStyle(Signal.inkSubtle).lineLimit(1)
                Spacer(minLength: 0)
                OpenSettingsButton(title: "Change", page: .library)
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
                    PillButton(title: "End stream", active: true) { b.endStream() }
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
            (a .mov in Movies/Churchfront Screens); stream_start and stream_stop (YouTube, Facebook or a custom RTMP address, \
            with the stream key saved in Settings or the Record tab). Going live ends only when stream_stop is called. \
            Start a stream only when the operator asks to go live. destination sets where going live sends (in Broadcast \
            mode too, where it becomes the one destination on). While streaming, status gives stream_stats (frames in, \
            encoded and dropped, out_kbps) and audio_running (rate, seconds read, failed reads, peak dB). \
            Sound: audio picks the input; audio_channels picks which of its channels both the recording and the stream \
            take (status lists each input's channel count): a stereo pair as "13-14" (left 13, right 14) or "1,4", or \
            mono as "mono 3" or "mono 3,4" (mixed into the middle). Saved with that input. \
            Recording settings (kept on this Mac): record_with_stream starts a recording whenever a stream starts and \
            stops it when the stream ends (a recording already running is left alone); record_quality is the file's \
            own quality, separate from the stream's: High (1080p, 20 Mbps), Standard (1080p, 12 Mbps, the default) or \
            Small (720p, 5 Mbps). record_toggle starts or stops. stream_stop after a failed stream clears the failure \
            and stops the recording the stream started.
            """,
        "input_schema": ["type": "object", "properties": [
            "action": ["type": "string", "enum": ["status", "record_start", "record_stop", "record_toggle", "stream_start", "stream_stop"]],
            "record_with_stream": ["type": "boolean"],
            "record_quality": ["type": "string", "enum": Broadcast.RecordQuality.allCases.map(\.rawValue)],
            "screen": ["type": "string"],
            "destination": ["type": "string", "enum": ["YouTube", "Facebook", "Custom RTMP"]],
            "server": ["type": "string", "description": "RTMP address, for Custom RTMP"],
            "audio": ["type": "string", "description": "Audio input name, or none"],
            "audio_channels": ["type": "string", "description": "Channels of the audio input: \"13-14\" (stereo pair), \"mono 3\" or \"mono 3,4\""],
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
            // Both the one destination and Broadcast mode's list, so going live sends where status says.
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
        if let v = input["record_with_stream"] as? Bool { b.recordWithStream = v }
        if let q = input["record_quality"] as? String {
            guard let quality = Broadcast.RecordQuality.named(q) else { throw AssistantTools.ToolError(message: "record_quality is High, Standard or Small.") }
            guard !b.recording || quality == b.recordQuality else { throw AssistantTools.ToolError(message: "Stop recording before changing its quality.") }
            b.recordQuality = quality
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
                                }]
        if let u = b.recordingURL { d["recording_file"] = u.path }
        if let e = b.lastError { d["error"] = e }
        if let f = b.streamFailure { d["stream_failed"] = f }
        d["record_with_stream"] = b.recordWithStream
        d["record_quality"] = b.recordQuality.rawValue + ": " + b.recordQuality.text
        if b.recording {
            d["recording_started_by"] = b.recordingStarter?.rawValue ?? "operator"
            if let t = b.recordStarted { d["recording_for_seconds"] = Int(Date().timeIntervalSince(t)) }
        }
        if b.streaming, let t = b.streamStarted { d["streaming_for_seconds"] = Int(Date().timeIntervalSince(t)) }
        if b.streaming {
            var s = b.streamStats
            s["out_kbps"] = Int(b.outKbps)
            d["stream_stats"] = s
        }
        if let a = b.audioInfo {
            d["audio_running"] = ["rate": Int(a.rate), "channels": a.channels, "seconds_read": Double(a.frames) / max(1, a.rate),
                                  "failed_reads": a.failedReads, "peak_db": [Int(b.inputLevels.0), Int(b.inputLevels.1)]] as [String: Any]
        }
        return Outcome(text: AssistantTools.json(d))
    }
}
