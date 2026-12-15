import SwiftUI

/// The top bar's one broadcast button, the last control at the right end, above the Stream panel it opens, in every mode.
///
/// One capsule shows the state: Go live (idle), green Live and how long (streaming), a red dot, Rec and how long
/// (recording only), green Live with a Rec badge (both), or Stream failed (with the Rec badge if a recording is still
/// going). While a scheduled go-live counts down it shows Live in and the time left (and the problem, when going
/// live couldn't work). A click opens or closes the Stream panel, which does the going live (asking first), the ending,
/// the recording and the setup; the button itself never starts or stops anything. Control-Command-3 (View > Stream),
/// the stream command and the remotes open the same panel; Show mode's Record gate can lock or hide it.
struct GoLiveControl: View {
    var b = Broadcast.shared
    var live = Live.shared
    var scheduler = GoLiveScheduler.shared
    var ui = UIState.shared
    @State private var hovering = false

    /// The fill while the stream is live: green, the named token Signal.live.
    static let liveFill = Signal.live

    /// The button's shape: a capsule with circular ends. The default capsule's continuous-corner ends draw as thin
    /// vertical lines beside the pill through AppKit's drawing path (pictures of the window, and the top bar in them);
    /// circular ends look the same and draw clean everywhere.
    static let pill = Capsule(style: .circular)

    /// What the button shows. The failed stream wins over a running recording, which then shows as a badge.
    enum Look: Equatable { case idle, live, recording, liveRecording, failed(recording: Bool), countdown(recording: Bool) }

    /// `countdown`: a scheduled go-live is counting down, which shows over idle or a recording alone.
    static func look(streaming: Bool, failed: Bool, recording: Bool, countdown: Bool = false) -> Look {
        if streaming { return recording ? .liveRecording : .live }
        if failed { return .failed(recording: recording) }
        if countdown { return .countdown(recording: recording) }
        return recording ? .recording : .idle
    }

    /// A look to draw instead of the real one, for pictures of each state (the self-tests); nil in the app.
    var preview: Look? = nil

    var look: Look {
        if let preview { return preview }
        return Self.look(streaming: b.streaming, failed: b.streamFailure != nil, recording: b.recording, countdown: scheduler.pending != nil)
    }

    /// The time left to a scheduled go-live, as 1:45.
    static func countdown(to t: Date, now: Date) -> String {
        let s = max(0, Int(t.timeIntervalSince(now).rounded(.up)))
        return s >= 3600 ? String(format: "%d:%02d:%02d", s / 3600, s / 60 % 60, s % 60) : String(format: "%d:%02d", s / 60, s % 60)
    }

    var body: some View {
        Button { ui.toggleStreamPanel() } label: { label }
            .buttonStyle(.plain)
            .onHover { hovering = $0 }
            .help(help)
            .accessibilityLabel(accessibility)
            .fixedSize()
    }

    // MARK: Button

    private var label: some View {
        HStack(spacing: 5) {
            switch look {
            case .live, .liveRecording:
                Circle().fill(Signal.onAction).frame(width: 6, height: 6)
                Text("Live").font(Signal.sans(11, .semibold))
                if let t = b.streamStarted { Text(Self.elapsed(t, now: live.now)).font(Signal.mono(11, .semibold)) }
                if look == .liveRecording { recBadge }
            case .recording:
                Circle().fill(Signal.program).frame(width: 8, height: 8)
                Text("Rec").font(Signal.sans(11, .semibold))
                if let t = b.recordStarted { Text(Self.elapsed(t, now: live.now)).font(Signal.mono(11, .semibold)) }
            case .failed(let recording):
                Image(systemName: "exclamationmark.triangle.fill").font(.system(size: 10))
                Text("Stream failed").font(Signal.sans(11, .semibold))
                if recording { recBadge }
            case .countdown(let recording):
                if scheduler.pendingProblem != nil {
                    Image(systemName: "exclamationmark.triangle.fill").font(.system(size: 10))
                    Text("Can't go live").font(Signal.sans(11, .semibold))
                } else {
                    Image(systemName: "clock.fill").font(.system(size: 10))
                    Text("Live in").font(Signal.sans(11, .semibold))
                }
                if let p = scheduler.pending { Text(Self.countdown(to: p.goLiveAt, now: live.now)).font(Signal.mono(11, .semibold)) }
                if recording { recBadge }
            case .idle:
                Image(systemName: "dot.radiowaves.left.and.right").font(.system(size: 10))
                Text("Go live").font(Signal.sans(11, .semibold))
            }
        }
        .foregroundStyle(foreground)
        .padding(.leading, 10).padding(.trailing, hasBadge ? 3 : 10).frame(height: 24)
        .background(Self.pill.fill(fill))
        .overlay(Self.pill.strokeBorder(stroke, lineWidth: 1))
        .contentShape(Self.pill)
    }

