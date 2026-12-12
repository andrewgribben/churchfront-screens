import SwiftUI

/// The top bar's one broadcast button, at the far left in the space beside the window buttons, in every mode.
///
/// One capsule shows the state: GO LIVE (idle), green LIVE and how long (streaming), a red dot, REC and how long
/// (recording only), green LIVE with a REC badge (both), or STREAM FAILED (with the REC badge if a recording is still
/// going). A click opens one popover with what can be done from here: go live or end the stream, start or stop
/// the recording, dismiss a failure. Every change asks there first. The Record tab and the remotes still start and
/// stop each on its own; this only shows and offers both.
struct GoLiveControl: View {
    var b = Broadcast.shared
    var live = Live.shared
    @State private var asking = false
    @State private var problem: String?
    @State private var recordProblem: String?
    @State private var hovering = false

    static let liveGreen = Signal.hex("#3DBE63")

    /// What the button shows. The failed stream wins over a running recording, which then shows as a badge.
    enum Look: Equatable { case idle, live, recording, liveRecording, failed(recording: Bool) }

    static func look(streaming: Bool, failed: Bool, recording: Bool) -> Look {
        if streaming { return recording ? .liveRecording : .live }
        if failed { return .failed(recording: recording) }
        return recording ? .recording : .idle
    }

    var look: Look { Self.look(streaming: b.streaming, failed: b.streamFailure != nil, recording: b.recording) }

    var body: some View {
        Button { problem = nil; recordProblem = nil; asking = true } label: { label }
            .buttonStyle(.plain)
            .onHover { hovering = $0 }
            .help(help)
            .accessibilityLabel(accessibility)
            .popover(isPresented: $asking, arrowEdge: .bottom) { popover.padding(14).frame(width: 310) }
            .fixedSize()
    }

    // MARK: Button

    private var label: some View {
        HStack(spacing: 5) {
            switch look {
            case .live, .liveRecording:
                Circle().fill(Signal.onAction).frame(width: 6, height: 6)
                Text("LIVE").font(Signal.sans(11, .bold)).tracking(11 * 0.1)
                if let t = b.streamStarted { Text(Self.elapsed(t, now: live.now)).font(Signal.mono(11, .semibold)) }
                if look == .liveRecording { recBadge }
            case .recording:
                Circle().fill(Signal.program).frame(width: 8, height: 8)
                Text("REC").font(Signal.sans(11, .bold)).tracking(11 * 0.1)
                if let t = b.recordStarted { Text(Self.elapsed(t, now: live.now)).font(Signal.mono(11, .semibold)) }
            case .failed(let recording):
                Image(systemName: "exclamationmark.triangle.fill").font(.system(size: 10))
                Text("STREAM FAILED").font(Signal.sans(11, .bold)).tracking(11 * 0.08)
                if recording { recBadge }
            case .idle:
                Image(systemName: "dot.radiowaves.left.and.right").font(.system(size: 10))
                Text("GO LIVE").font(Signal.sans(11, .bold)).tracking(11 * 0.1)
            }
        }
        .foregroundStyle(foreground)
        .padding(.leading, 10).padding(.trailing, hasBadge ? 3 : 10).frame(height: 24)
        .background(Capsule().fill(fill))
        .overlay(Capsule().stroke(stroke, lineWidth: 1))
        .contentShape(Capsule())
    }

    private var hasBadge: Bool { look == .liveRecording || look == .failed(recording: true) }

    /// A dark pill inside the capsule: a recording is running alongside the stream (or after it failed).
    private var recBadge: some View {
        HStack(spacing: 4) {
            Circle().fill(Signal.program).frame(width: 6, height: 6)
            Text("REC").font(Signal.sans(10, .bold)).tracking(10 * 0.1)
        }
        .foregroundStyle(Signal.program)
        .padding(.horizontal, 7).frame(height: 18)
        .background(Capsule().fill(Signal.chrome))
        .padding(.leading, 3)
    }

    private var foreground: Color {
        switch look {
        case .live, .liveRecording: Signal.onAction
        case .recording: Signal.program
        case .failed: Signal.danger
        case .idle: hovering ? Signal.ink : Signal.inkMuted
        }
    }

    private var fill: Color {
        switch look {
        case .live, .liveRecording: Self.liveGreen
        case .recording, .failed: Signal.dangerSoft
        case .idle: hovering ? Signal.surfaceRaised : .clear
        }
    }

    private var stroke: Color {
        switch look {
        case .live, .liveRecording: .clear
        case .recording: Signal.program.opacity(0.6)
        case .failed: Signal.danger
        case .idle: Signal.lineStrong
        }
    }

    private var accessibility: String {
        switch look {
        case .idle: "Go live or record"
        case .live: "Live"
        case .recording: "Recording"
        case .liveRecording: "Live and recording"
        case .failed(let recording): recording ? "The stream failed. Still recording" : "The stream failed"
        }
    }

