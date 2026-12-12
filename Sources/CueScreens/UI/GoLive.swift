import SwiftUI

/// The top bar's Go Live and REC, left of the logo and clear of the window buttons, in every mode.
///
/// Go Live always asks first (a popover naming where it goes), as the Record tab's Go live does. While live it
/// turns green with LIVE and how long; ending asks too. A stream that stopped by itself shows STREAM FAILED, with
/// why, until it goes live again or the operator dismisses it. REC starts a recording at once and asks before
/// stopping one; while it runs it shows a red dot and how long.
struct GoLiveControl: View {
    var b = Broadcast.shared
    var live = Live.shared
    @State private var asking = false
    @State private var askingRecord = false
    @State private var problem: String?
    @State private var recordProblem: String?
    @State private var hovering = false

    static let liveGreen = Signal.hex("#3DBE63")

    enum Look: Equatable { case idle, live, failed }
    var look: Look { b.streaming ? .live : (b.streamFailure != nil ? .failed : .idle) }

    var body: some View {
        HStack(spacing: 6) {
            streamButton
            recordButton
        }
        .fixedSize()
    }

    // MARK: Stream

    private var streamButton: some View {
        Button { problem = nil; asking = true } label: {
            HStack(spacing: 5) {
                switch look {
                case .live:
                    Circle().fill(Signal.onAction).frame(width: 6, height: 6)
                    Text("LIVE").font(Signal.sans(11, .bold)).tracking(11 * 0.1)
                    if let t = b.streamStarted { Text(Self.elapsed(t, now: live.now)).font(Signal.mono(11, .semibold)) }
                case .failed:
                    Image(systemName: "exclamationmark.triangle.fill").font(.system(size: 10))
                    Text("STREAM FAILED").font(Signal.sans(11, .bold)).tracking(11 * 0.08)
                case .idle:
                    Image(systemName: "dot.radiowaves.left.and.right").font(.system(size: 10))
                    Text("GO LIVE").font(Signal.sans(11, .bold)).tracking(11 * 0.1)
                }
            }
            .foregroundStyle(look == .live ? Signal.onAction : (look == .failed ? Signal.danger : (hovering ? Signal.ink : Signal.inkMuted)))
            .padding(.horizontal, 10).frame(height: 24)
            .background(Capsule().fill(look == .live ? Self.liveGreen : (look == .failed ? Signal.dangerSoft : (hovering ? Signal.surfaceRaised : .clear))))
            .overlay(Capsule().stroke(look == .live ? .clear : (look == .failed ? Signal.danger : Signal.lineStrong), lineWidth: 1))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help(help)
        .accessibilityLabel(look == .live ? "Live. End the stream" : (look == .failed ? "The stream failed" : "Go live"))
        .popover(isPresented: $asking, arrowEdge: .bottom) { streamPopover.padding(14).frame(width: 300) }
    }

    private var help: String {
        switch look {
        case .live: "Live to \(b.destinationText)" + (b.outKbps > 0 ? String(format: ", %.0f kbps", b.outKbps) : "") + ". Click to end the stream."
        case .failed: "The stream stopped: \(b.streamFailure ?? ""). Click to go live again or dismiss."
        case .idle: "Go live to \(b.destinationText). Asks before it starts."
        }
    }

    @ViewBuilder private var streamPopover: some View {
        VStack(alignment: .leading, spacing: 10) {
            switch look {
            case .live:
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
            case .idle, .failed:
                if look == .failed {
                    Text("The stream stopped by itself").font(Signal.sans(14, .semibold)).foregroundStyle(Signal.danger)
                    Text(b.streamFailure ?? "").font(Signal.sans(12)).foregroundStyle(Signal.inkMuted).fixedSize(horizontal: false, vertical: true)
                    if b.recording { Text("The recording is still going.").font(Signal.sans(12)).foregroundStyle(Signal.inkMuted) }
                }
                Text(look == .failed ? "Go live again to \(b.destinationText)?" : "Go live to \(b.destinationText)?").font(Signal.sans(14, .semibold))
                Text("Sends \(b.screen?.name ?? "the stream screen") now" + (b.recordWithStream && !b.recording ? ", and starts a recording." : "."))
                    .font(Signal.sans(12)).foregroundStyle(Signal.inkMuted)
                if let problem { Text(problem).font(Signal.sans(12)).foregroundStyle(Signal.warning).fixedSize(horizontal: false, vertical: true) }
                HStack {
                    PillButton(title: "Go live now", prominent: true) {
                        do { try b.startStreaming(); problem = nil; asking = false } catch { problem = error.localizedDescription }
                    }
                    PillButton(title: "Cancel", quiet: true) { asking = false }
                    if look == .failed {
                        Spacer()
                        PillButton(title: "Dismiss", quiet: true) { b.clearStreamFailure(); asking = false }
                    }
                }
            }
        }
        .font(Signal.bodySm)
    }

    // MARK: Record

    private var recordButton: some View {
        Button {
            if b.recording { askingRecord = true; return }
            // The operator is here, so a recordings drive that isn't plugged in is asked about.
            do { try b.startRecording(); recordProblem = nil } catch { recordProblem = error.localizedDescription; askingRecord = true }
        } label: {
            HStack(spacing: 5) {
                Circle().fill(b.recording ? Signal.program : .clear)
                    .overlay(Circle().stroke(b.recording ? .clear : Signal.inkSubtle, lineWidth: 1.5))
                    .frame(width: 8, height: 8)
                Text("REC").font(Signal.sans(11, .bold)).tracking(11 * 0.1)
                if b.recording, let t = b.recordStarted { Text(Self.elapsed(t, now: live.now)).font(Signal.mono(11, .semibold)) }
            }
            .foregroundStyle(b.recording ? Signal.program : Signal.inkMuted)
            .padding(.horizontal, 9).frame(height: 24)
            .background(Capsule().fill(b.recording ? Signal.dangerSoft : .clear))
            .overlay(Capsule().stroke(b.recording ? Signal.program.opacity(0.6) : Signal.line, lineWidth: 1))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .help(recordHelp)
        .accessibilityLabel(b.recording ? "Recording. Stop recording" : "Record")
        .popover(isPresented: $askingRecord, arrowEdge: .bottom) {
            VStack(alignment: .leading, spacing: 10) {
                if !b.recording, let recordProblem {
                    Text("The recording didn't start").font(Signal.sans(14, .semibold)).foregroundStyle(Signal.warning)
                    Text(recordProblem).font(Signal.sans(12)).foregroundStyle(Signal.inkMuted).fixedSize(horizontal: false, vertical: true)
                    PillButton(title: "OK", quiet: true) { askingRecord = false }
                } else {
                Text("Stop recording?").font(Signal.sans(14, .semibold))
                Text(recordHelp).font(Signal.sans(12)).foregroundStyle(Signal.inkMuted).fixedSize(horizontal: false, vertical: true)
                HStack {
                    PillButton(title: "Stop recording", prominent: true) { askingRecord = false; live.perform(.record(false), source: "operator") }
                    PillButton(title: "Keep recording", quiet: true) { askingRecord = false }
                }
                }
            }
            .padding(14).frame(width: 280)
        }
    }

    private var recordHelp: String {
        guard b.recording else {
            return "Record \(b.screen?.name ?? "the stream screen") to \(LibraryLocation.recordingsFolder.path) (\(b.recordQuality.rawValue)). Click to start."
        }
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