    private var hasBadge: Bool { look == .liveRecording || look == .failed(recording: true) || look == .countdown(recording: true) }

    /// A dark pill inside the capsule: a recording is running alongside the stream (or after it failed).
    private var recBadge: some View {
        HStack(spacing: 4) {
            Circle().fill(Signal.program).frame(width: 6, height: 6)
            Text("Rec").font(Signal.sans(11, .semibold))
        }
        .foregroundStyle(Signal.program)
        .padding(.horizontal, 7).frame(height: 18)
        .background(Self.pill.fill(Signal.chrome))
        .padding(.leading, 3)
    }

    private var foreground: Color {
        switch look {
        case .live, .liveRecording: Signal.onAction
        case .recording: Signal.program
        case .failed: Signal.danger
        case .countdown: Signal.onAction
        case .idle: hovering || ui.streamPanel ? Signal.ink : Signal.inkMuted
        }
    }

    private var fill: Color {
        switch look {
        case .live, .liveRecording: Self.liveFill
        case .recording, .failed: Signal.dangerSoft
        case .countdown: scheduler.pendingProblem != nil ? Signal.danger : Signal.warning
        case .idle: hovering || ui.streamPanel ? Signal.surfaceRaised : .clear
        }
    }

    private var stroke: Color {
        switch look {
        case .live, .liveRecording: .clear
        case .recording: Signal.program.opacity(0.6)
        case .failed: Signal.danger
        case .countdown: .clear
        case .idle: ui.streamPanel ? Signal.ink.opacity(0.6) : Signal.lineStrong
        }
    }

    private var accessibility: String {
        switch look {
        case .idle: "Go live: open the Stream panel"
        case .live: "Live"
        case .recording: "Recording"
        case .liveRecording: "Live and recording"
        case .failed(let recording): recording ? "The stream failed. Still recording" : "The stream failed"
        case .countdown: "Going live on schedule in " + (scheduler.pending.map { Self.countdown(to: $0.goLiveAt, now: live.now) } ?? "")
        }
    }

    private var help: String {
        var parts: [String] = []
        switch look {
        case .live, .liveRecording:
            parts.append("Live to \(b.destinationText)" + (b.outKbps > 0 ? String(format: ", %.0f kbps", b.outKbps) : "") + ".")
        case .failed: parts.append("The stream stopped: \(b.streamFailure ?? "").")
        case .countdown:
            parts.append("Going live on schedule at \(scheduler.pending.map { ClockModel.clock($0.goLiveAt) } ?? "")"
                         + (scheduler.pendingProblem.map { ", but it can't: \($0)." } ?? " to \(b.destinationText)."))
        case .idle, .recording: parts.append("Go live to \(b.destinationText).")
        }
        parts.append(b.recording ? recordState : "Not recording.")
        parts.append(ui.streamPanel ? "Click to close the Stream panel; the stream carries on (Control-Command-3)."
                     : "Click to open the Stream panel: going live asks there first (Control-Command-3).")
        return parts.joined(separator: " ")
    }

    private var recordState: String {
        let file = b.recordingURL?.lastPathComponent ?? "the recording"
        return b.recordingStarter == .stream ? "Recording \(file), started with the stream; it stops when the stream ends." : "Recording \(file)."
    }

    static func elapsed(_ t: Date, now: Date) -> String {
        let s = max(0, Int(now.timeIntervalSince(t)))
        return s >= 3600 ? String(format: "%d:%02d:%02d", s / 3600, s / 60 % 60, s % 60) : String(format: "%d:%02d", s / 60, s % 60)
    }
}

