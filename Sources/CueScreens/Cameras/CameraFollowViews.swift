import SwiftUI

/// Proof that the operator pressed one of Show's Follow a person buttons. Its only maker is `CameraFollowSlot` below
/// (and debug self-tests), so no slide, macro, remote command or connector tool can start a camera following someone.
struct OperatorTap {
    let source: String
    fileprivate init(source: String) { self.source = source }

    #if DEBUG
    static let forTests = OperatorTap(source: "test")
    #endif
}

/// Follow a person on a camera's card in Show > Cameras: Close, Waist and Full start following whoever is nearest the
/// middle of the picture, framed that way (or reframe a camera already following); Stop following ends it. Under them,
/// what it is doing in words. Works on the camera that is on air: the operator chose to (the church's decision).
struct CameraFollowSlot: View {
    var camera: Camera
    var onAir: Bool
    var locked: Bool
    var tracking = CameraTracking.shared
    var links = CameraLinks.shared
    @State private var refused: String?

    /// Practice sends nothing to the cameras, so following can't start (`CameraTracking.practiceRefusal`).
    private var practising: Bool { Store.shared.show.cameraSettings.practice }

    var body: some View {
        let state = tracking.states[camera.id]
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Text("Follow a person").font(Signal.sans(12, .semibold)).foregroundStyle(Signal.inkMuted)
                Spacer(minLength: 4)
                if state != nil {
                    Button("Stop following") { tracking.stop(camera.id, why: "the operator stopped it") }
                        .buttonStyle(.signalSecondary(height: 24))
                        .font(Signal.sans(12, .semibold))
                        .help("\(camera.name) stops following and holds still")
                        .accessibilityLabel("Stop \(camera.name) following")
                }
            }
            HStack(spacing: 6) {
                ForEach(ShotSize.allCases) { size in
                    Button { tap(size) } label: { Text(size.word).frame(maxWidth: .infinity) }
                        .buttonStyle(.signalSecondary(height: 28, active: state?.size == size, fill: true))
                        .disabled(locked || practising || links.status[camera.id]?.online != true)
                        .help(help(size, following: state != nil))
                        .accessibilityLabel("\(camera.name) follow a person, \(size.word)" + (onAir ? ", on air" : ""))
                }
            }
            if let line = words(state) {
                Text(line.text)
                    .font(Signal.sans(12))
                    .foregroundStyle(line.problem ? Signal.warning : state != nil ? Signal.ink : Signal.inkMuted)
                    .lineLimit(3).fixedSize(horizontal: false, vertical: true)
            }
        }
        .accessibilityElement(children: .contain)
    }

    private func tap(_ size: ShotSize) {
        refused = tracking.start(camera.id, size: size, by: OperatorTap(source: "Show"))
    }

    private func help(_ size: ShotSize, following: Bool) -> String {
        if locked { return "Locked by the Show profile" }
        if practising { return "Practice is on (Edit > Cameras): no camera follows a person while practising" }
        if following { return "Frame them \(size.longName)" }
        let base = "\(camera.name) follows the person nearest the middle of its picture, framed \(size.longName)"
        return onAir ? base + ". \(camera.name) is on air: the screens show it moving." : base
    }

    /// What following is doing, or why it ended or couldn't start.
    private func words(_ state: CameraTracking.State?) -> (text: String, problem: Bool)? {
        if let state {
            switch state.phase {
            case .looking: return ("Looking for someone in the picture…", false)
            case .following: return ("Following, \(state.size.longName)" + (onAir ? ". On air." : ""), false)
            case .searching: return ("Can't see them: holding still", true)
            case .lost: return ("Lost sight of them: holding still until they're back", true)
            }
        }
        if practising { return ("Practice is on: no camera follows a person until it is turned off.", false) }
        if let refused { return ("Couldn't start: \(refused)", true) }
        if let e = tracking.ended[camera.id], Date().timeIntervalSince(e.at) < 120 {
            return ("Stopped following: \(e.text).", e.problem)
        }
        return nil
    }
}

/// The followed person's outline over a camera's picture.
struct CameraFollowOutline: View {
    var camera: UUID
    var tracking = CameraTracking.shared

    var body: some View {
        GeometryReader { g in
            if let b = tracking.states[camera]?.outline {
                RoundedRectangle(cornerRadius: 2)
                    .stroke(Signal.accent, lineWidth: 1.5)
                    .frame(width: b.width * g.size.width, height: b.height * g.size.height)
                    .position(x: b.midX * g.size.width, y: b.midY * g.size.height)
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
