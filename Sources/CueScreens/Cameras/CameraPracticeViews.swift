import SwiftUI

// Practice mode on screen. The switch lives in Edit > Cameras' header, beside New camera; while it is on, an amber
// strip runs across the operator window in every mode (Show and Edit alike) with the newest thing that would have
// been sent, and Edit > Cameras lists the recent ones. Only a person turns it on or off.

/// Edit > Cameras' switch: "Practice". Its tooltip says what it does.
struct CameraPracticeSwitch: View {
    var store = Store.shared

    var body: some View {
        let on = store.show.cameraSettings.practice
        HStack(spacing: 8) {
            RowSwitch(isOn: Binding(get: { store.show.cameraSettings.practice },
                                    set: { v in store.editShow { $0.cameraSettings.practice = v } }))
                .accessibilityLabel(CameraPracticeSwitch.title)
            Text(Self.title).font(Signal.sans(12.5, on ? .semibold : .regular))
                .foregroundStyle(on ? Signal.warning : Signal.inkMuted).lineLimit(1).fixedSize()
        }
        .padding(.horizontal, 10).frame(height: 30)
        .background(RoundedRectangle(cornerRadius: Signal.rMD).fill(on ? Signal.warningSoft : Color.clear))
        .overlay(RoundedRectangle(cornerRadius: Signal.rMD).stroke(on ? Signal.warning : Signal.line))
        .help("Practice: don't send anything to the cameras. While on, Screens sends nothing to any camera. Every camera command (buttons, presets, slides, macros, remotes, Claude) is written to the activity log as what would have been sent. Switching to a camera still happens.")
    }

    static let title = "Practice"
}

/// Under Edit > Cameras' header while practising: what it means, and the recent things that would have been sent.
struct CameraPracticePanel: View {
    var store = Store.shared
    var practice = CameraPractice.shared

    var body: some View {
        if store.show.cameraSettings.practice {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Signal.warning)
                    Text("Practice is on. Nothing is sent to the cameras; switching to a camera still happens.")
                        .font(Signal.sans(13, .semibold)).foregroundStyle(Signal.ink)
                        .fixedSize(horizontal: false, vertical: true)
                }
                let recent = practice.entries.suffix(5).reversed()
                if recent.isEmpty {
                    Text("What would have been sent shows here and in the activity log.")
                        .font(Signal.sans(12)).foregroundStyle(Signal.inkMuted)
                } else {
                    ForEach(Array(recent)) { e in
                        HStack(spacing: 8) {
                            Text(CameraPracticeBanner.time(e.at)).font(Signal.mono(11)).foregroundStyle(Signal.inkSubtle)
                            Text(CameraPracticeBanner.sentence(e.text)).font(Signal.sans(12)).foregroundStyle(Signal.inkMuted).lineLimit(1)
                        }
                    }
                }
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: Signal.rMD).fill(Signal.warningSoft))
            .overlay(RoundedRectangle(cornerRadius: Signal.rMD).stroke(Signal.warning))
            .accessibilityElement(children: .combine)
        }
    }
}

/// Across the operator window, in every mode, while practising: impossible to miss, and the newest thing that would
/// have been sent. "Turn off" goes to the switch in Edit > Cameras rather than turning it off here, so it is never
/// switched off by a stray click in Show.
struct CameraPracticeBanner: View {
    var store = Store.shared
    var practice = CameraPractice.shared

    var body: some View {
        if store.show.cameraSettings.enabled && store.show.cameraSettings.practice {
            HStack(spacing: 10) {
                Image(systemName: "video.slash.fill").font(.system(size: 13, weight: .bold))
                Text("Camera practice").font(Signal.sans(13, .bold))
                Text(practice.latest.map { Self.sentence($0.text) } ?? "Nothing is sent to the cameras.")
                    .font(Signal.sans(12)).lineLimit(1)
                Spacer(minLength: 8)
                if UIState.shared.editTab != .cameras || UIState.shared.mode != .program {
                    PillButton(title: "Camera settings…") { CamerasTabState.open(nil) }
                }
            }
            .foregroundStyle(Signal.onWarning)
            .padding(.horizontal, 16).frame(height: 34)
            .background(Signal.warning)
            .accessibilityElement(children: .combine)
            .accessibilityLabel("Camera practice is on. Nothing is sent to the cameras.")
        }
    }

    /// "would have sent Camera 1 to Piano" as a sentence: "Would have sent Camera 1 to Piano".
    static func sentence(_ s: String) -> String { s.prefix(1).uppercased() + s.dropFirst() }

    static func time(_ d: Date) -> String {
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss"
        return f.string(from: d)
    }
}