/// The warning before a scheduled go-live: a countdown with Cancel (skips this one time) and Go live now. When going
/// live couldn't work it says why instead, and nothing is tried. After a go-live was skipped for that reason it says
/// so until dismissed. The main window shows it as a bar under the top bar; the top bar's button repeats it.
struct GoLiveWarning: View {
    var compact = false
    var done: () -> Void = {}
    var scheduler = GoLiveScheduler.shared
    var b = Broadcast.shared
    var live = Live.shared

    var body: some View {
        if let p = scheduler.pending, !b.streaming {
            let problem = scheduler.pendingProblem
            bar(problem != nil ? Signal.danger : Signal.warning) {
                Image(systemName: problem != nil ? "exclamationmark.triangle.fill" : "dot.radiowaves.left.and.right")
                    .font(.system(size: compact ? 16 : 22, weight: .bold))
                VStack(alignment: .leading, spacing: 2) {
                    if let problem {
                        Text("Can't go live at \(ClockModel.clock(p.goLiveAt))").font(Signal.sans(compact ? 14 : 18, .bold))
                        Text(problem + " Scheduled: \(p.entry.text).").font(Signal.sans(compact ? 11 : 13))
                            .fixedSize(horizontal: false, vertical: true)
                    } else {
                        (Text("Going live in ") + Text(GoLiveControl.countdown(to: p.goLiveAt, now: live.now)).font(Signal.mono(compact ? 14 : 20, .bold)))
                            .font(Signal.sans(compact ? 14 : 20, .bold))
                        Text(detail(p)).font(Signal.sans(compact ? 11 : 13)).fixedSize(horizontal: false, vertical: true)
                    }
                }
                Spacer(minLength: 8)
                if problem == nil {
                    button("Go live now", strong: true) { scheduler.goLiveNow(); done() }
                }
                button("Cancel", strong: false) { scheduler.cancel(); done() }
                    .help("Skip this go-live only; the next scheduled one still happens")
            }
        } else if let s = scheduler.skipped, !compact {
            bar(Signal.danger) {
                Image(systemName: "exclamationmark.triangle.fill").font(.system(size: 22, weight: .bold))
                VStack(alignment: .leading, spacing: 2) {
                    Text("Didn't go live at \(ClockModel.clock(s.at))").font(Signal.sans(18, .bold))
                    Text(s.reason + " Scheduled: \(s.entry.text).").font(Signal.sans(13)).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 8)
                button("Dismiss", strong: false) { scheduler.dismissSkipped() }
            }
        }
    }

    private func detail(_ p: GoLiveScheduler.Pending) -> String {
        "To \(b.destinationText) at \(ClockModel.clock(p.goLiveAt)), "
            + (p.end.map { "ending at \(ClockModel.clock($0))" } ?? "until you end it")
            + (p.entry.macroID.map { id in ". Runs " + (Store.shared.show.macros.first { $0.id == id }?.name ?? "a macro that no longer exists") } ?? "")
            + (b.recordWithStream && !b.recording ? ". Records too." : ".")
    }

    private func bar<C: View>(_ color: Color, @ViewBuilder _ content: () -> C) -> some View {
        HStack(spacing: compact ? 10 : 14) { content() }
            .foregroundStyle(Signal.onAction)
            .padding(.horizontal, compact ? 12 : 18).padding(.vertical, compact ? 10 : 12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(compact ? AnyShapeStyle(color) : AnyShapeStyle(color))
            .clipShape(RoundedRectangle(cornerRadius: compact ? 8 : 0))
    }

    private func button(_ title: String, strong: Bool, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).font(Signal.sans(compact ? 12 : 14, .bold))
                .padding(.horizontal, compact ? 10 : 16).frame(height: compact ? 26 : 32)
                .foregroundStyle(strong ? Signal.ink : Signal.onAction)
                .background(Capsule().fill(strong ? Signal.onAction : Color.clear))
                .overlay(Capsule().stroke(Signal.onAction, lineWidth: 1.5))
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .fixedSize()
    }
}