    private var help: String {
        var parts: [String] = []
        switch look {
        case .live, .liveRecording:
            parts.append("Live to \(b.destinationText)" + (b.outKbps > 0 ? String(format: ", %.0f kbps", b.outKbps) : "") + ".")
        case .failed: parts.append("The stream stopped: \(b.streamFailure ?? "").")
        case .idle, .recording: parts.append("Go live to \(b.destinationText).")
        }
        parts.append(b.recording ? recordState : "Not recording.")
        parts.append("Click to choose; nothing changes until you confirm.")
        return parts.joined(separator: " ")
    }

    // MARK: Popover

    @ViewBuilder private var popover: some View {
        VStack(alignment: .leading, spacing: 10) {
            streamSection
            Divider()
            recordSection
        }
        .font(Signal.bodySm)
    }

    @ViewBuilder private var streamSection: some View {
        if b.streaming {
            Text("End the stream?").font(Signal.sans(14, .semibold))
            Text("Live to \(b.destinationText) for \(b.streamStarted.map { Self.elapsed($0, now: live.now) } ?? "").")
                .font(Signal.sans(12)).foregroundStyle(Signal.inkMuted)
            if b.recording && b.recordingStarter == .stream {
                Text("The recording that started with it stops too.").font(Signal.sans(12)).foregroundStyle(Signal.inkMuted)
            }
            HStack {
                PillButton(title: "End stream", prominent: true) { asking = false; live.perform(.stream(false), source: "operator") }
                PillButton(title: "Keep streaming", quiet: true) { asking = false }
            }
        } else {
            if let failure = b.streamFailure {
                Text("The stream stopped by itself").font(Signal.sans(14, .semibold)).foregroundStyle(Signal.danger)
                Text(failure).font(Signal.sans(12)).foregroundStyle(Signal.inkMuted).fixedSize(horizontal: false, vertical: true)
            }
            Text(b.streamFailure != nil ? "Go live again to \(b.destinationText)?" : "Go live to \(b.destinationText)?").font(Signal.sans(14, .semibold))
            Text("Sends \(b.screen?.name ?? "the stream screen") now" + (b.recordWithStream && !b.recording ? ", and starts a recording." : "."))
                .font(Signal.sans(12)).foregroundStyle(Signal.inkMuted)
            if let problem { Text(problem).font(Signal.sans(12)).foregroundStyle(Signal.warning).fixedSize(horizontal: false, vertical: true) }
            HStack {
                PillButton(title: "Go live now", prominent: true) {
                    do { try b.startStreaming(); problem = nil; asking = false } catch { problem = error.localizedDescription }
                }
                PillButton(title: "Cancel", quiet: true) { asking = false }
                if b.streamFailure != nil {
                    Spacer()
                    PillButton(title: "Dismiss", quiet: true) { b.clearStreamFailure(); asking = false }
                }
            }
        }
    }

    @ViewBuilder private var recordSection: some View {
        if b.recording {
            HStack(spacing: 6) {
                Circle().fill(Signal.program).frame(width: 8, height: 8)
                Text("Recording" + (b.recordStarted.map { " \(Self.elapsed($0, now: live.now))" } ?? ""))
                    .font(Signal.sans(13, .semibold))
            }
            Text(recordState).font(Signal.sans(12)).foregroundStyle(Signal.inkMuted).fixedSize(horizontal: false, vertical: true)
            PillButton(title: "Stop recording", quiet: true) { asking = false; live.perform(.record(false), source: "operator") }
        } else {
            Text(b.streaming ? "Not recording" : "Or record without going live")
                .font(Signal.sans(13, .semibold))
            Text("Records \(b.screen?.name ?? "the stream screen") to \(LibraryLocation.recordingsFolder.path) (\(b.recordQuality.rawValue)).")
                .font(Signal.sans(12)).foregroundStyle(Signal.inkMuted).fixedSize(horizontal: false, vertical: true)
            if let recordProblem {
                Text("The recording didn't start: \(recordProblem)").font(Signal.sans(12)).foregroundStyle(Signal.warning)
                    .fixedSize(horizontal: false, vertical: true)
            }
            PillButton(title: "Start recording", quiet: true) {
                // The operator is here, so a recordings drive that isn't plugged in is asked about.
                do { try b.startRecording(); recordProblem = nil; asking = false } catch { recordProblem = error.localizedDescription }
            }
        }
    }

    private var recordState: String {
        let file = b.recordingURL?.lastPathComponent ?? "the recording"
        switch b.recordingStarter {
        case .stream: return "Recording \(file), started with the stream; it stops when the stream ends."
        case .schedule: return "Recording \(file) on schedule" + (b.recordingStopsAt.map { ", until \(ClockModel.clock($0))." } ?? ".")
        default: return "Recording \(file)."
        }
    }

    static func elapsed(_ t: Date, now: Date) -> String {
        let s = max(0, Int(now.timeIntervalSince(t)))
        return s >= 3600 ? String(format: "%d:%02d:%02d", s / 3600, s / 60 % 60, s % 60) : String(format: "%d:%02d", s / 60, s % 60)
    }
}
